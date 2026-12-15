import 'package:flutter/foundation.dart';

/// Build-time configuration. The API base URL comes from
/// `--dart-define=API_BASE_URL=...`.
///
/// Rules (enforced, not just documented):
///  * Debug/profile default: the Android emulator's alias for the host machine
///    (`http://10.0.2.2:3001`), which is where the dev API listens.
///  * Release builds have NO default and must use `https`. A misconfigured
///    release build fails at startup instead of silently sending data in clear.
@immutable
class AppConfig {
  const AppConfig._(this.apiBaseUrl);

  /// Base URL without trailing slash and without the `/v1` prefix.
  final String apiBaseUrl;

  static const String devDefaultUrl = 'http://10.0.2.2:3001';
  static const String _fromDefine = String.fromEnvironment('API_BASE_URL');

  /// Reads the compile-time define, applying the release rules.
  factory AppConfig.fromEnvironment() =>
      AppConfig.resolve(url: _fromDefine, isRelease: kReleaseMode);

  /// Pure, testable resolution of a URL under the build-mode rules.
  factory AppConfig.resolve({required String url, required bool isRelease}) {
    var value = url.trim();
    if (value.isEmpty) {
      if (isRelease) {
        throw StateError(
          'API_BASE_URL must be provided (https) for release builds.',
        );
      }
      value = devDefaultUrl;
    }
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      throw StateError('API_BASE_URL is not a valid absolute URL.');
    }
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw StateError('API_BASE_URL must use http or https.');
    }
    if (isRelease && uri.scheme != 'https') {
      throw StateError('Release builds require an https API_BASE_URL.');
    }
    if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
      throw StateError('API_BASE_URL must not contain credentials or query.');
    }
    final trimmed = value.endsWith('/') ? value.substring(0, value.length - 1) : value;
    return AppConfig._(trimmed);
  }

  /// Versioned API root, e.g. `http://10.0.2.2:3001/v1`.
  String get apiRoot => '$apiBaseUrl/v1';
}
