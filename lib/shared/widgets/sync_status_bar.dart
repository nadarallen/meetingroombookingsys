import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/database/local_database.dart';
import '../../core/database/sync_coordinator.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/formatters.dart';

/// Quiet status line shown above pages when offline or when bookings wait to sync.
class SyncStatusBar extends StatefulWidget {
  const SyncStatusBar({
    super.key,
    this.isOffline,
    this.lastSuccessAt,
    this.pendingCount,
    this.onRetry,
  });

  final bool? isOffline;
  final DateTime? lastSuccessAt;
  final int? pendingCount;
  final VoidCallback? onRetry;

  @override
  State<SyncStatusBar> createState() => _SyncStatusBarState();
}

class _SyncStatusBarState extends State<SyncStatusBar> {
  int _dbPendingCount = 0;
  SyncCoordinator? _lastCoordinator;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final coordinator = context.watch<SyncCoordinator?>();
    if (widget.pendingCount == null &&
        (coordinator != _lastCoordinator || coordinator != null)) {
      _lastCoordinator = coordinator;
      unawaited(_refreshPendingCount());
    }
  }

  Future<void> _refreshPendingCount() async {
    final db = context.read<LocalDatabase?>();
    if (db == null) return;
    final pending = await db.getPendingBookings();
    if (!mounted) return;
    if (pending.length != _dbPendingCount) {
      setState(() => _dbPendingCount = pending.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    final coordinator = context.watch<SyncCoordinator?>();
    final isOffline =
        widget.isOffline ?? (coordinator?.lastErrorWasConnection ?? false);
    final lastSuccessAt = widget.lastSuccessAt ?? coordinator?.lastSuccessAt;
    final pendingCount = widget.pendingCount ?? _dbPendingCount;

    String? message;
    bool showRetry = false;
    if (isOffline) {
      message = lastSuccessAt != null
          ? 'Offline. Showing bookings from ${formatTime(context, lastSuccessAt)}.'
          : 'Offline.';
    } else if (pendingCount > 0) {
      message = pendingCount == 1
          ? '1 booking is waiting to be sent.'
          : '$pendingCount bookings are waiting to be sent.';
      showRetry = true;
    }

    final statusColors = Theme.of(context).extension<AppStatusColors>();
    final bg = statusColors?.waiting ??
        Theme.of(context).colorScheme.surfaceContainerHighest;
    final fg =
        statusColors?.onWaiting ?? Theme.of(context).colorScheme.onSurface;

    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.topCenter,
      child: message == null
          ? const SizedBox.shrink()
          : Semantics(
              liveRegion: true,
              child: Material(
                color: bg,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isOffline ? Icons.cloud_off : Icons.sync_problem,
                        size: 18,
                        color: fg,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          message,
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: fg,
                                  ),
                        ),
                      ),
                      if (showRetry)
                        TextButton(
                          onPressed: widget.onRetry ??
                              () => unawaited(
                                  coordinator?.triggerSync() ?? Future.value()),
                          style: TextButton.styleFrom(
                            foregroundColor: fg,
                            minimumSize: const Size(48, 48),
                          ),
                          child: const Text('Try again'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
