import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../features/auth/domain/entities/user_profile.dart';
import 'session_store.dart';

class ApiException implements Exception {
  const ApiException(
    this.statusCode,
    this.code,
    this.message, [
    this.retryAfter,
  ]);

  final int statusCode;
  final String code;
  final String message;
  final Duration? retryAfter;

  bool get isTemporary =>
      statusCode == 0 || statusCode == 429 || statusCode >= 500;

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

class ApiClient {
  ApiClient({
    required String baseUrl,
    required http.Client httpClient,
    required SessionStore sessionStore,
    DateTime Function()? clock,
  })  : _baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _httpClient = httpClient,
        _sessionStore = sessionStore,
        _clock = clock ?? DateTime.now;

  static const Duration requestTimeout = Duration(seconds: 15);
  static const Duration _refreshLeeway = Duration(seconds: 60);

  final String _baseUrl;
  final http.Client _httpClient;
  final SessionStore _sessionStore;
  final DateTime Function() _clock;

  Future<void>? _refreshFuture;

  String get baseUrl => _baseUrl;

  String resolveUrl(String pathOrUrl) {
    if (pathOrUrl.startsWith('/v1/')) {
      return '$_baseUrl$pathOrUrl';
    }
    return pathOrUrl;
  }

  Future<Map<String, dynamic>?> get(
    String path, {
    bool authenticated = true,
  }) {
    return _request('GET', path, authenticated: authenticated);
  }

  Future<Map<String, dynamic>?> post(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) {
    return _request('POST', path, body: body, authenticated: authenticated);
  }

  Future<Map<String, dynamic>?> patch(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) {
    return _request('PATCH', path, body: body, authenticated: authenticated);
  }

  Future<Map<String, dynamic>?> put(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) {
    return _request('PUT', path, body: body, authenticated: authenticated);
  }

  Future<Map<String, dynamic>?> putBytes(
    String path, {
    required Uint8List bytes,
    required String contentType,
    bool authenticated = true,
    bool isRetry = false,
  }) async {
    if (authenticated) {
      await _ensureFreshToken();
    }

    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$_baseUrl/v1$normalizedPath');
    final headers = <String, String>{
      'Content-Type': contentType,
      'Accept': 'application/json',
    };
    final token = authenticated ? _sessionStore.accessToken : null;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final response = await _httpClient
        .put(uri, headers: headers, body: bytes)
        .timeout(const Duration(seconds: 30));

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) {
        return null;
      }
      return _decodeJsonMap(response.body, response.statusCode);
    }

    final apiError = _parseError(response);

    if (authenticated &&
        !isRetry &&
        apiError.statusCode == 401 &&
        apiError.code == 'token_expired') {
      await _refreshSession();
      return putBytes(
        path,
        bytes: bytes,
        contentType: contentType,
        authenticated: true,
        isRetry: true,
      );
    }

    if (authenticated &&
        (apiError.code == 'account_disabled' ||
            apiError.code == 'invalid_refresh_token')) {
      await _sessionStore.clear();
    }

    throw apiError;
  }

  Future<Map<String, dynamic>?> delete(
    String path, {
    bool authenticated = true,
  }) {
    return _request('DELETE', path, authenticated: authenticated);
  }

  Future<Map<String, dynamic>?> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    required bool authenticated,
    bool isRetry = false,
  }) async {
    if (authenticated) {
      await _ensureFreshToken();
    }

    final response = await _sendRaw(
      method,
      path,
      body: body,
      accessToken: authenticated ? _sessionStore.accessToken : null,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) {
        return null;
      }
      return _decodeJsonMap(response.body, response.statusCode);
    }

    final apiError = _parseError(response);

    if (authenticated &&
        !isRetry &&
        apiError.statusCode == 401 &&
        apiError.code == 'token_expired') {
      await _refreshSession();
      return _request(
        method,
        path,
        body: body,
        authenticated: true,
        isRetry: true,
      );
    }

    if (authenticated &&
        (apiError.code == 'account_disabled' ||
            apiError.code == 'invalid_refresh_token')) {
      await _sessionStore.clear();
    }

    throw apiError;
  }

  Future<void> _ensureFreshToken() async {
    final token = _sessionStore.accessToken;
    final expiresAt = _sessionStore.accessTokenExpiresAt;
    final hasRefresh = _sessionStore.refreshToken != null;

    if (!hasRefresh) {
      return;
    }

    final needsRefresh = token == null ||
        expiresAt == null ||
        expiresAt.difference(_clock()) < _refreshLeeway;

    if (needsRefresh) {
      await _refreshSession();
    }
  }

  Future<void> _refreshSession() {
    return _refreshFuture ??= _doRefresh().whenComplete(() {
      _refreshFuture = null;
    });
  }

  Future<void> _doRefresh() async {
    final refreshToken = _sessionStore.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      await _sessionStore.clear();
      throw const ApiException(
        401,
        'unauthenticated',
        'Session expired. Please sign in again.',
      );
    }

    final response = await _sendRaw(
      'POST',
      '/auth/refresh',
      body: {'refreshToken': refreshToken},
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final data = _decodeJsonMap(response.body, response.statusCode);
      if (data == null) {
        throw const ApiException(
          502,
          'unavailable',
          'Invalid server response.',
        );
      }

      final UserProfile user;
      final String accessToken;
      final DateTime expiresAt;
      final String newRefreshToken;
      try {
        final userMap = data['user'];
        final rawAccessToken = data['accessToken'];
        final expiresAtRaw = data['accessTokenExpiresAt'];
        final rawNewRefreshToken = data['refreshToken'];

        if (userMap is! Map<String, dynamic> ||
            rawAccessToken is! String ||
            expiresAtRaw is! String ||
            rawNewRefreshToken is! String) {
          throw const ApiException(
            502,
            'unavailable',
            'Invalid session payload.',
          );
        }

        final userId = userMap['id'];
        if (userId is! String || userId.isEmpty) {
          throw const ApiException(
            502,
            'unavailable',
            'Invalid session payload.',
          );
        }

        user = UserProfile.fromMap(userId, userMap);
        expiresAt = DateTime.parse(expiresAtRaw).toUtc();
        accessToken = rawAccessToken;
        newRefreshToken = rawNewRefreshToken;
      } on ApiException {
        rethrow;
      } catch (_) {
        throw const ApiException(
          502,
          'unavailable',
          'Invalid session payload.',
        );
      }

      if (_sessionStore.refreshToken != refreshToken) {
        throw const ApiException(
          401,
          'unauthenticated',
          'Session expired. Please sign in again.',
        );
      }

      await _sessionStore.saveSession(
        user: user,
        accessToken: accessToken,
        accessTokenExpiresAt: expiresAt,
        refreshToken: newRefreshToken,
      );
      return;
    }

    final error = _parseError(response);
    if (_sessionStore.refreshToken != refreshToken) {
      throw const ApiException(
        401,
        'unauthenticated',
        'Session expired. Please sign in again.',
      );
    }
    if (error.code == 'invalid_refresh_token' ||
        error.code == 'account_disabled') {
      await _sessionStore.clear();
    }
    // Temporary failures during refresh do not clear the session.
    throw error;
  }

  Future<http.Response> _sendRaw(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? accessToken,
  }) async {
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$_baseUrl/v1$normalizedPath');
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (accessToken != null && accessToken.isNotEmpty)
        'Authorization': 'Bearer $accessToken',
    };

    try {
      final encodedBody = body != null ? jsonEncode(body) : null;
      switch (method) {
        case 'GET':
          return await _httpClient
              .get(uri, headers: headers)
              .timeout(requestTimeout);
        case 'POST':
          return await _httpClient
              .post(uri, headers: headers, body: encodedBody)
              .timeout(requestTimeout);
        case 'PATCH':
          return await _httpClient
              .patch(uri, headers: headers, body: encodedBody)
              .timeout(requestTimeout);
        case 'PUT':
          return await _httpClient
              .put(uri, headers: headers, body: encodedBody)
              .timeout(requestTimeout);
        case 'DELETE':
          return await _httpClient
              .delete(uri, headers: headers)
              .timeout(requestTimeout);
        default:
          throw const ApiException(
              400, 'invalid_request', 'Unsupported method.');
      }
    } on TimeoutException {
      throw const ApiException(
        0,
        'unavailable',
        'Request timed out. Please try again.',
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException(
        0,
        'unavailable',
        'Unable to reach the server.',
      );
    }
  }

  Map<String, dynamic>? _decodeJsonMap(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      throw ApiException(
        statusCode >= 500 ? statusCode : 502,
        'unavailable',
        'Unexpected response from server.',
      );
    } on FormatException {
      throw ApiException(
        statusCode >= 500 ? statusCode : 502,
        'unavailable',
        'Unexpected response from server.',
      );
    }
  }

  ApiException _parseError(http.Response response) {
    final retryAfterSeconds = int.tryParse(
      response.headers['retry-after'] ?? '',
    );
    final retryAfter =
        retryAfterSeconds != null ? Duration(seconds: retryAfterSeconds) : null;

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error'];
        if (error is Map<String, dynamic>) {
          final code = error['code'] as String? ?? 'unavailable';
          final message = error['message'] as String? ??
              'Request failed. Please try again.';
          return ApiException(response.statusCode, code, message, retryAfter);
        }
      }
    } catch (_) {
      // Non-JSON error body (e.g. proxy HTML page) is treated as temporary.
    }

    return ApiException(
      response.statusCode >= 500 || response.statusCode == 429
          ? response.statusCode
          : 502,
      'unavailable',
      'Server is temporarily unavailable.',
      retryAfter,
    );
  }
}
