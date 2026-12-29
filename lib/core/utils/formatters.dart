import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../database/models/app_settings.dart';
import 'site_time.dart';

/// "Thu, 24 Dec". The year is added when it is not the current one.
String formatDay(DateTime value, {DateTime? now, AppSettings? settings}) {
  final wall = settings != null ? toSiteWallTime(value, settings) : value;
  final rawNow = now ?? DateTime.now();
  final wallNow = settings != null ? toSiteWallTime(rawNow, settings) : rawNow;
  final sameYear = wall.year == wallNow.year;
  return DateFormat(sameYear ? 'EEE, d MMM' : 'EEE, d MMM y').format(wall);
}

/// Time of day in the device's 12 or 24 hour format.
String formatTime(BuildContext context, DateTime value,
    {AppSettings? settings}) {
  final wall = settings != null ? toSiteWallTime(value, settings) : value;
  return MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(wall),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
}

/// "Thu, 24 Dec, 9:00 AM".
String formatDayTime(BuildContext context, DateTime value,
        {AppSettings? settings}) =>
    '${formatDay(value, settings: settings)}, ${formatTime(context, value, settings: settings)}';

/// Start and end, with the end day when it differs from the start day.
String formatRange(BuildContext context, DateTime start, DateTime end,
    {AppSettings? settings}) {
  final wallStart = settings != null ? toSiteWallTime(start, settings) : start;
  final wallEnd = settings != null ? toSiteWallTime(end, settings) : end;
  final sameDay = DateUtils.isSameDay(wallStart, wallEnd);
  final endLabel = sameDay
      ? formatTime(context, end, settings: settings)
      : formatDayTime(context, end, settings: settings);
  return '${formatTime(context, start, settings: settings)} – $endLabel';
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
  final ctor = value.isUtc ? DateTime.utc : DateTime.new;
  final floor = ctor(
    value.year,
    value.month,
    value.day,
    value.hour,
    value.minute - value.minute % 15,
  );
  return floor == value ? floor : floor.add(const Duration(minutes: 15));
}
