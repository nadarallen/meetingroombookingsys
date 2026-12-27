import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../helpers/test_helpers.dart';

void main() {
  late LocalDatabase db;

  setUp(() {
    db = testLocalDatabase();
  });

  tearDown(() async {
    await db.close();
  });

  group('LocalDatabase', () {
    test('upsert and get rooms', () async {
      await db.upsertRooms([
        aRoom(id: 'room-2', name: 'Zulu Room', capacity: 6),
        aRoom(id: 'room-1', name: 'Alpha Room', capacity: 12),
      ]);

      final rooms = await db.getRooms();
      expect(rooms.map((r) => r.id).toList(), ['room-1', 'room-2']);

      // Upsert updates existing room by id.
      await db.upsertRoom(aRoom(id: 'room-1', name: 'Alpha Updated'));
      final updated = await db.getRoomById('room-1');
      expect(updated?.name, 'Alpha Updated');
      expect(await db.getRoomById('missing'), isNull);
    });

    test('delete room cascades bookings via deleteBookingsForRoom', () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertRoom(aRoom(id: 'room-2'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      await db.upsertBooking(aBooking(id: 'b-1', roomId: 'room-1'));
      await db.upsertBooking(aBooking(id: 'b-2', roomId: 'room-2'));

      await db.deleteBookingsForRoom('room-1');
      await db.deleteRoom('room-1');

      expect(await db.getRoomById('room-1'), isNull);
      expect(await db.getBookings(roomId: 'room-1'), isEmpty);
      expect(await db.getBookings(roomId: 'room-2'), hasLength(1));
    });

    group('hasBookingConflict', () {
      final base = DateTime.utc(2026, 6, 15, 10, 0);

      setUp(() async {
        await db.upsertRoom(aRoom(id: 'room-1'));
        await db.upsertRoom(aRoom(id: 'room-2'));
        await db.upsertUser(anAppUser(id: 'user-1'));
        await db.upsertBooking(
          aBooking(
            id: 'existing',
            roomId: 'room-1',
            startTime: base,
            endTime: base.add(const Duration(hours: 1)),
            status: BookingStatus.confirmed,
          ),
        );
      });

      test('overlapping same room -> true', () async {
        final overlapping = aBooking(
          id: 'candidate',
          roomId: 'room-1',
          startTime: base.add(const Duration(minutes: 30)),
          endTime: base.add(const Duration(minutes: 90)),
        );

        expect(await db.hasBookingConflict(overlapping), isTrue);
      });

      test('adjacent end==start -> false', () async {
        final after = aBooking(
          id: 'candidate-after',
          roomId: 'room-1',
          startTime: base.add(const Duration(hours: 1)),
          endTime: base.add(const Duration(hours: 2)),
        );
        final before = aBooking(
          id: 'candidate-before',
          roomId: 'room-1',
          startTime: base.subtract(const Duration(hours: 1)),
          endTime: base,
        );

        expect(await db.hasBookingConflict(after), isFalse);
        expect(await db.hasBookingConflict(before), isFalse);
      });

      test('different room -> false', () async {
        final otherRoom = aBooking(
          id: 'candidate-other',
          roomId: 'room-2',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
        );

        expect(await db.hasBookingConflict(otherRoom), isFalse);
      });

      test('ignores the booking being edited', () async {
        final editedSameId = aBooking(
          id: 'existing',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(minutes: 45)),
        );
        expect(await db.hasBookingConflict(editedSameId), isFalse);

        final editedExplicitExclude = aBooking(
          id: 'new-temp-id',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(minutes: 45)),
        );
        expect(
          await db.hasBookingConflict(
            editedExplicitExclude,
            excludeBookingId: 'existing',
          ),
          isFalse,
        );
      });

      test('cancelled bookings do not conflict', () async {
        await db.upsertBooking(
          aBooking(
            id: 'cancelled-b',
            roomId: 'room-2',
            startTime: base,
            endTime: base.add(const Duration(hours: 1)),
            status: BookingStatus.cancelled,
          ),
        );

        final candidate = aBooking(
          id: 'candidate',
          roomId: 'room-2',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
        );
        expect(await db.hasBookingConflict(candidate), isFalse);
      });

      test(
          'edge case: zero-length booking inside slot conflicts, boundary does not',
          () async {
        // Inside [10:00, 11:00]: start_time < 10:30 AND end_time > 10:30 -> true
        final zeroInside = aBooking(
          id: 'zero-inside',
          roomId: 'room-1',
          startTime: base.add(const Duration(minutes: 30)),
          endTime: base.add(const Duration(minutes: 30)),
        );
        expect(await db.hasBookingConflict(zeroInside), isTrue);

        // At boundary 10:00: current SQL treats strict boundary zero-length as false.
        final zeroBoundary = aBooking(
          id: 'zero-boundary',
          roomId: 'room-1',
          startTime: base,
          endTime: base,
        );
        expect(await db.hasBookingConflict(zeroBoundary), isFalse);
      });

      test(
          'edge case: booking spanning midnight detects overlap after midnight',
          () async {
        final lateNightStart = DateTime.utc(2026, 6, 15, 23, 0);
        await db.upsertBooking(
          aBooking(
            id: 'overnight',
            roomId: 'room-2',
            startTime: lateNightStart,
            endTime: lateNightStart.add(const Duration(hours: 2)),
          ),
        );

        final afterMidnight = aBooking(
          id: 'after-midnight',
          roomId: 'room-2',
          startTime: DateTime.utc(2026, 6, 16, 0, 30),
          endTime: DateTime.utc(2026, 6, 16, 1, 30),
        );
        expect(await db.hasBookingConflict(afterMidnight), isTrue);
      });
    });

    test('getPendingBookings and markBookingSynced', () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      await db.upsertBookings([
        aBooking(id: 'b-synced', syncStatus: SyncStatus.synced),
        aBooking(id: 'b-pending', syncStatus: SyncStatus.pendingUp),
        aBooking(id: 'b-failed', syncStatus: SyncStatus.failed),
      ]);

      final pending = await db.getPendingBookings();
      expect(pending.map((b) => b.id).toSet(), {'b-pending', 'b-failed'});

      await db.markBookingSynced('b-pending');
      final remaining = await db.getPendingBookings();
      expect(remaining.map((b) => b.id).toList(), ['b-failed']);

      final syncedRow = await db.getBookingById('b-pending');
      expect(syncedRow?.pendingOp, isNull);
      expect(syncedRow?.syncAttempts, 0);
      expect(syncedRow?.lastSyncError, isNull);
    });

    test('pending_delete and rejected/noShow rows are hidden/non-conflicting',
        () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      final base = DateTime.utc(2026, 6, 15, 10, 0);
      await db.upsertBookings([
        aBooking(
          id: 'b-del-op',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.delete,
        ),
        aBooking(
          id: 'b-rej',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
          status: BookingStatus.rejected,
        ),
        aBooking(
          id: 'b-noshow',
          roomId: 'room-1',
          startTime: base,
          endTime: base.add(const Duration(hours: 1)),
          status: BookingStatus.noShow,
        ),
      ]);

      final visible = await db.getBookings(roomId: 'room-1');
      expect(visible.map((b) => b.id).toSet(), {'b-rej', 'b-noshow'});
      expect(
        await db.hasBookingConflict(
          aBooking(
            id: 'candidate',
            roomId: 'room-1',
            startTime: base,
            endTime: base.add(const Duration(hours: 1)),
          ),
        ),
        isFalse,
      );
    });

    test('deleteSyncedBookingsNotIn prunes only synced rows absent from cloud',
        () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      await db.upsertBookings([
        aBooking(id: 'b-keep', syncStatus: SyncStatus.synced),
        aBooking(id: 'b-cloud-gone', syncStatus: SyncStatus.synced),
        aBooking(
          id: 'b-local-pending',
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.create,
        ),
        aBooking(id: 'b-local-failed', syncStatus: SyncStatus.failed),
      ]);

      await db.deleteSyncedBookingsNotIn({'b-keep'});

      final remaining = (await db.getBookings()).map((b) => b.id).toSet();
      expect(remaining, {'b-keep', 'b-local-pending', 'b-local-failed'});
    });

    test('v5 -> v6 migration preserves existing rows and adds outbox columns',
        () async {
      sqfliteFfiInit();
      final tempDir =
          await Directory.systemTemp.createTemp('mrbs_v5_migration_');
      addTearDown(() => tempDir.delete(recursive: true));
      final dbPath = p.join(tempDir.path, 'legacy_v5.db');

      // Seed a schema v5 database manually.
      final v5Db = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 5,
          singleInstance: false,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE rooms (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                capacity INTEGER NOT NULL,
                location TEXT NOT NULL,
                description TEXT,
                image_url TEXT,
                amenity_ids TEXT,
                latitude REAL,
                longitude REAL,
                is_active INTEGER NOT NULL DEFAULT 1,
                updated_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE amenities (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                icon TEXT,
                metadata TEXT,
                updated_at INTEGER NOT NULL
              )
            ''');
            await db.execute('''
              CREATE TABLE users (
                id TEXT PRIMARY KEY,
                email TEXT NOT NULL,
                display_name TEXT,
                department TEXT,
                photo_url TEXT,
                role TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                is_active INTEGER NOT NULL DEFAULT 1,
                is_admin INTEGER NOT NULL DEFAULT 0
              )
            ''');
            await db.execute('''
              CREATE TABLE bookings (
                id TEXT PRIMARY KEY,
                room_id TEXT NOT NULL,
                user_id TEXT NOT NULL,
                start_time INTEGER NOT NULL,
                end_time INTEGER NOT NULL,
                status TEXT NOT NULL,
                title TEXT,
                notes TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                metadata TEXT,
                sync_status TEXT NOT NULL DEFAULT 'synced',
                no_show_risk_score INTEGER,
                checked_in INTEGER NOT NULL DEFAULT 0
              )
            ''');
          },
        ),
      );

      final t0 = DateTime.utc(2026, 6, 15, 9, 0).millisecondsSinceEpoch;
      await v5Db.insert('rooms', {
        'id': 'room-1',
        'name': 'Boardroom',
        'capacity': 8,
        'location': 'Floor 1',
        'is_active': 1,
        'updated_at': t0,
      });
      await v5Db.insert('users', {
        'id': 'user-1',
        'email': 'asha@example.com',
        'role': 'member',
        'created_at': t0,
        'updated_at': t0,
        'is_active': 1,
        'is_admin': 0,
      });
      await v5Db.insert('bookings', {
        'id': 'b-legacy',
        'room_id': 'room-1',
        'user_id': 'user-1',
        'start_time': t0,
        'end_time': t0 + 3600000,
        'status': 'confirmed',
        'title': 'Legacy Sync',
        'created_at': t0,
        'updated_at': t0,
        'sync_status': 'synced',
        'checked_in': 0,
      });
      await v5Db.close();

      // Reopen via LocalDatabase at v6 (triggers v5 -> v6 migration only).
      final migrated = LocalDatabase.forTesting(
        factory: databaseFactoryFfi,
        path: dbPath,
        version: 6,
      );
      addTearDown(migrated.close);

      final raw = await migrated.database;
      final versionRow = await raw.rawQuery('PRAGMA user_version');
      expect(versionRow.first.values.first, 6);

      final legacy = await migrated.getBookingById('b-legacy');
      expect(legacy, isNotNull);
      expect(legacy!.title, 'Legacy Sync');
      expect(legacy.pendingOp, isNull);
      expect(legacy.syncAttempts, 0);
      expect(legacy.lastSyncError, isNull);

      // New outbox columns accept writes cleanly.
      await migrated.upsertBooking(
        legacy.copyWith(
          syncStatus: SyncStatus.pendingUp,
          pendingOp: PendingOp.update,
          syncAttempts: 3,
          lastSyncError: 'unavailable',
        ),
      );
      final updated = await migrated.getBookingById('b-legacy');
      expect(updated?.pendingOp, PendingOp.update);
      expect(updated?.syncAttempts, 3);
      expect(updated?.lastSyncError, 'unavailable');
    });

    test('clear empties all tables', () async {
      await db.upsertRoom(aRoom());
      await db.upsertAmenity(anAmenity());
      await db.upsertUser(anAppUser());
      await db.upsertBooking(aBooking());

      await db.clear();

      expect(await db.getRooms(), isEmpty);
      expect(await db.getAmenities(), isEmpty);
      expect(await db.getUsers(), isEmpty);
      expect(await db.getBookings(), isEmpty);
    });

    test('getBookings filters by room, user, and date window', () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertRoom(aRoom(id: 'room-2'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      await db.upsertUser(anAppUser(id: 'user-2', email: 'bharat@example.com'));

      final t0 = DateTime.utc(2026, 6, 15, 8, 0);
      await db.upsertBookings([
        aBooking(
          id: 'b-1',
          roomId: 'room-1',
          userId: 'user-1',
          startTime: t0,
          endTime: t0.add(const Duration(hours: 1)),
        ),
        aBooking(
          id: 'b-2',
          roomId: 'room-2',
          userId: 'user-1',
          startTime: t0.add(const Duration(hours: 2)),
          endTime: t0.add(const Duration(hours: 3)),
        ),
        aBooking(
          id: 'b-3',
          roomId: 'room-1',
          userId: 'user-2',
          startTime: t0.add(const Duration(hours: 5)),
          endTime: t0.add(const Duration(hours: 6)),
        ),
      ]);

      expect(
        (await db.getBookings(roomId: 'room-1')).map((b) => b.id),
        ['b-1', 'b-3'],
      );
      expect(
        (await db.getBookings(userId: 'user-1')).map((b) => b.id),
        ['b-1', 'b-2'],
      );
      expect(
        (await db.getBookings(
          from: t0.add(const Duration(hours: 1, minutes: 30)),
          to: t0.add(const Duration(hours: 4)),
        ))
            .map((b) => b.id),
        ['b-2'],
      );
    });

    test(
        'edge case: UTC timestamps preserve exact instant when read back as local',
        () async {
      await db.upsertRoom(aRoom(id: 'room-1'));
      await db.upsertUser(anAppUser(id: 'user-1'));
      final utcStart = DateTime.utc(2026, 6, 15, 14, 0);
      final utcEnd = DateTime.utc(2026, 6, 15, 15, 0);

      await db.upsertBooking(
        aBooking(
          id: 'b-utc',
          startTime: utcStart,
          endTime: utcEnd,
        ),
      );

      final loaded = await db.getBookingById('b-utc');
      expect(loaded, isNotNull);
      expect(loaded!.startTime.isUtc, isFalse);
      expect(loaded.startTime.isAtSameMomentAs(utcStart), isTrue);
      expect(loaded.endTime.isAtSameMomentAs(utcEnd), isTrue);
    });

    test('v6 -> v7 migration clears all tables once', () async {
      final tempDir = await Directory.systemTemp.createTemp('mrbs_v6_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final dbPath = p.join(tempDir.path, 'v6_to_v7.db');

      final v6 = LocalDatabase.forTesting(
        factory: databaseFactoryFfi,
        path: dbPath,
        version: 6,
      );
      await v6.upsertRoom(aRoom(id: 'room-1'));
      await v6.upsertUser(anAppUser(id: 'user-1'));
      await v6.upsertBooking(aBooking(id: 'b-1'));
      await v6.close();

      final v7 = LocalDatabase.forTesting(
        factory: databaseFactoryFfi,
        path: dbPath,
      );
      addTearDown(v7.close);

      final raw = await v7.database;
      final versionRow = await raw.rawQuery('PRAGMA user_version');
      expect(versionRow.first.values.first, 7);
      expect(await v7.getRooms(), isEmpty);
      expect(await v7.getUsers(), isEmpty);
      expect(await v7.getBookings(), isEmpty);
    });
  });
}
