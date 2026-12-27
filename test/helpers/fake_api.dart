import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';
import 'package:meeting_room_booking/core/network/session_store.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';

/// In-memory fake of the MRBS `/v1` HTTP API behind [MockClient] for tests.
class FakeApi {
  FakeApi({
    this.currentUserId = 'user-1',
    this.currentUserRole = 'member',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  String currentUserId;
  String currentUserRole;
  final DateTime Function() _clock;

  Map<String, dynamic> settings = {
    'businessStartHour': 8,
    'businessEndHour': 20,
    'maxBookingMinutes': 240,
    'bookingHorizonDays': 30,
    'confirmationMode': 'auto_confirm_checkin',
    'checkInWindowMinutes': 15,
    'reminderMinutesBefore': 15,
    'siteUtcOffsetMinutes': 330,
  };

  final Map<String, Map<String, dynamic>> rooms = {};
  final Map<String, Map<String, dynamic>> amenities = {};
  final Map<String, Map<String, dynamic>> users = {};
  final Map<String, Map<String, dynamic>> bookings = {};

  int pageSize = 100;
  FutureOr<http.Response?> Function(http.Request request)? onRequest;

  RemoteApi createRemoteApi({DateTime Function()? clock}) {
    final client = ApiClient(
      baseUrl: 'https://example.test',
      httpClient: createClient(),
      sessionStore: MemorySessionStore(),
      clock: clock ?? _clock,
    );
    return RemoteApi(client);
  }

  MockClient createClient() {
    return MockClient((request) async {
      final override = await onRequest?.call(request);
      if (override != null) return override;

      final path = request.url.path;
      final stripped = path.startsWith('/v1') ? path.substring(3) : path;
      final method = request.method;

      if (method == 'GET' && stripped == '/settings') {
        return _json(200, settings);
      }
      if (method == 'PUT' && stripped == '/settings') {
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {
          'businessStartHour',
          'businessEndHour',
          'maxBookingMinutes',
          'bookingHorizonDays',
          'confirmationMode',
          'checkInWindowMinutes',
          'reminderMinutesBefore',
          'siteUtcOffsetMinutes',
        });
        if (err != null) return err;
        settings = body;
        return _json(200, settings);
      }

      if (method == 'GET' && stripped == '/rooms') {
        return _paged(rooms.values.toList(), request.url.queryParameters);
      }
      if (method == 'PUT' && stripped.startsWith('/rooms/')) {
        final id = stripped.substring('/rooms/'.length);
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {
          'name',
          'capacity',
          'location',
          'description',
          'imageUrl',
          'amenityIds',
          'latitude',
          'longitude',
          'isActive',
        });
        if (err != null) return err;
        final saved = {...body, 'id': id, 'updatedAt': _nowIso()};
        rooms[id] = saved;
        return _json(200, saved);
      }
      if (method == 'DELETE' && stripped.startsWith('/rooms/')) {
        final id = stripped.substring('/rooms/'.length);
        rooms.remove(id);
        return http.Response('', 204);
      }

      if (method == 'GET' && stripped == '/amenities') {
        return _paged(amenities.values.toList(), request.url.queryParameters);
      }
      if (method == 'PUT' && stripped.startsWith('/amenities/')) {
        final id = stripped.substring('/amenities/'.length);
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {
          'name',
          'description',
          'icon',
        });
        if (err != null) return err;
        final saved = {...body, 'id': id, 'updatedAt': _nowIso()};
        amenities[id] = saved;
        return _json(200, saved);
      }
      if (method == 'DELETE' && stripped.startsWith('/amenities/')) {
        final id = stripped.substring('/amenities/'.length);
        amenities.remove(id);
        return http.Response('', 204);
      }

      if (method == 'GET' && stripped == '/users') {
        if (currentUserRole != 'admin') {
          return _error(403, 'forbidden', 'Admin access required.');
        }
        return _paged(users.values.toList(), request.url.queryParameters);
      }
      if (method == 'PATCH' && stripped.startsWith('/users/')) {
        final id = stripped.substring('/users/'.length);
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {'role', 'isActive'});
        if (err != null) return err;
        final existing = users[id] ?? {'id': id};
        final updated = {...existing, ...body, 'updatedAt': _nowIso()};
        users[id] = updated;
        return _json(200, updated);
      }
      if (method == 'POST' && stripped.endsWith('/password-reset')) {
        return _json(201, {
          'code': 'RESET123',
          'expiresAt': _clock()
              .toUtc()
              .add(const Duration(minutes: 30))
              .toIso8601String(),
        });
      }

      if (method == 'GET' && stripped == '/bookings') {
        final qp = request.url.queryParameters;
        var list = bookings.values.toList();
        if (qp['mine'] == 'true') {
          list = list.where((b) => b['userId'] == currentUserId).toList();
        } else if (qp['from'] != null && qp['to'] != null) {
          final from = DateTime.parse(qp['from']!).toUtc();
          final to = DateTime.parse(qp['to']!).toUtc();
          list = list.where((b) {
            final start = _parseTime(b['startTime']);
            final end = _parseTime(b['endTime']);
            return start.isBefore(to) && end.isAfter(from);
          }).toList();
        }
        return _paged(list, qp);
      }

      if (method == 'PUT' && stripped.startsWith('/bookings/')) {
        final id = stripped.substring('/bookings/'.length);
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {
          'roomId',
          'startTime',
          'endTime',
          'title',
          'notes',
        });
        if (err != null) return err;
        final existing = bookings[id];
        if (existing != null) {
          if (existing['userId'] == currentUserId &&
              existing['roomId'] == body['roomId'] &&
              existing['startTime'] == body['startTime'] &&
              existing['endTime'] == body['endTime']) {
            return _json(200, existing);
          }
          return _error(409, 'id_taken', 'Booking ID is already taken.');
        }

        final roomId = body['roomId'] as String;
        final start = DateTime.parse(body['startTime'] as String).toUtc();
        final end = DateTime.parse(body['endTime'] as String).toUtc();
        if (_hasConflict(roomId, start, end, excludeId: id)) {
          return _error(
            409,
            'room_taken',
            'That room is already booked at this time.',
          );
        }

        final mode = settings['confirmationMode'] as String?;
        final status = mode == 'approval' ? 'pending' : 'confirmed';
        final now = _nowIso();
        final saved = {
          'id': id,
          'roomId': roomId,
          'userId': currentUserId,
          'startTime': start.toIso8601String(),
          'endTime': end.toIso8601String(),
          'status': status,
          'title': body['title'],
          'notes': body['notes'],
          'checkedIn': false,
          'createdAt': now,
          'updatedAt': now,
        };
        bookings[id] = saved;
        return _json(201, saved);
      }

      if (method == 'PATCH' && stripped.startsWith('/bookings/')) {
        final id = stripped.substring('/bookings/'.length);
        final existing = bookings[id];
        if (existing == null) {
          return _error(404, 'not_found', 'Booking not found.');
        }
        if (existing['status'] == 'cancelled' ||
            existing['status'] == 'rejected') {
          return _error(
            409,
            'invalid_transition',
            'Booking is already ${existing['status']}.',
          );
        }
        final body = _decode(request);
        final err = _rejectUnknownFields(body, const {
          'roomId',
          'startTime',
          'endTime',
          'title',
          'notes',
        });
        if (err != null) return err;
        final roomId =
            (body['roomId'] as String?) ?? existing['roomId'] as String;
        final start = DateTime.parse(
          (body['startTime'] as String?) ?? existing['startTime'] as String,
        ).toUtc();
        final end = DateTime.parse(
          (body['endTime'] as String?) ?? existing['endTime'] as String,
        ).toUtc();
        if (_hasConflict(roomId, start, end, excludeId: id)) {
          return _error(
            409,
            'room_taken',
            'That room is already booked at this time.',
          );
        }
        final saved = {
          ...existing,
          ...body,
          'updatedAt': _nowIso(),
        };
        bookings[id] = saved;
        return _json(200, saved);
      }

      if (method == 'POST' && stripped.startsWith('/bookings/')) {
        final parts = stripped.split('/');
        if (parts.length == 4) {
          final id = parts[2];
          final action = parts[3];
          final existing = bookings[id];
          if (existing == null) {
            return _error(404, 'not_found', 'Booking not found.');
          }
          final updated = Map<String, dynamic>.from(existing);
          if (action == 'cancel') {
            updated['status'] = 'cancelled';
          } else if (action == 'approve') {
            updated['status'] = 'confirmed';
          } else if (action == 'reject') {
            updated['status'] = 'rejected';
          } else if (action == 'check-in') {
            updated['checkedIn'] = true;
          }
          updated['updatedAt'] = _nowIso();
          bookings[id] = updated;
          return _json(200, updated);
        }
      }

      if (method == 'DELETE' && stripped.startsWith('/bookings/')) {
        final id = stripped.substring('/bookings/'.length);
        bookings.remove(id);
        return http.Response('', 204);
      }

      return _error(404, 'not_found', 'Route not found: $method $stripped');
    });
  }

  bool _hasConflict(
    String roomId,
    DateTime start,
    DateTime end, {
    required String excludeId,
  }) {
    for (final b in bookings.values) {
      if (b['id'] == excludeId) continue;
      if (b['roomId'] != roomId) continue;
      final status = b['status'] as String?;
      if (status != 'pending' && status != 'confirmed') continue;
      final bStart = _parseTime(b['startTime']);
      final bEnd = _parseTime(b['endTime']);
      if (start.isBefore(bEnd) && end.isAfter(bStart)) {
        return true;
      }
    }
    return false;
  }

  http.Response _paged(
    List<Map<String, dynamic>> all,
    Map<String, String> qp,
  ) {
    final limit = int.tryParse(qp['limit'] ?? '') ?? pageSize;
    final offset = int.tryParse(qp['cursor'] ?? '') ?? 0;
    final end = (offset + limit) < all.length ? (offset + limit) : all.length;
    final items = offset < all.length
        ? all.sublist(offset, end)
        : <Map<String, dynamic>>[];
    final nextCursor = end < all.length ? '$end' : null;
    return _json(200, {'items': items, 'nextCursor': nextCursor});
  }

  http.Response? _rejectUnknownFields(
    Map<String, dynamic> body,
    Set<String> allowed,
  ) {
    for (final key in body.keys) {
      if (!allowed.contains(key)) {
        return _error(400, 'invalid_request', 'Unknown field: $key');
      }
    }
    return null;
  }

  Map<String, dynamic> _decode(http.Request request) {
    if (request.body.isEmpty) return {};
    return jsonDecode(request.body) as Map<String, dynamic>;
  }

  String _nowIso() => _clock().toUtc().toIso8601String();

  static DateTime _parseTime(dynamic value) {
    if (value is DateTime) return value.toUtc();
    return DateTime.parse(value as String).toUtc();
  }

  http.Response _json(int status, Map<String, dynamic> body) {
    return http.Response(
      jsonEncode(
        body,
        toEncodable: (o) => o is DateTime ? o.toIso8601String() : o,
      ),
      status,
      headers: {'content-type': 'application/json'},
    );
  }

  http.Response _error(int status, String code, String message) {
    return _json(status, {
      'error': {'code': code, 'message': message, 'requestId': 'req-1'},
    });
  }
}

class MemorySessionStore implements SessionStore {
  String? _accessToken = 'test-access-token';
  DateTime? _accessTokenExpiresAt =
      DateTime.now().toUtc().add(const Duration(hours: 1));
  String? _refreshToken = 'test-refresh-token';
  UserProfile? _lastUser;
  final _controller = StreamController<UserProfile?>.broadcast();

  @override
  String? get accessToken => _accessToken;

  @override
  DateTime? get accessTokenExpiresAt => _accessTokenExpiresAt;

  @override
  String? get refreshToken => _refreshToken;

  @override
  UserProfile? get lastUser => _lastUser;

  @override
  Stream<UserProfile?> get userChanges => _controller.stream;

  @override
  Future<void> saveSession({
    required UserProfile user,
    required String accessToken,
    required DateTime accessTokenExpiresAt,
    required String refreshToken,
  }) async {
    _lastUser = user;
    _accessToken = accessToken;
    _accessTokenExpiresAt = accessTokenExpiresAt;
    _refreshToken = refreshToken;
    _controller.add(user);
  }

  @override
  Future<void> saveUser(UserProfile user) async {
    _lastUser = user;
    _controller.add(user);
  }

  @override
  Future<void> clear() async {
    _accessToken = null;
    _accessTokenExpiresAt = null;
    _refreshToken = null;
    _lastUser = null;
    _controller.add(null);
  }
}
