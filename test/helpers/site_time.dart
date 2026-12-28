/// Returns the UTC moment corresponding to the given wall-clock time at the site.
DateTime siteTime(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int offsetMinutes = 330,
]) =>
    DateTime.utc(year, month, day, hour, minute)
        .subtract(Duration(minutes: offsetMinutes));
