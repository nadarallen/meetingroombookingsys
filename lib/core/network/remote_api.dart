import '../database/booking_exceptions.dart';
import '../database/booking_validator.dart';
import '../database/models/amenity.dart';
import '../database/models/app_settings.dart';
import '../database/models/app_user.dart';
import '../database/models/booking.dart';
import '../database/models/room.dart';
import 'api_client.dart';

class PasswordResetCode {
  const PasswordResetCode({
    required this.code,
    required this.expiresAt,
  });

  final String code;
  final DateTime expiresAt;
}

/// Typed HTTP client for the MRBS `/v1` API.
class RemoteApi {
  RemoteApi(this._client, {int pageLimit = _defaultPageLimit})
      : _pageLimit = pageLimit;

  final ApiClient _client;
  final int _pageLimit;

  static const int _defaultPageLimit = 100;

  String? resolveImageUrl(String? url) {
    if (url == null || url.isEmpty) return url;
    return _client.resolveUrl(url);
  }

  String? _toServerImageUrl(String? url) {
    if (url == null || url.isEmpty) return url;
    if (url.startsWith('/v1/images/')) return url;
    final parsed = Uri.tryParse(url);
    final base = Uri.tryParse(_client.baseUrl);
    if (parsed != null &&
        base != null &&
        parsed.hasScheme &&
        parsed.scheme == base.scheme &&
        parsed.host == base.host &&
        parsed.port == base.port &&
        parsed.path.startsWith('/v1/images/')) {
      return parsed.path;
    }
    return url;
  }

  Future<AppSettings> fetchSettings() async {
    final data = await _client.get('/settings');
    return AppSettings.fromCloudMap(data);
  }

  Future<AppSettings> updateSettings(AppSettings settings) async {
    final data = await _client.put(
      '/settings',
      body: {
        'businessStartHour': settings.businessStartHour,
        'businessEndHour': settings.businessEndHour,
        'maxBookingMinutes': settings.maxBookingMinutes,
        'bookingHorizonDays': settings.bookingHorizonDays,
        'confirmationMode': settings.confirmationMode.value,
        'checkInWindowMinutes': settings.checkInWindowMinutes,
        'reminderMinutesBefore': settings.reminderMinutesBefore,
        'siteUtcOffsetMinutes': settings.siteUtcOffsetMinutes,
      },
    );
    return AppSettings.fromCloudMap(data);
  }

  Future<List<Room>> fetchRooms() {
    return _fetchAllPages(
      '/rooms?limit=$_pageLimit',
      (item) {
        final room = Room.fromCloudMap(item['id'] as String, item);
        final resolved = resolveImageUrl(room.imageUrl);
        return resolved == room.imageUrl
            ? room
            : room.copyWith(imageUrl: resolved);
      },
    );
  }

  Future<Room> upsertRoom(Room room) async {
    final body = <String, dynamic>{
      'name': room.name,
      'capacity': room.capacity,
      'location': room.location,
      'description': room.description,
      'imageUrl': _toServerImageUrl(room.imageUrl),
      'amenityIds': room.amenityIds,
      'latitude': room.latitude,
      'longitude': room.longitude,
      'isActive': room.isActive,
    };
    final data = await _client.put('/rooms/${room.id}', body: body);
    final map = data ?? const <String, dynamic>{};
    final saved = Room.fromCloudMap(
      (map['id'] as String?) ?? room.id,
      map,
    );
    final resolved = resolveImageUrl(saved.imageUrl);
    return resolved == saved.imageUrl
        ? saved
        : saved.copyWith(imageUrl: resolved);
  }

  Future<void> deleteRoom(String id) async {
    await _client.delete('/rooms/$id');
  }

  Future<List<Amenity>> fetchAmenities() {
    return _fetchAllPages(
      '/amenities?limit=$_pageLimit',
      (item) => Amenity.fromCloudMap(item['id'] as String, item),
    );
  }

  Future<Amenity> upsertAmenity(Amenity amenity) async {
    final body = <String, dynamic>{
      'name': amenity.name,
      'description': amenity.description,
      'icon': amenity.icon,
    };
    final data = await _client.put('/amenities/${amenity.id}', body: body);
    final map = data ?? const <String, dynamic>{};
    return Amenity.fromCloudMap(
      (map['id'] as String?) ?? amenity.id,
      map,
    );
  }

  Future<void> deleteAmenity(String id) async {
    await _client.delete('/amenities/$id');
  }

  Future<List<AppUser>> fetchUsers({String? query}) {
    final q = query != null && query.isNotEmpty
        ? '&query=${Uri.encodeQueryComponent(query)}'
        : '';
    return _fetchAllPages(
      '/users?limit=$_pageLimit$q',
      (item) => AppUser.fromCloudMap(item['id'] as String, item),
    );
  }

  Future<AppUser> updateUser(
    String id, {
    String? role,
    bool? isActive,
  }) async {
    final body = <String, dynamic>{
      if (role != null) 'role': role,
      if (isActive != null) 'isActive': isActive,
    };
    final data = await _client.patch('/users/$id', body: body);
    final map = data ?? const <String, dynamic>{};
    return AppUser.fromCloudMap((map['id'] as String?) ?? id, map);
  }

  Future<PasswordResetCode> createPasswordResetCode(String userId) async {
    final data = await _client.post('/users/$userId/password-reset');
    final map = data ?? const <String, dynamic>{};
    return PasswordResetCode(
      code: map['code'] as String? ?? '',
      expiresAt: DateTime.parse(map['expiresAt'] as String).toLocal(),
    );
  }

  Future<Booking> fetchBooking(String id) async {
    try {
      final data = await _client.get('/bookings/$id');
      final map = data ?? const <String, dynamic>{};
      return Booking.fromCloudMap((map['id'] as String?) ?? id, map);
    } on ApiException catch (e) {
      throw _mapBookingError(e);
    }
  }

  Future<List<Booking>> fetchBookings({
    required DateTime from,
    required DateTime to,
    String? roomId,
    String? status,
  }) {
    final params = <String>[
      'from=${Uri.encodeQueryComponent(from.toUtc().toIso8601String())}',
      'to=${Uri.encodeQueryComponent(to.toUtc().toIso8601String())}',
      'limit=$_pageLimit',
      if (roomId != null && roomId.isNotEmpty)
        'roomId=${Uri.encodeQueryComponent(roomId)}',
      if (status != null && status.isNotEmpty)
        'status=${Uri.encodeQueryComponent(status)}',
    ];
    return _fetchAllPages(
      '/bookings?${params.join('&')}',
      (item) => Booking.fromCloudMap(item['id'] as String, item),
    );
  }

  Future<List<Booking>> fetchMyBookings() {
    return _fetchAllPages(
      '/bookings?mine=true&limit=$_pageLimit',
      (item) => Booking.fromCloudMap(item['id'] as String, item),
    );
  }

  Future<Booking> putBooking(Booking booking) async {
    try {
      final data = await _client.put(
        '/bookings/${booking.id}',
        body: {
          'roomId': booking.roomId,
          'startTime': booking.startTime.toUtc().toIso8601String(),
          'endTime': booking.endTime.toUtc().toIso8601String(),
          'title': booking.title ?? '',
          'notes': booking.notes ?? '',
        },
      );
      final map = data ?? const <String, dynamic>{};
      return Booking.fromCloudMap((map['id'] as String?) ?? booking.id, map);
    } on ApiException catch (e) {
      throw _mapBookingError(e);
    }
  }

  Future<Booking> patchBooking(
    String id, {
    String? roomId,
    DateTime? startTime,
    DateTime? endTime,
    String? title,
    String? notes,
  }) async {
    try {
      final body = <String, dynamic>{
        if (roomId != null) 'roomId': roomId,
        if (startTime != null) 'startTime': startTime.toUtc().toIso8601String(),
        if (endTime != null) 'endTime': endTime.toUtc().toIso8601String(),
        if (title != null) 'title': title,
        if (notes != null) 'notes': notes,
      };
      final data = await _client.patch('/bookings/$id', body: body);
      final map = data ?? const <String, dynamic>{};
      return Booking.fromCloudMap((map['id'] as String?) ?? id, map);
    } on ApiException catch (e) {
      throw _mapBookingError(e);
    }
  }

  Future<Booking> cancelBooking(String id) => _bookingAction(id, 'cancel');

  Future<Booking> checkInBooking(String id) => _bookingAction(id, 'check-in');

  Future<Booking> approveBooking(String id) => _bookingAction(id, 'approve');

  Future<Booking> rejectBooking(String id) => _bookingAction(id, 'reject');

  Future<void> deleteBooking(String id) async {
    try {
      await _client.delete('/bookings/$id');
    } on ApiException catch (e) {
      if (e.statusCode == 404 || e.code == 'not_found') {
        return;
      }
      throw _mapBookingError(e);
    }
  }

  Future<Booking> _bookingAction(String id, String action) async {
    try {
      final data = await _client.post('/bookings/$id/$action');
      final map = data ?? const <String, dynamic>{};
      return Booking.fromCloudMap((map['id'] as String?) ?? id, map);
    } on ApiException catch (e) {
      throw _mapBookingError(e);
    }
  }

  Future<List<T>> _fetchAllPages<T>(
    String basePath,
    T Function(Map<String, dynamic> item) parse,
  ) async {
    final results = <T>[];
    String? cursor;
    do {
      final separator = basePath.contains('?') ? '&' : '?';
      final path = cursor == null
          ? basePath
          : '$basePath${separator}cursor=${Uri.encodeQueryComponent(cursor)}';
      final data = await _client.get(path);
      if (data == null) break;
      final items = data['items'];
      if (items is List) {
        for (final item in items) {
          if (item is Map<String, dynamic>) {
            results.add(parse(item));
          }
        }
      }
      final nextCursor = data['nextCursor'];
      cursor =
          nextCursor is String && nextCursor.isNotEmpty ? nextCursor : null;
    } while (cursor != null);
    return results;
  }

  Exception _mapBookingError(ApiException e) {
    if (e.code == 'room_taken' ||
        e.code == 'id_taken' ||
        e.code == 'invalid_transition') {
      return BookingConflictException(e.message);
    }
    if (e.statusCode == 422) {
      return BookingValidationException(e.message);
    }
    return e;
  }
}
