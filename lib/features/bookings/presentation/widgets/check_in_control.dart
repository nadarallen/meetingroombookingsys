import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart' as db;
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/utils/formatters.dart';
import '../../../auth/presentation/viewmodels/auth_view_model.dart';
import '../viewmodels/booking_view_model.dart';

/// Check-in button or status for a confirmed booking in `auto_confirm_checkin`.
class CheckInControl extends StatefulWidget {
  const CheckInControl({
    super.key,
    required this.booking,
    this.clock = DateTime.now,
  });

  final db.Booking booking;
  final DateTime Function() clock;

  @override
  State<CheckInControl> createState() => _CheckInControlState();
}

class _CheckInControlState extends State<CheckInControl> {
  bool _busy = false;
  bool _checkedIn = false;
  String? _error;

  AppSettings _readSettings(BuildContext context) {
    return context.read<DatabaseSyncManager?>()?.appSettings ??
        AppSettings.defaults();
  }

  String? _readUid(BuildContext context) {
    return context.watch<AuthViewModel?>()?.user?.uid;
  }

  Future<void> _handleCheckIn() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final vm = context.read<BookingViewModel>();
    final ok = await vm.checkIn(widget.booking.id, now: widget.clock());
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _checkedIn = true;
      } else {
        _error = vm.error ?? 'Unable to check in.';
        vm.clearError();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final uid = _readUid(context);
    final settings = _readSettings(context);
    final booking = widget.booking;

    if (uid == null ||
        booking.userId != uid ||
        booking.status != db.BookingStatus.confirmed ||
        settings.confirmationMode != ConfirmationMode.autoConfirmCheckIn) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    if (booking.checkedIn == true || _checkedIn) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Flexible(
            child: Text(
              'Checked in',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ],
      );
    }

    final now = widget.clock();
    final windowStart = booking.startTime.subtract(const Duration(minutes: 15));
    final rawEnd =
        booking.startTime.add(Duration(minutes: settings.checkInWindowMinutes));
    final windowEnd =
        rawEnd.isAfter(booking.endTime) ? booking.endTime : rawEnd;

    if (now.isBefore(windowStart)) {
      final opensAt = formatTime(context, windowStart, settings: settings);
      return Text(
        'Check-in opens at $opensAt',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    if (now.isAfter(windowEnd)) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: 'Check in to booking',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _handleCheckIn,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: 'Checking in',
                      ),
                    )
                  : const Icon(Icons.login),
              label: const Text('Check in'),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ],
      ],
    );
  }
}
