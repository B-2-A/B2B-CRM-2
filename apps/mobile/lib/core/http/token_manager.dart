import 'package:dio/dio.dart';

import '../storage/token_store.dart';

sealed class RefreshOutcome {
  const RefreshOutcome();
}

/// A new token pair was obtained (and persisted).
final class RefreshSucceeded extends RefreshOutcome {
  const RefreshSucceeded(this.tokens);
  final TokenPair tokens;
}

/// The server said the session is over (refresh token invalid/revoked/expired).
/// The caller must sign the user out.
final class RefreshRejected extends RefreshOutcome {
  const RefreshRejected();
}

/// Could not find out (offline, timeout, 5xx, 429). The session is NOT
/// declared dead: a field rep with a spotty connection must stay signed in.
final class RefreshUnavailable extends RefreshOutcome {
  const RefreshUnavailable();
}

/// Owns the current token pair and the ONLY code path that calls
/// `POST /auth/refresh`.
///
/// Why this matters: the API rotates refresh tokens and treats re-use of an
/// old one as theft (it revokes the whole session). So two concurrent 401s
/// must never trigger two refresh calls. Refreshes are single-flight, and a
/// caller whose request failed with an already-replaced access token just
/// adopts the newer pair instead of refreshing again.
class TokenManager {
  TokenManager({required this._store, required Dio refreshClient})
      : _client = refreshClient;

  final TokenStore _store;
  final Dio _client; // plain client: no auth interceptor (would recurse)

  TokenPair? _cached;
  bool _loaded = false;
  Future<RefreshOutcome>? _inflight;
  int _generation = 0; // bumped by clear(), so a late refresh can't resurrect a signed-out session

  Future<TokenPair?> current() async {
    if (!_loaded) {
      try {
        _cached = await _store.read();
      } catch (_) {
        // Unreadable/corrupt secure storage: treat as signed out and reset it.
        _cached = null;
        try {
          await _store.clear();
        } catch (_) {}
      }
      _loaded = true;
    }
    return _cached;
  }

  Future<void> save(TokenPair tokens) async {
    _cached = tokens;
    _loaded = true;
    await _store.write(tokens);
  }

  Future<void> clear() async {
    _generation++;
    _cached = null;
    _loaded = true;
    try {
      await _store.clear();
    } catch (_) {}
  }

  /// Called after a request failed with 401 while using [staleAccessToken].
  Future<RefreshOutcome> refreshAfterRejection(String? staleAccessToken) async {
    final cur = await current();
    if (cur == null) return const RefreshRejected();
    // Someone already refreshed since this request was signed: just retry.
    if (staleAccessToken != null && cur.accessToken != staleAccessToken) {
      return RefreshSucceeded(cur);
    }
    return _inflight ??= _doRefresh(cur.refreshToken).whenComplete(() {
      _inflight = null;
    });
  }

  Future<RefreshOutcome> _doRefresh(String refreshToken) async {
    final gen = _generation;
    try {
      final res = await _client.post<Object?>(
        '/auth/refresh',
        data: {'refreshToken': refreshToken},
      );
      final tokens = TokenPair.fromJson(res.data);
      if (gen != _generation) return const RefreshRejected(); // signed out meanwhile
      await save(tokens);
      return RefreshSucceeded(tokens);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 400) return const RefreshRejected();
      return const RefreshUnavailable();
    } on FormatException {
      return const RefreshUnavailable();
    } catch (_) {
      return const RefreshUnavailable(); // e.g. secure-storage write failed
    }
  }
}
