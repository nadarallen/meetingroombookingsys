import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/sync_coordinator.dart';
import 'package:meeting_room_booking/features/auth/presentation/viewmodels/auth_view_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_helpers.dart';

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

  late LocalDatabase localDb;
  late FakeApi fakeApi;
  late FakeAuthRepository authRepo;
  late AuthViewModel authVm;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    localDb = testLocalDatabase();
    fakeApi = FakeApi();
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
      final remote = fakeApi.createRemoteApi();
      await remote.upsertRoom(aRoom(id: 'r-signin', name: 'Sign-In Room'));
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: remote,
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
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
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

      fakeApi.rooms['r-resume'] = aRoom(id: 'r-resume', name: 'Resume Room')
          .toCloudMap()
        ..['id'] = 'r-resume';
      coordinator.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await _waitUntil(() async => (await localDb.getRooms()).isNotEmpty);
      await coordinator.idle;

      expect((await localDb.getRooms()).map((r) => r.id), ['r-resume']);
    });

    test(
        'schedules exponential backoff timer when pending rows fail and resets after success',
        () async {
      var online = false;
      final retryApi = FakeApi()
        ..onRequest = (_) {
          if (!online) {
            throw const SocketException('offline');
          }
          return null;
        };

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
        remoteApi: retryApi.createRemoteApi(),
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
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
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

    test('logout resets lastSuccessAt and lastTryOffline', () async {
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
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
      await _waitUntil(() async => coordinator.lastSuccessAt != null);
      await coordinator.idle;

      expect(coordinator.lastSuccessAt, isNotNull);
      expect(coordinator.lastErrorWasConnection, isFalse);

      await localDb.upsertRoom(aRoom(id: 'r-tmp'));
      await authVm.logout();
      await _waitUntil(() async => (await localDb.getRooms()).isEmpty);
      await coordinator.idle;

      expect(coordinator.lastSuccessAt, isNull);
      expect(coordinator.lastErrorWasConnection, isFalse);
    });

    test('refresh skips within 30s unless force is true', () async {
      var now = DateTime.utc(2026, 6, 15, 10, 0, 0);
      var roomCalls = 0;
      fakeApi.onRequest = (req) {
        if (req.url.path.endsWith('/rooms')) {
          roomCalls++;
        }
        return null;
      };
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
        clock: () => now,
      );
      addTearDown(() async {
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      authRepo.emitUser(aUser());
      coordinator.start();
      await _waitUntil(() async => coordinator.lastSuccessAt != null);
      await coordinator.idle;
      final initialCalls = roomCalls;

      now = now.add(const Duration(seconds: 10));
      await coordinator.refresh();
      expect(roomCalls, initialCalls);

      await coordinator.refresh(force: true);
      expect(roomCalls, greaterThan(initialCalls));
    });

    test('sign-in while previous run is in flight queues a new run', () async {
      final gate = Completer<void>();
      var gatedOnce = false;
      fakeApi.onRequest = (req) {
        if (!gatedOnce && req.url.path.endsWith('/rooms')) {
          gatedOnce = true;
          throw const SocketException('offline');
        }
        return null;
      };
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
      );
      addTearDown(() async {
        if (!gate.isCompleted) gate.complete();
        coordinator.dispose();
        await coordinator.idle;
        await syncManager.dispose();
      });

      authRepo.emitUser(aUser(uid: 'u-1'));
      coordinator.start();
      await _waitUntil(() async => gatedOnce);
      authRepo.emitUser(null);
      authRepo.emitUser(aUser(uid: 'u-2'));
      await _waitUntil(() async => syncManager.isInitialized);
      await coordinator.idle;
      expect(syncManager.isInitialized, isTrue);
    });

    test('does not notifyListeners after dispose', () async {
      final syncManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteApi: fakeApi.createRemoteApi(),
      );
      final coordinator = SyncCoordinator(
        syncManager: syncManager,
        authViewModel: authVm,
        observeLifecycle: false,
      );
      addTearDown(() async {
        await coordinator.idle;
        await syncManager.dispose();
      });

      var notifications = 0;
      coordinator.addListener(() => notifications++);
      coordinator.dispose();
      final countAtDispose = notifications;

      await coordinator.triggerSync();
      expect(notifications, countAtDispose);
    });
  });
}
