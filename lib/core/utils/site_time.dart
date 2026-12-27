import '../database/models/app_settings.dart';

/// Converts an instant [dt] to site wall-clock time (as a UTC-tagged
/// [DateTime] whose calendar/clock fields represent the site's local time).
DateTime toSiteWallTime(DateTime dt, AppSettings settings) =>
    dt.toUtc().add(Duration(minutes: settings.siteUtcOffsetMinutes));

/// Converts a site wall-clock [siteWall] back to a UTC instant.
DateTime fromSiteWallTime(DateTime siteWall, AppSettings settings) =>
    DateTime.utc(
      siteWall.year,
      siteWall.month,
      siteWall.day,
      siteWall.hour,
      siteWall.minute,
      siteWall.second,
      siteWall.millisecond,
      siteWall.microsecond,
    ).subtract(Duration(minutes: settings.siteUtcOffsetMinutes));

/// Returns the UTC instant for [hour]:[minute] on [dt]'s date in the site's
/// time zone.
DateTime startOfSiteDay(
  DateTime dt,
  AppSettings settings, {
  int hour = 0,
  int minute = 0,
}) {
  final wall = toSiteWallTime(dt, settings);
  return fromSiteWallTime(
    DateTime.utc(wall.year, wall.month, wall.day, hour, minute),
    settings,
  );
}

/// Returns the site calendar date (00:00 UTC) for [dt].
DateTime siteDate(DateTime dt, AppSettings settings) {
  final wall = toSiteWallTime(dt, settings);
  return DateTime.utc(wall.year, wall.month, wall.day);
}
