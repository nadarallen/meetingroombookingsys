import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/core/config/api_config.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/session_store.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const testUser = UserProfile(
    uid: 'user-1',
    fullName: 'Asha Example',
    email: 'asha@example.com',
    employeeId: 'EMP-1',
    department: 'Engineering',
  );

  Future<SharedPreferencesSessionStore> createStore({
    required DateTime expiresAt,
    String accessToken = 'access-1',
    String refreshToken = 'refresh-1',
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);
    await store.saveSession(
      user: testUser,
      accessToken: accessToken,
      accessTokenExpiresAt: expiresAt,
      refreshToken: refreshToken,
    );
    return store;
  }

  group('ApiClient', () {
    test('ten parallel requests with expired token cause exactly one refresh',
        () async {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final store = await createStore(
        expiresAt: now.subtract(const Duration(minutes: 1)),
      );

      var refreshCalls = 0;
      var meCalls = 0;

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/v1/auth/refresh') {
          refreshCalls += 1;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return http.Response(
            jsonEncode({
              'user': {
                'id': testUser.uid,
                ...testUser.toMap(),
              },
              'accessToken': 'access-2',
              'accessTokenExpiresAt':
                  now.add(const Duration(minutes: 15)).toIso8601String(),
              'refreshToken': 'refresh-2',
            }),
            200,
          );
        }
        if (request.url.path == '/v1/me') {
          meCalls += 1;
          expect(request.headers['Authorization'], 'Bearer access-2');
          return http.Response(
            jsonEncode({'id': testUser.uid, ...testUser.toMap()}),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      final results = await Future.wait(
        List.generate(10, (_) => client.get('/me')),
      );

      expect(results, hasLength(10));
      expect(refreshCalls, 1);
      expect(meCalls, 10);
      expect(store.refreshToken, 'refresh-2');
    });

    test('a repeat on token_expired is done once and not in a loop', () async {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final store = await createStore(
        expiresAt: now.add(const Duration(minutes: 10)),
      );

      var refreshCalls = 0;
      var meCalls = 0;

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/v1/auth/refresh') {
          refreshCalls += 1;
          return http.Response(
            jsonEncode({
              'user': {'id': testUser.uid, ...testUser.toMap()},
              'accessToken': 'access-2',
              'accessTokenExpiresAt':
                  now.add(const Duration(minutes: 15)).toIso8601String(),
              'refreshToken': 'refresh-2',
            }),
            200,
          );
        }
        if (request.url.path == '/v1/me') {
          meCalls += 1;
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'token_expired',
                'message': 'Token expired',
                'requestId': 'req-1',
              },
            }),
            401,
          );
        }
        return http.Response('Not found', 404);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.code, 'code', 'token_expired'),
        ),
      );
      expect(refreshCalls, 1);
      expect(meCalls, 2);
    });

    test('refresh that meets no network keeps the session', () async {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final store = await createStore(
        expiresAt: now.subtract(const Duration(minutes: 1)),
      );

      final mockHttp = MockClient((request) async {
        throw http.ClientException('No network');
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<ApiException>().having((e) => e.isTemporary, 'isTemporary', true),
        ),
      );
      expect(store.refreshToken, 'refresh-1');
      expect(store.lastUser?.uid, testUser.uid);
    });

    test('invalid_refresh_token clears store and user', () async {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final store = await createStore(
        expiresAt: now.subtract(const Duration(minutes: 1)),
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'invalid_refresh_token',
              'message': 'Invalid refresh token',
              'requestId': 'req-2',
            },
          }),
          401,
        );
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'invalid_refresh_token')
              .having((e) => e.isTemporary, 'isTemporary', false),
        ),
      );
      expect(store.refreshToken, isNull);
      expect(store.accessToken, isNull);
      expect(store.lastUser, isNull);
    });

    test('HTML with status 502 is temporary and does not crash', () async {
      final now = DateTime.utc(2026, 12, 27, 10, 0, 0);
      final store = await createStore(
        expiresAt: now.add(const Duration(minutes: 10)),
      );

      final mockHttp = MockClient((request) async {
        return http.Response('<html><body>Bad Gateway</body></html>', 502);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.isTemporary, 'isTemporary', true),
        ),
      );
    });

    test('late refresh response after logout does not restore old session',
        () async {
      final now = DateTime.utc(2026, 12, 27, 9, 0);
      final store = await createStore(
        expiresAt: now.subtract(const Duration(minutes: 1)),
        accessToken: 'expired-token',
        refreshToken: 'refresh-old',
      );

      final refreshGate = Completer<void>();
      final mockHttp = MockClient((request) async {
        if (request.url.path == '/v1/auth/refresh') {
          await refreshGate.future;
          return http.Response(
            jsonEncode({
              'user': {'id': testUser.uid, ...testUser.toMap()},
              'accessToken': 'access-old-new',
              'accessTokenExpiresAt':
                  now.add(const Duration(minutes: 15)).toIso8601String(),
              'refreshToken': 'refresh-old-2',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      final future = client.get('/me');
      await Future<void>.delayed(Duration.zero);
      await store.clear();
      refreshGate.complete();

      await expectLater(
        future,
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'unauthenticated'),
        ),
      );
      expect(store.refreshToken, isNull);
      expect(store.accessToken, isNull);
    });

    test(
        'unexpected JSON in 200 refresh response throws temporary ApiException',
        () async {
      final now = DateTime.utc(2026, 12, 27, 9, 0);
      final store = await createStore(
        expiresAt: now.subtract(const Duration(minutes: 1)),
        accessToken: 'expired-token',
      );

      final mockHttp = MockClient((request) async {
        if (request.url.path == '/v1/auth/refresh') {
          return http.Response(
            jsonEncode({
              'user': {'id': testUser.uid, ...testUser.toMap()},
              'accessToken': 'access-2',
              'accessTokenExpiresAt': 'not-a-date',
              'refreshToken': 'refresh-2',
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final client = ApiClient(
        baseUrl: 'https://api.example.test',
        httpClient: mockHttp,
        sessionStore: store,
        clock: () => now,
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 502)
              .having((e) => e.isTemporary, 'isTemporary', true),
        ),
      );
    });
  });

  group('ApiConfig', () {
    test('release configuration without an https address is invalid', () {
      expect(ApiConfig.isValidConfig(rawUrl: '', isRelease: true), isFalse);
      expect(
        ApiConfig.isValidConfig(
          rawUrl: 'http://10.0.2.2:8080',
          isRelease: true,
        ),
        isFalse,
      );
      expect(
        ApiConfig.isValidConfig(
          rawUrl: 'https://api.example.test',
          isRelease: true,
        ),
        isTrue,
      );
      expect(ApiConfig.isValidConfig(rawUrl: '', isRelease: false), isTrue);
    });
  });
}
