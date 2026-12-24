import 'package:flutter/material.dart';

import '../../core/database/models/booking.dart';
import '../../core/theme/app_tokens.dart';

enum StatusTone { good, waiting, bad, neutral }

/// Status shown as icon and label, so colour is never the only signal.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.icon,
    required this.label,
    this.tone = StatusTone.neutral,
  });

  factory StatusBadge.booking(Booking booking, {Key? key}) {
    StatusBadge badge(IconData icon, String label, StatusTone tone) =>
        StatusBadge(key: key, icon: icon, label: label, tone: tone);

    if (booking.syncStatus == SyncStatus.failed) {
      return badge(Icons.error_outline, 'Not booked', StatusTone.bad);
    }
    if (booking.syncStatus == SyncStatus.pendingUp) {
      return badge(Icons.cloud_upload, 'Waiting to sync', StatusTone.waiting);
    }
    return switch (booking.status) {
      BookingStatus.pending =>
        badge(Icons.schedule, 'Pending', StatusTone.waiting),
      BookingStatus.confirmed =>
        badge(Icons.check_circle, 'Confirmed', StatusTone.good),
      BookingStatus.completed =>
        badge(Icons.task_alt, 'Completed', StatusTone.neutral),
      BookingStatus.rejected => badge(Icons.block, 'Rejected', StatusTone.bad),
      BookingStatus.cancelled =>
        badge(Icons.block, 'Cancelled', StatusTone.neutral),
      BookingStatus.noShow =>
        badge(Icons.person_off, 'No show', StatusTone.neutral),
    };
  }

  final IconData icon;
  final String label;
  final StatusTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = theme.extension<AppStatusColors>() ??
        (theme.brightness == Brightness.light
            ? AppStatusColors.light
            : AppStatusColors.dark);
    final (background, foreground) = switch (tone) {
      StatusTone.good => (status.good, status.onGood),
      StatusTone.waiting => (status.waiting, status.onWaiting),
      StatusTone.bad => (scheme.errorContainer, scheme.onErrorContainer),
      StatusTone.neutral => (
          scheme.surfaceContainerHighest,
          scheme.onSurfaceVariant,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppSpacing.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}
