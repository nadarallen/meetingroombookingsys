import 'dart:ui';

/// A time range within a day.
class DayBarRange {
  const DayBarRange({required this.start, required this.end});

  final DateTime start;
  final DateTime end;
}

/// Kind of segment along the day bar.
enum DayBarSegmentKind { free, booked, own }

/// Normalized `[0.0, 1.0]` segment along the horizontal axis.
class DayBarSegment {
  const DayBarSegment({
    required this.startFraction,
    required this.endFraction,
    required this.kind,
  });

  final double startFraction;
  final double endFraction;
  final DayBarSegmentKind kind;
}

/// Pure geometry and semantics calculation for [DayBar].
class DayBarGeometry {
  const DayBarGeometry({
    required this.segments,
    required this.nowFraction,
    required this.isEmpty,
  });

  final List<DayBarSegment> segments;
  final double? nowFraction;
  final bool isEmpty;

  /// Computes normalized segments for [dayStart]..[dayEnd].
  ///
  /// Bookings outside the window are clamped; touching or overlapping ranges
  /// of the same kind are merged; [ownRanges] take precedence over [bookedRanges].
  factory DayBarGeometry.compute({
    required DateTime dayStart,
    required DateTime dayEnd,
    required List<DayBarRange> bookedRanges,
    List<DayBarRange> ownRanges = const [],
    DateTime? now,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    final totalMs = dayEnd.difference(dayStart).inMilliseconds;
    if (totalMs <= 0) {
      return const DayBarGeometry(
        segments: [],
        nowFraction: null,
        isEmpty: true,
      );
    }

    double toFraction(DateTime t) {
      final ms = t.difference(dayStart).inMilliseconds;
      return (ms / totalMs).clamp(0.0, 1.0);
    }

    final booked = _mergeClamped(bookedRanges, dayStart, dayEnd);
    final own = _mergeClamped(ownRanges, dayStart, dayEnd);

    // Collect all boundary points to partition [dayStart, dayEnd] cleanly.
    final points = <DateTime>{dayStart, dayEnd};
    for (final r in booked) {
      points.add(r.start);
      points.add(r.end);
    }
    for (final r in own) {
      points.add(r.start);
      points.add(r.end);
    }
    final sorted = points.toList()..sort();

    final rawSegments = <DayBarSegment>[];
    for (var i = 0; i < sorted.length - 1; i++) {
      final segStart = sorted[i];
      final segEnd = sorted[i + 1];
      if (!segEnd.isAfter(segStart)) continue;

      final mid = segStart.add(
        Duration(milliseconds: segEnd.difference(segStart).inMilliseconds ~/ 2),
      );

      final DayBarSegmentKind kind;
      if (_contains(own, mid)) {
        kind = DayBarSegmentKind.own;
      } else if (_contains(booked, mid)) {
        kind = DayBarSegmentKind.booked;
      } else {
        kind = DayBarSegmentKind.free;
      }

      var fStart = toFraction(segStart);
      var fEnd = toFraction(segEnd);
      if (textDirection == TextDirection.rtl) {
        final rtlStart = 1.0 - fEnd;
        final rtlEnd = 1.0 - fStart;
        fStart = rtlStart;
        fEnd = rtlEnd;
      }

      if (rawSegments.isNotEmpty &&
          rawSegments.last.kind == kind &&
          (rawSegments.last.endFraction - fStart).abs() < 1e-9 &&
          textDirection == TextDirection.ltr) {
        final prev = rawSegments.removeLast();
        rawSegments.add(DayBarSegment(
          startFraction: prev.startFraction,
          endFraction: fEnd,
          kind: kind,
        ));
      } else {
        rawSegments.add(DayBarSegment(
          startFraction: fStart,
          endFraction: fEnd,
          kind: kind,
        ));
      }
    }

    double? nowFrac;
    if (now != null && !now.isBefore(dayStart) && !now.isAfter(dayEnd)) {
      final f = toFraction(now);
      nowFrac = textDirection == TextDirection.rtl ? 1.0 - f : f;
    }

    return DayBarGeometry(
      segments: rawSegments,
      nowFraction: nowFrac,
      isEmpty: false,
    );
  }

  static List<DayBarRange> _mergeClamped(
    List<DayBarRange> ranges,
    DateTime dayStart,
    DateTime dayEnd,
  ) {
    final clamped = <DayBarRange>[];
    for (final r in ranges) {
      final s = r.start.isBefore(dayStart) ? dayStart : r.start;
      final e = r.end.isAfter(dayEnd) ? dayEnd : r.end;
      if (e.isAfter(s)) {
        clamped.add(DayBarRange(start: s, end: e));
      }
    }
    if (clamped.isEmpty) return const [];
    clamped.sort((a, b) => a.start.compareTo(b.start));

    final merged = <DayBarRange>[clamped.first];
    for (var i = 1; i < clamped.length; i++) {
      final current = clamped[i];
      final last = merged.last;
      if (!current.start.isAfter(last.end)) {
        merged[merged.length - 1] = DayBarRange(
          start: last.start,
          end: current.end.isAfter(last.end) ? current.end : last.end,
        );
      } else {
        merged.add(current);
      }
    }
    return merged;
  }

  static bool _contains(List<DayBarRange> merged, DateTime point) {
    for (final r in merged) {
      if (!point.isBefore(r.start) && point.isBefore(r.end)) {
        return true;
      }
    }
    return false;
  }

  /// Builds a concise spoken summary starting from [now] (or [dayStart]).
  static String describe({
    required DateTime dayStart,
    required DateTime dayEnd,
    required List<DayBarRange> bookedRanges,
    List<DayBarRange> ownRanges = const [],
    required DateTime now,
    required String Function(DateTime) formatTime,
  }) {
    if (!dayEnd.isAfter(dayStart)) {
      return 'Closed';
    }
    final allBooked = _mergeClamped(
      [...bookedRanges, ...ownRanges],
      dayStart,
      dayEnd,
    );
    final cursor = now.isBefore(dayStart)
        ? dayStart
        : (now.isAfter(dayEnd) ? dayEnd : now);
    if (!cursor.isBefore(dayEnd)) {
      return 'Closed for today';
    }

    final parts = <String>[];
    var current = cursor;
    for (final b in allBooked) {
      if (!b.end.isAfter(current)) continue;
      if (b.start.isAfter(current)) {
        parts.add('Free until ${formatTime(b.start)}');
        current = b.start;
      }
      final end = b.end.isAfter(dayEnd) ? dayEnd : b.end;
      parts.add('booked until ${formatTime(end)}');
      current = end;
      if (parts.length >= 2) break;
    }

    if (parts.isEmpty) {
      return 'Free until ${formatTime(dayEnd)}';
    }
    return parts.join(', then ');
  }
}
