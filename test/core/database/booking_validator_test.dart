import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/booking_validator.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';

void main() {
  group('BookingValidator', () {
    test('UTC start and its toLocal() equivalent give the same result', () {
      const settings = AppSettings(
        businessStartHour: 8,
        businessEndHour: 20,
        maxBookingMinutes: 120,
        bookingHorizonDays: 30,
      );
      final utcStart = DateTime.utc(2026, 6, 15, 10, 0);
      final utcEnd = utcStart.add(const Duration(hours: 1));
      final localStart = utcStart.toLocal();
      final localEnd = utcEnd.toLocal();
      final now = DateTime(2026, 6, 15, 8, 0);

      final utcResult = BookingValidator.validate(
        start: utcStart,
        end: utcEnd,
        settings: settings,
        now: now,
      );
      final localResult = BookingValidator.validate(
        start: localStart,
        end: localEnd,
        settings: settings,
        now: now,
      );

      expect(utcResult, equals(localResult));
    });

    test('rejects bookings that cross site midnight', () {
      const settings = AppSettings(
        businessStartHour: 0,
        businessEndHour: 24,
        maxBookingMinutes: 240,
        bookingHorizonDays: 30,
      );
      // 2026-06-15 23:45..2026-06-16 00:15 site local = 18:15..18:45 UTC
      final start = DateTime.utc(2026, 6, 15, 18, 15);
      final end = DateTime.utc(2026, 6, 15, 18, 45);
      final now = DateTime.utc(2026, 6, 15, 12, 0);

      final result = BookingValidator.validate(
        start: start,
        end: end,
        settings: settings,
        now: now,
      );
      expect(
        result,
        'A booking must end by midnight. Start earlier or make it shorter.',
      );
    });

    test('rejects unaligned booking exceeding maxBookingMinutes in whole slots',
        () {
      const settings = AppSettings(
        businessStartHour: 0,
        businessEndHour: 24,
        maxBookingMinutes: 60,
        bookingHorizonDays: 30,
      );
      // 60 minutes (09:05..10:05 site local = 03:35..04:35 UTC) spans 5 slots
      // (09:00..10:15), exceeding ceil(60/15) = 4 slots.
      final start = DateTime.utc(2026, 6, 15, 3, 35);
      final end = DateTime.utc(2026, 6, 15, 4, 35);
      final now = DateTime.utc(2026, 6, 15, 0, 0);

      final result = BookingValidator.validate(
        start: start,
        end: end,
        settings: settings,
        now: now,
      );
      expect(
        result,
        'Bookings can be up to 60 minutes, counted in whole 15-minute slots. Choose a shorter time.',
      );
    });
  });
}
