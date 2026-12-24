import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// "Thu, 24 Dec". The year is added when it is not the current one.
String formatDay(DateTime value, {DateTime? now}) {
  final sameYear = value.year == (now ?? DateTime.now()).year;
  return DateFormat(sameYear ? 'EEE, d MMM' : 'EEE, d MMM y').format(value);
}

/// Time of day in the device's 12 or 24 hour format.
String formatTime(BuildContext context, DateTime value) {
  return MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(value),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
}

/// "Thu, 24 Dec, 9:00 AM".
String formatDayTime(BuildContext context, DateTime value) =>
    '${formatDay(value)}, ${formatTime(context, value)}';

/// Start and end, with the end day when it differs from the start day.
String formatRange(BuildContext context, DateTime start, DateTime end) {
  final sameDay = DateUtils.isSameDay(start, end);
  final endLabel =
      sameDay ? formatTime(context, end) : formatDayTime(context, end);
  return '${formatTime(context, start)} - $endLabel';
}

/// "30 min", "1 h", "1 h 30 min".
String formatDuration(Duration value) {
  final hours = value.inHours;
  final minutes = value.inMinutes % 60;
  if (hours == 0) return '$minutes min';
  if (minutes == 0) return '$hours h';
  return '$hours h $minutes min';
}

String formatPeople(int count) => count == 1 ? '1 person' : '$count people';

/// Rounds up to the next 15-minute step; exact steps are unchanged.
DateTime roundUpToQuarter(DateTime value) {
  final floor = DateTime(
    value.year,
    value.month,
    value.day,
    value.hour,
    value.minute - value.minute % 15,
  );
  return floor == value ? floor : floor.add(const Duration(minutes: 15));
}
