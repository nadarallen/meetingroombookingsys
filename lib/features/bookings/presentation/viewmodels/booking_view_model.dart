import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/database/booking_exceptions.dart';
import '../../../../core/database/booking_validator.dart';
import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/booking.dart' as db;

class BookingViewModel extends ChangeNotifier {
  BookingViewModel({
    required DatabaseSyncManager syncManager,
    required LocalDatabase localDatabase,
    required String? Function() currentUserId,
    void Function()? onOfflineSave,
  })  : _syncManager = syncManager,
        _localDatabase = localDatabase,
        _currentUserId = currentUserId,
        _onOfflineSave = onOfflineSave;

  static const _uuid = Uuid();

  final DatabaseSyncManager _syncManager;
  final LocalDatabase _localDatabase;
  final String? Function() _currentUserId;
  final void Function()? _onOfflineSave;

  final List<db.Booking> _bookings = <db.Booking>[];
  bool _loading = false;
  String? _error;
  String? _infoMessage;
  String? _activeRoomId;
  bool _lastErrorWasConflict = false;

  List<db.Booking> get bookings => List.unmodifiable(_bookings);
  bool get loading => _loading;
  String? get error => _error;
  String? get infoMessage => _infoMessage;
  bool get lastErrorWasConflict => _lastErrorWasConflict;

  Future<void> load({String? roomId, bool silent = false}) async {
    _activeRoomId = roomId;
    if (!silent) {
      _loading = true;
      _error = null;
      notifyListeners();
    }
    try {
      final results = await _localDatabase.getBookings(roomId: roomId);
      _bookings
        ..clear()
        ..addAll(results)
        ..sort(
          (a, b) => a.startTime.compareTo(b.startTime),
        );
    } catch (_) {
      _error = 'Failed to load bookings.';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    await load(roomId: _activeRoomId);
  }

  Future<bool> createBooking({
    required String roomId,
    required DateTime start,
    required DateTime end,
    String? title,
    String? notes,
  }) async {
    _infoMessage = null;
    final userId = _currentUserId();
    if (userId == null) {
      _error = 'You must be signed in to create a booking.';
      notifyListeners();
      return false;
    }

    final booking = db.Booking(
      id: _generateId(),
      roomId: roomId,
      userId: userId,
      startTime: start,
      endTime: end,
      title: title,
      notes: notes,
      status: db.BookingStatus.pending,
      metadata: const {},
      syncStatus: db.SyncStatus.pendingUp,
      pendingOp: db.PendingOp.create,
    );

    try {
      _error = null;
      _lastErrorWasConflict = false;
      await _syncManager.createBooking(booking);
      final saved = await _localDatabase.getBookingById(booking.id);
      if (saved != null && saved.syncStatus == db.SyncStatus.pendingUp) {
        _infoMessage =
            "Saved on this device. It will sync when you're back online.";
        _onOfflineSave?.call();
      }
      await load(roomId: _activeRoomId ?? roomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      _lastErrorWasConflict = true;
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _error = e.code == 'forbidden'
          ? 'You do not have permission to create this booking.'
          : (e.message.isNotEmpty
              ? e.message
              : 'Unable to create booking. Please try again.');
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to create booking. Please try again.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> updateBooking({
    required String bookingId,
    required String roomId,
    required DateTime start,
    required DateTime end,
    String? title,
    String? notes,
  }) async {
    _infoMessage = null;
    final userId = _currentUserId();
    if (userId == null) {
      _error = 'You must be signed in to update a booking.';
      notifyListeners();
      return false;
    }

    final existingBooking = _bookings.firstWhere(
      (b) => b.id == bookingId,
      orElse: () => throw Exception('Booking not found'),
    );

    final updatedBooking = existingBooking.copyWith(
      roomId: roomId,
      startTime: start,
      endTime: end,
      title: title,
      notes: notes,
      status: db.BookingStatus.pending,
      syncStatus: db.SyncStatus.pendingUp,
      pendingOp: existingBooking.pendingOp == db.PendingOp.create
          ? db.PendingOp.create
          : db.PendingOp.update,
      updatedAt: DateTime.now(),
    );

    try {
      _error = null;
      await _syncManager.updateBooking(updatedBooking);
      final saved = await _localDatabase.getBookingById(updatedBooking.id);
      if (saved != null && saved.syncStatus == db.SyncStatus.pendingUp) {
        _infoMessage =
            "Saved on this device. It will sync when you're back online.";
        _onOfflineSave?.call();
      }
      await load(roomId: _activeRoomId ?? roomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on ApiException catch (e) {
      _error = e.code == 'forbidden'
          ? 'You do not have permission to update this booking.'
          : (e.message.isNotEmpty
              ? e.message
              : 'Unable to update booking. Please try again.');
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to update booking. Please try again.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> cancelBooking(String bookingId) async {
    _infoMessage = null;
    try {
      _error = null;
      await _syncManager.updateBookingStatus(
          bookingId, db.BookingStatus.cancelled);
      final saved = await _localDatabase.getBookingById(bookingId);
      if (saved != null && saved.syncStatus == db.SyncStatus.pendingUp) {
        _infoMessage =
            "Saved on this device. It will sync when you're back online.";
        _onOfflineSave?.call();
      }
      await load(roomId: _activeRoomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to cancel booking. Please try again.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> approveBooking(String bookingId) async {
    _infoMessage = null;
    try {
      _error = null;
      await _syncManager.updateBookingStatus(
          bookingId, db.BookingStatus.confirmed);
      await load(roomId: _activeRoomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to approve booking. Please try again.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> rejectBooking(String bookingId) async {
    _infoMessage = null;
    try {
      _error = null;
      await _syncManager.updateBookingStatus(
          bookingId, db.BookingStatus.rejected);
      await load(roomId: _activeRoomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to reject booking. Please try again.';
      notifyListeners();
      return false;
    }
  }

  Future<bool> checkIn(String bookingId, {DateTime? now}) async {
    _infoMessage = null;
    final booking = await _localDatabase.getBookingById(bookingId);
    if (booking == null || booking.status != db.BookingStatus.confirmed) {
      _error = 'Only confirmed bookings can be checked in.';
      notifyListeners();
      return false;
    }

    final clock = now ?? DateTime.now();
    final settings = _syncManager.appSettings;
    final windowStart = booking.startTime.subtract(const Duration(minutes: 15));
    final rawEnd =
        booking.startTime.add(Duration(minutes: settings.checkInWindowMinutes));
    final windowEnd =
        rawEnd.isAfter(booking.endTime) ? booking.endTime : rawEnd;

    if (clock.isBefore(windowStart)) {
      _error = 'Check-in opens 15 minutes before the start time.';
      notifyListeners();
      return false;
    }
    if (clock.isAfter(windowEnd)) {
      await load(roomId: _activeRoomId);
      _error = 'Check-in window has closed.';
      notifyListeners();
      return false;
    }

    try {
      _error = null;
      await _syncManager.checkInBooking(bookingId, now: clock);
      await load(roomId: _activeRoomId);
      return true;
    } on BookingValidationException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } on BookingConflictException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (_) {
      _error = 'Unable to check in. Please try again.';
      notifyListeners();
      return false;
    }
  }

  void clearError() {
    if (_error != null) {
      _error = null;
      notifyListeners();
    }
  }

  void clearMessages() {
    if (_error != null || _infoMessage != null) {
      _error = null;
      _infoMessage = null;
      notifyListeners();
    }
  }

  String _generateId() => _uuid.v4();
}
