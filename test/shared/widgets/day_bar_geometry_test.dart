import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_room_booking/shared/widgets/day_bar_geometry.dart';

void main() {
  final dayStart = DateTime(2026, 12, 27, 8, 0);
  final dayEnd = DateTime(2026, 12, 27, 20, 0); // 12 hours

  test('bookings overlapping edges are clamped to dayStart and dayEnd', () {
    final geo = DayBarGeometry.compute(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: [
        DayBarRange(
          start: DateTime(2026, 12, 27, 6, 0),
          end: DateTime(2026, 12, 27, 11, 0),
        ),
        DayBarRange(
          start: DateTime(2026, 12, 27, 17, 0),
          end: DateTime(2026, 12, 27, 22, 0),
        ),
      ],
      now: DateTime(2026, 12, 27, 14, 0),
    );

    expect(geo.isEmpty, isFalse);
    expect(geo.segments.length, 3);
    expect(geo.segments[0].kind, DayBarSegmentKind.booked);
    expect(geo.segments[0].startFraction, closeTo(0.0, 1e-6));
    expect(geo.segments[0].endFraction, closeTo(0.25, 1e-6));
    expect(geo.segments[1].kind, DayBarSegmentKind.free);
    expect(geo.segments[2].kind, DayBarSegmentKind.booked);
    expect(geo.segments[2].startFraction, closeTo(0.75, 1e-6));
    expect(geo.segments[2].endFraction, closeTo(1.0, 1e-6));
    expect(geo.nowFraction, closeTo(0.5, 1e-6));
  });

  test('touching bookings are merged into one segment', () {
    final geo = DayBarGeometry.compute(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: [
        DayBarRange(
          start: DateTime(2026, 12, 27, 10, 0),
          end: DateTime(2026, 12, 27, 12, 0),
        ),
        DayBarRange(
          start: DateTime(2026, 12, 27, 12, 0),
          end: DateTime(2026, 12, 27, 14, 0),
        ),
      ],
    );

    expect(geo.segments.length, 3);
    expect(geo.segments[1].kind, DayBarSegmentKind.booked);
    expect(geo.segments[1].startFraction, closeTo(2 / 12, 1e-6));
    expect(geo.segments[1].endFraction, closeTo(6 / 12, 1e-6));
  });

  test('day without hours returns empty geometry', () {
    final geo = DayBarGeometry.compute(
      dayStart: dayStart,
      dayEnd: dayStart,
      bookedRanges: const [],
      now: dayStart,
    );

    expect(geo.isEmpty, isTrue);
    expect(geo.segments, isEmpty);
    expect(geo.nowFraction, isNull);
  });

  test('right-to-left flips segment and now fractions', () {
    final geo = DayBarGeometry.compute(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: [
        DayBarRange(
          start: DateTime(2026, 12, 27, 8, 0),
          end: DateTime(2026, 12, 27, 11, 0),
        ),
      ],
      now: DateTime(2026, 12, 27, 11, 0),
      textDirection: TextDirection.rtl,
    );

    final booked =
        geo.segments.firstWhere((s) => s.kind == DayBarSegmentKind.booked);
    expect(booked.startFraction, closeTo(0.75, 1e-6));
    expect(booked.endFraction, closeTo(1.0, 1e-6));
    expect(geo.nowFraction, closeTo(0.75, 1e-6));
  });

  test('describe produces readable summary', () {
    final label = DayBarGeometry.describe(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: [
        DayBarRange(
          start: DateTime(2026, 12, 27, 14, 30),
          end: DateTime(2026, 12, 27, 16, 0),
        ),
      ],
      now: DateTime(2026, 12, 27, 13, 0),
      formatTime: (dt) => '${dt.hour}:${dt.minute.toString().padLeft(2, '0')}',
    );

    expect(label, 'Free until 14:30, then booked until 16:00');
  });
}
