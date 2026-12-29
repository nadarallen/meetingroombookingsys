import 'package:flutter/material.dart';

import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/room_availability.dart';
import '../../../../core/utils/site_time.dart';
import '../../../../shared/widgets/day_bar.dart';
import '../../../../shared/widgets/day_bar_geometry.dart';
import '../../../../shared/widgets/time_format.dart';

/// Compact room row showing name, capacity/location, live availability, and today's [DayBar].
class RoomListTile extends StatelessWidget {
  const RoomListTile({
    super.key,
    required this.room,
    required this.availability,
    required this.bookings,
    required this.settings,
    required this.now,
    required this.onTap,
    this.currentUserId,
    this.selected = false,
  });

  final Room room;
  final RoomAvailability availability;
  final List<Booking> bookings;
  final AppSettings settings;
  final DateTime now;
  final VoidCallback onTap;
  final String? currentUserId;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasImage = room.imageUrl != null && room.imageUrl!.trim().isNotEmpty;

    final dayStart = startOfSiteDay(
      now,
      settings,
      hour: settings.businessStartHour,
    );
    final dayEnd = startOfSiteDay(
      now,
      settings,
      hour: settings.businessEndHour,
    );

    final activeBookings = bookings.where((b) =>
        b.status != BookingStatus.cancelled &&
        b.status != BookingStatus.rejected &&
        b.status != BookingStatus.noShow &&
        b.syncStatus != SyncStatus.pendingDelete);

    final bookedRanges = <DayBarRange>[];
    final ownRanges = <DayBarRange>[];
    for (final b in activeBookings) {
      final range = DayBarRange(start: b.startTime, end: b.endTime);
      if (currentUserId != null && b.userId == currentUserId) {
        ownRanges.add(range);
      } else {
        bookedRanges.add(range);
      }
    }

    final statusText = _statusText(context, availability);
    final statusIcon = switch (availability.status) {
      RoomAvailabilityStatus.free => Icons.check_circle_outline,
      RoomAvailabilityStatus.busy => Icons.circle,
      RoomAvailabilityStatus.closed => Icons.remove_circle_outline,
    };
    final statusColor = switch (availability.status) {
      RoomAvailabilityStatus.free => colorScheme.primary,
      RoomAvailabilityStatus.busy => colorScheme.error,
      RoomAvailabilityStatus.closed => colorScheme.onSurfaceVariant,
    };
    final statusBadge = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(statusIcon, size: 12, color: statusColor),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            statusText,
            style: theme.textTheme.labelMedium?.copyWith(
              color: statusColor,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );

    return Material(
      color: selected
          ? colorScheme.primaryContainer.withValues(alpha: 0.35)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hasImage) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      room.imageUrl!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: AppSpacing.sm,
                          runSpacing: 2,
                          children: [
                            Text(
                              room.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            statusBadge,
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${room.capacity} people · ${room.location}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: AppSpacing.xs + 2),
                      DayBar(
                        dayStart: dayStart,
                        dayEnd: dayEnd,
                        bookedRanges: bookedRanges,
                        ownRanges: ownRanges,
                        now: now,
                        settings: settings,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _statusText(BuildContext context, RoomAvailability availability) {
    final until = availability.until;
    final untilSite = until == null ? null : toSiteWallTime(until, settings);
    switch (availability.status) {
      case RoomAvailabilityStatus.free:
        if (untilSite != null) {
          return 'Free until ${formatTimeNbsp(context, untilSite)}';
        }
        return 'Free';
      case RoomAvailabilityStatus.busy:
        if (untilSite != null) {
          return 'Busy until ${formatTimeNbsp(context, untilSite)}';
        }
        return 'Busy';
      case RoomAvailabilityStatus.closed:
        if (untilSite != null) {
          return 'Closed until ${formatTimeNbsp(context, untilSite)}';
        }
        return 'Closed';
    }
  }
}
