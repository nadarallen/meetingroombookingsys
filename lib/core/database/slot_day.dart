import 'booking_exceptions.dart';

const int defaultSiteUtcOffsetMinutes = 330;
const Duration siteUtcOffset = Duration(minutes: defaultSiteUtcOffsetMinutes);
const int slotMinutes = 15;
const int slotsPerDay = 96;

/// Maps a booking's `[start, end)` window to its site-local day and 15-minute
/// slot indexes `[0..95]`.
class SlotDay {
  const SlotDay({required this.day, required this.slots});

  factory SlotDay.of(
    DateTime start,
    DateTime end, {
    int siteUtcOffsetMinutes = defaultSiteUtcOffsetMinutes,
  }) {
    final (:day, :lo, :hi) =
        _bounds(start, end, siteUtcOffsetMinutes: siteUtcOffsetMinutes);
    if (hi > slotsPerDay) {
      throw BookingCrossesMidnightException();
    }
    return SlotDay(
      day: day,
      slots: [for (var i = lo; i < hi; i++) i],
    );
  }

  final int day;
  final List<int> slots;

  static bool crossesMidnight(
    DateTime start,
    DateTime end, {
    int siteUtcOffsetMinutes = defaultSiteUtcOffsetMinutes,
  }) =>
      _bounds(start, end, siteUtcOffsetMinutes: siteUtcOffsetMinutes).hi >
      slotsPerDay;

  static int slotCount(
    DateTime start,
    DateTime end, {
    int siteUtcOffsetMinutes = defaultSiteUtcOffsetMinutes,
  }) {
    final (:day, :lo, :hi) =
        _bounds(start, end, siteUtcOffsetMinutes: siteUtcOffsetMinutes);
    return hi - lo;
  }

  static ({int day, int lo, int hi}) _bounds(
    DateTime start,
    DateTime end, {
    int siteUtcOffsetMinutes = defaultSiteUtcOffsetMinutes,
  }) {
    const slotMs = slotMinutes * 60000;
    final offsetMs = siteUtcOffsetMinutes * 60000;
    final startSiteMs = start.millisecondsSinceEpoch + offsetMs;
    final endSiteMs = end.millisecondsSinceEpoch + offsetMs;
    final firstSlot = startSiteMs ~/ slotMs;
    final endSlot = (endSiteMs + slotMs - 1) ~/ slotMs;
    final day = firstSlot ~/ slotsPerDay;
    final lo = firstSlot % slotsPerDay;
    final hi = lo + endSlot - firstSlot;
    return (day: day, lo: lo, hi: hi);
  }
}
