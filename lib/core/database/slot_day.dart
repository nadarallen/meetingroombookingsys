import 'firestore_service.dart';

/// Fixed site UTC offset (UTC+05:30).
/// Must equal the offset in firestore.rules.
const Duration siteUtcOffset = Duration(minutes: 330);
const int slotMinutes = 15;
const int slotsPerDay = 96;

/// Maps a booking's `[start, end)` window to its site-local day and 15-minute
/// slot indexes `[0..95]`.
class SlotDay {
  const SlotDay({required this.day, required this.slots});

  factory SlotDay.of(DateTime start, DateTime end) {
    final (:day, :lo, :hi) = _bounds(start, end);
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

  static bool crossesMidnight(DateTime start, DateTime end) =>
      _bounds(start, end).hi > slotsPerDay;

  static int slotCount(DateTime start, DateTime end) {
    final (:day, :lo, :hi) = _bounds(start, end);
    return hi - lo;
  }

  static ({int day, int lo, int hi}) _bounds(DateTime start, DateTime end) {
    const slotMs = slotMinutes * 60000;
    final offsetMs = siteUtcOffset.inMilliseconds;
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
