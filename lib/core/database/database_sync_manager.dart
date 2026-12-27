import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../network/api_client.dart';
import '../network/remote_api.dart';
import 'booking_exceptions.dart';
import 'booking_validator.dart';
import 'local_database.dart';
import 'models/amenity.dart';
import 'models/app_settings.dart';
import 'models/app_user.dart';
import 'models/booking.dart';
import 'models/room.dart';

class DatabaseSyncManager {
  DatabaseSyncManager({
    required this.localDatabase,
    required this.remoteApi,
    DateTime Function() clock = DateTime.now,
    bool Function()? isAdmin,
    SharedPreferences? preferences,
  })  : _clock = clock,
        _isAdmin = isAdmin ?? (() => false),
        _preferences = preferences {
    if (preferences != null) {
      _loadCachedSettingsFrom(preferences);
    }
  }

  static const String _settingsPrefsKey = 'mrbs_cached_app_settings';
  static const String _lastPullPrefsKey = 'mrbs_last_successful_pull_ms';

  final LocalDatabase localDatabase;
  final RemoteApi remoteApi;
  final DateTime Function() _clock;
  final bool Function() _isAdmin;
  SharedPreferences? _preferences;

  // Null while idle: a completed future keeps delivering on the zone that made
  // it, which stalls awaiters in another zone (widget tests).
  Future<void>? _applyQueue;
  final ValueNotifier<AppSettings> _settings =
      ValueNotifier(AppSettings.defaults());
  DateTime? _lastSuccessfulPullAt;
  bool _initialised = false;
  bool _disposed = false;
  int _sessionId = 0;

  bool get isInitialized => _initialised;
  DateTime? get lastSuccessfulPullAt => _lastSuccessfulPullAt;
  AppSettings get appSettings => _settings.value;
  ValueListenable<AppSettings> get appSettingsListenable => _settings;
  set _appSettings(AppSettings value) => _settings.value = value;

  Future<void> initialize({bool enableListeners = true}) async {
    if (_initialised) return;
    _disposed = false;
    final session = _sessionId;
    await loadCachedSettings();
    if (_disposed || session != _sessionId) return;
    await pushPendingChanges();
    if (_disposed || session != _sessionId) return;
    await syncFromCloud();
    if (_disposed || session != _sessionId) return;
    _initialised = true;
  }

  /// Loads the last server-synced [AppSettings] from [SharedPreferences].
  Future<void> loadCachedSettings() async {
    try {
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      _loadCachedSettingsFrom(prefs);
    } catch (_) {
      // Ignore if SharedPreferences is unavailable (e.g. unstubbed unit tests).
    }
  }

  void _loadCachedSettingsFrom(SharedPreferences prefs) {
    final lastPullMs = prefs.getInt(_lastPullPrefsKey);
    if (lastPullMs != null) {
      _lastSuccessfulPullAt = DateTime.fromMillisecondsSinceEpoch(lastPullMs);
    }
    final raw = prefs.getString(_settingsPrefsKey);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final parsed = AppSettings.fromCloudMap(decoded);
        if (parsed.businessEndHour <= parsed.businessStartHour) {
          _appSettings = AppSettings.defaults();
        } else {
          _appSettings = parsed;
        }
      }
    } catch (_) {
      // Ignore corrupt cached settings.
    }
  }

  Future<void> _persistSettings(AppSettings settings) async {
    try {
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      await prefs.setString(
        _settingsPrefsKey,
        jsonEncode(settings.toCloudMap()),
      );
    } catch (_) {
      // Ignore if SharedPreferences is unavailable.
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _applyQueue;
  }

  /// Wipes all cached local tables (used on logout).
  Future<void> clearLocalData() async {
    _sessionId++;
    await dispose();
    _initialised = false;
    _lastSuccessfulPullAt = null;
    try {
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      await prefs.remove(_lastPullPrefsKey);
    } catch (_) {
      // Ignore if SharedPreferences is unavailable.
    }
    await localDatabase.clear();
  }

  DateTime _nextUpdatedAt(DateTime? currentUpdatedAt, {DateTime? now}) {
    final raw = now ?? _clock();
    final clockNow = DateTime.fromMillisecondsSinceEpoch(
      raw.millisecondsSinceEpoch,
    );
    if (currentUpdatedAt != null && !clockNow.isAfter(currentUpdatedAt)) {
      return DateTime.fromMillisecondsSinceEpoch(
        currentUpdatedAt.millisecondsSinceEpoch + 1,
      );
    }
    return clockNow;
  }

  Future<void> syncFromCloud() async {
    final session = _sessionId;
    final existingAtStart = await localDatabase.getAllBookingsForSync();
    if (_disposed || session != _sessionId) return;
    final syncedIdsAtStart = existingAtStart
        .where((b) => b.syncStatus == SyncStatus.synced)
        .map((b) => b.id)
        .toSet();
    final updatedAtStart = {
      for (final b in existingAtStart) b.id: b.updatedAt,
    };

    final settings = await _tryFetchSettings();
    final rooms = await remoteApi.fetchRooms();
    final amenities = await remoteApi.fetchAmenities();
    final admin = _isAdmin();
    final users = admin ? await remoteApi.fetchUsers() : <AppUser>[];

    final now = _clock().toUtc();
    final lookbackDays = admin ? 90 : 30;
    final from = now.subtract(Duration(days: lookbackDays));
    final to = now.add(Duration(days: settings.bookingHorizonDays + 1));

    final byId = <String, Booking>{};
    var cursor = from;
    while (cursor.isBefore(to)) {
      final next = cursor.add(const Duration(days: 100));
      final chunkEnd = next.isAfter(to) ? to : next;
      final page = await remoteApi.fetchBookings(from: cursor, to: chunkEnd);
      for (final b in page) {
        byId[b.id] = b;
      }
      cursor = chunkEnd;
    }

    final mine = await remoteApi.fetchMyBookings();
    for (final b in mine) {
      byId[b.id] = b;
    }

    if (_disposed || session != _sessionId) return;
    final roomIds = rooms.map((r) => r.id).toSet();
    final localRooms = await localDatabase.getRooms();
    if (_disposed || session != _sessionId) return;
    for (final r in localRooms) {
      if (!roomIds.contains(r.id)) {
        await localDatabase.deleteRoom(r.id);
        if (_disposed || session != _sessionId) return;
      }
    }
    await localDatabase.upsertRooms(rooms);
    if (_disposed || session != _sessionId) return;

    final amenityIds = amenities.map((a) => a.id).toSet();
    final localAmenities = await localDatabase.getAmenities();
    if (_disposed || session != _sessionId) return;
    for (final a in localAmenities) {
      if (!amenityIds.contains(a.id)) {
        await localDatabase.deleteAmenity(a.id);
        if (_disposed || session != _sessionId) return;
      }
    }
    await localDatabase.upsertAmenities(amenities);
    if (_disposed || session != _sessionId) return;

    if (admin) {
      await localDatabase.upsertUsers(users);
      if (_disposed || session != _sessionId) return;
    }
    await _applyRemoteBookings(
      byId.values.toList(),
      session: session,
      syncedIdsAtStart: syncedIdsAtStart,
      updatedAtStart: updatedAtStart,
    );
  }

  /// Caches remote bookings without losing unsent local work: a queued delete
  /// or edit wins over the remote copy, but a remote cancellation/rejection
  /// beats an edit, and synced rows absent from the remote union are pruned.
  Future<void> _applyRemoteBookings(
    List<Booking> bookings, {
    required int session,
    required Set<String> syncedIdsAtStart,
    required Map<String, DateTime> updatedAtStart,
  }) async {
    final previous = _applyQueue;
    final next = previous == null
        ? _mergeRemoteBookings(
            bookings,
            session: session,
            syncedIdsAtStart: syncedIdsAtStart,
            updatedAtStart: updatedAtStart,
          )
        : previous.catchError((_) {}).then(
              (_) => _mergeRemoteBookings(
                bookings,
                session: session,
                syncedIdsAtStart: syncedIdsAtStart,
                updatedAtStart: updatedAtStart,
              ),
            );
    late final Future<void> settled;
    settled = next.whenComplete(() {
      if (identical(_applyQueue, settled)) {
        _applyQueue = null;
      }
    });
    _applyQueue = settled;
    await settled;
    if (!_disposed && session == _sessionId) {
      final pullAt = _clock();
      _lastSuccessfulPullAt = pullAt;
      try {
        final prefs = _preferences ??= await SharedPreferences.getInstance();
        await prefs.setInt(_lastPullPrefsKey, pullAt.millisecondsSinceEpoch);
      } catch (_) {
        // Ignore if SharedPreferences is unavailable.
      }
    }
  }

  Future<void> _mergeRemoteBookings(
    List<Booking> bookings, {
    required int session,
    required Set<String> syncedIdsAtStart,
    required Map<String, DateTime> updatedAtStart,
  }) async {
    if (_disposed || session != _sessionId) return;
    final existing = await localDatabase.getAllBookingsForSync();
    if (_disposed || session != _sessionId) return;
    final localById = {for (final b in existing) b.id: b};
    final remoteIds = <String>{};
    final toUpsert = <Booking>[];

    for (final remote in bookings) {
      remoteIds.add(remote.id);
      final local = localById[remote.id];
      final startedWith = updatedAtStart[remote.id];
      if (startedWith != null) {
        if (local == null || local.updatedAt != startedWith) {
          continue;
        }
      } else if (local != null) {
        continue;
      }
      if (local != null && local.syncStatus == SyncStatus.pendingDelete) {
        continue;
      }
      if (local != null && local.syncStatus == SyncStatus.pendingUp) {
        final remoteTerminal = remote.status == BookingStatus.cancelled ||
            remote.status == BookingStatus.rejected;
        if (!remoteTerminal) continue;
      }
      toUpsert.add(
        remote.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    }

    if (toUpsert.isNotEmpty) {
      await localDatabase.upsertBookings(toUpsert);
      if (_disposed || session != _sessionId) return;
    }

    for (final id in syncedIdsAtStart) {
      if (remoteIds.contains(id)) continue;
      final local = localById[id];
      if (local != null && local.syncStatus == SyncStatus.synced) {
        await localDatabase.deleteBooking(local.id);
        if (_disposed || session != _sessionId) return;
      }
    }
  }

  Future<void> pushPendingChanges() async {
    final session = _sessionId;
    final pendingBookings = await localDatabase.getPendingBookings();

    // Deletes first so freed slots are available before creates/updates.
    for (final staleBooking in pendingBookings
        .where((b) => b.syncStatus == SyncStatus.pendingDelete)) {
      if (session != _sessionId) return;
      final booking = await localDatabase.getBookingById(staleBooking.id);
      if (session != _sessionId) return;
      if (booking == null || booking.syncStatus != SyncStatus.pendingDelete) {
        continue;
      }
      try {
        await remoteApi.deleteBooking(booking.id);
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current != null && current.syncStatus == SyncStatus.pendingDelete) {
          await localDatabase.deleteBooking(booking.id);
        }
      } on ApiException catch (e) {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        if (e.isTemporary || e.code == 'unauthenticated') {
          await _recordRetryableError(current, e.code, session: session);
        } else {
          await _markFailed(current, e.code, session: session);
        }
      } catch (_) {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        await _recordRetryableError(current, 'sync_error', session: session);
      }
    }

    for (final staleBooking in pendingBookings.where((b) =>
        b.syncStatus == SyncStatus.pendingUp &&
        b.pendingOp != PendingOp.delete)) {
      if (session != _sessionId) return;
      final booking = await localDatabase.getBookingById(staleBooking.id);
      if (session != _sessionId) return;
      if (booking == null ||
          booking.syncStatus != SyncStatus.pendingUp ||
          booking.pendingOp == PendingOp.delete) {
        continue;
      }
      try {
        final Booking saved;
        if (booking.pendingOp == PendingOp.status) {
          saved = await _pushStatusAction(booking);
        } else if (booking.pendingOp == PendingOp.update) {
          if (booking.status == BookingStatus.cancelled) {
            saved = await remoteApi.cancelBooking(booking.id);
          } else {
            final patched = await remoteApi.patchBooking(
              booking.id,
              roomId: booking.roomId,
              startTime: booking.startTime,
              endTime: booking.endTime,
              title: booking.title,
              notes: booking.notes,
            );
            if (booking.checkedIn == true ||
                booking.status == BookingStatus.rejected) {
              saved = await _pushStatusAction(booking);
            } else {
              saved = patched;
            }
          }
        } else {
          // PendingOp.create (or fallback)
          Booking created;
          try {
            created = await remoteApi.putBooking(booking);
          } on BookingConflictException {
            // id_taken on our own create: first try may have succeeded and
            // been edited offline. Try PATCH once; 403/404 means real conflict.
            try {
              created = await remoteApi.patchBooking(
                booking.id,
                roomId: booking.roomId,
                startTime: booking.startTime,
                endTime: booking.endTime,
                title: booking.title,
                notes: booking.notes,
              );
            } on ApiException catch (patchErr) {
              if (patchErr.statusCode == 403 || patchErr.statusCode == 404) {
                throw BookingConflictException(roomAlreadyBookedMessage);
              }
              rethrow;
            }
          }
          if (booking.status == BookingStatus.cancelled ||
              booking.checkedIn == true ||
              booking.status == BookingStatus.rejected) {
            saved = await _pushStatusAction(booking);
          } else {
            saved = created;
          }
        }

        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null) continue;
        if (current.updatedAt != booking.updatedAt) {
          if (current.syncStatus == SyncStatus.pendingDelete ||
              current.pendingOp == PendingOp.delete) {
            continue;
          }
          if (booking.pendingOp == PendingOp.create) {
            await localDatabase.upsertBooking(
              current.copyWith(
                syncStatus: SyncStatus.pendingUp,
                pendingOp: current.status == BookingStatus.cancelled
                    ? PendingOp.status
                    : PendingOp.update,
              ),
            );
          }
          continue;
        }
        await localDatabase.upsertBooking(
          saved.copyWith(
            syncStatus: SyncStatus.synced,
            clearPendingOp: true,
            syncAttempts: 0,
            clearLastSyncError: true,
          ),
        );
      } on BookingCancelledException {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        await _storeCancelled(current, session: session);
      } on BookingConflictException {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        await _markFailed(current, 'conflict', session: session);
      } on BookingValidationException catch (e) {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        await _markFailed(current, e.message, session: session);
      } on ApiException catch (e) {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        if (e.statusCode == 404 && booking.status == BookingStatus.cancelled) {
          await localDatabase.deleteBooking(booking.id);
        } else if (e.isTemporary || e.code == 'unauthenticated') {
          await _recordRetryableError(current, e.code, session: session);
        } else {
          await _markFailed(current, e.code, session: session);
        }
      } catch (_) {
        if (session != _sessionId) return;
        final current = await localDatabase.getBookingById(booking.id);
        if (session != _sessionId) return;
        if (current == null || current.updatedAt != booking.updatedAt) {
          continue;
        }
        await _recordRetryableError(current, 'sync_error', session: session);
      }
    }
  }

  Future<Booking> _pushStatusAction(Booking booking) {
    if (booking.checkedIn == true &&
        booking.status == BookingStatus.confirmed) {
      return remoteApi.checkInBooking(booking.id);
    }
    switch (booking.status) {
      case BookingStatus.cancelled:
        return remoteApi.cancelBooking(booking.id);
      case BookingStatus.confirmed:
        return remoteApi.approveBooking(booking.id);
      case BookingStatus.rejected:
        return remoteApi.rejectBooking(booking.id);
      default:
        return remoteApi.cancelBooking(booking.id);
    }
  }

  Future<AppSettings> _tryFetchSettings() async {
    try {
      final fetched = await remoteApi.fetchSettings();
      _appSettings = fetched;
      await _persistSettings(fetched);
    } catch (_) {
      // Offline or unstubbed mock: keep cached/default settings.
    }
    return appSettings;
  }

  Future<void> _recordRetryableError(
    Booking booking,
    String code, {
    required int session,
  }) async {
    if (session != _sessionId) return;
    await localDatabase.upsertBooking(
      booking.copyWith(
        syncAttempts: booking.syncAttempts + 1,
        lastSyncError: code,
      ),
    );
  }

  Future<void> _markFailed(
    Booking booking,
    String code, {
    required int session,
  }) async {
    if (session != _sessionId) return;
    await localDatabase.upsertBooking(
      booking.copyWith(
        syncStatus: SyncStatus.failed,
        clearPendingOp: true,
        syncAttempts: booking.syncAttempts + 1,
        lastSyncError: code,
      ),
    );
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
    final saved = await remoteApi.upsertRoom(room);
    await localDatabase.upsertRoom(saved);
  }

  Future<void> deleteRoom(String roomId) async {
    await remoteApi.deleteRoom(roomId);
    await localDatabase.deleteRoom(roomId);
  }

  Future<void> upsertAmenity(Amenity amenity) async {
    final saved = await remoteApi.upsertAmenity(amenity);
    await localDatabase.upsertAmenity(saved);
  }

  Future<void> upsertUser(AppUser user) async {
    await localDatabase.upsertUser(user);
  }

  Future<void> updateAppSettings(AppSettings settings) async {
    final saved = await remoteApi.updateSettings(settings);
    _appSettings = saved;
    await _persistSettings(saved);
  }

  Future<void> updateUserRole(String userId, String role) async {
    final updated = await remoteApi.updateUser(userId, role: role);
    await localDatabase.upsertUser(updated);
  }

  Future<void> updateUserActive(String userId, bool isActive) async {
    final updated = await remoteApi.updateUser(userId, isActive: isActive);
    await localDatabase.upsertUser(updated);
  }

  Future<PasswordResetCode> createPasswordResetCode(String userId) {
    return remoteApi.createPasswordResetCode(userId);
  }

  Future<void> createBooking(Booking booking) async {
    final session = _sessionId;
    final validationError = BookingValidator.validate(
      start: booking.startTime,
      end: booking.endTime,
      settings: appSettings,
      now: _clock(),
    );
    if (validationError != null) {
      throw BookingValidationException(validationError);
    }

    final hasLocalConflict = await localDatabase.hasBookingConflict(
      booking,
      excludeBookingId: booking.id,
    );
    if (_disposed || session != _sessionId) return;
    if (hasLocalConflict) {
      throw BookingConflictException(roomAlreadyBookedMessage);
    }

    final now = _nextUpdatedAt(null);
    final pending = booking.copyWith(
      status: BookingStatus.pending,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: PendingOp.create,
      syncAttempts: 1,
      updatedAt: now,
      clearLastSyncError: true,
    );
    await localDatabase.upsertBooking(pending);
    if (_disposed || session != _sessionId) return;

    try {
      final saved = await remoteApi.putBooking(pending);
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current == null) return;
      if (current.updatedAt != pending.updatedAt) {
        if (current.status == BookingStatus.cancelled &&
            current.pendingOp != PendingOp.delete) {
          await localDatabase.upsertBooking(
            current.copyWith(
              syncStatus: SyncStatus.pendingUp,
              pendingOp: PendingOp.status,
            ),
          );
        }
        return;
      }
      await localDatabase.upsertBooking(
        saved.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    } on BookingConflictException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await localDatabase.deleteBooking(booking.id);
      }
      rethrow;
    } on BookingValidationException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await localDatabase.deleteBooking(booking.id);
      }
      rethrow;
    } on ApiException catch (e) {
      if (_disposed || session != _sessionId) return;
      if (e.isTemporary || e.code == 'unauthenticated') {
        return;
      }
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await localDatabase.deleteBooking(booking.id);
      }
      rethrow;
    }
  }

  Future<void> updateBooking(Booking booking) async {
    final session = _sessionId;
    final existing = await localDatabase.getBookingById(booking.id);
    if (_disposed || session != _sessionId) return;
    if (existing != null &&
        (existing.status == BookingStatus.cancelled ||
            existing.status == BookingStatus.rejected)) {
      throw BookingCancelledException();
    }

    if (existing == null ||
        booking.startTime != existing.startTime ||
        booking.endTime != existing.endTime) {
      final validationError = BookingValidator.validate(
        start: booking.startTime,
        end: booking.endTime,
        settings: appSettings,
        now: _clock(),
        allowPastStart:
            existing != null && booking.startTime == existing.startTime,
      );
      if (validationError != null) {
        throw BookingValidationException(validationError);
      }
    }

    final hasLocalConflict = await localDatabase.hasBookingConflict(
      booking,
      excludeBookingId: booking.id,
    );
    if (_disposed || session != _sessionId) return;
    if (hasLocalConflict) {
      throw BookingConflictException(roomAlreadyBookedMessage);
    }

    final isOfflineCreate = existing != null &&
        existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.create;
    final now = _nextUpdatedAt(existing?.updatedAt);
    final pending = booking.copyWith(
      syncStatus: SyncStatus.pendingUp,
      pendingOp: isOfflineCreate ? PendingOp.create : PendingOp.update,
      syncAttempts: (existing?.syncAttempts ?? 0) + 1,
      updatedAt: now,
      clearLastSyncError: true,
    );
    await localDatabase.upsertBooking(pending);
    if (_disposed || session != _sessionId) return;

    try {
      final saved = isOfflineCreate
          ? await remoteApi.putBooking(pending)
          : await remoteApi.patchBooking(
              pending.id,
              roomId: pending.roomId,
              startTime: pending.startTime,
              endTime: pending.endTime,
              title: pending.title,
              notes: pending.notes,
            );
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current == null || current.updatedAt != pending.updatedAt) return;
      await localDatabase.upsertBooking(
        saved.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    } on BookingCancelledException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await _storeCancelled(current, session: session);
      }
      rethrow;
    } on BookingConflictException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (existing != null &&
          current != null &&
          current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    } on BookingValidationException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (existing != null &&
          current != null &&
          current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    } on ApiException catch (e) {
      if (_disposed || session != _sessionId) return;
      if (e.isTemporary || e.code == 'unauthenticated') {
        return;
      }
      final current = await localDatabase.getBookingById(booking.id);
      if (_disposed || session != _sessionId) return;
      if (existing != null &&
          current != null &&
          current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    }
  }

  Future<void> updateBookingStatus(
    String bookingId,
    BookingStatus status, {
    bool? checkedIn,
    DateTime? updatedAt,
  }) async {
    final session = _sessionId;
    final existing = await localDatabase.getBookingById(bookingId);
    if (_disposed || session != _sessionId) return;
    final now = _nextUpdatedAt(existing?.updatedAt, now: updatedAt);

    if (existing != null &&
        existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.create &&
        status == BookingStatus.cancelled &&
        existing.syncAttempts == 0) {
      // Never sent to server: drop locally.
      await localDatabase.deleteBooking(bookingId);
      return;
    }

    final isOfflineCreate = existing != null &&
        existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.create;
    final isOfflineUpdate = existing != null &&
        existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.update &&
        status != BookingStatus.cancelled;

    final pending = existing?.copyWith(
      status: status,
      checkedIn: checkedIn ?? existing.checkedIn,
      updatedAt: now,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: isOfflineCreate
          ? PendingOp.create
          : (isOfflineUpdate ? PendingOp.update : PendingOp.status),
      syncAttempts: existing.syncAttempts + 1,
      clearLastSyncError: true,
    );
    if (pending != null) {
      await localDatabase.upsertBooking(pending);
      if (_disposed || session != _sessionId) return;
    }

    try {
      final Booking saved;
      if (isOfflineCreate) {
        await remoteApi.putBooking(pending!);
        if (_disposed || session != _sessionId) return;
        saved = await _pushStatusAction(pending);
      } else if (isOfflineUpdate) {
        await remoteApi.patchBooking(
          pending!.id,
          roomId: pending.roomId,
          startTime: pending.startTime,
          endTime: pending.endTime,
          title: pending.title,
          notes: pending.notes,
        );
        if (_disposed || session != _sessionId) return;
        saved = await _pushStatusAction(pending);
      } else {
        saved = await _pushStatusAction(
          pending ??
              Booking(
                id: bookingId,
                roomId: '',
                userId: '',
                startTime: now,
                endTime: now,
                status: status,
                checkedIn: checkedIn,
                updatedAt: now,
              ),
        );
      }
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (current != null &&
          pending != null &&
          current.updatedAt != pending.updatedAt) {
        return;
      }
      await localDatabase.upsertBooking(
        saved.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    } on BookingCancelledException {
      if (_disposed || session != _sessionId) return;
      await _refreshBookingFromServer(bookingId, session: session);
      rethrow;
    } on BookingConflictException {
      if (_disposed || session != _sessionId) return;
      await _refreshBookingFromServer(bookingId, session: session);
      rethrow;
    } on BookingValidationException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (existing != null &&
          pending != null &&
          current != null &&
          current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    } on ApiException catch (e) {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (e.statusCode == 404 && status == BookingStatus.cancelled) {
        if (pending == null ||
            (current != null && current.updatedAt == pending.updatedAt)) {
          await localDatabase.deleteBooking(bookingId);
        }
        return;
      }
      if (e.isTemporary || e.code == 'unauthenticated') {
        return;
      }
      if (existing != null &&
          pending != null &&
          current != null &&
          current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    }
  }

  Future<void> checkInBooking(String bookingId, {DateTime? now}) async {
    final session = _sessionId;
    final existing = await localDatabase.getBookingById(bookingId);
    if (_disposed || session != _sessionId) return;
    if (existing == null) return;
    final clockNow = _nextUpdatedAt(existing.updatedAt, now: now);

    final isOfflineCreate = existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.create;
    final isOfflineUpdate = existing.syncStatus == SyncStatus.pendingUp &&
        existing.pendingOp == PendingOp.update;

    final pending = existing.copyWith(
      checkedIn: true,
      updatedAt: clockNow,
      syncStatus: SyncStatus.pendingUp,
      pendingOp: isOfflineCreate
          ? PendingOp.create
          : (isOfflineUpdate ? PendingOp.update : PendingOp.status),
      syncAttempts: existing.syncAttempts + 1,
      clearLastSyncError: true,
    );
    await localDatabase.upsertBooking(pending);
    if (_disposed || session != _sessionId) return;

    try {
      if (isOfflineCreate) {
        await remoteApi.putBooking(pending);
        if (_disposed || session != _sessionId) return;
      } else if (isOfflineUpdate) {
        await remoteApi.patchBooking(
          pending.id,
          roomId: pending.roomId,
          startTime: pending.startTime,
          endTime: pending.endTime,
          title: pending.title,
          notes: pending.notes,
        );
        if (_disposed || session != _sessionId) return;
      }
      final saved = await remoteApi.checkInBooking(bookingId);
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (current == null || current.updatedAt != pending.updatedAt) return;
      await localDatabase.upsertBooking(
        saved.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    } on BookingCancelledException {
      if (_disposed || session != _sessionId) return;
      await _refreshBookingFromServer(bookingId, session: session);
      rethrow;
    } on BookingConflictException {
      if (_disposed || session != _sessionId) return;
      await _refreshBookingFromServer(bookingId, session: session);
      rethrow;
    } on BookingValidationException {
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    } on ApiException catch (e) {
      if (_disposed || session != _sessionId) return;
      if (e.isTemporary || e.code == 'unauthenticated') {
        return;
      }
      final current = await localDatabase.getBookingById(bookingId);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.updatedAt == pending.updatedAt) {
        await localDatabase.upsertBooking(existing);
      }
      rethrow;
    }
  }

  Future<void> deleteBooking(String id) async {
    final session = _sessionId;
    final existing = await localDatabase.getBookingById(id);
    if (_disposed || session != _sessionId) return;
    DateTime? pendingUpdatedAt;
    if (existing != null) {
      if (existing.syncStatus == SyncStatus.pendingUp &&
          existing.pendingOp == PendingOp.create &&
          existing.syncAttempts == 0) {
        await localDatabase.deleteBooking(id);
        return;
      }
      pendingUpdatedAt = _nextUpdatedAt(existing.updatedAt);
      await localDatabase.upsertBooking(
        existing.copyWith(
          syncStatus: SyncStatus.pendingDelete,
          pendingOp: PendingOp.delete,
          syncAttempts: existing.syncAttempts + 1,
          updatedAt: pendingUpdatedAt,
          clearLastSyncError: true,
        ),
      );
      if (_disposed || session != _sessionId) return;
    }

    try {
      await remoteApi.deleteBooking(id);
      if (_disposed || session != _sessionId) return;
      final current = await localDatabase.getBookingById(id);
      if (_disposed || session != _sessionId) return;
      if (current != null && current.syncStatus == SyncStatus.pendingDelete) {
        await localDatabase.deleteBooking(id);
      }
    } on ApiException catch (e) {
      if (_disposed || session != _sessionId) return;
      if (e.isTemporary || e.code == 'unauthenticated') {
        return;
      }
      if (existing != null) {
        final current = await localDatabase.getBookingById(id);
        if (_disposed || session != _sessionId) return;
        if (current != null && current.updatedAt == pendingUpdatedAt) {
          await localDatabase.upsertBooking(existing);
        }
      }
      rethrow;
    }
  }

  Future<void> _refreshBookingFromServer(
    String bookingId, {
    required int session,
  }) async {
    try {
      final serverBooking = await remoteApi.fetchBooking(bookingId);
      if (_disposed || session != _sessionId) return;
      await localDatabase.upsertBooking(
        serverBooking.copyWith(
          syncStatus: SyncStatus.synced,
          clearPendingOp: true,
          syncAttempts: 0,
          clearLastSyncError: true,
        ),
      );
    } catch (_) {
      // Ignore fetch failure; the caller still receives the original error.
    }
  }
}
