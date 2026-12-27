import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import 'sync_coordinator.dart';

/// Connects a [StatefulWidget] screen or tab to [SyncCoordinator]:
/// - Calls `refresh()` on open (respecting the 30-second cooldown).
/// - Reloads local data via [onSyncCompleted] when a sync finishes with new data.
/// - Provides [pullToRefresh] for `RefreshIndicator(onRefresh: pullToRefresh)`.
mixin SyncRefreshMixin<T extends StatefulWidget> on State<T> {
  SyncCoordinator? _syncCoordinator;
  DateTime? _lastSeenSyncAt;
  bool _wasSyncing = false;

  /// Reloads local data from the database without triggering another network sync.
  Future<void> onSyncCompleted();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncCoordinator = context.read<SyncCoordinator?>();
      _lastSeenSyncAt = _syncCoordinator?.lastSuccessAt;
      _wasSyncing = _syncCoordinator?.isSyncing ?? false;
      _syncCoordinator?.addListener(_handleSyncChanged);
      unawaited(_syncCoordinator?.refresh());
    });
  }

  void _handleSyncChanged() {
    if (!mounted) return;
    final coordinator = _syncCoordinator;
    if (coordinator == null) return;
    final isSyncing = coordinator.isSyncing;
    final lastSuccess = coordinator.lastSuccessAt;
    if (_wasSyncing && !isSyncing && lastSuccess != _lastSeenSyncAt) {
      _lastSeenSyncAt = lastSuccess;
      unawaited(onSyncCompleted());
    }
    _wasSyncing = isSyncing;
  }

  /// Forces a sync and reloads local data when it finishes (even if it fails).
  Future<void> pullToRefresh() async {
    final coordinator = _syncCoordinator ?? context.read<SyncCoordinator?>();
    if (coordinator != null) {
      await coordinator.refresh(force: true);
    }
    if (mounted) {
      await onSyncCompleted();
    }
  }

  @override
  void dispose() {
    _syncCoordinator?.removeListener(_handleSyncChanged);
    super.dispose();
  }
}
