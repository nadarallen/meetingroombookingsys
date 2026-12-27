import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/booking_exceptions.dart';
import 'package:meeting_room_booking/core/database/slot_day.dart';

void main() {
  group('SlotDay', () {
    test('aligned booking on a single day', () {
      // 2026-06-15 09:00..10:00 site local = 03:30..04:30 UTC
      final start = DateTime.utc(2026, 6, 15, 3, 30);
      final end = DateTime.utc(2026, 6, 15, 4, 30);

      final sd = SlotDay.of(start, end);
      expect(sd.slots, [36, 37, 38, 39]);
      expect(SlotDay.slotCount(start, end), 4);
      expect(SlotDay.crossesMidnight(start, end), isFalse);
    });

    test('unaligned times round start down and end up to whole 15-min slots',
        () {
      // 09:05..09:31 site local -> slots for 09:00..09:45 (36, 37, 38)
      final start = DateTime.utc(2026, 6, 15, 3, 35);
      final end = DateTime.utc(2026, 6, 15, 4, 1);

      final sd = SlotDay.of(start, end);
      expect(sd.slots, [36, 37, 38]);
      expect(SlotDay.slotCount(start, end), 3);
    });

    test('starts at local midnight', () {
      // 2026-06-15 00:00..00:30 site local = 2026-06-14 18:30..19:00 UTC
      final start = DateTime.utc(2026, 6, 14, 18, 30);
      final end = DateTime.utc(2026, 6, 14, 19, 0);

      final sd = SlotDay.of(start, end);
      expect(sd.slots, [0, 1]);
      expect(SlotDay.crossesMidnight(start, end), isFalse);
    });

    test('ends exactly at local midnight', () {
      // 2026-06-15 23:30..24:00 site local = 2026-06-15 18:00..18:30 UTC
      final start = DateTime.utc(2026, 6, 15, 18, 0);
      final end = DateTime.utc(2026, 6, 15, 18, 30);

      final sd = SlotDay.of(start, end);
      expect(sd.slots, [94, 95]);
      expect(SlotDay.crossesMidnight(start, end), isFalse);
    });

    test('crosses local midnight throws BookingCrossesMidnightException', () {
      // 2026-06-15 23:45..2026-06-16 00:15 site local = 18:15..18:45 UTC
      final start = DateTime.utc(2026, 6, 15, 18, 15);
      final end = DateTime.utc(2026, 6, 15, 18, 45);

      expect(SlotDay.crossesMidnight(start, end), isTrue);
      expect(
        () => SlotDay.of(start, end),
        throwsA(isA<BookingCrossesMidnightException>()),
      );
    });

    test('day numbers increment by 1 across consecutive site days', () {
      final day1 = SlotDay.of(
        DateTime.utc(2026, 6, 15, 3, 30),
        DateTime.utc(2026, 6, 15, 4, 0),
      );
      final day2 = SlotDay.of(
        DateTime.utc(2026, 6, 16, 3, 30),
        DateTime.utc(2026, 6, 16, 4, 0),
      );
      expect(day2.day, day1.day + 1);
    });

    test('UTC and local DateTime give the same result', () {
      final utcStart = DateTime.utc(2026, 6, 15, 3, 30);
      final utcEnd = DateTime.utc(2026, 6, 15, 4, 30);
      final localStart = utcStart.toLocal();
      final localEnd = utcEnd.toLocal();

      final fromUtc = SlotDay.of(utcStart, utcEnd);
      final fromLocal = SlotDay.of(localStart, localEnd);

      expect(fromLocal.day, fromUtc.day);
      expect(fromLocal.slots, fromUtc.slots);
    });
  });
}
