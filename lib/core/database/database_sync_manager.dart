import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'booking_validator.dart';
import 'firestore_service.dart';
import 'local_database.dart';
import 'models/amenity.dart';
import 'models/app_settings.dart';
import 'models/app_user.dart';
import 'models/booking.dart';
import 'models/room.dart';

class DatabaseSyncManager {
  DatabaseSyncManager({
    required this.localDatabase,
    required this.remoteService,
    DateTime Function() clock = DateTime.now,
  }) : _clock = clock;

  final LocalDatabase localDatabase;
  final FirestoreService remoteService;
  final DateTime Function() _clock;

  StreamSubscription<List<Booking>>? _bookingSubscription;
  StreamSubscription<List<Room>>? _roomSubscription;
  // Null while idle: a completed future keeps delivering on the zone that made
  // it, which stalls awaiters in another zone (widget tests).
  Future<void>? _applyQueue;
  final ValueNotifier<AppSettings> _settings =
      ValueNotifier(AppSettings.defaults());
  bool _initialised = false;
  bool _disposed = false;
  int _sessionId = 0;

  bool get isInitialized => _initialised;
  AppSettings get appSettings => _settings.value;
  ValueListenable<AppSettings> get appSettingsListenable => _settings;
  set _appSettings(AppSettings value) => _settings.value = value;

  Future<void> initialize({bool enableListeners = true}) async {
    if (_initialised) return;
    _disposed = false;
    final session = _sessionId;
    await pushPendingChanges();
    if (_disposed || session != _sessionId) return;
    await syncFromCloud();
    if (_disposed || session != _sessionId) return;
    if (enableListeners) {
      _listenToRemoteChanges(session);
    }
    _initialised = true;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _bookingSubscription?.cancel();
    _bookingSubscription = null;
    await _roomSubscription?.cancel();
    _roomSubscription = null;
    await _applyQueue;
  }

  /// Stops active listeners and wipes all cached local tables (used on logout).
  Future<void> clearLocalData() async {
    _sessionId++;
    await dispose();
    _initialised = false;
    await localDatabase.clear();
  }

  void _listenToRemoteChanges(int session) {
    _bookingSubscription = remoteService.listenToBookings().listen(
          _applyRemoteBookings,
          onError: (Object error) {},
        );

    _roomSubscription = remoteService.listenToRooms().listen(
      (rooms) async {
        if (_disposed || session != _sessionId) return;
        await localDatabase.upsertRooms(rooms);
      },
      onError: (Object error) {},
    );
  }

  Future<void> syncFromCloud() async {
    final session = _sessionId;
    await _tryFetchSettings();
    final rooms = await remoteService.fetchRooms();
    final amenities = await remoteService.fetchAmenities();
    // Firestore rules only let admins list `users`; members keep their cache.
    var users = <AppUser>[];
    try {
      users = await remoteService.fetchUsers();
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
    }
    final bookings = await remoteService.fetchBookings();

    if (_disposed || session != _sessionId) return;
    await localDatabase.upsertRooms(rooms);
    if (_disposed || session != _sessionId) return;
    await localDatabase.upsertAmenities(amenities);
    if (_disposed || session != _sessionId) return;
    await localDatabase.upsertUsers(users);
    if (_disposed || session != _sessionId) return;
    await _applyRemoteBookings(bookings);
  }

  /// Caches cloud bookings without losing unsent local work: a queued delete or
  /// edit wins over the cloud copy, but a cloud cancellation/rejection beats an
  /// edit, and synced rows absent from the cloud are pruned locally.
  Future<void> _applyRemoteBookings(List<Booking> bookings) {
    final previous = _applyQueue;
    final next = previous == null
        ? _mergeRemoteBookings(bookings)
        : previous.then((_) => _mergeRemoteBookings(bookings));
    late final Future<void> settled;
    settled = next.catchError((Object _) {}).whenComplete(() {
      if (identical(_applyQueue, settled)) _applyQueue = null;
    });
    _applyQueue = settled;
    return next;
  }

  Future<void> _mergeRemoteBookings(List<Booking> bookings) async {
    final session = _sessionId;
    if (_disposed) return;
    final unsent = {
      for (final b in await localDatabase.getPendingBookings())
        b.id: b.syncStatus,
    };
    if (_disposed || session != _sessionId) return;
    bool apply(Booking b) {
      final local = unsent[b.id];
      if (local == SyncStatus.pendingDelete) return false;
      return local != SyncStatus.pendingUp ||
          b.status == BookingStatus.cancelled ||
          b.status == BookingStatus.rejected;
    }

    await localDatabase.upsertBookings([
      for (final b in bookings.where(apply))
        b.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
    ]);
    if (_disposed || session != _sessionId) return;
    await localDatabase.deleteSyncedBookingsNotIn({
      for (final b in bookings) b.id,
    });
  }

  Future<void> pushPendingChanges() async {
    final session = _sessionId;
    final pendingBookings = await localDatabase.getPendingBookings();
    if (session != _sessionId) return;
    // Deletes go first so the slots they free don't block queued creates.
    for (final booking in pendingBookings.where((b) =>
        b.syncStatus == SyncStatus.pendingDelete ||
        b.pendingOp == PendingOp.delete)) {
      if (session != _sessionId) return;
      try {
        await remoteService.deleteBooking(booking.id);
        if (session != _sessionId) return;
        await localDatabase.deleteBooking(booking.id);
      } on FirebaseException catch (e) {
        await _recordRetryableError(booking, _safeErrorCode(e),
            session: session);
      } catch (_) {
        await _recordRetryableError(booking, 'sync_error', session: session);
      }
    }

    for (final booking in pendingBookings.where((b) =>
        b.syncStatus == SyncStatus.pendingUp &&
        b.pendingOp != PendingOp.delete)) {
      if (session != _sessionId) return;
      try {
        if (booking.status == BookingStatus.cancelled ||
            booking.status == BookingStatus.noShow ||
            booking.status == BookingStatus.completed) {
          await remoteService.updateBookingStatus(
            booking.id,
            booking.status,
            checkedIn: booking.checkedIn,
            updatedAt: booking.updatedAt,
          );
          if (session != _sessionId) return;
          await localDatabase.markBookingSynced(booking.id);
          continue;
        }
        if (booking.pendingOp == PendingOp.status) {
          await remoteService.updateBookingStatus(
            booking.id,
            booking.status,
            checkedIn: booking.checkedIn,
            updatedAt: booking.updatedAt,
          );
          if (session != _sessionId) return;
          await localDatabase.markBookingSynced(booking.id);
          continue;
        }
        final settings = await _tryFetchSettings();
        if (booking.pendingOp == PendingOp.update) {
          await remoteService.updateBookingWithConflictCheck(
            _accepted(booking, settings),
          );
        } else {
          await remoteService.createBookingWithConflictCheck(
            _accepted(booking, settings),
          );
        }
        await _markAccepted(booking.id, settings, session: session);
      } on BookingCancelledException {
        await _storeCancelled(booking, session: session);
      } on BookingConflictException {
        if (session != _sessionId) return;
        await localDatabase.upsertBooking(
          booking.copyWith(
            syncStatus: SyncStatus.failed,
            syncAttempts: booking.syncAttempts + 1,
            lastSyncError: 'conflict',
          ),
        );
      } on FirebaseException catch (e) {
        if (_isPermanentFirebaseError(e)) {
          if (session != _sessionId) return;
          await localDatabase.upsertBooking(
            booking.copyWith(
              syncStatus: SyncStatus.failed,
              syncAttempts: booking.syncAttempts + 1,
              lastSyncError: _safeErrorCode(e),
            ),
          );
        } else {
          await _recordRetryableError(booking, _safeErrorCode(e),
              session: session);
        }
      } catch (_) {
        await _recordRetryableError(booking, 'sync_error', session: session);
      }
    }
  }

  Future<AppSettings> _tryFetchSettings() async {
    try {
      _appSettings = await remoteService.fetchAppSettings();
    } catch (_) {
      // Offline or unstubbed mock: keep cached/default settings.
    }
    return appSettings;
  }

  Future<void> _recordRetryableError(
    Booking booking,
    String errorCode, {
    int? session,
  }) async {
    if (session != null && session != _sessionId) return;
    await localDatabase.upsertBooking(
      booking.copyWith(
        syncAttempts: booking.syncAttempts + 1,
        lastSyncError: errorCode,
      ),
    );
  }

  bool _isPermanentFirebaseError(FirebaseException e) =>
      e.code == 'permission-denied' || e.code == 'unauthenticated';

  String _safeErrorCode(FirebaseException e) =>
      e.code.isEmpty ? 'firebase_error' : e.code;

  /// The copy sent to the server: confirmation mode decides whether it becomes
  /// `confirmed` immediately or stays `pending` for admin approval.
  Booking _accepted(Booking booking, AppSettings settings) {
    final BookingStatus acceptedStatus;
    if (booking.status == BookingStatus.cancelled ||
        booking.status == BookingStatus.rejected ||
        booking.status == BookingStatus.completed ||
        booking.status == BookingStatus.noShow) {
      acceptedStatus = booking.status;
    } else if (booking.checkedIn == true) {
      acceptedStatus = BookingStatus.confirmed;
    } else if (settings.confirmationMode == ConfirmationMode.approval) {
      acceptedStatus = booking.pendingOp == PendingOp.update
          ? booking.status
          : BookingStatus.pending;
    } else {
      acceptedStatus = BookingStatus.confirmed;
    }
    return booking.copyWith(
      status: acceptedStatus,
      syncStatus: SyncStatus.synced,
      clearPendingOp: true,
      syncAttempts: 0,
      clearLastSyncError: true,
    );
  }

  /// Updates the local row after the server accepted it, unless it was
  /// cancelled or deleted while the request was in flight.
  Future<void> _markAccepted(
    String id,
    AppSettings settings, {
    int? session,
  }) async {
    if (session != null && session != _sessionId) return;
    final current = await _findBookingLocally(id);
    if (session != null && session != _sessionId) return;
    if (current == null ||
        current.status == BookingStatus.cancelled ||
        current.syncStatus == SyncStatus.pendingDelete ||
        current.pendingOp == PendingOp.delete) {
      return;
    }
    await localDatabase.upsertBooking(_accepted(current, settings));
  }

  Future<void> _storeCancelled(Booking booking, {int? session}) async {
    if (session != null && session != _sessionId) return;
    await localDatabase.upsertBooking(
      booking.copyWith(
        status: BookingStatus.cancelled,
        syncStatus: SyncStatus.synced,
        clearPendingOp: true,
        syncAttempts: 0,
        clearLastSyncError: true,
      ),
    );
  }

  Future<void> upsertRoom(Room room) async {
    await localDatabase.upsertRoom(room);

    try {
      await remoteService.upsertRoom(room);
    } catch (_) {
      // Room remains cached locally until connectivity returns.
    }
  }

  Future<void> deleteRoom(String roomId) async {
    try {
      await remoteService.deleteRoom(roomId);
    } on FirebaseException {
      rethrow;
    }
    await localDatabase.deleteBookingsForRoom(roomId);
    await localDatabase.deleteRoom(roomId);
  }

  Future<void> upsertAmenity(Amenity amenity) async {
    await localDatabase.upsertAmenity(amenity);
    await remoteService.upsertAmenity(amenity);
  }

  Future<void> upsertUser(AppUser user) async {
    await localDatabase.upsertUser(user);
    await remoteService.upsertUser(user);
  }

  Future<void> updateAppSettings(AppSettings settings) async {
    await remoteService.upsertAppSettings(settings);
    _appSettings = settings;
  }

  Future<void> updateUserRole(String userId, String role) async {
    await remoteService.updateUserRole(userId, role);
    final existing = await localDatabase.getUserById(userId);
    if (existing != null) {
      await localDatabase.upsertUser(
        existing.copyWith(
          role: role,
          isAdmin: role == 'admin',
          updatedAt: DateTime.now(),
        ),
      );
    }
  }

  Future<void> updateUserActive(String userId, bool isActive) async {
    await remoteService.updateUserActive(userId, isActive);
    final existing = await localDatabase.getUserById(userId);
    if (existing != null) {
      await localDatabase.upsertUser(
        existing.copyWith(
          isActive: isActive,
          updatedAt: DateTime.now(),
        ),
      );
    }
  }

  Future<void> createBooking(Booking booking) async {
    final validationError = BookingValidator.validate(
      start: booking.startTime,
      end: booking.endTime,
      settings: appSettings,
      now: _clock(),
    );
    if (validationError != null) {
      throw BookingValidationException(validationError);
    }

    final hasLocalConflict = await localDatabase.hasBookingConflict(booking);
    if (hasLocalConflict) {
      throw BookingConflictException(
          'Room already booked for the selected slot.');
    }

    final pending = booking.copyWith(
      syncStatus: SyncStatus.pendingUp,
      pendingOp: PendingOp.create,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );

    await localDatabase.upsertBooking(pending);

    try {
      final settings = await _tryFetchSettings();
      await remoteService.createBookingWithConflictCheck(
        _accepted(pending, settings),
      );
      await _markAccepted(pending.id, settings);
    } on BookingConflictException {
      await localDatabase.upsertBooking(
        pending.copyWith(
          syncStatus: SyncStatus.failed,
          syncAttempts: 1,
          lastSyncError: 'conflict',
        ),
      );
      rethrow;
    } on FirebaseException catch (e) {
      if (_isPermanentFirebaseError(e)) {
        await localDatabase.deleteBooking(pending.id);
      } else {
        await _recordRetryableError(pending, _safeErrorCode(e));
      }
      rethrow;
    }
  }

  Future<void> updateBooking(Booking booking) async {
    final existing = await _findBookingLocally(booking.id);
    if (existing?.status == BookingStatus.cancelled) {
      throw BookingCancelledException();
    }

    final timesChanged = existing == null ||
        booking.startTime != existing.startTime ||
        booking.endTime != existing.endTime;
    if (timesChanged) {
      final validationError = BookingValidator.validate(
        start: booking.startTime,
        end: booking.endTime,
        settings: appSettings,
        now: _clock(),
        allowPastStart: booking.startTime == existing?.startTime,
      );
      if (validationError != null) {
        throw BookingValidationException(validationError);
      }
    }

    final hasLocalConflict = await localDatabase.hasBookingConflict(booking,
        excludeBookingId: booking.id);
    if (hasLocalConflict) {
      throw BookingConflictException(
          'Room already booked for the selected slot.');
    }

    final nextOp = existing?.pendingOp == PendingOp.create
        ? PendingOp.create
        : PendingOp.update;

    final moved = existing == null ||
        booking.roomId != existing.roomId ||
        booking.startTime != existing.startTime ||
        booking.endTime != existing.endTime;

    final BookingStatus pendingStatus;
    if (booking.status == BookingStatus.cancelled ||
        booking.status == BookingStatus.rejected ||
        booking.status == BookingStatus.completed ||
        booking.status == BookingStatus.noShow) {
      pendingStatus = booking.status;
    } else if (booking.checkedIn == true) {
      pendingStatus = BookingStatus.confirmed;
    } else if (existing?.status == BookingStatus.confirmed && !moved) {
      pendingStatus = BookingStatus.confirmed;
    } else {
      pendingStatus = BookingStatus.pending;
    }

    // Unsent edits are unconfirmed until the server accepts them, except
    // non-moving edits on an already-confirmed booking.
    final pending = booking.copyWith(
      status: pendingStatus,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: nextOp,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );

    await localDatabase.upsertBooking(pending);

    try {
      final settings = await _tryFetchSettings();
      await remoteService.updateBookingWithConflictCheck(
        _accepted(pending, settings),
      );
      await _markAccepted(pending.id, settings);
    } on BookingCancelledException {
      await _storeCancelled(existing ?? pending);
      rethrow;
    } on BookingConflictException {
      await localDatabase.upsertBooking(
        pending.copyWith(
          syncStatus: SyncStatus.failed,
          syncAttempts: 1,
          lastSyncError: 'conflict',
        ),
      );
      rethrow;
    } on FirebaseException catch (e) {
      await _recordRetryableError(pending, _safeErrorCode(e));
      rethrow;
    }
  }

  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status,
  ) async {
    final booking = await _findBookingLocally(bookingId);
    if (booking == null) return;
    final isTerminal = booking.status == BookingStatus.cancelled ||
        booking.status == BookingStatus.rejected ||
        booking.status == BookingStatus.completed ||
        booking.status == BookingStatus.noShow;
    if (isTerminal && status != booking.status) {
      return;
    }

    final nextOp =
        _keepsQueuedOp(booking) ? booking.pendingOp : PendingOp.status;

    final updatedBooking = booking.copyWith(
      status: status,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: nextOp,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );
    await localDatabase.upsertBooking(updatedBooking);
    // The queued create or move carries this status when it is pushed.
    if (_keepsQueuedOp(booking) && status == BookingStatus.confirmed) return;

    try {
      await remoteService.updateBookingStatus(bookingId, status);
      await localDatabase.markBookingSynced(bookingId);
    } on FirebaseException catch (e) {
      await _recordRetryableError(updatedBooking, _safeErrorCode(e));
      rethrow;
    }
  }

  /// Whether an unsent create or move must survive a status change.
  bool _keepsQueuedOp(Booking booking) =>
      booking.pendingOp == PendingOp.create ||
      booking.pendingOp == PendingOp.update;

  /// Marks a confirmed booking as checked in locally and remotely.
  Future<void> checkInBooking(String bookingId, {DateTime? now}) async {
    final booking = await _findBookingLocally(bookingId);
    if (booking == null || booking.status != BookingStatus.confirmed) return;

    final ts = now ?? DateTime.now();
    final updated = booking.copyWith(
      checkedIn: true,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: _keepsQueuedOp(booking) ? booking.pendingOp : PendingOp.status,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: ts,
    );
    await localDatabase.upsertBooking(updated);
    // The queued create or move carries the check-in when it is pushed.
    if (_keepsQueuedOp(booking)) return;

    try {
      await remoteService.checkInBooking(bookingId, updatedAt: ts);
      await localDatabase.markBookingSynced(bookingId);
    } on FirebaseException catch (e) {
      await _recordRetryableError(updated, _safeErrorCode(e));
      rethrow;
    }
  }

  /// Transitions confirmed bookings whose check-in window elapsed (`noShow`) or
  /// whose end time has passed (`completed`), releasing their slots.
  Future<void> reconcileBookingLifecycles({
    String? userId,
    DateTime? now,
  }) async {
    final clock = now ?? DateTime.now();
    final settings = await _tryFetchSettings();
    final bookings = await localDatabase.getBookings(userId: userId);

    for (final booking in bookings) {
      if (booking.status != BookingStatus.confirmed) continue;
      if (settings.confirmationMode == ConfirmationMode.autoConfirmCheckIn &&
          booking.checkedIn != true) {
        final cutoff = booking.startTime
            .add(Duration(minutes: settings.checkInWindowMinutes));
        if (clock.isAfter(cutoff)) {
          try {
            await updateBookingStatus(booking.id, BookingStatus.noShow);
          } catch (_) {
            // Keep pending status locally if offline; retry on next sync.
          }
          continue;
        }
      }
      if (!clock.isBefore(booking.endTime)) {
        try {
          await updateBookingStatus(booking.id, BookingStatus.completed);
        } catch (_) {
          // Keep pending status locally if offline; retry on next sync.
        }
      }
    }
  }

  Future<void> deleteBooking(String id) async {
    final booking = await _findBookingLocally(id);
    if (booking == null) return;

    // Queue the tombstone first so an interrupted delete is retried.
    final tombstone = booking.copyWith(
      syncStatus: SyncStatus.pendingDelete,
      pendingOp: PendingOp.delete,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );
    await localDatabase.upsertBooking(tombstone);
    try {
      await remoteService.deleteBooking(id);
      await localDatabase.deleteBooking(id);
    } on FirebaseException catch (e) {
      await _recordRetryableError(tombstone, _safeErrorCode(e));
      rethrow;
    }
  }

  Future<Booking?> _findBookingLocally(String id) async {
    return await localDatabase.getBookingById(id);
  }
}
