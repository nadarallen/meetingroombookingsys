import 'models/app_settings.dart';
import 'slot_day.dart';

/// Thrown when a booking violates [AppSettings] scheduling limits.
class BookingValidationException implements Exception {
  BookingValidationException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Pure validator for booking time windows against [AppSettings].
class BookingValidator {
  const BookingValidator._();

  /// Returns an inline error message if [start]..[end] violates [settings],
  /// or `null` when valid.
  static String? validate({
    required DateTime start,
    required DateTime end,
    required AppSettings settings,
    DateTime? now,
    bool allowPastStart = false,
  }) {
    final clock = now ?? DateTime.now();

    if (!end.isAfter(start)) {
      return 'End time must be after start time.';
    }

    if (!allowPastStart && start.isBefore(clock)) {
      return 'Start time cannot be in the past.';
    }

    if (SlotDay.crossesMidnight(
      start,
      end,
      siteUtcOffsetMinutes: settings.siteUtcOffsetMinutes,
    )) {
      return 'A booking must end by midnight. Start earlier or make it shorter.';
    }

    final siteOffset = Duration(minutes: settings.siteUtcOffsetMinutes);
    final siteStart = start.toUtc().add(siteOffset);
    final siteEnd = end.toUtc().add(siteOffset);
    final dayStart = DateTime.utc(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessStartHour,
    );
    final dayEnd = DateTime.utc(
      siteStart.year,
      siteStart.month,
      siteStart.day,
      settings.businessEndHour,
    );
    if (siteStart.isBefore(dayStart) || siteEnd.isAfter(dayEnd)) {
      return 'Bookings must be within business hours '
          '(${settings.businessStartHour}:00–${settings.businessEndHour}:00).';
    }

    if (end.difference(start).inMinutes > settings.maxBookingMinutes) {
      return 'Bookings can be up to ${settings.maxBookingMinutes} minutes. '
          'Choose a shorter time.';
    }

    if (SlotDay.slotCount(
          start,
          end,
          siteUtcOffsetMinutes: settings.siteUtcOffsetMinutes,
        ) >
        (settings.maxBookingMinutes + 14) ~/ 15) {
      return 'Bookings can be up to ${settings.maxBookingMinutes} minutes, '
          'counted in whole 15-minute slots. Choose a shorter time.';
    }

    final horizonEnd = clock.add(Duration(days: settings.bookingHorizonDays));
    if (start.isAfter(horizonEnd)) {
      return 'Bookings cannot be more than '
          '${settings.bookingHorizonDays} days in advance.';
    }

    return null;
  }
}
