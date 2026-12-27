import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:meeting_room_booking/core/database/booking_exceptions.dart';
import 'package:meeting_room_booking/core/database/database_sync_manager.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';

import '../../helpers/test_helpers.dart';

void main() {
  final testNow = DateTime(2026, 6, 15, 8, 0);

  late LocalDatabase localDb;
  late FakeApi fakeApi;
  late DatabaseSyncManager syncManager;

  setUp(() {
    localDb = testLocalDatabase();
    fakeApi = FakeApi(clock: () => testNow);
    syncManager = DatabaseSyncManager(
      localDatabase: localDb,
      remoteApi: fakeApi.createRemoteApi(),
      clock: () => testNow,
    );
  });

  tearDown(() async {
    await syncManager.dispose();
    await localDb.close();
  });

  group('DatabaseSyncManager', () {
    test('syncFromCloud populates local db', () async {
      fakeApi.rooms['r-1'] = aRoom(id: 'r-1').toCloudMap()..['id'] = 'r-1';
      fakeApi.amenities['a-1'] = anAmenity(id: 'a-1').toCloudMap()
        ..['id'] = 'a-1';
      fakeApi.bookings['b-1'] = aBooking(id: 'b-1').toCloudMap()
        ..['id'] = 'b-1';

      await syncManager.syncFromCloud();

      expect(await localDb.getRooms(), hasLength(1));
      expect(await localDb.getAmenities(), hasLength(1));
      expect(await localDb.getBookings(), hasLength(1));
    });

    test('createBooking offline keeps pending locally', () async {
      fakeApi.onRequest = (_) => throw const SocketException('offline');
      await localDb.upsertRoom(aRoom(id: 'room-1'));

      final booking = aBooking(id: 'b-offline', roomId: 'room-1');
      await syncManager.createBooking(booking);

      final local = await localDb.getBookingById('b-offline');
      expect(local, isNotNull);
      expect(local!.syncStatus, SyncStatus.pendingUp);
      expect(local.pendingOp, PendingOp.create);
    });

    test('pushPendingChanges uploads and marks synced', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      await localDb.upsertBooking(
        aBooking(
          id: 'b-push',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-push');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.pendingOp, isNull);
      expect(fakeApi.bookings.containsKey('b-push'), isTrue);
    });

    test('updateBookingStatus updates both stores', () async {
      final booking = aBooking(
        id: 'b-status',
        roomId: 'room-1',
        status: BookingStatus.confirmed,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      await syncManager.updateBookingStatus(
          'b-status', BookingStatus.cancelled);

      final local = await localDb.getBookingById('b-status');
      expect(local?.status, BookingStatus.cancelled);
      expect(fakeApi.bookings['b-status']?['status'], 'cancelled');
    });

    test('deleteRoom removes local and remote', () async {
      fakeApi.currentUserRole = 'admin';
      final room = aRoom(id: 'r-del');
      await localDb.upsertRoom(room);
      fakeApi.rooms[room.id] = room.toCloudMap()..['id'] = room.id;

      await syncManager.deleteRoom('r-del');

      expect(await localDb.getRoomById('r-del'), isNull);
      expect(fakeApi.rooms.containsKey('r-del'), isFalse);
    });

    test('pushPendingChanges marks conflicted booking as failed', () async {
      final existing = aBooking(
        id: 'b-existing',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );
      fakeApi.bookings[existing.id] = existing.toCloudMap()
        ..['id'] = existing.id;

      await localDb.upsertBooking(
        aBooking(
          id: 'b-conflict',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 15),
          endTime: DateTime.utc(2026, 6, 15, 11, 15),
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-conflict');
      expect(local?.syncStatus, SyncStatus.failed);
    });

    test('a queued delete survives a restart and never reappears', () async {
      final booking = aBooking(id: 'b-del', roomId: 'room-1');
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      fakeApi.onRequest = (_) => throw const SocketException('offline');
      await syncManager.deleteBooking('b-del');
      expect(await localDb.getBookings(), isEmpty);
      expect(
        (await localDb.getBookingById('b-del'))?.syncStatus,
        SyncStatus.pendingDelete,
      );

      fakeApi.onRequest = null;
      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();

      expect(await localDb.getBookingById('b-del'), isNull);
      expect(fakeApi.bookings.containsKey('b-del'), isFalse);
    });

    test('an online create ends confirmed in both stores', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-online',
        roomId: 'room-1',
        status: BookingStatus.pending,
      );

      await syncManager.createBooking(booking);

      final local = await localDb.getBookingById('b-online');
      expect(local?.status, BookingStatus.confirmed);
      expect(fakeApi.bookings['b-online']?['status'], 'confirmed');
    });

    test('lost answer on create followed by retry gives one booking', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      var dropResponse = true;
      fakeApi.onRequest = (req) {
        if (req.method == 'PUT' &&
            req.url.path.endsWith('/b-lost') &&
            dropResponse) {
          dropResponse = false;
          // Simulate server saving it, then connection dropping before client reads response.
          fakeApi.bookings['b-lost'] = {
            ...jsonDecode(req.body) as Map<String, dynamic>,
            'id': 'b-lost',
            'userId': 'user-1',
            'status': 'confirmed',
            'checkedIn': false,
            'createdAt': testNow.toUtc().toIso8601String(),
            'updatedAt': testNow.toUtc().toIso8601String(),
          };
          throw const SocketException('connection reset');
        }
        return null;
      };

      await syncManager.createBooking(aBooking(id: 'b-lost', roomId: 'room-1'));
      expect((await localDb.getBookingById('b-lost'))?.syncStatus,
          SyncStatus.pendingUp);

      await syncManager.pushPendingChanges();
      expect((await localDb.getBookingById('b-lost'))?.syncStatus,
          SyncStatus.synced);
      expect(fakeApi.bookings.keys.where((k) => k == 'b-lost'), hasLength(1));
    });

    test('expired session (unauthenticated) keeps the queue', () async {
      fakeApi.onRequest = (_) => http.Response(
            jsonEncode({
              'error': {
                'code': 'unauthenticated',
                'message': 'Sign in again',
                'requestId': 'req-1',
              },
            }),
            401,
            headers: {'content-type': 'application/json'},
          );

      await localDb.upsertBooking(
        aBooking(
          id: 'b-unauth',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      await syncManager.pushPendingChanges();

      final local = await localDb.getBookingById('b-unauth');
      expect(local?.syncStatus, SyncStatus.pendingUp);
    });

    test('clearLocalData wipes local tables', () async {
      await localDb.upsertRoom(aRoom(id: 'r-1'));
      await localDb.upsertBooking(aBooking(id: 'b-1'));

      await syncManager.clearLocalData();

      expect(await localDb.getRooms(), isEmpty);
      expect(await localDb.getBookings(), isEmpty);
    });

    test('createBooking throws BookingConflictException on room_taken',
        () async {
      final existing = aBooking(
        id: 'b-1',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );
      fakeApi.bookings[existing.id] = existing.toCloudMap()
        ..['id'] = existing.id;

      expect(
        () => syncManager.createBooking(
          aBooking(
            id: 'b-2',
            roomId: 'room-1',
            startTime: DateTime.utc(2026, 6, 15, 10, 15),
            endTime: DateTime.utc(2026, 6, 15, 11, 15),
          ),
        ),
        throwsA(isA<BookingConflictException>()),
      );
    });

    test('createBooking online saves locally and marks synced', () async {
      await syncManager.createBooking(
        aBooking(
          id: 'b-create-ok',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 0),
          endTime: DateTime.utc(2026, 6, 15, 11, 0),
        ),
      );
      final local = await localDb.getBookingById('b-create-ok');
      expect(local, isNotNull);
      expect(local!.syncStatus, SyncStatus.synced);
      expect(fakeApi.bookings.containsKey('b-create-ok'), isTrue);
    });

    test(
        'createBooking offline queues pending_up create and increments attempts',
        () async {
      fakeApi.onRequest = (_) => throw const SocketException('offline');
      await syncManager.createBooking(
        aBooking(
          id: 'b-offline-1',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 0),
          endTime: DateTime.utc(2026, 6, 15, 11, 0),
        ),
      );
      final local = await localDb.getBookingById('b-offline-1');
      expect(local?.syncStatus, SyncStatus.pendingUp);
      expect(local?.pendingOp, PendingOp.create);
      expect(local?.syncAttempts, greaterThanOrEqualTo(1));
    });

    test('createBooking does not wait for network settings before saving',
        () async {
      fakeApi.onRequest = (req) {
        if (req.url.path.endsWith('/settings')) {
          throw const SocketException('offline');
        }
        return null;
      };
      await syncManager.createBooking(
        aBooking(
          id: 'b-no-settings-wait',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 0),
          endTime: DateTime.utc(2026, 6, 15, 11, 0),
        ),
      );
      expect(await localDb.getBookingById('b-no-settings-wait'), isNotNull);
    });

    test('updateBooking online patches remote and updates local', () async {
      final b = aBooking(
        id: 'b-upd-ok',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );
      fakeApi.bookings[b.id] = b.toCloudMap()..['id'] = b.id;
      await localDb.upsertBooking(b);

      await syncManager.updateBooking(b.copyWith(title: 'Updated Title'));
      final local = await localDb.getBookingById(b.id);
      expect(local?.title, 'Updated Title');
      expect(local?.syncStatus, SyncStatus.synced);
    });

    test(
        'updateBooking offline queues pending_up update and increments attempts',
        () async {
      final b = aBooking(
        id: 'b-upd-off',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );
      await localDb.upsertBooking(b);
      fakeApi.onRequest = (_) => throw const SocketException('offline');

      await syncManager.updateBooking(b.copyWith(title: 'Offline Edit'));
      final local = await localDb.getBookingById(b.id);
      expect(local?.syncStatus, SyncStatus.pendingUp);
      expect(local?.pendingOp, PendingOp.update);
      expect(local?.syncAttempts, greaterThanOrEqualTo(1));
    });

    test('updateBooking throws BookingConflictException and restores old row',
        () async {
      final existing = aBooking(
        id: 'b-taken',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 12, 0),
        endTime: DateTime.utc(2026, 6, 15, 13, 0),
      );
      final mine = aBooking(
        id: 'b-mine',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
        title: 'Original',
      );
      fakeApi.bookings[existing.id] = existing.toCloudMap()
        ..['id'] = existing.id;
      fakeApi.bookings[mine.id] = mine.toCloudMap()..['id'] = mine.id;
      await localDb.upsertBooking(mine);

      await expectLater(
        () => syncManager.updateBooking(
          mine.copyWith(
            startTime: DateTime.utc(2026, 6, 15, 12, 15),
            endTime: DateTime.utc(2026, 6, 15, 13, 15),
            title: 'Moved',
          ),
        ),
        throwsA(isA<BookingConflictException>()),
      );
      final local = await localDb.getBookingById('b-mine');
      expect(local?.title, 'Original');
    });

    test('updateBookingStatus online updates status to cancelled', () async {
      final b = aBooking(id: 'b-cancel-ok', roomId: 'room-1');
      fakeApi.bookings[b.id] = b.toCloudMap()..['id'] = b.id;
      await localDb.upsertBooking(b);

      await syncManager.updateBookingStatus(b.id, BookingStatus.cancelled);
      final local = await localDb.getBookingById(b.id);
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);
    });

    test('updateBookingStatus offline on synced row queues status', () async {
      final b = aBooking(id: 'b-cancel-off', roomId: 'room-1');
      await localDb.upsertBooking(b);
      fakeApi.onRequest = (_) => throw const SocketException('offline');

      await syncManager.updateBookingStatus(b.id, BookingStatus.cancelled);
      final local = await localDb.getBookingById(b.id);
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.pendingUp);
      expect(local?.pendingOp, PendingOp.status);
    });

    test('offline create then cancel with 0 attempts drops row locally',
        () async {
      await localDb.upsertBooking(
        aBooking(
          id: 'b-never-sent',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
          syncAttempts: 0,
        ),
      );
      fakeApi.onRequest = (_) => throw const SocketException('offline');

      await syncManager.updateBookingStatus(
        'b-never-sent',
        BookingStatus.cancelled,
      );
      expect(await localDb.getBookingById('b-never-sent'), isNull);
    });

    test('offline create then cancel with >=1 attempts keeps row for push',
        () async {
      await localDb.upsertBooking(
        aBooking(
          id: 'b-maybe-sent',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
          syncAttempts: 1,
        ),
      );
      fakeApi.onRequest = (_) => throw const SocketException('offline');

      await syncManager.updateBookingStatus(
        'b-maybe-sent',
        BookingStatus.cancelled,
      );
      final local = await localDb.getBookingById('b-maybe-sent');
      expect(local, isNotNull);
      expect(local!.status, BookingStatus.cancelled);
    });

    test('checkInBooking online marks checkedIn true', () async {
      final now = DateTime.now().toUtc();
      final b = aBooking(
        id: 'b-checkin-ok',
        roomId: 'room-1',
        startTime: now.subtract(const Duration(minutes: 5)),
        endTime: now.add(const Duration(minutes: 55)),
      );
      fakeApi.bookings[b.id] = b.toCloudMap()..['id'] = b.id;
      await localDb.upsertBooking(b);

      await syncManager.checkInBooking(b.id);
      final local = await localDb.getBookingById(b.id);
      expect(local?.checkedIn, isTrue);
      expect(local?.syncStatus, SyncStatus.synced);
    });

    test('checkInBooking offline queues check-in and preserves update op',
        () async {
      final b = aBooking(
        id: 'b-checkin-upd',
        roomId: 'room-1',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
      );
      await localDb.upsertBooking(b);
      fakeApi.onRequest = (_) => throw const SocketException('offline');

      await syncManager.checkInBooking(b.id);
      final local = await localDb.getBookingById(b.id);
      expect(local?.checkedIn, isTrue);
      expect(local?.pendingOp, PendingOp.update);
    });

    test('deleteBooking online removes local and remote booking', () async {
      final b = aBooking(id: 'b-del-ok', roomId: 'room-1');
      fakeApi.bookings[b.id] = b.toCloudMap()..['id'] = b.id;
      await localDb.upsertBooking(b);

      await syncManager.deleteBooking(b.id);
      expect(await localDb.getBookingById(b.id), isNull);
      expect(fakeApi.bookings.containsKey(b.id), isFalse);
    });

    test('deleteBooking on 404 treats remote as already deleted', () async {
      final b = aBooking(id: 'b-del-404', roomId: 'room-1');
      await localDb.upsertBooking(b);

      await syncManager.deleteBooking(b.id);
      expect(await localDb.getBookingById(b.id), isNull);
    });

    test('pushPendingChanges processes pending_delete before pending_up',
        () async {
      final order = <String>[];
      fakeApi.onRequest = (req) {
        order.add('${req.method} ${req.url.path}');
        return null;
      };
      await localDb.upsertBooking(
        aBooking(
          id: 'b-del-first',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingDelete,
          pendingOp: PendingOp.delete,
        ),
      );
      await localDb.upsertBooking(
        aBooking(
          id: 'b-create-second',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      await syncManager.pushPendingChanges();
      expect(order.first, contains('DELETE'));
      expect(order.last, contains('PUT'));
    });

    test('pushPendingChanges fault isolation: one failure does not block next',
        () async {
      final existing = aBooking(
        id: 'b-blocker',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );
      fakeApi.bookings[existing.id] = existing.toCloudMap()
        ..['id'] = existing.id;

      await localDb.upsertBooking(
        aBooking(
          id: 'b-fail',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 15),
          endTime: DateTime.utc(2026, 6, 15, 11, 15),
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );
      await localDb.upsertBooking(
        aBooking(
          id: 'b-ok',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 14, 0),
          endTime: DateTime.utc(2026, 6, 15, 15, 0),
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );

      await syncManager.pushPendingChanges();
      expect((await localDb.getBookingById('b-fail'))?.syncStatus,
          SyncStatus.failed);
      expect((await localDb.getBookingById('b-ok'))?.syncStatus,
          SyncStatus.synced);
    });

    test('lost answer on create followed by retry gives one booking', () async {
      var dropFirstResponse = true;
      fakeApi.onRequest = (req) {
        if (req.method == 'PUT' && dropFirstResponse) {
          dropFirstResponse = false;
          // Simulate server saved it, but client lost the response.
          fakeApi.bookings['b-lost-ans'] = aBooking(
            id: 'b-lost-ans',
            roomId: 'room-1',
            startTime: DateTime.utc(2026, 6, 15, 10, 0),
            endTime: DateTime.utc(2026, 6, 15, 11, 0),
          ).toCloudMap()
            ..['id'] = 'b-lost-ans';
          throw const SocketException('connection reset');
        }
        return null;
      };

      await syncManager.createBooking(
        aBooking(
          id: 'b-lost-ans',
          roomId: 'room-1',
          startTime: DateTime.utc(2026, 6, 15, 10, 0),
          endTime: DateTime.utc(2026, 6, 15, 11, 0),
        ),
      );
      await syncManager.pushPendingChanges();

      expect(
          fakeApi.bookings.keys.where((k) => k == 'b-lost-ans'), hasLength(1));
      expect((await localDb.getBookingById('b-lost-ans'))?.syncStatus,
          SyncStatus.synced);
    });

    test('pull does not overwrite pending_up local edits', () async {
      final remote = aBooking(
        id: 'b-merge',
        roomId: 'room-1',
        title: 'Remote Title',
      );
      fakeApi.bookings[remote.id] = remote.toCloudMap()..['id'] = remote.id;
      await localDb.upsertBooking(
        remote.copyWith(
          title: 'Local Unsent',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.update,
        ),
      );

      await syncManager.syncFromCloud();
      final local = await localDb.getBookingById('b-merge');
      expect(local?.title, 'Local Unsent');
    });

    test('pull remote cancelled supersedes pending_up local edit', () async {
      final remote = aBooking(
        id: 'b-superseded',
        roomId: 'room-1',
        status: BookingStatus.cancelled,
      );
      fakeApi.bookings[remote.id] = remote.toCloudMap()..['id'] = remote.id;
      await localDb.upsertBooking(
        remote.copyWith(
          status: BookingStatus.confirmed,
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.update,
        ),
      );

      await syncManager.syncFromCloud();
      final local = await localDb.getBookingById('b-superseded');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.synced);
    });

    test('pull prunes synced bookings absent from remote', () async {
      await localDb.upsertBooking(
        aBooking(
            id: 'b-stale', roomId: 'room-1', syncStatus: SyncStatus.synced),
      );
      await syncManager.syncFromCloud();
      expect(await localDb.getBookingById('b-stale'), isNull);
    });

    test('pull failing mid-way prunes nothing', () async {
      await localDb.upsertBooking(
        aBooking(id: 'b-keep', roomId: 'room-1', syncStatus: SyncStatus.synced),
      );
      fakeApi.onRequest = (req) {
        if (req.url.path.endsWith('/bookings')) {
          throw const SocketException('mid-pull failure');
        }
        return null;
      };

      await expectLater(() => syncManager.syncFromCloud(), throwsException);
      expect(await localDb.getBookingById('b-keep'), isNotNull);
    });

    test('pull removes rooms and amenities missing from complete lists',
        () async {
      await localDb.upsertRoom(aRoom(id: 'r-removed'));
      await syncManager.syncFromCloud();
      expect(await localDb.getRooms(), isEmpty);
    });

    test('logout during a pull leaves nothing behind', () async {
      fakeApi.onRequest = (req) {
        if (req.url.path.endsWith('/rooms')) {
          unawaited(syncManager.clearLocalData());
        }
        return null;
      };
      fakeApi.rooms['r-late'] = aRoom(id: 'r-late').toCloudMap()
        ..['id'] = 'r-late';

      await syncManager.syncFromCloud();
      expect(await localDb.getRooms(), isEmpty);
    });

    test('upsertRoom and deleteRoom sync with remote', () async {
      final room = aRoom(id: 'r-crud', name: 'CRUD Room');
      await syncManager.upsertRoom(room);
      expect(fakeApi.rooms.containsKey('r-crud'), isTrue);

      await syncManager.deleteRoom('r-crud');
      expect(fakeApi.rooms.containsKey('r-crud'), isFalse);
    });

    test('upsertAmenity syncs with remote', () async {
      final amenity = anAmenity(id: 'a-crud', name: 'Projector');
      await syncManager.upsertAmenity(amenity);
      expect(fakeApi.amenities.containsKey('a-crud'), isTrue);
    });

    test('createBooking throws BookingValidationException on 422', () async {
      fakeApi.onRequest = (_) => http.Response(
            jsonEncode({
              'error': {
                'code': 'outside_hours',
                'message': 'Outside hours',
                'requestId': 'req-422',
              },
            }),
            422,
            headers: {'content-type': 'application/json'},
          );
      await expectLater(
        () =>
            syncManager.createBooking(aBooking(id: 'b-422', roomId: 'room-1')),
        throwsException,
      );
    });

    test('createPasswordResetCode returns code from remote', () async {
      final res = await syncManager.createPasswordResetCode('u-1');
      expect(res.code, isNotEmpty);
    });

    test('updateUserRole and updateUserActive update remote', () async {
      fakeApi.users['u-1'] = anAppUser(id: 'u-1').toCloudMap()..['id'] = 'u-1';
      await syncManager.updateUserRole('u-1', 'admin');
      expect(fakeApi.users['u-1']?['role'], 'admin');

      await syncManager.updateUserActive('u-1', false);
      expect(fakeApi.users['u-1']?['isActive'], isFalse);
    });

    test(
        'invalid_transition on action fetches GET /bookings/{id} and stores it',
        () async {
      final b = aBooking(id: 'b-noshow', roomId: 'room-1');
      fakeApi.bookings[b.id] = b.toCloudMap()
        ..['id'] = b.id
        ..['status'] = 'noShow';
      await localDb.upsertBooking(b);

      await syncManager.checkInBooking(b.id);
      final local = await localDb.getBookingById(b.id);
      expect(local?.status, BookingStatus.noShow);
    });

    test('unauthenticated error on push keeps row pending_up', () async {
      await localDb.upsertBooking(
        aBooking(
          id: 'b-unauth-push',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );
      fakeApi.onRequest = (_) => http.Response(
            jsonEncode({
              'error': {
                'code': 'unauthenticated',
                'message': 'Sign in again',
                'requestId': 'req-u',
              },
            }),
            401,
            headers: {'content-type': 'application/json'},
          );

      await syncManager.pushPendingChanges();
      final local = await localDb.getBookingById('b-unauth-push');
      expect(local?.syncStatus, SyncStatus.pendingUp);
    });

    test('422 validation error on push marks row failed with code', () async {
      await localDb.upsertBooking(
        aBooking(
          id: 'b-val-fail',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
      );
      fakeApi.onRequest = (_) => http.Response(
            jsonEncode({
              'error': {
                'code': 'outside_hours',
                'message': 'Outside hours',
                'requestId': 'req-v',
              },
            }),
            422,
            headers: {'content-type': 'application/json'},
          );

      await syncManager.pushPendingChanges();
      final local = await localDb.getBookingById('b-val-fail');
      expect(local?.syncStatus, SyncStatus.failed);
      expect(local?.lastSyncError, isNotEmpty);
    });

    test('dispose prevents further syncFromCloud work', () async {
      await syncManager.dispose();
      await syncManager.syncFromCloud();
      expect(await localDb.getRooms(), isEmpty);
    });

    test('getBookings hides pending_delete rows', () async {
      await localDb.upsertBooking(
        aBooking(
          id: 'b-hidden',
          roomId: 'room-1',
          syncStatus: SyncStatus.pendingDelete,
          pendingOp: PendingOp.delete,
        ),
      );
      expect(await localDb.getBookings(), isEmpty);
    });

    test('hasBookingConflict ignores pending_delete rows', () async {
      final start = DateTime.utc(2026, 6, 15, 10, 0);
      final end = DateTime.utc(2026, 6, 15, 11, 0);
      final candidate = aBooking(
        id: 'b-del-conflict',
        roomId: 'room-1',
        startTime: start,
        endTime: end,
        syncStatus: SyncStatus.pendingDelete,
        pendingOp: PendingOp.delete,
      );
      await localDb.upsertBooking(candidate);
      expect(
        await localDb.hasBookingConflict(candidate.copyWith(id: 'b-other')),
        isFalse,
      );
    });

    test('background push of create edited in flight keeps edit and syncs',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final initial = aBooking(
        id: 'b-push-edit-create',
        roomId: 'room-1',
        title: 'Initial',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(initial);

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.method == 'PUT') {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.upsertBooking(
        initial.copyWith(
          title: 'Edited In Flight',
          updatedAt: testNow.add(const Duration(milliseconds: 1)),
        ),
      );
      gate.complete();
      await pushFuture;

      var local = await localDb.getBookingById('b-push-edit-create');
      expect(local?.title, 'Edited In Flight');
      expect(local?.syncStatus, SyncStatus.pendingUp);
      expect(local?.pendingOp, PendingOp.update);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      local = await localDb.getBookingById('b-push-edit-create');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.title, 'Edited In Flight');
      expect(
          fakeApi.bookings['b-push-edit-create']?['title'], 'Edited In Flight');
    });

    test('background push of create cancelled in flight keeps cancel and syncs',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final initial = aBooking(
        id: 'b-push-cancel-create',
        roomId: 'room-1',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(initial);

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.method == 'PUT') {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.upsertBooking(
        initial.copyWith(
          status: BookingStatus.cancelled,
          updatedAt: testNow.add(const Duration(milliseconds: 1)),
        ),
      );
      gate.complete();
      await pushFuture;

      var local = await localDb.getBookingById('b-push-cancel-create');
      expect(local?.status, BookingStatus.cancelled);
      expect(local?.syncStatus, SyncStatus.pendingUp);
      expect(local?.pendingOp, PendingOp.status);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      local = await localDb.getBookingById('b-push-cancel-create');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.status, BookingStatus.cancelled);
      expect(fakeApi.bookings['b-push-cancel-create']?['status'], 'cancelled');
    });

    test('background push of create deleted in flight keeps delete and syncs',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final initial = aBooking(
        id: 'b-push-del-create',
        roomId: 'room-1',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(initial);

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.method == 'PUT') {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.upsertBooking(
        initial.copyWith(
          syncStatus: SyncStatus.pendingDelete,
          pendingOp: PendingOp.delete,
          updatedAt: testNow.add(const Duration(milliseconds: 1)),
        ),
      );
      gate.complete();
      await pushFuture;

      var local = await localDb.getBookingById('b-push-del-create');
      expect(local?.syncStatus, SyncStatus.pendingDelete);
      expect(local?.pendingOp, PendingOp.delete);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect(await localDb.getBookingById('b-push-del-create'), isNull);
      expect(fakeApi.bookings.containsKey('b-push-del-create'), isFalse);
    });

    test('background push of update edited in flight keeps newer edit',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final server = aBooking(id: 'b-push-edit-update', roomId: 'room-1');
      fakeApi.bookings[server.id] = server.toCloudMap()..['id'] = server.id;
      final initial = server.copyWith(
        title: 'First Edit',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(initial);

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.method == 'PATCH') {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.upsertBooking(
        initial.copyWith(
          title: 'Second Edit',
          updatedAt: testNow.add(const Duration(milliseconds: 1)),
        ),
      );
      gate.complete();
      await pushFuture;

      var local = await localDb.getBookingById('b-push-edit-update');
      expect(local?.title, 'Second Edit');
      expect(local?.syncStatus, SyncStatus.pendingUp);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      local = await localDb.getBookingById('b-push-edit-update');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.title, 'Second Edit');
      expect(fakeApi.bookings['b-push-edit-update']?['title'], 'Second Edit');
    });

    test('background push error after edit does not mark newer edit failed',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final server = aBooking(id: 'b-push-err-edit', roomId: 'room-1');
      fakeApi.bookings[server.id] = server.toCloudMap()..['id'] = server.id;
      final initial = server.copyWith(
        title: 'Bad Edit',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.update,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(initial);

      final started = Completer<void>();
      final gate = Completer<void>();
      var failFirst = true;
      fakeApi.onRequest = (req) async {
        if (failFirst && req.method == 'PATCH') {
          failFirst = false;
          started.complete();
          await gate.future;
          return http.Response(
            jsonEncode({
              'error': {'code': 'validation_error', 'message': 'bad'},
            }),
            422,
            headers: {'content-type': 'application/json'},
          );
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.upsertBooking(
        initial.copyWith(
          title: 'Good Edit',
          updatedAt: testNow.add(const Duration(milliseconds: 1)),
        ),
      );
      gate.complete();
      await pushFuture;

      var local = await localDb.getBookingById('b-push-err-edit');
      expect(local?.title, 'Good Edit');
      expect(local?.syncStatus, SyncStatus.pendingUp);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      local = await localDb.getBookingById('b-push-err-edit');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.title, 'Good Edit');
      expect(fakeApi.bookings['b-push-err-edit']?['title'], 'Good Edit');
    });

    test('row deleted before its turn in pushPendingChanges is not sent',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final first = aBooking(
        id: 'b-first',
        roomId: 'room-1',
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
        updatedAt: testNow,
      );
      final second = aBooking(
        id: 'b-second',
        roomId: 'room-1',
        startTime: DateTime.utc(2026, 6, 15, 12, 0),
        endTime: DateTime.utc(2026, 6, 15, 13, 0),
        syncStatus: SyncStatus.pendingUp,
        pendingOp: PendingOp.create,
        updatedAt: testNow.add(const Duration(milliseconds: 1)),
      );
      await localDb.upsertBooking(first);
      await localDb.upsertBooking(second);

      final started = Completer<void>();
      final gate = Completer<void>();
      var sentSecond = false;
      fakeApi.onRequest = (req) async {
        if (req.method == 'PUT' && req.url.path.endsWith('/b-first')) {
          started.complete();
          await gate.future;
        }
        if (req.url.path.endsWith('/b-second')) {
          sentSecond = true;
        }
        return null;
      };

      final pushFuture = syncManager.pushPendingChanges();
      await started.future;

      await localDb.deleteBooking('b-second');
      gate.complete();
      await pushFuture;

      expect(sentSecond, isFalse);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect(await localDb.getBookingById('b-second'), isNull);
      expect(fakeApi.bookings.containsKey('b-second'), isFalse);
    });

    test('pull does not restore booking deleted locally during fetch',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-pull-del',
        roomId: 'room-1',
        syncStatus: SyncStatus.synced,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.url.path.endsWith('/bookings')) {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pullFuture = syncManager.syncFromCloud();
      await started.future;

      await localDb.deleteBooking('b-pull-del');
      fakeApi.bookings.remove('b-pull-del');
      gate.complete();
      await pullFuture;

      expect(await localDb.getBookingById('b-pull-del'), isNull);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect(await localDb.getBookingById('b-pull-del'), isNull);
      expect(fakeApi.bookings.containsKey('b-pull-del'), isFalse);
    });

    test('pull does not overwrite booking edited locally during fetch',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-pull-edit',
        roomId: 'room-1',
        title: 'Old Title',
        syncStatus: SyncStatus.synced,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.url.path.endsWith('/bookings')) {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pullFuture = syncManager.syncFromCloud();
      await started.future;

      final edited = booking.copyWith(
        title: 'New Title',
        updatedAt: testNow.add(const Duration(milliseconds: 1)),
      );
      await localDb.upsertBooking(edited);
      fakeApi.bookings[booking.id] = edited.toCloudMap()..['id'] = booking.id;
      gate.complete();
      await pullFuture;

      expect((await localDb.getBookingById('b-pull-edit'))?.title, 'New Title');

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect((await localDb.getBookingById('b-pull-edit'))?.title, 'New Title');
      expect(fakeApi.bookings['b-pull-edit']?['title'], 'New Title');
    });

    test('pull does not overwrite booking created locally during fetch',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final remoteCopy = aBooking(
        id: 'b-pull-create',
        roomId: 'room-1',
        title: 'Stale Remote',
        updatedAt: testNow,
      );
      fakeApi.bookings[remoteCopy.id] = remoteCopy.toCloudMap()
        ..['id'] = remoteCopy.id;

      final started = Completer<void>();
      final gate = Completer<void>();
      var intercepted = false;
      fakeApi.onRequest = (req) async {
        if (!intercepted && req.url.path.endsWith('/bookings')) {
          intercepted = true;
          started.complete();
          await gate.future;
        }
        return null;
      };

      final pullFuture = syncManager.syncFromCloud();
      await started.future;

      final localNew = remoteCopy.copyWith(
        title: 'Fresh Local',
        syncStatus: SyncStatus.synced,
        updatedAt: testNow.add(const Duration(milliseconds: 1)),
      );
      await localDb.upsertBooking(localNew);
      fakeApi.bookings[localNew.id] = localNew.toCloudMap()
        ..['id'] = localNew.id;
      gate.complete();
      await pullFuture;

      expect((await localDb.getBookingById('b-pull-create'))?.title,
          'Fresh Local');

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect((await localDb.getBookingById('b-pull-create'))?.title,
          'Fresh Local');
      expect(fakeApi.bookings['b-pull-create']?['title'], 'Fresh Local');
    });

    test('refused direct delete restores booking visibility', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-refused-del',
        roomId: 'room-1',
        syncStatus: SyncStatus.synced,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      fakeApi.onRequest = (req) async {
        if (req.method == 'DELETE') {
          return http.Response(
            jsonEncode({
              'error': {'code': 'forbidden', 'message': 'Forbidden'},
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        return null;
      };

      await expectLater(
        syncManager.deleteBooking('b-refused-del'),
        throwsA(anything),
      );

      final visible = await localDb.getBookings();
      expect(visible.map((b) => b.id), contains('b-refused-del'));

      fakeApi.onRequest = null;
      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect((await localDb.getBookingById('b-refused-del'))?.syncStatus,
          SyncStatus.synced);
      expect(fakeApi.bookings.containsKey('b-refused-del'), isTrue);
    });

    test('refused background delete is sent once only and becomes visible',
        () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-bg-refused-del',
        roomId: 'room-1',
        syncStatus: SyncStatus.pendingDelete,
        pendingOp: PendingOp.delete,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      var deleteCount = 0;
      fakeApi.onRequest = (req) async {
        if (req.method == 'DELETE') {
          deleteCount++;
          return http.Response(
            jsonEncode({
              'error': {'code': 'forbidden', 'message': 'Forbidden'},
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        return null;
      };

      await syncManager.pushPendingChanges();
      await syncManager.pushPendingChanges();
      expect(deleteCount, 1);

      final local = await localDb.getBookingById('b-bg-refused-del');
      expect(local?.syncStatus, SyncStatus.failed);
      expect((await localDb.getBookings()).map((b) => b.id),
          contains('b-bg-refused-del'));

      fakeApi.onRequest = null;
      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      expect((await localDb.getBookingById('b-bg-refused-del'))?.syncStatus,
          SyncStatus.synced);
      expect(fakeApi.bookings.containsKey('b-bg-refused-del'), isTrue);
    });

    test('refused direct edit does not undo a newer change', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      final booking = aBooking(
        id: 'b-direct-edit-race',
        roomId: 'room-1',
        title: 'Original',
        syncStatus: SyncStatus.synced,
        updatedAt: testNow,
      );
      await localDb.upsertBooking(booking);
      fakeApi.bookings[booking.id] = booking.toCloudMap()..['id'] = booking.id;

      final started = Completer<void>();
      final gate = Completer<void>();
      var failFirst = true;
      fakeApi.onRequest = (req) async {
        if (failFirst && req.method == 'PATCH') {
          failFirst = false;
          started.complete();
          await gate.future;
          return http.Response(
            jsonEncode({
              'error': {'code': 'validation_error', 'message': 'bad'},
            }),
            422,
            headers: {'content-type': 'application/json'},
          );
        }
        return null;
      };

      final editFuture = syncManager.updateBooking(
        booking.copyWith(title: 'First Direct Edit'),
      );
      await started.future;

      await localDb.upsertBooking(
        booking.copyWith(
          title: 'Newer Local Edit',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.update,
          updatedAt: testNow.add(const Duration(milliseconds: 5)),
        ),
      );
      gate.complete();
      await expectLater(editFuture, throwsA(anything));

      var local = await localDb.getBookingById('b-direct-edit-race');
      expect(local?.title, 'Newer Local Edit');
      expect(local?.syncStatus, SyncStatus.pendingUp);

      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      local = await localDb.getBookingById('b-direct-edit-race');
      expect(local?.syncStatus, SyncStatus.synced);
      expect(local?.title, 'Newer Local Edit');
      expect(
          fakeApi.bookings['b-direct-edit-race']?['title'], 'Newer Local Edit');
    });

    test('two writes with fixed clock get different updatedAt', () async {
      await localDb.upsertRoom(aRoom(id: 'room-1'));
      fakeApi.onRequest = (_) => throw const SocketException('offline');
      final booking = aBooking(
        id: 'b-fixed-clock',
        roomId: 'room-1',
        title: 'V1',
      );
      await syncManager.createBooking(booking);
      final afterCreate = await localDb.getBookingById('b-fixed-clock');

      await syncManager.updateBooking(
        afterCreate!.copyWith(title: 'V2'),
      );
      final afterUpdate = await localDb.getBookingById('b-fixed-clock');

      expect(
        afterUpdate!.updatedAt.isAfter(afterCreate.updatedAt),
        isTrue,
      );

      fakeApi.onRequest = null;
      await syncManager.pushPendingChanges();
      await syncManager.syncFromCloud();
      final synced = await localDb.getBookingById('b-fixed-clock');
      expect(synced?.syncStatus, SyncStatus.synced);
      expect(synced?.title, 'V2');
      expect(fakeApi.bookings['b-fixed-clock']?['title'], 'V2');
    });
  });
}
