import 'package:flutter/material.dart';

import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/time_format.dart';

/// A single chronological slot in a room's [DaySchedule].
class ScheduleSlot {
  const ScheduleSlot({
    required this.start,
    required this.end,
    required this.isBooked,
    required this.isOwn,
    required this.isPast,
    this.title,
  });

  final DateTime start;
  final DateTime end;
  final bool isBooked;
  final bool isOwn;
  final bool isPast;
  final String? title;
}

/// Computes chronological [ScheduleSlot]s for [day] in quarter-hour steps.
List<ScheduleSlot> buildDayScheduleSlots({
  required DateTime day,
  required List<Booking> bookings,
  required AppSettings settings,
  required DateTime now,
  String? currentUserId,
}) {
  final dayStart = fromSiteWallTime(
    DateTime.utc(day.year, day.month, day.day, settings.businessStartHour),
    settings,
  );
  final dayEnd = fromSiteWallTime(
    DateTime.utc(day.year, day.month, day.day, settings.businessEndHour),
    settings,
  );
  if (!dayEnd.isAfter(dayStart)) return const [];

  final active = bookings
      .where((b) =>
          b.status != BookingStatus.cancelled &&
          b.status != BookingStatus.rejected &&
          b.status != BookingStatus.noShow &&
          b.syncStatus != SyncStatus.pendingDelete &&
          b.endTime.isAfter(dayStart) &&
          b.startTime.isBefore(dayEnd))
      .toList()
    ..sort((a, b) => a.startTime.compareTo(b.startTime));

  final slots = <ScheduleSlot>[];
  var cursor = dayStart;

  for (final b in active) {
    final bStart = b.startTime.isBefore(dayStart) ? dayStart : b.startTime;
    final bEnd = b.endTime.isAfter(dayEnd) ? dayEnd : b.endTime;
    if (bStart.isAfter(cursor)) {
      _addFreeSlots(slots, cursor, bStart, now);
    }
    if (bEnd.isAfter(cursor)) {
      final isOwn = currentUserId != null && b.userId == currentUserId;
      slots.add(ScheduleSlot(
        start: bStart.isBefore(cursor) ? cursor : bStart,
        end: bEnd,
        isBooked: true,
        isOwn: isOwn,
        isPast: !bEnd.isAfter(now),
        title: isOwn ? b.title : null,
      ));
      cursor = bEnd;
    }
  }

  if (cursor.isBefore(dayEnd)) {
    _addFreeSlots(slots, cursor, dayEnd, now);
  }

  return slots;
}

void _addFreeSlots(
  List<ScheduleSlot> slots,
  DateTime start,
  DateTime end,
  DateTime now,
) {
  if (!end.isAfter(now)) {
    slots.add(ScheduleSlot(
      start: start,
      end: end,
      isBooked: false,
      isOwn: false,
      isPast: true,
    ));
    return;
  }
  if (!start.isBefore(now)) {
    slots.add(ScheduleSlot(
      start: start,
      end: end,
      isBooked: false,
      isOwn: false,
      isPast: false,
    ));
    return;
  }
  // Split at the next 15-minute boundary >= now so past time is not tappable.
  final split = _ceilToQuarterHour(now);
  if (split.isAfter(start) && split.isBefore(end)) {
    slots.add(ScheduleSlot(
      start: start,
      end: split,
      isBooked: false,
      isOwn: false,
      isPast: true,
    ));
    slots.add(ScheduleSlot(
      start: split,
      end: end,
      isBooked: false,
      isOwn: false,
      isPast: false,
    ));
  } else if (!split.isBefore(end)) {
    slots.add(ScheduleSlot(
      start: start,
      end: end,
      isBooked: false,
      isOwn: false,
      isPast: true,
    ));
  } else {
    slots.add(ScheduleSlot(
      start: start,
      end: end,
      isBooked: false,
      isOwn: false,
      isPast: false,
    ));
  }
}

DateTime _ceilToQuarterHour(DateTime dt) {
  final utc = dt.toUtc();
  final remainder = utc.minute % 15;
  final base = DateTime.utc(utc.year, utc.month, utc.day, utc.hour, utc.minute);
  // Every site offset in use is a multiple of 15 minutes, so UTC quarter-hour
  // boundaries align with site-local quarter-hour boundaries.
  if (remainder == 0 && utc.second == 0 && utc.millisecond == 0) return base;
  return base.add(Duration(minutes: 15 - remainder));
}

/// Day selector + vertical quarter-hour timeline for a single room.
class DaySchedule extends StatelessWidget {
  const DaySchedule({
    super.key,
    required this.selectedDay,
    required this.onSelectDay,
    required this.bookings,
    required this.settings,
    required this.now,
    required this.onBookSlot,
    this.currentUserId,
    this.hasSyncedOnce = true,
    this.onRetry,
    this.horizonDays = 30,
  });

  final DateTime selectedDay;
  final ValueChanged<DateTime> onSelectDay;
  final List<Booking> bookings;
  final AppSettings settings;
  final DateTime now;
  final void Function(DateTime day, DateTime start) onBookSlot;
  final String? currentUserId;
  final bool hasSyncedOnce;
  final VoidCallback? onRetry;
  final int horizonDays;

  @override
  Widget build(BuildContext context) {
    final today = siteDate(now, settings);
    final horizon = horizonDays < 0 ? 0 : horizonDays;
    final days = List<DateTime>.generate(
      horizon + 1,
      (i) => today.add(Duration(days: i)),
    );

    final slots = buildDayScheduleSlots(
      day: selectedDay,
      bookings: bookings,
      settings: settings,
      now: now,
      currentUserId: currentUserId,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: days.length,
            separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.xs),
            itemBuilder: (context, index) {
              final day = days[index];
              final isSelected = day.year == selectedDay.year &&
                  day.month == selectedDay.month &&
                  day.day == selectedDay.day;
              final label = index == 0 ? 'Today' : formatDay(day, now: today);
              return ChoiceChip(
                label: Text(label),
                selected: isSelected,
                onSelected: (_) => onSelectDay(day),
              );
            },
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (!hasSyncedOnce)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Column(
              children: [
                Text(
                  'Connect to see this day',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                  textAlign: TextAlign.center,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    onPressed: onRetry,
                    child: const Text('Retry'),
                  ),
                ],
              ],
            ),
          )
        else if (slots.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              'No business hours configured for this day.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final slot in slots) ...[
                _SlotBlock(
                  slot: slot,
                  settings: settings,
                  onTap: (!slot.isBooked && !slot.isPast)
                      ? () => onBookSlot(selectedDay, slot.start)
                      : null,
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
            ],
          ),
      ],
    );
  }
}

class _SlotBlock extends StatelessWidget {
  const _SlotBlock({
    required this.slot,
    required this.settings,
    this.onTap,
  });

  final ScheduleSlot slot;
  final AppSettings settings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final startStr =
        formatTimeNbsp(context, toSiteWallTime(slot.start, settings));
    final endStr = formatTimeNbsp(context, toSiteWallTime(slot.end, settings));
    final minutes = slot.end.difference(slot.start).inMinutes;
    // Scale height gently with duration (quarter-hour steps), minimum 48 dp.
    final height = (minutes / 15 * 16.0).clamp(48.0, 192.0);
    final freeHeight = (minutes / 15 * 16.0).clamp(48.0, 96.0);

    if (slot.isBooked) {
      final bg = slot.isOwn
          ? colorScheme.primaryContainer
          : colorScheme.surfaceContainerHighest;
      final fg = slot.isOwn
          ? colorScheme.onPrimaryContainer
          : colorScheme.onSurfaceVariant;
      final label = slot.isOwn && (slot.title?.isNotEmpty ?? false)
          ? slot.title!
          : 'Booked';

      return Semantics(
        label: '$label, $startStr to $endStr',
        child: Container(
          constraints: BoxConstraints(minHeight: height),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: fg,
                    fontWeight: slot.isOwn ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '$startStr – $endStr',
                style: theme.textTheme.bodySmall?.copyWith(color: fg),
              ),
            ],
          ),
        ),
      );
    }

    if (slot.isPast) {
      return Semantics(
        label: 'Past, $startStr to $endStr',
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Past',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '$startStr – $endStr',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: Size(double.infinity, freeHeight),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text('Free, $startStr to $endStr'),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            'Book',
            style: theme.textTheme.labelLarge?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
