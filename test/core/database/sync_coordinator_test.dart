import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/sync_coordinator.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_helpers.dart';

class _MockFirestoreService extends Mock implements FirestoreService {}

class _FakeTimer implements Timer {
  _FakeTimer(this.delay, this.callback);

  final Duration delay;
  final void Function() callback;
  bool cancelled = false;
  int _tick = 0;

  void fire() {
    if (cancelled) return;
    _tick += 1;
    callback();
  }

  @override
  void cancel() {
    cancelled = true;
  }

  @override
  bool get isActive => !cancelled && _tick == 0;

  @override
  int get tick => _tick;
}

Future<void> _waitUntil(Future<bool> Function() condition) async {
  for (var i = 0; i < 40; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for condition');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(aBooking());
    registerFallbackValue(aRoom());
    registerFallbackValue(BookingStatus.pending);
  });

  late LocalDatabase localDb;
  late FakeFirebaseFirestore firestore;
  late FakeAuthRepository authRepo;
  late AuthViewModel authVm;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    localDb = testLocalDatabase();
    firestore = fakeFirestore();
    authRepo = FakeAuthRepository(emitInitial: false);
    authVm = AuthViewModel(authRepo, prefs)..init();
  });

  tearDown(() async {
    authVm.dispose();
    authRepo.dispose();
    await localDb.close();
  });

  group('SyncCoordinator', () {
    test('re-syncs on sign-in', () async {
      final remote = FirestoreService(firestore: firestore);
      await remote.upsertRoom(aRoom(id: 'r-signin', name: 'Sign-In Room'));
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remote,
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
      );
      addTearDown(() async {
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      coordinator.start();
      expect(await localDb.getRooms(), isEmpty);

      authRepo.emitUser(aUser());
      await _waitUntil(() async => (await localDb.getRooms()).isNotEmpty);
      await coordinator.idle;

      expect((await localDb.getRooms()).map((r) => r.id), ['r-signin']);
    });

    test('re-syncs on app resume', () async {
      final remote = FirestoreService(firestore: firestore);
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remote,
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
      );
      addTearDown(() async {
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      authRepo.emitUser(aUser());
      coordinator.start();
      await _waitUntil(() async => syncManager.isInitialized);
      await coordinator.idle;

      await remote.upsertRoom(aRoom(id: 'r-resume', name: 'Resume Room'));
      coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await _waitUntil(() async => (await localDb.getRooms()).isNotEmpty);
      await coordinator.idle;

      expect((await localDb.getRooms()).map((r) => r.id), ['r-resume']);
    });

    test(
        'schedules exponential backoff timer when pending rows fail and resets after success',
        () async {
      var online = false;
      final cloudBookings = <Booking>[];
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchRooms()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchUsers()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchBookings())
          .thenAnswer((_) async => List<Booking>.from(cloudBookings));
      when(() => mockRemote.listenToBookings())
          .thenAnswer((_) => const Stream.empty());
      when(() => mockRemote.listenToRooms())
          .thenAnswer((_) => const Stream.empty());
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenAnswer((inv) async {
        if (!online) {
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
          );
        }
        cloudBookings.add(inv.positionalArguments.single as Booking);
      });

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(
        aBooking(
          id: 'b-retry',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      final timers = <_FakeTimer>[];
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        initialBackoff: const Duration(seconds: 5),
        maxBackoff: const Duration(seconds: 20),
        observeLifecycle: false,
        timerFactory: (delay, callback) {
          final timer = _FakeTimer(delay, callback);
          timers.add(timer);
          return timer;
        },
      );
      addTearDown(() async {
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      // Attempt 1 (fails -> schedules 5s backoff)
      await coordinator.triggerSync();
      expect(timers, hasLength(1));
      expect(timers.last.delay, const Duration(seconds: 5));
      expect(coordinator.backoffStep, 1);

      // Attempt 2 via timer (fails -> schedules 10s backoff)
      timers.last.fire();
      await coordinator.idle;
      expect(timers, hasLength(2));
      expect(timers.last.delay, const Duration(seconds: 10));
      expect(coordinator.backoffStep, 2);

      // Attempt 3 via timer (online -> succeeds and resets backoffStep to 0)
      online = true;
      timers.last.fire();
      await coordinator.idle;
      expect(coordinator.backoffStep, 0);
      expect(coordinator.hasPendingTimer, isFalse);
      expect((await localDb.getBookingById('b-retry'))?.syncStatus,
          SyncStatus.synced);
    });

    test('logout clears local data and cancels pending timer', () async {
      final remote = FirestoreService(firestore: firestore);
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remote,
      );
      final timers = <_FakeTimer>[];
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
        timerFactory: (delay, callback) {
          final timer = _FakeTimer(delay, callback);
          timers.add(timer);
          return timer;
        },
      );
      addTearDown(() async {
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      authRepo.emitUser(aUser());
      coordinator.start();
      await _waitUntil(() async => syncManager.isInitialized);
      await coordinator.idle;

      await localDb.upsertRoom(aRoom(id: 'r-secret'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(aBooking(id: 'b-secret'));
      coordinator.scheduleRetry();
      expect(coordinator.hasPendingTimer, isTrue);

      await authVm.logout();
      await _waitUntil(() async => (await localDb.getRooms()).isEmpty);

      expect(coordinator.hasPendingTimer, isFalse);
      expect(await localDb.getRooms(), isEmpty);
      expect(await localDb.getUsers(), isEmpty);
      expect(await localDb.getBookings(), isEmpty);
    });
  });
}
