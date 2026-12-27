import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meeting_room_booking/core/network/api_client.dart';
import 'package:meeting_room_booking/core/network/session_store.dart';
import 'package:meeting_room_booking/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:meeting_room_booking/features/auth/domain/entities/user_profile.dart';
import 'package:meeting_room_booking/features/auth/domain/errors/auth_failure.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const testUser = UserProfile(
    uid: 'user-1',
    fullName: 'Asha Example',
    email: 'asha@example.com',
    employeeId: 'EMP-1',
    department: 'Engineering',
  );

  test('offline start shows the stored user', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);
    final now = DateTime.utc(2026, 12, 27, 10, 0, 0);

    await store.saveSession(
      user: testUser,
      accessToken: 'access-1',
      accessTokenExpiresAt: now.add(const Duration(minutes: 10)),
      refreshToken: 'refresh-1',
    );

    final mockHttp = MockClient((request) async {
      throw http.ClientException('Offline');
    });

    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      httpClient: mockHttp,
      sessionStore: store,
      clock: () => now,
    );
    final repo = AuthRepositoryImpl(client, store);

    final firstUser = await repo.userStream().first;
    expect(firstUser?.uid, testUser.uid);
    expect(firstUser?.fullName, testUser.fullName);
    expect(store.refreshToken, 'refresh-1');
  });

  test('logout without a network clears local session', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);
    final now = DateTime.utc(2026, 12, 27, 10, 0, 0);

    await store.saveSession(
      user: testUser,
      accessToken: 'access-1',
      accessTokenExpiresAt: now.add(const Duration(minutes: 10)),
      refreshToken: 'refresh-1',
    );

    final mockHttp = MockClient((request) async {
      throw http.ClientException('Offline');
    });

    final client = ApiClient(
      baseUrl: 'https://api.example.test',
      httpClient: mockHttp,
      sessionStore: store,
      clock: () => now,
    );
    final repo = AuthRepositoryImpl(client, store);

    await repo.logout();

    expect(store.refreshToken, isNull);
    expect(store.accessToken, isNull);
    expect(store.lastUser, isNull);
  });

  test('login saves session and emits user', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);
    final now = DateTime.utc(2026, 12, 27, 10, 0, 0);

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/v1/auth/login') {
        return http.Response(
          jsonEncode({
            'user': {'id': testUser.uid, ...testUser.toMap()},
            'accessToken': 'access-1',
            'accessTokenExpiresAt':
                now.add(const Duration(minutes: 15)).toIso8601String(),
            'refreshToken': 'refresh-1',
          }),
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
    final repo = AuthRepositoryImpl(client, store);

    await repo.login('asha@example.com', 'correct horse battery');

    expect(store.accessToken, 'access-1');
    expect(store.refreshToken, 'refresh-1');
    expect(store.lastUser?.email, 'asha@example.com');
  });

  test('late refreshUser response after logout does not save user', () async {
    final now = DateTime.utc(2026, 12, 27, 9, 0);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);
    await store.saveSession(
      user: testUser,
      accessToken: 'access-1',
      accessTokenExpiresAt: now.add(const Duration(minutes: 15)),
      refreshToken: 'refresh-1',
    );

    final meGate = Completer<void>();
    final mockHttp = MockClient((request) async {
      if (request.url.path == '/v1/me') {
        await meGate.future;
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
    final repo = AuthRepositoryImpl(client, store);

    final refreshFuture = repo.refreshUser();
    await Future<void>.delayed(Duration.zero);
    await store.clear();
    meGate.complete();
    await refreshFuture;

    expect(store.lastUser, isNull);
    expect(store.refreshToken, isNull);
  });

  test('unexpected JSON in 200 login response throws AuthFailure', () async {
    final now = DateTime.utc(2026, 12, 27, 9, 0);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = SharedPreferencesSessionStore(prefs);

    final mockHttp = MockClient((request) async {
      if (request.url.path == '/v1/auth/login') {
        return http.Response(
          jsonEncode({
            'user': {'id': testUser.uid, ...testUser.toMap()},
            'accessToken': 'access-1',
            'accessTokenExpiresAt': 'not-a-date',
            'refreshToken': 'refresh-1',
          }),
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
    final repo = AuthRepositoryImpl(client, store);

    await expectLater(
      repo.login('asha@example.com', 'correct horse battery'),
      throwsA(isA<AuthFailure>()),
    );
  });
}
