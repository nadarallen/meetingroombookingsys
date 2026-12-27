import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../../../core/database/database_sync_manager.dart';
import '../../../../core/database/local_database.dart';
import '../../../../core/database/models/app_settings.dart';
import '../../../../core/database/models/booking.dart';
import '../../../../core/database/models/room.dart';
import '../../../../core/utils/room_availability.dart';
import '../../../../shared/services/storage_service.dart';

class RoomListViewModel extends ChangeNotifier {
  RoomListViewModel({
    required LocalDatabase localDatabase,
    required DatabaseSyncManager syncManager,
    required StorageService storageService,
    DateTime Function()? clock,
  })  : _localDatabase = localDatabase,
        _syncManager = syncManager,
        _storageService = storageService,
        _clock = clock ?? DateTime.now {
    _settings = _syncManager.appSettings;
    _syncManager.appSettingsListenable.addListener(_onSettingsChanged);
  }

  void _onSettingsChanged() {
    final next = _syncManager.appSettings;
    if (next != _settings) {
      _settings = next;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _syncManager.appSettingsListenable.removeListener(_onSettingsChanged);
    super.dispose();
  }

  final LocalDatabase _localDatabase;
  final DatabaseSyncManager _syncManager;
  final StorageService _storageService;
  final DateTime Function() _clock;
  final Random _random = Random();

  final List<Room> _rooms = <Room>[];
  final List<Booking> _bookings = <Booking>[];
  Map<String, String> _amenityNames = const {};
  AppSettings _settings = AppSettings.defaults();
  bool _loading = false;
  String? _error;
  bool _creating = false;
  final Set<String> _deleting = <String>{};
  String _searchQuery = '';
  bool _freeNowOnly = false;
  int? _minCapacity;
  final Set<String> _selectedAmenities = <String>{};

  DateTime get now => _clock();
  AppSettings get settings => _settings;
  List<Room> get rooms => _filteredRooms;
  List<Room> get allRooms => List.unmodifiable(_rooms);
  String get searchQuery => _searchQuery;
  bool get freeNowOnly => _freeNowOnly;
  int? get minCapacity => _minCapacity;
  Set<String> get selectedAmenities => Set.unmodifiable(_selectedAmenities);

  List<String> get availableAmenities {
    final set = <String>{};
    for (final room in _rooms) {
      set.addAll(room.amenityIds);
    }
    final list = set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  /// Available amenity `(id, name)` pairs from the local amenities table,
  /// omitting ids that no longer exist.
  List<({String id, String name})> get availableAmenityOptions {
    final ids = <String>{};
    for (final room in _rooms) {
      for (final id in room.amenityIds) {
        if (_amenityNames.containsKey(id)) {
          ids.add(id);
        }
      }
    }
    final list = [
      for (final id in ids) (id: id, name: _amenityNames[id]!),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  bool get hasActiveFilters =>
      _searchQuery.trim().isNotEmpty ||
      _freeNowOnly ||
      _minCapacity != null ||
      _selectedAmenities.isNotEmpty;

  List<Booking> bookingsForRoom(String roomId) =>
      _bookings.where((b) => b.roomId == roomId).toList(growable: false);

  RoomAvailability availabilityFor(Room room) => evaluateRoomAvailability(
        bookings: bookingsForRoom(room.id),
        settings: _settings,
        now: _clock(),
      );

  List<Room> get _filteredRooms {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = _rooms.where((room) {
      if (query.isNotEmpty) {
        final matchesQuery = room.name.toLowerCase().contains(query) ||
            room.location.toLowerCase().contains(query) ||
            (room.description?.toLowerCase().contains(query) ?? false);
        if (!matchesQuery) return false;
      }
      if (_minCapacity != null && room.capacity < _minCapacity!) {
        return false;
      }
      if (_selectedAmenities.isNotEmpty &&
          !_selectedAmenities.every(room.amenityIds.contains)) {
        return false;
      }
      if (_freeNowOnly &&
          availabilityFor(room).status != RoomAvailabilityStatus.free) {
        return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final aFree = availabilityFor(a).status == RoomAvailabilityStatus.free;
      final bFree = availabilityFor(b).status == RoomAvailabilityStatus.free;
      if (aFree != bFree) return aFree ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return List.unmodifiable(filtered);
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void toggleFreeNow() {
    _freeNowOnly = !_freeNowOnly;
    notifyListeners();
  }

  void setMinCapacity(int? capacity) {
    _minCapacity = _minCapacity == capacity ? null : capacity;
    notifyListeners();
  }

  void toggleAmenity(String amenity) {
    if (_selectedAmenities.contains(amenity)) {
      _selectedAmenities.remove(amenity);
    } else {
      _selectedAmenities.add(amenity);
    }
    notifyListeners();
  }

  void clearAllFilters() {
    _searchQuery = '';
    _freeNowOnly = false;
    _minCapacity = null;
    _selectedAmenities.clear();
    notifyListeners();
  }

  /// Plain-language suggestion for which filter to loosen when nothing matches.
  String get emptyFilterHint {
    final active = <String>[];
    if (_freeNowOnly) active.add('"Free now"');
    if (_minCapacity != null) active.add('"$_minCapacity+" capacity');
    if (_selectedAmenities.isNotEmpty) {
      active.add('amenity (${_selectedAmenities.join(', ')})');
    }
    if (_searchQuery.trim().isNotEmpty) active.add('search text');
    if (active.isEmpty) return 'No rooms match.';
    return 'Try loosening ${active.join(' or ')} to see more rooms.';
  }

  bool get loading => _loading;
  String? get error => _error;
  bool get creating => _creating;
  bool isDeleting(String id) => _deleting.contains(id);

  Future<void> load({bool silent = false}) async {
    debugPrint('Loading rooms...');
    if (!silent) {
      _loading = true;
      _error = null;
      notifyListeners();
    }
    try {
      final results = await _localDatabase.getRooms();
      final bookings = await _localDatabase.getBookings();
      final amenities = await _localDatabase.getAmenities();
      final settings = _syncManager.appSettings;
      debugPrint('Loaded ${results.length} rooms from database');
      _rooms
        ..clear()
        ..addAll(results)
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _bookings
        ..clear()
        ..addAll(bookings);
      _amenityNames = {for (final a in amenities) a.id: a.name};
      _settings = settings;
      debugPrint('Rooms after sorting: ${_rooms.map((r) => r.name).toList()}');
    } catch (e) {
      debugPrint('Error loading rooms: $e');
      _error = 'Failed to fetch rooms';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    try {
      await _syncManager.syncFromCloud();
    } finally {
      await load();
    }
  }

  Future<String?> createRoom({
    String? roomId,
    required String name,
    required int capacity,
    required String location,
    String? description,
    String? imageUrl,
    double? latitude,
    double? longitude,
    Uint8List? imageBytes,
    String? imageFileName,
  }) async {
    if (_creating) return 'Please wait for the current operation to finish.';

    _creating = true;
    notifyListeners();
    try {
      final effectiveRoomId = roomId ?? _generateRoomId();
      _lastCreatedRoomId = effectiveRoomId;
      final trimmedUrl = (imageUrl != null && imageUrl.trim().isNotEmpty)
          ? imageUrl.trim()
          : null;

      final room = Room(
        id: effectiveRoomId,
        name: name.trim(),
        capacity: capacity,
        location: location.trim(),
        description: description?.trim(),
        imageUrl: trimmedUrl,
        latitude: latitude,
        longitude: longitude,
      );

      await _syncManager.upsertRoom(room);

      if (imageBytes != null && imageBytes.isNotEmpty) {
        try {
          final uploadedUrl = await _storageService.uploadRoomImage(
            roomId: effectiveRoomId,
            bytes: imageBytes,
            fileName: imageFileName ?? '$effectiveRoomId.jpg',
          );
          final resolvedUrl =
              _syncManager.remoteApi.resolveImageUrl(uploadedUrl);
          await _localDatabase.upsertRoom(room.copyWith(imageUrl: resolvedUrl));
        } catch (e) {
          debugPrint('Error uploading room image: $e');
          await load();
          return 'Room saved, but the photo failed to upload. Please try again.';
        }
      }

      _lastCreatedRoomId = null;
      // Reload rooms from database to ensure consistency
      await load();
      return null;
    } catch (e) {
      // TODO: Replace with proper logging in production
      debugPrint('Error creating room: $e');
      return 'Unable to create room: ${e.toString()}';
    } finally {
      _creating = false;
      notifyListeners();
    }
  }

  String? _lastCreatedRoomId;
  String? get lastCreatedRoomId => _lastCreatedRoomId;

  String _generateRoomId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final suffix = _random.nextInt(1 << 32).toRadixString(36);
    return 'room_$timestamp$suffix';
  }

  Future<String?> updateRoom({
    required String roomId,
    required String name,
    required int capacity,
    required String location,
    String? description,
    String? imageUrl,
    double? latitude,
    double? longitude,
    Uint8List? imageBytes,
    String? imageFileName,
  }) async {
    if (_deleting.contains(roomId)) {
      return 'Room is being deleted.';
    }

    debugPrint('Updating room: $roomId');

    _creating = true;
    notifyListeners();
    try {
      final existing = await _localDatabase.getRoomById(roomId);
      final trimmedUrl = (imageUrl != null && imageUrl.trim().isNotEmpty)
          ? imageUrl.trim()
          : null;

      final room = Room(
        id: roomId,
        name: name,
        capacity: capacity,
        location: location,
        description: description,
        imageUrl: trimmedUrl,
        amenityIds: existing?.amenityIds ?? const [],
        latitude: latitude,
        longitude: longitude,
        isActive: existing?.isActive ?? true,
        updatedAt: DateTime.now(),
      );

      await _syncManager.upsertRoom(room);

      if (imageBytes != null && imageBytes.isNotEmpty) {
        try {
          final uploadedUrl = await _storageService.uploadRoomImage(
            roomId: roomId,
            bytes: imageBytes,
            fileName: imageFileName ?? '$roomId.jpg',
          );
          final resolvedUrl =
              _syncManager.remoteApi.resolveImageUrl(uploadedUrl);
          await _localDatabase.upsertRoom(room.copyWith(imageUrl: resolvedUrl));
        } catch (e) {
          debugPrint('Error uploading room image: $e');
          await load();
          return 'Room saved, but the photo failed to upload. Please try again.';
        }
      }

      // Reload rooms from database to ensure consistency
      await load();
      return null;
    } catch (e) {
      debugPrint('Error updating room: $e');
      return 'Unable to update room: ${e.toString()}';
    } finally {
      _creating = false;
      notifyListeners();
    }
  }

  Future<String?> deleteRoom(String roomId) async {
    if (_deleting.contains(roomId)) {
      return 'Delete already in progress.';
    }

    _deleting.add(roomId);
    notifyListeners();
    try {
      await _syncManager.deleteRoom(roomId);
      _rooms.removeWhere((room) => room.id == roomId);
      notifyListeners();
      return null;
    } catch (_) {
      return 'Unable to delete room. Please try again.';
    } finally {
      final removed = _deleting.remove(roomId);
      if (removed) {
        notifyListeners();
      }
    }
  }
}
