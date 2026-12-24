import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/core/utils/formatters.dart';

void main() {
  test('days, durations and people read as plain text', () {
    final now = DateTime(2026, 6, 1);
    expect(formatDay(DateTime(2026, 12, 24), now: now), 'Thu, 24 Dec');
    expect(formatDay(DateTime(2027, 1, 1), now: now), 'Fri, 1 Jan 2027');
    expect(formatDuration(const Duration(minutes: 30)), '30 min');
    expect(formatDuration(const Duration(hours: 1)), '1 h');
    expect(formatDuration(const Duration(minutes: 90)), '1 h 30 min');
    expect(formatPeople(1), '1 person');
    expect(formatPeople(8), '8 people');
  });

  test('roundUpToQuarter moves to the next 15-minute step', () {
    expect(roundUpToQuarter(DateTime(2026, 1, 1, 9)), DateTime(2026, 1, 1, 9));
    expect(roundUpToQuarter(DateTime(2026, 1, 1, 9, 1)),
        DateTime(2026, 1, 1, 9, 15));
    expect(roundUpToQuarter(DateTime(2026, 1, 1, 9, 15, 1)),
        DateTime(2026, 1, 1, 9, 30));
    expect(
        roundUpToQuarter(DateTime(2026, 1, 1, 23, 50)), DateTime(2026, 1, 2));
  });
}
