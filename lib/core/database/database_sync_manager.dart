import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'firestore_service.dart';
import 'local_database.dart';
import 'models/amenity.dart';
import 'models/app_user.dart';
import 'models/booking.dart';
import 'models/room.dart';

class DatabaseSyncManager {
  DatabaseSyncManager({
    required this.localDatabase,
    required this.remoteService,
  });

  final LocalDatabase localDatabase;
  final FirestoreService remoteService;

  StreamSubscription<List<Booking>>? _bookingSubscription;
  StreamSubscription<List<Room>>? _roomSubscription;
  Future<void> _applyQueue = Future<void>.value();
  bool _initialised = false;
  bool _disposed = false;

  bool get isInitialized => _initialised;

  Future<void> initialize({bool enableListeners = true}) async {
    if (_initialised) return;
    _disposed = false;
    await pushPendingChanges();
    await syncFromCloud();
    if (enableListeners) {
      _listenToRemoteChanges();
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
    await dispose();
    _initialised = false;
    await localDatabase.clear();
  }

  void _listenToRemoteChanges() {
    _bookingSubscription = remoteService.listenToBookings().listen(
          _applyRemoteBookings,
          onError: (Object error) {},
        );

    _roomSubscription = remoteService.listenToRooms().listen(
      (rooms) async {
        await localDatabase.upsertRooms(rooms);
      },
      onError: (Object error) {},
    );
  }

  Future<void> syncFromCloud() async {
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

    await localDatabase.upsertRooms(rooms);
    await localDatabase.upsertAmenities(amenities);
    await localDatabase.upsertUsers(users);
    await _applyRemoteBookings(bookings);
  }

  /// Caches cloud bookings without losing unsent local work: a queued delete or
  /// edit wins over the cloud copy, but a cloud cancellation/rejection beats an
  /// edit, and synced rows absent from the cloud are pruned locally.
  Future<void> _applyRemoteBookings(List<Booking> bookings) {
    final next = _applyQueue.then((_) => _mergeRemoteBookings(bookings));
    _applyQueue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _mergeRemoteBookings(List<Booking> bookings) async {
    if (_disposed) return;
    final unsent = {
      for (final b in await localDatabase.getPendingBookings())
        b.id: b.syncStatus,
    };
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
    await localDatabase.deleteSyncedBookingsNotIn({
      for (final b in bookings) b.id,
    });
  }

  Future<void> pushPendingChanges() async {
    final pendingBookings = await localDatabase.getPendingBookings();
    // Deletes go first so the slots they free don't block queued creates.
    for (final booking in pendingBookings.where((b) =>
        b.syncStatus == SyncStatus.pendingDelete ||
        b.pendingOp == PendingOp.delete)) {
      try {
        await remoteService.deleteBooking(booking.id);
        await localDatabase.deleteBooking(booking.id);
      } on FirebaseException catch (e) {
        await _recordRetryableError(booking, _safeErrorCode(e));
      } catch (_) {
        await _recordRetryableError(booking, 'sync_error');
      }
    }

    for (final booking in pendingBookings.where((b) =>
        b.syncStatus == SyncStatus.pendingUp &&
        b.pendingOp != PendingOp.delete)) {
      try {
        if (booking.status == BookingStatus.cancelled) {
          // A cancellation frees a slot, so it needs no conflict check.
          await remoteService.upsertBooking(
            booking.copyWith(
              syncStatus: SyncStatus.synced,
              clearPendingOp: true,
              syncAttempts: 0,
              clearLastSyncError: true,
            ),
          );
          await localDatabase.markBookingSynced(booking.id);
          continue;
        }
        if (booking.pendingOp == PendingOp.status) {
          await remoteService.updateBookingStatus(
            booking.id,
            booking.status,
            updatedAt: booking.updatedAt,
          );
          await localDatabase.markBookingSynced(booking.id);
          continue;
        }
        if (booking.pendingOp == PendingOp.update) {
          await remoteService.updateBookingWithConflictCheck(
            _accepted(booking),
          );
        } else {
          await remoteService.createBookingWithConflictCheck(
            _accepted(booking),
          );
        }
        await _markAccepted(booking.id);
      } on BookingCancelledException {
        await _storeCancelled(booking);
      } on BookingConflictException {
        await localDatabase.upsertBooking(
          booking.copyWith(
            syncStatus: SyncStatus.failed,
            syncAttempts: booking.syncAttempts + 1,
            lastSyncError: 'conflict',
          ),
        );
      } on FirebaseException catch (e) {
        if (_isPermanentFirebaseError(e)) {
          await localDatabase.upsertBooking(
            booking.copyWith(
              syncStatus: SyncStatus.failed,
              syncAttempts: booking.syncAttempts + 1,
              lastSyncError: _safeErrorCode(e),
            ),
          );
        } else {
          await _recordRetryableError(booking, _safeErrorCode(e));
        }
      } catch (_) {
        await _recordRetryableError(booking, 'sync_error');
      }
    }
  }

  Future<void> _recordRetryableError(Booking booking, String errorCode) async {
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

  /// The copy sent to the server: once stored there, a booking is confirmed.
  Booking _accepted(Booking booking) => booking.copyWith(
        status: booking.status == BookingStatus.cancelled
            ? BookingStatus.cancelled
            : BookingStatus.confirmed,
        syncStatus: SyncStatus.synced,
        clearPendingOp: true,
        syncAttempts: 0,
        clearLastSyncError: true,
      );

  /// Confirms the local row after the server accepted it, unless it was
  /// cancelled or deleted while the request was in flight.
  Future<void> _markAccepted(String id) async {
    final current = await _findBookingLocally(id);
    if (current == null ||
        current.status == BookingStatus.cancelled ||
        current.syncStatus == SyncStatus.pendingDelete ||
        current.pendingOp == PendingOp.delete) {
      return;
    }
    await localDatabase.upsertBooking(_accepted(current));
  }

  Future<void> _storeCancelled(Booking booking) async {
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

  Future<void> createBooking(Booking booking) async {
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
      await remoteService.createBookingWithConflictCheck(_accepted(pending));
      await _markAccepted(pending.id);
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

    final hasLocalConflict = await localDatabase.hasBookingConflict(booking,
        excludeBookingId: booking.id);
    if (hasLocalConflict) {
      throw BookingConflictException(
          'Room already booked for the selected slot.');
    }

    final nextOp = existing?.pendingOp == PendingOp.create
        ? PendingOp.create
        : PendingOp.update;

    // Unsent edits are unconfirmed until the server accepts them.
    final pending = booking.copyWith(
      status: booking.status == BookingStatus.cancelled
          ? BookingStatus.cancelled
          : BookingStatus.pending,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: nextOp,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );

    await localDatabase.upsertBooking(pending);

    try {
      await remoteService.updateBookingWithConflictCheck(_accepted(pending));
      await _markAccepted(pending.id);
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
    if (booking == null ||
        (booking.status == BookingStatus.cancelled &&
            status != BookingStatus.cancelled)) {
      return;
    }

    final nextOp = booking.pendingOp == PendingOp.create
        ? PendingOp.create
        : PendingOp.status;

    final updatedBooking = booking.copyWith(
      status: status,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: nextOp,
      syncAttempts: 0,
      clearLastSyncError: true,
      updatedAt: DateTime.now(),
    );
    await localDatabase.upsertBooking(updatedBooking);

    try {
      await remoteService.updateBookingStatus(bookingId, status);
      await localDatabase.markBookingSynced(bookingId);
    } on FirebaseException catch (e) {
      await _recordRetryableError(updatedBooking, _safeErrorCode(e));
      rethrow;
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
