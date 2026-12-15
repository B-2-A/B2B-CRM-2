import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/auth_models.dart';

/// Last verified `/auth/me` result, so a rep who opens the app offline still
/// gets in (their role and permissions drive what the UI shows). Holds ids and
/// permission keys only, and lives in the same Keystore-backed storage as the
/// tokens. The server re-checks everything on every request regardless.
abstract interface class CurrentUserStore {
  Future<CurrentUser?> read();
  Future<void> write(CurrentUser user);
  Future<void> clear();
}

class SecureCurrentUserStore implements CurrentUserStore {
  SecureCurrentUserStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'current_user';
  final FlutterSecureStorage _storage;

  @override
  Future<CurrentUser?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return null;
      return CurrentUser.fromJson(jsonDecode(raw));
    } catch (_) {
      return null; // corrupt entry: behave as "no cached user"
    }
  }

  @override
  Future<void> write(CurrentUser user) =>
      _storage.write(key: _key, value: jsonEncode(user.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class InMemoryCurrentUserStore implements CurrentUserStore {
  CurrentUser? _user;

  @override
  Future<CurrentUser?> read() async => _user;

  @override
  Future<void> write(CurrentUser user) async => _user = user;

  @override
  Future<void> clear() async => _user = null;
}

