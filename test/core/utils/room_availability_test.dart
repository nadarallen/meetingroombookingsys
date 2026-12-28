import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/database/models/app_settings.dart';
import 'package:meeting_room_booking/core/database/models/booking.dart';
import 'package:meeting_room_booking/core/utils/room_availability.dart';

import '../../helpers/test_helpers.dart';

Booking _booking({
  required DateTime start,
  required DateTime end,
  BookingStatus status = BookingStatus.confirmed,
}) {
  return Booking(
    id: 'b-${start.hour}-${start.minute}',
    userId: 'u1',
    roomId: 'r1',
    startTime: start,
    endTime: end,
    status: status,
    createdAt: start,
    updatedAt: start,
  );
}

void main() {
  final settings = AppSettings.defaults(); // 8:00 - 20:00

  test('free now until next booking', () {
    final now = siteTime(2026, 12, 27, 10, 0);
    final res = evaluateRoomAvailability(
      bookings: [
        _booking(
          start: siteTime(2026, 12, 27, 11, 30),
          end: siteTime(2026, 12, 27, 12, 30),
        ),
      ],
      settings: settings,
      now: now,
    );

    expect(res.status, RoomAvailabilityStatus.free);
    expect(res.until?.toUtc(), siteTime(2026, 12, 27, 11, 30));
    expect(res.freeDuration, const Duration(minutes: 90));
    expect(res.isFreeForAtLeast(const Duration(minutes: 30)), isTrue);
  });

  test('busy now until booking ends and finds next free slot', () {
    final now = siteTime(2026, 12, 27, 10, 15);
    final res = evaluateRoomAvailability(
      bookings: [
        _booking(
          start: siteTime(2026, 12, 27, 10, 0),
          end: siteTime(2026, 12, 27, 11, 0),
        ),
      ],
      settings: settings,
      now: now,
    );

    expect(res.status, RoomAvailabilityStatus.busy);
    expect(res.until?.toUtc(), siteTime(2026, 12, 27, 11, 0));
    expect(res.nextFreeStart?.toUtc(), siteTime(2026, 12, 27, 11, 0));
    expect(res.freeDuration, Duration.zero);
  });

  test('closed before business hours', () {
    const utcSettings = AppSettings(siteUtcOffsetMinutes: 0);
    final now = DateTime.utc(2026, 12, 27, 7, 0);
    final res = evaluateRoomAvailability(
      bookings: const [],
      settings: utcSettings,
      now: now,
    );

    expect(res.status, RoomAvailabilityStatus.closed);
    expect(res.until, DateTime.utc(2026, 12, 27, 8, 0));
  });

  test('cancelled bookings are ignored', () {
    final now = siteTime(2026, 12, 27, 10, 15);
    final res = evaluateRoomAvailability(
      bookings: [
        _booking(
          start: siteTime(2026, 12, 27, 10, 0),
          end: siteTime(2026, 12, 27, 11, 0),
          status: BookingStatus.cancelled,
        ),
      ],
      settings: settings,
      now: now,
    );

    expect(res.status, RoomAvailabilityStatus.free);
  });
}
