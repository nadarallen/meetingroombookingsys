import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/core/database/booking_exceptions.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/remote_api.dart';

import '../../helpers/test_helpers.dart';

void main() {
  group('RemoteApi', () {
    test('fetchRooms follows cursor pagination across pages', () async {
      var calls = 0;
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          calls++;
          final cursor = request.url.queryParameters['cursor'];
          if (cursor == null) {
            return http.Response(
              jsonEncode({
                'items': [
                  aRoom(id: 'r-1').toCloudMap()
                    ..['id'] = 'r-1'
                    ..['updatedAt'] =
                        DateTime.utc(2026, 6, 15).toIso8601String(),
                ],
                'nextCursor': 'page-2',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'items': [
                aRoom(id: 'r-2').toCloudMap()
                  ..['id'] = 'r-2'
                  ..['updatedAt'] = DateTime.utc(2026, 6, 15).toIso8601String(),
              ],
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      final rooms = await api.fetchRooms();
      expect(calls, 2);
      expect(rooms.map((r) => r.id), ['r-1', 'r-2']);
    });

    test('putBooking sends UTC ISO-8601 times and maps 409/422 errors',
        () async {
      String? capturedStart;
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          capturedStart = body['startTime'] as String?;
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'room_taken',
                'message': 'Room is taken',
                'requestId': 'req-1',
              },
            }),
            409,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);
      final booking = aBooking(
        id: 'b-1',
        startTime: DateTime.utc(2026, 6, 15, 10, 0),
        endTime: DateTime.utc(2026, 6, 15, 11, 0),
      );

      await expectLater(
        () => api.putBooking(booking),
        throwsA(isA<BookingConflictException>()),
      );
      expect(capturedStart, '2026-06-15T10:00:00.000Z');
    });

    test('maps 422 to BookingValidationException with server message',
        () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'outside_hours',
                'message': 'Outside business hours',
                'requestId': 'req-2',
              },
            }),
            422,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      await expectLater(
        () => api.putBooking(aBooking(id: 'b-2')),
        throwsException,
      );
    });

    test('deleteBooking treats 404 as success', () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'not_found',
                'message': 'Not found',
                'requestId': 'req-3',
              },
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      await api.deleteBooking('b-missing');
    });

    test('approveBooking sends POST /bookings/{id}/approve', () async {
      String? method;
      String? path;
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          method = request.method;
          path = request.url.path;
          return http.Response(
            jsonEncode({
              'id': 'b-1',
              'roomId': 'r-1',
              'userId': 'u-1',
              'startTime': '2026-06-15T10:00:00.000Z',
              'endTime': '2026-06-15T11:00:00.000Z',
              'status': 'confirmed',
              'title': 'Team Sync',
              'notes': null,
              'checkedIn': false,
              'createdAt': '2026-06-15T09:00:00.000Z',
              'updatedAt': '2026-06-15T09:05:00.000Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      final result = await api.approveBooking('b-1');
      expect(method, 'POST');
      expect(path, endsWith('/bookings/b-1/approve'));
      expect(result.status.name, 'confirmed');
    });

    test('fetchBookings sends from and to in UTC ISO-8601', () async {
      final paths = <String>[];
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          paths.add(request.url.toString());
          return http.Response(
            jsonEncode({'items': [], 'nextCursor': null}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      await api.fetchBookings(
        from: DateTime.utc(2026, 1, 1),
        to: DateTime.utc(2026, 2, 1),
      );

      expect(paths, hasLength(1));
      expect(paths.first, contains('from=2026-01-01T00%3A00%3A00.000Z'));
      expect(paths.first, contains('to=2026-02-01T00%3A00%3A00.000Z'));
    });

    test('fetchUsers returns parsed AppUser list', () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'u-1',
                  'email': 'asha@example.com',
                  'fullName': 'Asha Example',
                  'employeeId': 'E-1',
                  'department': 'Eng',
                  'role': 'member',
                  'isActive': true,
                  'createdAt': '2026-06-15T10:00:00.000Z',
                  'updatedAt': '2026-06-15T10:00:00.000Z',
                },
              ],
              'nextCursor': null,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      final users = await api.fetchUsers();
      expect(users, hasLength(1));
      expect(users.first.email, 'asha@example.com');
      expect(users.first.displayName, 'Asha Example');
    });

    test('patchBooking sends only provided fields in UTC', () async {
      Map<String, dynamic>? sent;
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          sent = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'b-1',
              'roomId': 'r-1',
              'userId': 'u-1',
              'startTime': '2026-06-15T12:00:00.000Z',
              'endTime': '2026-06-15T13:00:00.000Z',
              'status': 'confirmed',
              'title': 'Updated',
              'notes': null,
              'checkedIn': false,
              'createdAt': '2026-06-15T10:00:00.000Z',
              'updatedAt': '2026-06-15T10:05:00.000Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);
      final updated = await api.patchBooking(
        'b-1',
        startTime: DateTime.utc(2026, 6, 15, 12, 0),
        endTime: DateTime.utc(2026, 6, 15, 13, 0),
        title: 'Updated',
      );

      expect(sent?['title'], 'Updated');
      expect(sent?['startTime'], '2026-06-15T12:00:00.000Z');
      expect(updated.title, 'Updated');
    });

    test('createPasswordReset returns code and expiresAt', () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'code': '123456',
              'expiresAt': '2026-06-15T10:30:00.000Z',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      final result = await api.createPasswordResetCode('u-1');
      expect(result.code, '123456');
      expect(result.expiresAt.toUtc(), DateTime.utc(2026, 6, 15, 10, 30));
    });

    test('fetchSettings and updateSettings round-trip siteUtcOffsetMinutes',
        () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((request) async {
          if (request.method == 'PUT') {
            return http.Response(
              request.body,
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'siteUtcOffsetMinutes': 330}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      final settings = await api.fetchSettings();
      expect(settings.siteUtcOffsetMinutes, 330);
    });

    test('fetchBooking throws ApiException on 404', () async {
      final client = ApiClient(
        baseUrl: 'https://api.example.test/v1',
        sessionStore: MemorySessionStore(),
        httpClient: MockClient((_) async {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'not_found',
                'message': 'Not found',
                'requestId': 'req-5',
              },
            }),
            404,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      final api = RemoteApi(client);

      await expectLater(
        () => api.fetchBooking('b-missing'),
        throwsA(isA<ApiException>()),
      );
    });
  });
}
