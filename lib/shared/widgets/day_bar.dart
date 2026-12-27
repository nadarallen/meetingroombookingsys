import 'package:flutter/material.dart';

import '../../core/database/models/app_settings.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/site_time.dart';
import 'day_bar_geometry.dart';

/// A 12 dp high strip showing free, booked, and own-booked time across the day.
class DayBar extends StatelessWidget {
  const DayBar({
    super.key,
    required this.dayStart,
    required this.dayEnd,
    required this.bookedRanges,
    this.ownRanges = const [],
    required this.now,
    this.showHourLabels = false,
    this.settings,
  });

  final DateTime dayStart;
  final DateTime dayEnd;
  final List<DayBarRange> bookedRanges;
  final List<DayBarRange> ownRanges;
  final DateTime now;
  final bool showHourLabels;
  final AppSettings? settings;

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final geometry = DayBarGeometry.compute(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: bookedRanges,
      ownRanges: ownRanges,
      now: now,
      textDirection: textDirection,
    );

    final s = settings;
    final semanticsLabel = DayBarGeometry.describe(
      dayStart: dayStart,
      dayEnd: dayEnd,
      bookedRanges: bookedRanges,
      ownRanges: ownRanges,
      now: now,
      formatTime: (dt) =>
          formatTime(context, s != null ? toSiteWallTime(dt, s) : dt),
    );

    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      label: semanticsLabel,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 12,
              child: CustomPaint(
                painter: _DayBarPainter(
                  geometry: geometry,
                  freeColor: colorScheme.surfaceContainerHighest,
                  freeOutlineColor: colorScheme.outline,
                  bookedColor: colorScheme.onSurfaceVariant,
                  ownColor: colorScheme.primary,
                  nowColor: colorScheme.onSurface,
                  pastScrimColor: colorScheme.surface.withValues(alpha: 0.45),
                  textDirection: textDirection,
                ),
              ),
            ),
            if (showHourLabels && !geometry.isEmpty) ...[
              const SizedBox(height: 4),
              _HourLabels(
                dayStart: dayStart,
                dayEnd: dayEnd,
                settings: settings,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _HourLabels extends StatelessWidget {
  const _HourLabels({
    required this.dayStart,
    required this.dayEnd,
    this.settings,
  });

  final DateTime dayStart;
  final DateTime dayEnd;
  final AppSettings? settings;

  @override
  Widget build(BuildContext context) {
    final s = settings;
    String fmt(DateTime dt) =>
        formatTime(context, s != null ? toSiteWallTime(dt, s) : dt);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        );
    final mid = dayStart.add(
      Duration(milliseconds: dayEnd.difference(dayStart).inMilliseconds ~/ 2),
    );
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final showMid = constraints.maxWidth >= 220 * textScale;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                fmt(dayStart),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (showMid)
              Flexible(
                child: Text(
                  fmt(mid),
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            Flexible(
              child: Text(
                fmt(dayEnd),
                style: style,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DayBarPainter extends CustomPainter {
  _DayBarPainter({
    required this.geometry,
    required this.freeColor,
    required this.freeOutlineColor,
    required this.bookedColor,
    required this.ownColor,
    required this.nowColor,
    required this.pastScrimColor,
    required this.textDirection,
  });

  final DayBarGeometry geometry;
  final Color freeColor;
  final Color freeOutlineColor;
  final Color bookedColor;
  final Color ownColor;
  final Color nowColor;
  final Color pastScrimColor;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (geometry.isEmpty || size.width <= 0 || size.height <= 0) return;

    final clipRRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(6),
    );
    canvas.save();
    canvas.clipRRect(clipRRect);

    // Draw free segments as a lower 6 dp strip so booked/own differ by shape too.
    final freeTop = (size.height - 6) / 2;
    for (final seg in geometry.segments) {
      final left = seg.startFraction * size.width;
      final width = (seg.endFraction - seg.startFraction) * size.width;
      if (width <= 0) continue;

      final paint = Paint();
      final Rect rect;
      switch (seg.kind) {
        case DayBarSegmentKind.free:
          paint.color = freeColor;
          rect = Rect.fromLTWH(left, freeTop, width, 6);
          canvas.drawRect(rect, paint);
          // Outline gives >= 3:1 contrast against the page in light and dark.
          canvas.drawRect(
            rect.deflate(0.5),
            Paint()
              ..color = freeOutlineColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          );
        case DayBarSegmentKind.booked:
          paint.color = bookedColor;
          rect = Rect.fromLTWH(left, 0, width, size.height);
          canvas.drawRect(rect, paint);
        case DayBarSegmentKind.own:
          paint.color = ownColor;
          rect = Rect.fromLTWH(left, 0, width, size.height);
          canvas.drawRect(rect, paint);
      }
    }

    // Dim past hours.
    final nowFrac = geometry.nowFraction;
    if (nowFrac != null) {
      final nowX = nowFrac * size.width;
      final pastRect = textDirection == TextDirection.rtl
          ? Rect.fromLTWH(nowX, 0, size.width - nowX, size.height)
          : Rect.fromLTWH(0, 0, nowX, size.height);
      canvas.drawRect(pastRect, Paint()..color = pastScrimColor);
    }

    canvas.restore();

    // Draw 2 dp now line on top.
    if (nowFrac != null) {
      final x = (nowFrac * size.width).clamp(1.0, size.width - 1.0);
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset(x, size.height / 2),
          width: 2,
          height: size.height,
        ),
        Paint()..color = nowColor,
      );
    }
  }

  @override
  bool shouldRepaint(_DayBarPainter oldDelegate) {
    return oldDelegate.geometry != geometry ||
        oldDelegate.freeColor != freeColor ||
        oldDelegate.freeOutlineColor != freeOutlineColor ||
        oldDelegate.bookedColor != bookedColor ||
        oldDelegate.ownColor != ownColor ||
        oldDelegate.nowColor != nowColor ||
        oldDelegate.pastScrimColor != pastScrimColor ||
        oldDelegate.textDirection != textDirection;
  }
}
