import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/auth/domain/entities/user_profile.dart';

abstract class SessionStore {
  String? get accessToken;
  DateTime? get accessTokenExpiresAt;
  String? get refreshToken;
  UserProfile? get lastUser;

  Stream<UserProfile?> get userChanges;

  Future<void> saveSession({
    required UserProfile user,
    required String accessToken,
    required DateTime accessTokenExpiresAt,
    required String refreshToken,
  });

  Future<void> saveUser(UserProfile user);

  Future<void> clear();
}

class SharedPreferencesSessionStore implements SessionStore {
  SharedPreferencesSessionStore(this._preferences);

  final SharedPreferences _preferences;

  static const _refreshTokenKey = 'api_refresh_token';
  static const _lastUserKey = 'api_last_user';

  String? _accessToken;
  DateTime? _accessTokenExpiresAt;
  final StreamController<UserProfile?> _userController =
      StreamController<UserProfile?>.broadcast();

  @override
  String? get accessToken => _accessToken;

  @override
  DateTime? get accessTokenExpiresAt => _accessTokenExpiresAt;

  @override
  String? get refreshToken => _preferences.getString(_refreshTokenKey);

  @override
  UserProfile? get lastUser {
    final raw = _preferences.getString(_lastUserKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final id = decoded['id'] as String?;
      if (id == null || id.isEmpty) return null;
      return UserProfile.fromMap(id, decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<UserProfile?> get userChanges => _userController.stream;

  @override
  Future<void> saveSession({
    required UserProfile user,
    required String accessToken,
    required DateTime accessTokenExpiresAt,
    required String refreshToken,
  }) async {
    // Save the new refresh token before the new access token is used.
    await _preferences.setString(_refreshTokenKey, refreshToken);
    await _preferences.setString(_lastUserKey, _encodeUser(user));
    _accessToken = accessToken;
    _accessTokenExpiresAt = accessTokenExpiresAt;
    if (!_userController.isClosed) {
      _userController.add(user);
    }
  }

  @override
  Future<void> saveUser(UserProfile user) async {
    await _preferences.setString(_lastUserKey, _encodeUser(user));
    if (!_userController.isClosed) {
      _userController.add(user);
    }
  }

  @override
  Future<void> clear() async {
    _accessToken = null;
    _accessTokenExpiresAt = null;
    await _preferences.remove(_refreshTokenKey);
    await _preferences.remove(_lastUserKey);
    if (!_userController.isClosed) {
      _userController.add(null);
    }
  }

  String _encodeUser(UserProfile user) {
    return jsonEncode({
      'id': user.uid,
      ...user.toMap(),
    });
  }

  void dispose() {
    _userController.close();
  }
}
