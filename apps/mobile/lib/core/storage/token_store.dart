import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Access + refresh token pair. `toString` never prints the values, so an
/// accidental `print(tokens)` or log line cannot leak them.
@immutable
class TokenPair {
  const TokenPair({required this.accessToken, required this.refreshToken});

  final String accessToken;
  final String refreshToken;

  /// Parses the API's token response. The error message never includes the payload.
  factory TokenPair.fromJson(Object? json) {
    if (json is Map) {
      final access = json['accessToken'];
      final refresh = json['refreshToken'];
      if (access is String && access.isNotEmpty && refresh is String && refresh.isNotEmpty) {
        return TokenPair(accessToken: access, refreshToken: refresh);
      }
    }
    throw const FormatException('Malformed token response');
  }

  @override
  String toString() => 'TokenPair(<redacted>)';
}

/// Where tokens live. Tokens are only ever stored through this interface
/// (Android Keystore-backed in production), never in SharedPreferences,
/// the SQLite cache, or logs.
abstract interface class TokenStore {
  Future<TokenPair?> read();
  Future<void> write(TokenPair tokens);
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';

  final FlutterSecureStorage _storage;

  @override
  Future<TokenPair?> read() async {
    final access = await _storage.read(key: _accessKey);
    final refresh = await _storage.read(key: _refreshKey);
    if (access == null || refresh == null) return null;
    return TokenPair(accessToken: access, refreshToken: refresh);
  }

  @override
  Future<void> write(TokenPair tokens) async {
    await _storage.write(key: _accessKey, value: tokens.accessToken);
    await _storage.write(key: _refreshKey, value: tokens.refreshToken);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}

/// Test double and a safe fallback; holds tokens in memory only.
class InMemoryTokenStore implements TokenStore {
  TokenPair? _tokens;

  @override
  Future<TokenPair?> read() async => _tokens;

  @override
  Future<void> write(TokenPair tokens) async => _tokens = tokens;

  @override
  Future<void> clear() async => _tokens = null;
}
