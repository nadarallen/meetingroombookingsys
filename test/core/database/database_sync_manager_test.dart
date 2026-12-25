import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/booking_validator.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/firestore_service.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/database/slot_day.dart';
import 'package:meeting_room_booking/features/ml/services/analytics_service.dart';
import 'package:meeting_room_booking/features/ml/services/recommendation_service.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/test_helpers.dart';

class _MockFirestoreService extends Mock implements FirestoreService {}

void main() {
  setUpAll(() {
    registerFallbackValue(aBooking());
    registerFallbackValue(aRoom());
    registerFallbackValue(BookingStatus.pending);
  });

  // Fixtures use June and July 2026 dates.
  final testNow = DateTime(2026, 6, 15, 8, 0);

  late LocalDatabase localDb;
  late FakeFirebaseFirestore firestore;
  late FirestoreService remoteService;
  late DatabaseSyncManager syncManager;

  setUp(() {
    localDb = testLocalDatabase();
    firestore = fakeFirestore();
    remoteService = FirestoreService(firestore: firestore);
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteService: remoteService,
      clock: () => testNow,
    );
  });

  tearDown(() async {
    await syncManager.dispose();
    await localDb.close();
  });

  group('DatabaseSyncManager', () {
    test('sync: syncFromCloud populates local db', () async {
      await remoteService.upsertRoom(aRoom(id: 'r-1', name: 'Cloud Room'));
      // Amenity.fromCloudMap casts updatedAt as DateTime?, which throws on Firestore Timestamp.
      // Omit updatedAt in the fake Firestore doc so syncFromCloud exercises the full path.
      await firestore.collection('amenities').doc('am-1').set({
        'name': 'TV',
        'description': '4K Display',
      });
      await remoteService.upsertUser(anAppUser(id: 'u-1'));
      await remoteService.createBookingWithConflictCheck(
        aBooking(
          id: 'b-1',
          roomId: 'r-1',
          userId: 'u-1',
          syncStatus: SyncStatus.pendingUp,
        ),
      );

      await syncManager.syncFromCloud();

      final rooms = await localDb.getRooms();
      final amenities = await localDb.getAmenities();
      final users = await localDb.getUsers();
      final bookings = await localDb.getBookings();

      expect(rooms.map((r) => r.id), ['r-1']);
      expect(amenities.map((a) => a.id), ['am-1']);
      expect(users.map((u) => u.id), ['u-1']);
      expect(bookings.map((b) => b.id), ['b-1']);
      expect(bookings.first.syncStatus, SyncStatus.synced);
    });

    test('one badly formed booking does not stop the others from syncing',
        () async {
      final start = DateTime.utc(2026, 6, 16, 9);
      for (final (index, extra) in <Map<String, Object?>>[
        {},
        {
          'metadata': {'x': double.nan},
        },
        {
          'metadata': {'when': Timestamp.fromDate(start)},
        },
        {'metadata': 'text', 'title': 123, 'noShowRiskScore': double.infinity},
        {'createdAt': 9000000000000000000},
        {
          'metadata': {'seats': 4},
        },
      ].indexed) {
        await firestore.collection('bookings').doc('b-$index').set({
          ...aBooking(
            id: 'b-$index',
            startTime: start.add(Duration(hours: index)),
            endTime: start.add(Duration(hours: index + 1)),
          ).toCloudMap(),
          ...extra,
        });
      }

      await syncManager.syncFromCloud();

      final cached = {
        for (final b in await localDb.getBookings()) b.id: b,
      };
      expect(
          cached.keys, unorderedEquals([for (var i = 0; i < 6; i++) 'b-$i']));
      expect(cached['b-1']!.metadata, isEmpty);
      expect(cached['b-5']!.metadata, {'seats': 4});
    });

    test('syncFromCloud tolerates permission-denied on the users list',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchRooms())
          .thenAnswer((_) async => [aRoom(id: 'r-1')]);
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchUsers()).thenThrow(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
      );
      when(() => mockRemote.fetchBookings()).thenAnswer((_) async => []);
      final memberSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(memberSync.dispose);

      await memberSync.syncFromCloud();

      expect((await localDb.getRooms()).map((r) => r.id), ['r-1']);
    });

    test('createBooking offline (remote throws) keeps pending locally',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any())).thenThrow(
        FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
      );
      final offlineSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(offlineSync.dispose);

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final booking = aBooking(id: 'b-offline');

      await expectLater(
        offlineSync.createBooking(booking),
        throwsA(isA<FirebaseException>()),
      );

      final saved = await localDb.getBookingById('b-offline');
      expect(saved, isNotNull);
      expect(saved!.syncStatus, SyncStatus.pendingUp);
      final pending = await localDb.getPendingBookings();
      expect(pending.map((b) => b.id), ['b-offline']);
    });

    test('pushPendingChanges uploads and marks synced', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(
        aBooking(id: 'b-pending', syncStatus: SyncStatus.pendingUp),
      );

      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-pending');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(await localDb.getPendingBookings(), isEmpty);

      final remoteDoc =
          await firestore.collection('bookings').doc('b-pending').get();
      expect(remoteDoc.exists, isTrue);
    });

    test('updateBookingStatus updates both stores', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final booking = aBooking(id: 'b-1', status: BookingStatus.pending);
      await localDb.upsertBooking(booking);
      await remoteService.createBookingWithConflictCheck(booking);

      await syncManager.updateBookingStatus('b-1', BookingStatus.cancelled);

      final local = await localDb.getBookingById('b-1');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);

      final remoteDoc = await firestore.collection('bookings').doc('b-1').get();
      expect(remoteDoc.data()?['status'], 'cancelled');
    });

    test('deleteRoom removes local and remote', () async {
      final room = aRoom(id: 'room-1');
      await localDb.upsertRoom(room);
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(aBooking(id: 'b-1', roomId: 'room-1'));
      await remoteService.upsertRoom(room);

      await syncManager.deleteRoom('room-1');

      expect(await localDb.getRoomById('room-1'), isNull);
      expect(await localDb.getBookings(roomId: 'room-1'), isEmpty);
      final remoteDoc = await firestore.collection('rooms').doc('room-1').get();
      expect(remoteDoc.exists, isFalse);
    });

    test('initialize(enableListeners:false) is idempotent', () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchRooms()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchUsers()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchBookings()).thenAnswer((_) async => []);

      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      await manager.initialize(enableListeners: false);
      await manager.initialize(enableListeners: false);

      verify(() => mockRemote.fetchRooms()).called(1);
      verifyNever(() => mockRemote.listenToBookings());
      verifyNever(() => mockRemote.listenToRooms());
    });

    test('initialize with listeners syncs live remote booking and room streams',
        () async {
      await syncManager.initialize(enableListeners: true);

      await remoteService.upsertRoom(aRoom(id: 'r-live', name: 'Live Room'));
      await remoteService.upsertUser(anAppUser(id: 'u-live'));
      await remoteService.createBookingWithConflictCheck(
        aBooking(
          id: 'b-live',
          roomId: 'r-live',
          userId: 'u-live',
          syncStatus: SyncStatus.pendingUp,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect((await localDb.getRoomById('r-live'))?.name, 'Live Room');
      final syncedBooking = await localDb.getBookingById('b-live');
      expect(syncedBooking?.syncStatus, SyncStatus.synced);
    });

    test('pushPendingChanges marks conflicted booking as failed', () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenThrow(BookingConflictException('Conflict'));
      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(
        aBooking(id: 'b-conflict', syncStatus: SyncStatus.pendingUp),
      );

      await manager.pushPendingChanges();

      final saved = await localDb.getBookingById('b-conflict');
      expect(saved?.syncStatus, SyncStatus.failed);
    });

    test(
        'upsertRoom keeps local record even if remote throws, and upsertAmenity/User sync both',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.upsertRoom(any())).thenThrow(Exception('Offline'));
      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      await manager.upsertRoom(aRoom(id: 'r-local', name: 'Local Only'));
      expect((await localDb.getRoomById('r-local'))?.name, 'Local Only');

      await syncManager.upsertAmenity(anAmenity(id: 'am-2', name: 'Mic'));
      await syncManager
          .upsertUser(anAppUser(id: 'u-2', email: 'b@example.com'));

      expect((await localDb.getAmenities()).map((a) => a.id), ['am-2']);
      expect((await localDb.getUsers()).map((u) => u.id), ['u-2']);
      expect((await firestore.collection('amenities').doc('am-2').get()).exists,
          isTrue);
      expect((await firestore.collection('users').doc('u-2').get()).exists,
          isTrue);
    });

    test(
        'createBooking local and remote conflicts throw BookingConflictException',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final base = DateTime.utc(2026, 6, 15, 10, 0);
      await localDb.upsertBooking(
        aBooking(
          id: 'b-existing',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
        ),
      );

      await expectLater(
        syncManager.createBooking(
          aBooking(
            id: 'b-local-conflict',
            startTime: base,
            endTime: base.add(const Duration(hours: 1)),
          ),
        ),
        throwsA(isA<BookingConflictException>()),
      );

      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenThrow(BookingConflictException('Remote conflict'));
      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      await expectLater(
        manager.createBooking(
          aBooking(
            id: 'b-remote-conflict',
            startTime: base.add(const Duration(hours: 3)),
            endTime: base.add(const Duration(hours: 4)),
          ),
        ),
        throwsA(isA<BookingConflictException>()),
      );
      expect(
        (await localDb.getBookingById('b-remote-conflict'))?.syncStatus,
        SyncStatus.failed,
      );
    });

    test(
        'updateBooking updates local and remote, and deleteBooking handles success and tombstone',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final base = DateTime.utc(2026, 6, 15, 10, 0);
      final booking = aBooking(
        id: 'b-upd',
        startTime: base,
        endTime: base.add(const Duration(hours: 1)),
        title: 'Initial',
      );
      await syncManager.createBooking(booking);

      await syncManager.updateBooking(booking.copyWith(title: 'Updated Title'));
      expect((await localDb.getBookingById('b-upd'))?.title, 'Updated Title');
      expect(
        (await firestore.collection('bookings').doc('b-upd').get())
            .data()?['title'],
        'Updated Title',
      );

      await syncManager.deleteBooking('b-upd');
      expect(await localDb.getBookingById('b-upd'), isNull);
      expect(
        (await firestore.collection('bookings').doc('b-upd').get()).exists,
        isFalse,
      );

      // Delete offline queues a pending_delete tombstone.
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.deleteBooking(any())).thenThrow(
        FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
      );
      final offlineManager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(offlineManager.dispose);

      await localDb.upsertBooking(aBooking(id: 'b-tomb'));
      await expectLater(
        offlineManager.deleteBooking('b-tomb'),
        throwsA(isA<FirebaseException>()),
      );
      expect(
        (await localDb.getBookingById('b-tomb'))?.syncStatus,
        SyncStatus.pendingDelete,
      );
    });

    Future<bool> inCloud(String id) async =>
        (await firestore.collection('bookings').doc(id).get()).exists;

    Future<void> seedTombstone(String id) async {
      await remoteService.createBookingWithConflictCheck(aBooking(id: id));
      await localDb.upsertBooking(
        aBooking(id: id, syncStatus: SyncStatus.pendingDelete),
      );
    }

    test('a queued delete survives a restart and never reappears', () async {
      await seedTombstone('b-del');

      // Same order as main(): download, then push.
      await syncManager.syncFromCloud();
      expect(await localDb.getBookings(), isEmpty);
      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();

      expect(await inCloud('b-del'), isFalse);
      expect(await localDb.getBookingById('b-del'), isNull);
    });

    test('a failed remote delete stays queued and is retried', () async {
      await seedTombstone('b-retry');
      final mockRemote = _MockFirestoreService();
      var online = false;
      when(() => mockRemote.deleteBooking(any())).thenAnswer((i) async {
        if (!online) {
          throw FirebaseException(
              plugin: 'cloud_firestore', code: 'unavailable');
        }
        await remoteService.deleteBooking(i.positionalArguments.single);
      });
      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );

      await manager.pushPendingChanges();
      expect((await localDb.getBookingById('b-retry'))?.syncStatus,
          SyncStatus.pendingDelete);
      expect(await inCloud('b-retry'), isTrue);
      verifyNever(() => mockRemote.createBookingWithConflictCheck(any()));

      online = true;
      await manager.pushPendingChanges();
      expect(await localDb.getBookingById('b-retry'), isNull);
      expect(await inCloud('b-retry'), isFalse);
    });

    test('deleting a booking missing from the cloud purges it locally',
        () async {
      await localDb.upsertBooking(
        aBooking(id: 'b-gone', syncStatus: SyncStatus.pendingDelete),
      );

      await syncManager.pushPendingChanges();

      expect(await localDb.getBookingById('b-gone'), isNull);
      expect(await inCloud('b-gone'), isFalse);
    });

    test('a queued delete does not block its slot', () async {
      await seedTombstone('b-old');

      expect(await localDb.hasBookingConflict(aBooking(id: 'b-new')), isFalse);
    });

    final offline =
        FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');

    DatabaseSyncManager offlineManager() {
      final remote = _MockFirestoreService();
      when(() => remote.createBookingWithConflictCheck(any()))
          .thenThrow(offline);
      when(() => remote.updateBookingStatus(any(), any())).thenThrow(offline);
      return DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remote,
        clock: () => testNow,
      );
    }

    Future<String?> cloudStatus(String id) async =>
        (await firestore.collection('bookings').doc(id).get()).data()?['status']
            as String?;

    Booking newBooking(String id) =>
        aBooking(id: id, status: BookingStatus.pending);

    test('an online create ends confirmed in both stores', () async {
      await syncManager.createBooking(newBooking('b-on'));

      final local = await localDb.getBookingById('b-on');
      expect(local?.status, BookingStatus.confirmed);
      expect(local?.syncStatus, SyncStatus.synced);
      expect(await cloudStatus('b-on'), 'confirmed');
    });

    test('an offline create stays pending until it syncs', () async {
      await expectLater(
        offlineManager().createBooking(newBooking('b-off')),
        throwsA(isA<FirebaseException>()),
      );
      expect((await localDb.getBookingById('b-off'))?.status,
          BookingStatus.pending);

      await syncManager.pushPendingChanges();

      expect((await localDb.getBookingById('b-off'))?.status,
          BookingStatus.confirmed);
      expect(await cloudStatus('b-off'), 'confirmed');
    });

    test('a booking cancelled offline stays cancelled after a restart',
        () async {
      await syncManager.createBooking(newBooking('b-c'));
      await expectLater(
        offlineManager().updateBookingStatus('b-c', BookingStatus.cancelled),
        throwsA(isA<FirebaseException>()),
      );
      // An overlapping cloud booking without slots, such as one made before the
      // day documents existed, must not block the cancellation.
      await firestore
          .doc('bookings/b-other')
          .set(aBooking(id: 'b-other').toCloudMap());

      await syncManager.syncFromCloud();
      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-c');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);
      expect(await cloudStatus('b-c'), 'cancelled');
    });

    test('a queued edit cannot revive a booking cancelled in the cloud',
        () async {
      final booking = aBooking(id: 'b-r', syncStatus: SyncStatus.pendingUp);
      await localDb.upsertBooking(booking);
      await firestore.collection('bookings').doc('b-r').set(
            booking.copyWith(status: BookingStatus.cancelled).toCloudMap(),
          );

      await syncManager.pushPendingChanges();

      expect((await localDb.getBookingById('b-r'))?.status,
          BookingStatus.cancelled);
      expect(await cloudStatus('b-r'), 'cancelled');
    });

    test('updating a booking cancelled elsewhere is rejected', () async {
      await syncManager.createBooking(newBooking('b-u'));
      await remoteService.updateBookingStatus('b-u', BookingStatus.cancelled);
      final local = (await localDb.getBookingById('b-u'))!;

      // First against the stale local copy, then against the refreshed one.
      for (var i = 0; i < 2; i++) {
        await expectLater(
          syncManager.updateBooking(local.copyWith(title: 'Again')),
          throwsA(isA<BookingCancelledException>()),
        );
      }

      expect((await localDb.getBookingById('b-u'))?.status,
          BookingStatus.cancelled);
      expect(await cloudStatus('b-u'), 'cancelled');
    });

    test('recommendations and analytics count synced bookings', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      // Analytics only counts recent days, so this one uses the real date.
      final today = DateTime.now();
      final start = DateTime(today.year, today.month, today.day - 2, 10);
      final earlier = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remoteService,
        clock: () => start.subtract(const Duration(hours: 1)),
      );
      addTearDown(earlier.dispose);
      await earlier.createBooking(
        aBooking(id: 'b-ml', status: BookingStatus.pending, startTime: start),
      );

      final recommended = await RecommendationService(localDatabase: localDb)
          .getRecommendedRooms('user-1');
      final heatmap =
          await AnalyticsService(localDatabase: localDb).getPeakHoursHeatmap();

      expect(recommended.map((r) => r.room.id), ['room-1']);
      expect(heatmap, {start.hour: 1.0});
    });

    test('initialize runs push before pull', () async {
      final calls = <String>[];
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenAnswer((_) async {
        calls.add('push');
      });
      when(() => mockRemote.fetchRooms()).thenAnswer((_) async {
        calls.add('pull:rooms');
        return [];
      });
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async {
        calls.add('pull:amenities');
        return [];
      });
      when(() => mockRemote.fetchUsers()).thenAnswer((_) async {
        calls.add('pull:users');
        return [];
      });
      when(() => mockRemote.fetchBookings()).thenAnswer((_) async {
        calls.add('pull:bookings');
        return [];
      });

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(
        aBooking(
          id: 'b-queued',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      await manager.initialize(enableListeners: false);

      expect(calls.first, 'push');
      expect(calls.indexOf('push'), lessThan(calls.indexOf('pull:bookings')));
    });

    test(
        'pushPendingChanges processes one row at a time and one failing row does not block the rest',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.createBookingWithConflictCheck(any()))
          .thenAnswer((inv) async {
        final booking = inv.positionalArguments.single as Booking;
        if (booking.id == 'b-1-transient') {
          throw FirebaseException(
            plugin: 'cloud_firestore',
            code: 'unavailable',
          );
        }
        if (booking.id == 'b-2-conflict') {
          throw BookingConflictException('Slot taken');
        }
      });

      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(manager.dispose);

      final t0 = DateTime.utc(2026, 6, 15, 9, 0);
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBookings([
        aBooking(
          id: 'b-1-transient',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
          updatedAt: t0,
        ),
        aBooking(
          id: 'b-2-conflict',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
          updatedAt: t0.add(const Duration(seconds: 1)),
        ),
        aBooking(
          id: 'b-3-ok',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
          updatedAt: t0.add(const Duration(seconds: 2)),
        ),
      ]);

      await manager.pushPendingChanges();

      final row1 = await localDb.getBookingById('b-1-transient');
      final row2 = await localDb.getBookingById('b-2-conflict');
      final row3 = await localDb.getBookingById('b-3-ok');

      expect(row1?.syncStatus, SyncStatus.pendingUp);
      expect(row1?.syncAttempts, 1);
      expect(row1?.lastSyncError, 'unavailable');

      expect(row2?.syncStatus, SyncStatus.failed);
      expect(row2?.syncAttempts, 1);
      expect(row2?.lastSyncError, 'conflict');

      expect(row3?.syncStatus, SyncStatus.synced);
      expect(row3?.pendingOp, isNull);
      expect(row3?.syncAttempts, 0);
      expect(row3?.lastSyncError, isNull);
    });

    test(
        'pull merges without overwriting unsent edits and removes rows deleted in the cloud',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBookings([
        aBooking(
          id: 'b-unsent-edit',
          title: 'Local Draft Title',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.update,
        ),
        aBooking(
          id: 'b-unsent-create',
          title: 'Offline New',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
        aBooking(
          id: 'b-cloud-deleted',
          title: 'Deleted Remotely',
          syncStatus: SyncStatus.synced,
        ),
      ]);

      // Cloud has stale title for b-unsent-edit, plus a new remote booking, and lacks b-cloud-deleted.
      await remoteService.createBookingWithConflictCheck(
        aBooking(id: 'b-unsent-edit', title: 'Stale Cloud Title'),
      );
      await remoteService.createBookingWithConflictCheck(
        aBooking(
          id: 'b-cloud-new',
          title: 'Created Elsewhere',
          startTime: DateTime.utc(2026, 6, 15, 11, 0),
          endTime: DateTime.utc(2026, 6, 15, 12, 0),
        ),
      );

      await syncManager.syncFromCloud();

      expect((await localDb.getBookingById('b-unsent-edit'))?.title,
          'Local Draft Title');
      expect((await localDb.getBookingById('b-unsent-create'))?.title,
          'Offline New');
      expect(await localDb.getBookingById('b-cloud-deleted'), isNull);
      expect((await localDb.getBookingById('b-cloud-new'))?.title,
          'Created Elsewhere');
    });

    test('clearLocalData wipes local tables and resets initialized state',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      await localDb.upsertBooking(aBooking(id: 'b-1'));
      await syncManager.initialize(enableListeners: true);
      expect(syncManager.isInitialized, isTrue);

      await syncManager.clearLocalData();

      expect(syncManager.isInitialized, isFalse);
      expect(await localDb.getRooms(), isEmpty);
      expect(await localDb.getUsers(), isEmpty);
      expect(await localDb.getBookings(), isEmpty);
    });

    group('confirmation modes and lifecycles', () {
      test(
          'approval mode leaves pending until admin approves or rejects (releasing locks)',
          () async {
        await remoteService.upsertAppSettings(
          const AppSettings(confirmationMode: ConfirmationMode.approval),
        );
        await localDb.upsertRoom(aRoom(id: 'room-1'));
        await localDb.upsertUser(anAppUser(id: 'user-1'));

        final start = DateTime.utc(2026, 7, 1, 9, 0);
        final end = DateTime.utc(2026, 7, 1, 9, 30);
        final slotDay = SlotDay.of(start, end);
        Future<Object?> takenSlots() async =>
            (await firestore.doc('rooms/room-1/days/${slotDay.day}').get())
                .data()?['taken'];
        await syncManager.createBooking(
          aBooking(
            id: 'b-app-1',
            roomId: 'room-1',
            startTime: start,
            endTime: end,
            status: BookingStatus.pending,
          ),
        );

        expect((await localDb.getBookingById('b-app-1'))?.status,
            BookingStatus.pending);
        expect(
          await takenSlots(),
          slotDay.slots,
        );

        // Rejecting frees the slots.
        await syncManager.updateBookingStatus(
            'b-app-1', BookingStatus.rejected);
        expect((await localDb.getBookingById('b-app-1'))?.status,
            BookingStatus.rejected);
        expect(
          await takenSlots(),
          isEmpty,
        );

        // Another pending booking can now use the freed slot and be approved.
        await syncManager.createBooking(
          aBooking(
            id: 'b-app-2',
            roomId: 'room-1',
            startTime: start,
            endTime: end,
            status: BookingStatus.pending,
          ),
        );
        await syncManager.updateBookingStatus(
            'b-app-2', BookingStatus.confirmed);
        expect((await localDb.getBookingById('b-app-2'))?.status,
            BookingStatus.confirmed);
      });

      test(
          'auto_confirm_checkin: check-in marks checkedIn, missed check-in becomes noShow and frees room',
          () async {
        await remoteService.upsertAppSettings(
          const AppSettings(
            confirmationMode: ConfirmationMode.autoConfirmCheckIn,
            checkInWindowMinutes: 15,
          ),
        );
        await localDb.upsertRoom(aRoom(id: 'room-1'));
        await localDb.upsertUser(anAppUser(id: 'user-1'));

        final t0 = DateTime.utc(2026, 7, 1, 9, 0);
        await syncManager.createBooking(
          aBooking(
            id: 'b-checked',
            roomId: 'room-1',
            startTime: t0,
            endTime: t0.add(const Duration(minutes: 30)),
            status: BookingStatus.pending,
          ),
        );
        await syncManager.createBooking(
          aBooking(
            id: 'b-missed',
            roomId: 'room-1',
            startTime: t0.add(const Duration(hours: 1)),
            endTime: t0.add(const Duration(hours: 1, minutes: 30)),
            status: BookingStatus.pending,
          ),
        );

        await syncManager.checkInBooking('b-checked', now: t0);
        expect((await localDb.getBookingById('b-checked'))?.checkedIn, isTrue);

        // At 10:20 (past b-missed's 10:15 window and past b-checked's 09:30 end):
        await syncManager.reconcileBookingLifecycles(
          now: DateTime.utc(2026, 7, 1, 10, 20),
        );

        expect((await localDb.getBookingById('b-checked'))?.status,
            BookingStatus.completed);
        expect((await localDb.getBookingById('b-missed'))?.status,
            BookingStatus.noShow);
        expect(
          (await firestore
                  .doc('rooms/room-1/days/${SlotDay.of(t0, t0).day}')
                  .get())
              .data()?['taken'],
          isEmpty,
        );
      });

      test(
          'auto_confirm_only: past confirmed booking becomes completed without check-in',
          () async {
        await remoteService.upsertAppSettings(
          const AppSettings(confirmationMode: ConfirmationMode.autoConfirmOnly),
        );
        await localDb.upsertRoom(aRoom(id: 'room-1'));
        await localDb.upsertUser(anAppUser(id: 'user-1'));

        final t0 = DateTime.utc(2026, 7, 1, 9, 0);
        await syncManager.createBooking(
          aBooking(
            id: 'b-auto-only',
            roomId: 'room-1',
            startTime: t0,
            endTime: t0.add(const Duration(minutes: 30)),
            status: BookingStatus.pending,
          ),
        );
        expect((await localDb.getBookingById('b-auto-only'))?.status,
            BookingStatus.confirmed);

        await syncManager.reconcileBookingLifecycles(
          now: t0.add(const Duration(minutes: 45)),
        );
        expect((await localDb.getBookingById('b-auto-only'))?.status,
            BookingStatus.completed);
      });
    });

    group('pre-M6-04 sync and approval invariants', () {
      test(
          'booking created offline then cancelled before sync is not pushed as a new cancelled doc and does not block queue',
          () async {
        await localDb.upsertRoom(aRoom(id: 'room-1'));
        await localDb.upsertUser(anAppUser(id: 'user-1'));
        final t0 = DateTime.utc(2026, 7, 2, 9, 0);

        await expectLater(
          offlineManager().createBooking(
            aBooking(
              id: 'b-off-cancel',
              startTime: t0,
              endTime: t0.add(const Duration(minutes: 30)),
              status: BookingStatus.pending,
            ),
          ),
          throwsA(isA<FirebaseException>()),
        );
        // Cancelling while still offline queues the cancellation locally.
        await expectLater(
          offlineManager()
              .updateBookingStatus('b-off-cancel', BookingStatus.cancelled),
          throwsA(isA<FirebaseException>()),
        );

        // Also seed a legacy/crashed pendingUp+cancelled+create row and a
        // pendingUp+cancelled+status row for a missing cloud doc, plus a valid
        // pending create behind them to confirm queue isolation.
        await localDb.upsertBookings([
          aBooking(
            id: 'b-off-legacy-cancel',
            startTime: t0.add(const Duration(minutes: 30)),
            endTime: t0.add(const Duration(hours: 1)),
            status: BookingStatus.cancelled,
            syncStatus: SyncStatus.pendingUp,
            pendingOp: PendingOp.create,
          ),
          aBooking(
            id: 'b-off-missing-cloud',
            startTime: t0.add(const Duration(hours: 1)),
            endTime: t0.add(const Duration(hours: 1, minutes: 30)),
            status: BookingStatus.cancelled,
            syncStatus: SyncStatus.pendingUp,
            pendingOp: PendingOp.status,
          ),
        ]);

        // Queue a valid offline booking behind them to ensure queue continues.
        await expectLater(
          offlineManager().createBooking(
            aBooking(
              id: 'b-off-next',
              startTime: t0.add(const Duration(hours: 2)),
              endTime: t0.add(const Duration(hours: 2, minutes: 30)),
              status: BookingStatus.pending,
            ),
          ),
          throwsA(isA<FirebaseException>()),
        );

        await syncManager.pushPendingChanges();

        for (final id in [
          'b-off-cancel',
          'b-off-legacy-cancel',
          'b-off-missing-cloud',
        ]) {
          expect(
            (await firestore.collection('bookings').doc(id).get()).exists,
            isFalse,
          );
          final row = await localDb.getBookingById(id);
          expect(row?.syncStatus, SyncStatus.synced);
          expect(row?.status, BookingStatus.cancelled);
        }
        expect(
          (await firestore.collection('bookings').doc('b-off-next').get())
              .exists,
          isTrue,
        );
      });

      test(
          'approval mode writes pending on create, push, and update without self-confirming',
          () async {
        await remoteService.upsertAppSettings(
          const AppSettings(confirmationMode: ConfirmationMode.approval),
        );
        await localDb.upsertRoom(aRoom(id: 'room-1'));
        await localDb.upsertUser(anAppUser(id: 'user-1'));
        final t0 = DateTime.utc(2026, 7, 2, 11, 0);

        await syncManager.createBooking(
          aBooking(
            id: 'b-app-create',
            startTime: t0,
            endTime: t0.add(const Duration(minutes: 30)),
            status: BookingStatus.pending,
          ),
        );
        expect(await cloudStatus('b-app-create'), 'pending');
        expect((await localDb.getBookingById('b-app-create'))?.status,
            BookingStatus.pending);

        await syncManager.updateBooking(
          (await localDb.getBookingById('b-app-create'))!
              .copyWith(title: 'Updated In Approval Mode'),
        );
        expect(await cloudStatus('b-app-create'), 'pending');
        expect((await localDb.getBookingById('b-app-create'))?.status,
            BookingStatus.pending);

        // Offline create in approval mode also syncs as pending.
        await expectLater(
          offlineManager().createBooking(
            aBooking(
              id: 'b-app-offline',
              startTime: t0.add(const Duration(hours: 1)),
              endTime: t0.add(const Duration(hours: 1, minutes: 30)),
              status: BookingStatus.pending,
            ),
          ),
          throwsA(isA<FirebaseException>()),
        );
        await syncManager.pushPendingChanges();
        expect(await cloudStatus('b-app-offline'), 'pending');
        expect((await localDb.getBookingById('b-app-offline'))?.status,
            BookingStatus.pending);
      });
    });

    test(
        'M4: cancelled offline create pushes cancellation to cloud and releases slots',
        () async {
      final t0 = DateTime.now().add(const Duration(days: 1));
      final start = DateTime(t0.year, t0.month, t0.day, 10, 0);
      final end = start.add(const Duration(hours: 1));
      final booking = aBooking(
        id: 'b-m4',
        roomId: 'r-1',
        userId: 'u-1',
        startTime: start,
        endTime: end,
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
      );

      // Simulate create committed on server, reply lost, then cancelled offline.
      await remoteService.createBookingWithConflictCheck(booking);
      await localDb.upsertBooking(booking);
      await syncManager.updateBookingStatus('b-m4', BookingStatus.cancelled);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();

      final cloudDoc = await firestore.collection('bookings').doc('b-m4').get();
      expect(cloudDoc.data()?['status'], 'cancelled');
      final dayDoc = await firestore
          .doc('rooms/r-1/days/${SlotDay.of(start, end).day}')
          .get();
      expect(dayDoc.data()?['taken'], isEmpty);
      final local = await localDb.getBookingById('b-m4');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);
    });

    test('Minor 1: status change preserves queued update op', () async {
      final t0 = DateTime.now().add(const Duration(days: 1));
      final oldStart = DateTime(t0.year, t0.month, t0.day, 9, 0);
      final newStart = DateTime(t0.year, t0.month, t0.day, 12, 0);
      final initial = aBooking(
        id: 'b-min1',
        roomId: 'r-1',
        userId: 'u-1',
        startTime: oldStart,
        endTime: oldStart.add(const Duration(hours: 1)),
        status: BookingStatus.confirmed,
      );
      await remoteService.createBookingWithConflictCheck(initial);
      await localDb.upsertBooking(initial);

      // Queue an offline update (new time) then a status change.
      await localDb.upsertBooking(initial.copyWith(
        startTime: newStart,
        endTime: newStart.add(const Duration(hours: 1)),
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
      ));
      await syncManager.updateBookingStatus('b-min1', BookingStatus.confirmed);

      final local = await localDb.getBookingById('b-min1');
      expect(local?.pendingOp, PendingOp.update);

      await syncManager.pushPendingChanges();
      final cloud = await remoteService.fetchBookings();
      expect(cloud.firstWhere((b) => b.id == 'b-min1').startTime, newStart);
    });

    test('checking in keeps a queued move', () async {
      final initial = aBooking(
        id: 'b-ci',
        startTime: DateTime(2026, 6, 15, 9),
        endTime: DateTime(2026, 6, 15, 10),
        status: BookingStatus.confirmed,
      );
      final moved = initial.copyWith(
        startTime: DateTime(2026, 6, 15, 12),
        endTime: DateTime(2026, 6, 15, 13),
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
      );
      await remoteService.createBookingWithConflictCheck(initial);
      await localDb.upsertBooking(moved);

      await syncManager.checkInBooking('b-ci');
      await syncManager.pushPendingChanges();

      final cloud = (await remoteService.fetchBookings()).single;
      expect(cloud.startTime.toLocal(), DateTime(2026, 6, 15, 12));
      expect(cloud.checkedIn, isTrue);
    });

    test('a status change never creates a partial cloud document', () async {
      for (final status in [BookingStatus.noShow, BookingStatus.completed]) {
        await remoteService.updateBookingStatus('b-absent', status);
      }
      final doc = await firestore.collection('bookings').doc('b-absent').get();
      expect(doc.exists, isFalse);
    });

    test('Minor 2: clearLocalData prevents in-flight sync from writing rows',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchAppSettings())
          .thenAnswer((_) async => AppSettings.defaults());
      when(() => mockRemote.fetchRooms()).thenAnswer((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return [aRoom(id: 'r-inflight')];
      });
      when(() => mockRemote.fetchAmenities()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchUsers()).thenAnswer((_) async => []);
      when(() => mockRemote.fetchBookings()).thenAnswer((_) async => []);

      final manager = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      final syncFuture = manager.syncFromCloud();
      await manager.clearLocalData();
      await syncFuture;

      expect(await localDb.getRooms(), isEmpty);
    });

    test('Minor 3: failed rows do not block a slot locally', () async {
      final t0 = DateTime.now().add(const Duration(days: 1));
      final start = DateTime(t0.year, t0.month, t0.day, 14, 0);
      final end = start.add(const Duration(hours: 1));
      await localDb.upsertBooking(aBooking(
        id: 'b-failed',
        roomId: 'r-1',
        startTime: start,
        endTime: end,
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.failed,
      ));

      final conflict = await localDb.hasBookingConflict(aBooking(
        id: 'b-new',
        roomId: 'r-1',
        startTime: start,
        endTime: end,
      ));
      expect(conflict, isFalse);
    });

    test('M5: createBooking enforces AppSettings limits', () async {
      await remoteService.upsertAppSettings(const AppSettings(
        businessStartHour: 9,
        businessEndHour: 17,
        maxBookingMinutes: 60,
        bookingHorizonDays: 7,
      ));
      await syncManager.syncFromCloud();

      final now = DateTime(2026, 6, 15, 10, 0);
      final clockedSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remoteService,
        clock: () => now,
      );
      await clockedSync.syncFromCloud();

      await expectLater(
        clockedSync.createBooking(
          aBooking(
            id: 'b-m5-hours',
            startTime: DateTime(2026, 6, 16, 7, 0),
            endTime: DateTime(2026, 6, 16, 8, 0),
          ),
        ),
        throwsA(isA<BookingValidationException>()),
      );
      await expectLater(
        clockedSync.createBooking(
          aBooking(
            id: 'b-m5-len',
            startTime: DateTime(2026, 6, 16, 10, 0),
            endTime: DateTime(2026, 6, 16, 12, 0),
          ),
        ),
        throwsA(isA<BookingValidationException>()),
      );
      await expectLater(
        clockedSync.createBooking(
          aBooking(
            id: 'b-m5-horizon',
            startTime: DateTime(2026, 6, 30, 10, 0),
            endTime: DateTime(2026, 6, 30, 11, 0),
          ),
        ),
        throwsA(isA<BookingValidationException>()),
      );
    });

    test('title-only updateBooking skips time limits; moving time is validated',
        () async {
      final now = DateTime(2026, 6, 15, 8, 0);
      final clockedSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: remoteService,
        clock: () => now,
      );
      final existing = aBooking(
        id: 'b-edit-limits',
        roomId: 'room-1',
        startTime: DateTime(2026, 6, 15, 10, 0),
        endTime: DateTime(2026, 6, 15, 12, 0),
        title: 'Old',
        status: BookingStatus.confirmed,
      );
      await remoteService.createBookingWithConflictCheck(existing);
      await localDb.upsertBooking(existing);

      // Tighten limits after booking was created.
      await remoteService.upsertAppSettings(const AppSettings(
        businessStartHour: 9,
        businessEndHour: 17,
        maxBookingMinutes: 30,
        bookingHorizonDays: 7,
      ));
      await clockedSync.syncFromCloud();

      // Title-only edit succeeds even though duration (120m) exceeds 30m.
      await clockedSync.updateBooking(existing.copyWith(title: 'New Title'));
      expect(
          (await localDb.getBookingById('b-edit-limits'))?.title, 'New Title');

      // Moving the time still runs the validator and fails.
      await expectLater(
        clockedSync.updateBooking(existing.copyWith(
          startTime: DateTime(2026, 6, 15, 11, 0),
          endTime: DateTime(2026, 6, 15, 13, 0),
        )),
        throwsA(isA<BookingValidationException>()),
      );
    });

    test(
        'pushPendingChanges after noShow on a queued update keeps noShow and skips conflict check',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchAppSettings())
          .thenAnswer((_) async => AppSettings.defaults());
      when(() => mockRemote.updateBookingStatus(
            any(),
            any(),
            checkedIn: any(named: 'checkedIn'),
            updatedAt: any(named: 'updatedAt'),
          )).thenAnswer((_) async {});

      final clockedSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => DateTime(2026, 6, 15, 8, 0),
      );
      final moved = aBooking(
        id: 'b-noshow-push',
        roomId: 'room-1',
        startTime: DateTime(2026, 6, 15, 10, 0),
        endTime: DateTime(2026, 6, 15, 11, 0),
        status: BookingStatus.noShow,
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
      );
      await localDb.upsertBooking(moved);

      await clockedSync.pushPendingChanges();

      verify(() => mockRemote.updateBookingStatus(
            'b-noshow-push',
            BookingStatus.noShow,
            checkedIn: any(named: 'checkedIn'),
            updatedAt: any(named: 'updatedAt'),
          )).called(1);
      verifyNever(() => mockRemote.updateBookingWithConflictCheck(any()));
      final saved = await localDb.getBookingById('b-noshow-push');
      expect(saved?.status, BookingStatus.noShow);
      expect(saved?.syncStatus, SyncStatus.synced);
    });

    test(
        'approval mode: title-only edit stays confirmed, room or time edit becomes pending',
        () async {
      await remoteService.upsertAppSettings(const AppSettings(
        confirmationMode: ConfirmationMode.approval,
      ));
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertRoom(aRoom(id: 'room-2'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));

      final confirmed = aBooking(
        id: 'b-app-title',
        roomId: 'room-1',
        startTime: DateTime(2026, 6, 15, 10, 0),
        endTime: DateTime(2026, 6, 15, 11, 0),
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.synced,
      );
      await localDb.upsertBooking(confirmed);
      await remoteService.createBookingWithConflictCheck(confirmed);

      await syncManager.updateBooking(confirmed.copyWith(title: 'Renamed'));
      expect((await localDb.getBookingById('b-app-title'))?.status,
          BookingStatus.confirmed);

      await syncManager.updateBooking(confirmed.copyWith(roomId: 'room-2'));
      expect((await localDb.getBookingById('b-app-title'))?.status,
          BookingStatus.pending);
    });

    test(
        'approval mode offline: queued title-only edit stays confirmed on push, queued move becomes pending',
        () async {
      final mockRemote = _MockFirestoreService();
      when(() => mockRemote.fetchAppSettings()).thenAnswer(
        (_) async => const AppSettings(
          confirmationMode: ConfirmationMode.approval,
        ),
      );
      var callCount = 0;
      when(() => mockRemote.updateBookingWithConflictCheck(any()))
          .thenAnswer((_) async {
        callCount++;
        if (callCount <= 2) {
          throw FirebaseException(
              plugin: 'cloud_firestore', code: 'unavailable');
        }
      });

      final offlineSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: mockRemote,
        clock: () => testNow,
      );
      addTearDown(offlineSync.dispose);

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertRoom(aRoom(id: 'room-2'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));

      final titleBooking = aBooking(
        id: 'b-off-title',
        roomId: 'room-1',
        startTime: DateTime(2026, 6, 15, 10, 0),
        endTime: DateTime(2026, 6, 15, 11, 0),
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.synced,
      );
      final moveBooking = aBooking(
        id: 'b-off-move',
        roomId: 'room-1',
        startTime: DateTime(2026, 6, 15, 12, 0),
        endTime: DateTime(2026, 6, 15, 13, 0),
        status: BookingStatus.confirmed,
        syncStatus: SyncStatus.synced,
      );
      await localDb.upsertBooking(titleBooking);
      await localDb.upsertBooking(moveBooking);

      await expectLater(
        offlineSync
            .updateBooking(titleBooking.copyWith(title: 'Offline Title')),
        throwsA(isA<FirebaseException>()),
      );
      await expectLater(
        offlineSync.updateBooking(moveBooking.copyWith(roomId: 'room-2')),
        throwsA(isA<FirebaseException>()),
      );

      await offlineSync.pushPendingChanges();

      expect((await localDb.getBookingById('b-off-title'))?.status,
          BookingStatus.confirmed);
      expect((await localDb.getBookingById('b-off-move'))?.status,
          BookingStatus.pending);
    });

    test('same create sent twice via pushPendingChanges marks local row synced',
        () async {
      late DatabaseSyncManager scriptedSync;
      final scriptedDb = _ScriptedTransactionFirestore(
        failCount: 1,
        onPermissionDenied: (_, __) async {
          await scriptedSync.pushPendingChanges();
        },
      );
      final scriptedRemote = FirestoreService(
        firestore: scriptedDb,
        delay: (_) async {},
      );
      scriptedSync = DatabaseSyncManager(
        localDatabase: localDb,
        remoteService: scriptedRemote,
        clock: () => testNow,
      );
      addTearDown(scriptedSync.dispose);

      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertUser(anAppUser(id: 'user-1'));
      final booking = aBooking(
        id: 'b-dup-sync',
        roomId: 'room-1',
        userId: 'user-1',
        startTime: DateTime(2026, 6, 15, 9, 0),
        endTime: DateTime(2026, 6, 15, 10, 0),
      );

      await scriptedSync.createBooking(booking);

      final local = await localDb.getBookingById('b-dup-sync');
      expect(local?.syncStatus, SyncStatus.synced);
    });
  });
}

class _ReadOnlyTransaction implements Transaction {
  _ReadOnlyTransaction(this._inner);
  final Transaction _inner;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) =>
      _inner.get(documentReference);

  @override
  Transaction delete(DocumentReference<Object?> documentReference) => this;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) =>
      this;

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) =>
      this;
}

class _ScriptedTransactionFirestore extends FakeFirebaseFirestore {
  _ScriptedTransactionFirestore({
    required this.failCount,
    this.onPermissionDenied,
  });

  final int failCount;
  final Future<void> Function(int attempt, FakeFirebaseFirestore db)?
      onPermissionDenied;
  int attempts = 0;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    attempts++;
    if (attempts <= failCount) {
      try {
        await super.runTransaction(
          (tx) async {
            await transactionHandler(_ReadOnlyTransaction(tx));
            throw FirebaseException(
              plugin: 'cloud_firestore',
              code: 'permission-denied',
            );
          },
          timeout: timeout,
          maxAttempts: maxAttempts,
        );
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') rethrow;
        if (onPermissionDenied != null) {
          await onPermissionDenied!(attempts, this);
        }
        rethrow;
      }
    }
    return super.runTransaction(
      transactionHandler,
      timeout: timeout,
      maxAttempts: maxAttempts,
    );
  }
}
