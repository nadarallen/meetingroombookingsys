import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/local_database.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';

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
  });
}
