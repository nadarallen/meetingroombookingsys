import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../../features/auth/presentation/viewmodels/auth_view_model.dart';
import 'database_sync_manager.dart';
import 'models/booking.dart';

typedef SyncTimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

/// Orchestrates offline-first sync on sign-in, app resume, backoff retries,
/// and local data cleanup on logout.
class SyncCoordinator with WidgetsBindingObserver {
  SyncCoordinator({
    required DatabaseSyncManager syncManager,
    AuthViewModel? authViewModel,
    Duration initialBackoff = const Duration(seconds: 5),
    Duration maxBackoff = const Duration(minutes: 5),
    SyncTimerFactory? timerFactory,
    bool observeLifecycle = true,
  })  : _syncManager = syncManager,
        _authViewModel = authViewModel,
        _initialBackoff = initialBackoff,
        _maxBackoff = maxBackoff,
        _timerFactory = timerFactory ?? Timer.new,
        _observeLifecycle = observeLifecycle;

  final DatabaseSyncManager _syncManager;
  final AuthViewModel? _authViewModel;
  final Duration _initialBackoff;
  final Duration _maxBackoff;
  final SyncTimerFactory _timerFactory;
  final bool _observeLifecycle;

  Timer? _backoffTimer;
  Future<void>? _inFlight;
  int _backoffStep = 0;
  bool _started = false;
  bool _wasAuthenticated = false;
  bool _disposed = false;

  int get backoffStep => _backoffStep;
  bool get hasPendingTimer => _backoffTimer?.isActive ?? false;
  Future<void> get idle => _inFlight ?? Future<void>.value();

  /// Attaches lifecycle and auth observers and triggers initial sync if signed in.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    if (_observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
    }
    final auth = _authViewModel;
    if (auth != null) {
      _wasAuthenticated = auth.isAuthenticated;
      auth.addListener(_onAuthChanged);
      if (_wasAuthenticated) {
        unawaited(triggerSync());
      }
    }
  }

  void _onAuthChanged() {
    if (_disposed) return;
    final auth = _authViewModel;
    if (auth == null) return;
    final isAuth = auth.isAuthenticated;
    if (!_wasAuthenticated && isAuth) {
      _wasAuthenticated = true;
      unawaited(triggerSync());
    } else if (_wasAuthenticated && !isAuth) {
      _wasAuthenticated = false;
      unawaited(handleLogout());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.resumed) {
      final auth = _authViewModel;
      if (auth == null || auth.isAuthenticated) {
        unawaited(triggerSync());
      }
    }
  }

  /// Runs push-before-pull sync and schedules backoff if pending rows remain.
  Future<void> triggerSync() {
    if (_disposed) return Future<void>.value();
    final existing = _inFlight;
    if (existing != null) return existing;

    final future = _runSync().whenComplete(() {
      _inFlight = null;
    });
    _inFlight = future;
    return future;
  }

  Future<void> _runSync() async {
    _cancelTimer();
    var pullFailed = false;
    try {
      if (!_syncManager.isInitialized) {
        await _syncManager.initialize();
      } else {
        await _syncManager.pushPendingChanges();
        await _syncManager.syncFromCloud();
      }
      final uid = _authViewModel?.user?.uid;
      if (uid != null) {
        await _syncManager.reconcileBookingLifecycles(userId: uid);
      }
    } catch (_) {
      pullFailed = true;
    }

    if (_disposed) return;

    final pending = await _syncManager.localDatabase.getPendingBookings();
    final hasRetryable = pending.any(
      (b) =>
          b.syncStatus == SyncStatus.pendingUp ||
          b.syncStatus == SyncStatus.pendingDelete,
    );

    if (hasRetryable || pullFailed) {
      _scheduleBackoff();
    } else {
      _backoffStep = 0;
    }
  }

  /// Schedules a retry timer using exponential backoff if none is active.
  void scheduleRetry() {
    if (_disposed || hasPendingTimer) return;
    _scheduleBackoff();
  }

  void _scheduleBackoff() {
    _cancelTimer();
    final multiplier = 1 << min(_backoffStep, 10);
    final rawMs = _initialBackoff.inMilliseconds * multiplier;
    final delay = Duration(
      milliseconds: min(rawMs, _maxBackoff.inMilliseconds),
    );
    _backoffStep += 1;
    _backoffTimer = _timerFactory(delay, () {
      if (!_disposed) {
        unawaited(triggerSync());
      }
    });
  }

  /// Cancels retries and clears all cached local data on logout.
  Future<void> handleLogout() async {
    _cancelTimer();
    _backoffStep = 0;
    await _syncManager.clearLocalData();
  }

  void _cancelTimer() {
    _backoffTimer?.cancel();
    _backoffTimer = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelTimer();
    if (_started && _observeLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _authViewModel?.removeListener(_onAuthChanged);
  }
}
