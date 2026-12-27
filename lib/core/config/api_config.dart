import 'package:flutter/foundation.dart';

class ApiConfig {
  const ApiConfig._();

  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _debugDefaultUrl = 'http://10.0.2.2:8080';

  static String get baseUrl => resolveBaseUrl(
        rawUrl: _envBaseUrl,
        isRelease: kReleaseMode,
      );

  static bool get isValid => isValidConfig(
        rawUrl: _envBaseUrl,
        isRelease: kReleaseMode,
      );

  static String resolveBaseUrl({
    required String rawUrl,
    required bool isRelease,
  }) {
    final trimmed = rawUrl.trim();
    if (trimmed.isNotEmpty) {
      return trimmed.endsWith('/')
          ? trimmed.substring(0, trimmed.length - 1)
          : trimmed;
    }
    if (isRelease) {
      return '';
    }
    return _debugDefaultUrl;
  }

  static bool isValidConfig({
    required String rawUrl,
    required bool isRelease,
  }) {
    if (!isRelease) {
      return true;
    }
    final resolved = resolveBaseUrl(rawUrl: rawUrl, isRelease: true);
    if (resolved.isEmpty) {
      return false;
    }
    final uri = Uri.tryParse(resolved);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }
}
