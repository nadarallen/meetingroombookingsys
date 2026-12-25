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
  });
}
