import 'dart:async';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/session_store.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/errors/auth_failure.dart';
import '../../domain/repositories/auth_repository.dart';

class AuthRepositoryImpl implements AuthRepository {
  AuthRepositoryImpl(this._client, this._sessionStore);

  final ApiClient _client;
  final SessionStore _sessionStore;

  @override
  Stream<UserProfile?> userStream() {
    StreamSubscription<UserProfile?>? storeSub;
    late final StreamController<UserProfile?> controller;

    controller = StreamController<UserProfile?>(
      onListen: () {
        final cached = _sessionStore.lastUser;
        if (!controller.isClosed) {
          controller.add(cached);
        }

        storeSub = _sessionStore.userChanges.listen(
          (user) {
            if (!controller.isClosed) {
              controller.add(user);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
        );

        if (cached != null || _sessionStore.refreshToken != null) {
          unawaited(refreshUser());
        }
      },
      onCancel: () async {
        await storeSub?.cancel();
      },
    );

    return controller.stream;
  }

  @override
  Future<void> refreshUser() async {
    if (_sessionStore.refreshToken == null &&
        _sessionStore.accessToken == null) {
      return;
    }

    try {
      final data = await _client.get('/me');
      if (data == null) return;
      final id = data['id'];
      if (id is! String || id.isEmpty) return;
      // Do not resurrect a signed-out session or overwrite a different user.
      if (_sessionStore.refreshToken == null &&
          _sessionStore.accessToken == null) {
        return;
      }
      final storedUser = _sessionStore.lastUser;
      if (storedUser == null || storedUser.uid != id) {
        return;
      }
      final user = UserProfile.fromMap(id, data);
      await _sessionStore.saveUser(user);
    } on ApiException catch (e) {
      if (e.isTemporary) {
        // Keep stored user when offline or server is temporarily unavailable.
        return;
      }
      if (e.code == 'unauthenticated' ||
          e.code == 'invalid_refresh_token' ||
          e.code == 'account_disabled') {
        await _sessionStore.clear();
      }
    }
  }

  @override
  Future<void> login(String email, String password) async {
    try {
      final data = await _client.post(
        '/auth/login',
        body: {'email': email, 'password': password},
        authenticated: false,
      );
      await _saveSessionResponse(data);
    } on ApiException catch (e) {
      throw AuthFailure(e.message);
    }
  }

  @override
  Future<UserProfile> register({
    required String fullName,
    required String email,
    required String employeeId,
    required String department,
    required String password,
  }) async {
    try {
      final data = await _client.post(
        '/auth/register',
        body: {
          'email': email,
          'password': password,
          'fullName': fullName,
          'employeeId': employeeId,
          'department': department,
        },
        authenticated: false,
      );
      return await _saveSessionResponse(data);
    } on ApiException catch (e) {
      throw AuthFailure(e.message);
    }
  }

  @override
  Future<UserProfile> updateProfile(UserProfile profile) async {
    try {
      final data = await _client.patch(
        '/me',
        body: {
          'fullName': profile.fullName,
          'employeeId': profile.employeeId,
          'department': profile.department,
        },
      );
      if (data == null) {
        throw const AuthFailure('Unable to update profile.');
      }
      final id = data['id'] as String? ?? profile.uid;
      final updated = UserProfile.fromMap(id, data);
      await _sessionStore.saveUser(updated);
      return updated;
    } on ApiException catch (e) {
      throw AuthFailure(e.message);
    }
  }

  @override
  Future<void> resetPassword(
    String email,
    String code,
    String newPassword,
  ) async {
    try {
      await _client.post(
        '/auth/password-reset',
        body: {
          'email': email,
          'code': code,
          'newPassword': newPassword,
        },
        authenticated: false,
      );
    } on ApiException catch (e) {
      throw AuthFailure(e.message);
    }
  }

  @override
  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    try {
      await _client.post(
        '/auth/password',
        body: {
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        },
      );
    } on ApiException catch (e) {
      throw AuthFailure(e.message);
    }
  }

  @override
  Future<void> logout() async {
    final refreshToken = _sessionStore.refreshToken;
    try {
      if (refreshToken != null && refreshToken.isNotEmpty) {
        await _client.post(
          '/auth/logout',
          body: {'refreshToken': refreshToken},
          authenticated: false,
        );
      }
    } on ApiException {
      // Clear local session even when the server cannot be reached.
    } finally {
      await _sessionStore.clear();
    }
  }

  Future<UserProfile> _saveSessionResponse(Map<String, dynamic>? data) async {
    if (data == null) {
      throw const AuthFailure('Invalid server response.');
    }

    final UserProfile user;
    final String accessToken;
    final DateTime expiresAt;
    final String refreshToken;
    try {
      final userMap = data['user'];
      final rawAccessToken = data['accessToken'];
      final expiresAtRaw = data['accessTokenExpiresAt'];
      final rawRefreshToken = data['refreshToken'];

      if (userMap is! Map<String, dynamic> ||
          rawAccessToken is! String ||
          expiresAtRaw is! String ||
          rawRefreshToken is! String) {
        throw const AuthFailure('Invalid server response.');
      }

      final id = userMap['id'];
      if (id is! String || id.isEmpty) {
        throw const AuthFailure('Invalid user profile.');
      }

      user = UserProfile.fromMap(id, userMap);
      expiresAt = DateTime.parse(expiresAtRaw).toUtc();
      accessToken = rawAccessToken;
      refreshToken = rawRefreshToken;
    } on AuthFailure {
      rethrow;
    } catch (_) {
      throw const AuthFailure('Invalid server response.');
    }

    await _sessionStore.saveSession(
      user: user,
      accessToken: accessToken,
      accessTokenExpiresAt: expiresAt,
      refreshToken: refreshToken,
    );
    return user;
  }
}
