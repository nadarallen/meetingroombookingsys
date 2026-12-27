import '../database/models/app_settings.dart';
import '../database/models/booking.dart';
import 'site_time.dart';

/// Availability state of a room at a given instant.
enum RoomAvailabilityStatus { free, busy, closed }

/// Computed availability of a single room for the current business day.
class RoomAvailability {
  const RoomAvailability({
    required this.status,
    required this.dayStart,
    required this.dayEnd,
    required this.until,
    required this.nextFreeStart,
    required this.freeDuration,
  });

  final RoomAvailabilityStatus status;
  final DateTime dayStart;
  final DateTime dayEnd;

  /// When the current state ends:
  /// - [RoomAvailabilityStatus.free]: when the next booking starts or day ends.
  /// - [RoomAvailabilityStatus.busy]: when the current booking ends.
  /// - [RoomAvailabilityStatus.closed]: when the room next opens.
  final DateTime? until;

  /// Next start time of a free slot of at least 30 minutes today, if any.
  final DateTime? nextFreeStart;

  /// How long the room is free starting now (`Duration.zero` if busy/closed).
  final Duration freeDuration;

  bool isFreeForAtLeast(Duration duration) =>
      status == RoomAvailabilityStatus.free && freeDuration >= duration;
}

/// Evaluates [bookings] for one room against [settings] at [now].
///
/// Only pending and confirmed bookings count as booked.
RoomAvailability evaluateRoomAvailability({
  required List<Booking> bookings,
  required AppSettings settings,
  required DateTime now,
  Duration minFreeDuration = const Duration(minutes: 30),
}) {
  final dayStart = startOfSiteDay(
    now,
    settings,
    hour: settings.businessStartHour,
  );
  final dayEnd = startOfSiteDay(
    now,
    settings,
    hour: settings.businessEndHour,
  );

  if (!dayEnd.isAfter(dayStart)) {
    return RoomAvailability(
      status: RoomAvailabilityStatus.closed,
      dayStart: dayStart,
      dayEnd: dayEnd,
      until: null,
      nextFreeStart: null,
      freeDuration: Duration.zero,
    );
  }

  if (now.isBefore(dayStart)) {
    return RoomAvailability(
      status: RoomAvailabilityStatus.closed,
      dayStart: dayStart,
      dayEnd: dayEnd,
      until: dayStart,
      nextFreeStart: _findNextFreeStart(
        bookings: bookings,
        from: dayStart,
        dayEnd: dayEnd,
        minDuration: minFreeDuration,
      ),
      freeDuration: Duration.zero,
    );
  }

  if (!now.isBefore(dayEnd)) {
    final tomorrowOpen = dayStart.add(const Duration(days: 1));
    return RoomAvailability(
      status: RoomAvailabilityStatus.closed,
      dayStart: dayStart,
      dayEnd: dayEnd,
      until: tomorrowOpen,
      nextFreeStart: null,
      freeDuration: Duration.zero,
    );
  }

  final active = _mergedActiveBookings(bookings, dayStart, dayEnd);

  // Check if `now` falls inside an active booking.
  for (final b in active) {
    if (!now.isBefore(b.start) && now.isBefore(b.end)) {
      final busyUntil = b.end.isAfter(dayEnd) ? dayEnd : b.end;
      return RoomAvailability(
        status: RoomAvailabilityStatus.busy,
        dayStart: dayStart,
        dayEnd: dayEnd,
        until: busyUntil,
        nextFreeStart: _findNextFreeStart(
          bookings: bookings,
          from: busyUntil,
          dayEnd: dayEnd,
          minDuration: minFreeDuration,
        ),
        freeDuration: Duration.zero,
      );
    }
  }

  // Room is free now; find when the next active booking starts.
  DateTime freeUntil = dayEnd;
  for (final b in active) {
    if (b.start.isAfter(now)) {
      freeUntil = b.start.isBefore(dayEnd) ? b.start : dayEnd;
      break;
    }
  }

  final freeDuration = freeUntil.difference(now);
  final nextFree = freeDuration >= minFreeDuration
      ? now
      : _findNextFreeStart(
          bookings: bookings,
          from: freeUntil,
          dayEnd: dayEnd,
          minDuration: minFreeDuration,
        );

  return RoomAvailability(
    status: RoomAvailabilityStatus.free,
    dayStart: dayStart,
    dayEnd: dayEnd,
    until: freeUntil,
    nextFreeStart: nextFree,
    freeDuration: freeDuration,
  );
}

List<({DateTime start, DateTime end})> _mergedActiveBookings(
  List<Booking> bookings,
  DateTime dayStart,
  DateTime dayEnd,
) {
  final ranges = <({DateTime start, DateTime end})>[];
  for (final b in bookings) {
    if (b.status != BookingStatus.pending &&
        b.status != BookingStatus.confirmed) {
      continue;
    }
    final s = b.startTime.isBefore(dayStart) ? dayStart : b.startTime;
    final e = b.endTime.isAfter(dayEnd) ? dayEnd : b.endTime;
    if (e.isAfter(s)) {
      ranges.add((start: s, end: e));
    }
  }
  if (ranges.isEmpty) return const [];
  ranges.sort((a, b) => a.start.compareTo(b.start));

  final merged = <({DateTime start, DateTime end})>[ranges.first];
  for (var i = 1; i < ranges.length; i++) {
    final current = ranges[i];
    final last = merged.last;
    if (!current.start.isAfter(last.end)) {
      merged[merged.length - 1] = (
        start: last.start,
        end: current.end.isAfter(last.end) ? current.end : last.end,
      );
    } else {
      merged.add(current);
    }
  }
  return merged;
}

DateTime? _findNextFreeStart({
  required List<Booking> bookings,
  required DateTime from,
  required DateTime dayEnd,
  required Duration minDuration,
}) {
  if (!dayEnd.isAfter(from)) return null;
  final active = _mergedActiveBookings(bookings, from, dayEnd);
  var cursor = from;
  for (final b in active) {
    if (!b.end.isAfter(cursor)) continue;
    if (b.start.isAfter(cursor)) {
      if (b.start.difference(cursor) >= minDuration) {
        return cursor;
      }
    }
    if (b.end.isAfter(cursor)) {
      cursor = b.end;
    }
  }
  if (dayEnd.difference(cursor) >= minDuration) {
    return cursor;
  }
  return null;
}
