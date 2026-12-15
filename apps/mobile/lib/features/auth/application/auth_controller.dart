import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/http/api_client.dart';
import '../../../core/http/auth_interceptor.dart';
import '../../../core/http/token_manager.dart';
import '../../../core/providers.dart';
import '../../../core/storage/token_store.dart';
import '../data/auth_repository.dart';
import '../data/current_user_store.dart';
import '../domain/auth_models.dart';

// ---------------------------------------------------------------------------
// Wiring
// ---------------------------------------------------------------------------

final tokenManagerProvider = Provider<TokenManager>(
  (ref) => TokenManager(
    store: ref.watch(tokenStoreProvider),
    refreshClient: ref.watch(publicDioProvider),
  ),
);

final currentUserStoreProvider = Provider<CurrentUserStore>(
  (ref) => SecureCurrentUserStore(),
);

/// Authenticated HTTP client: bearer token + transparent refresh. The expiry
/// callback is resolved lazily (at call time), which avoids a build-time cycle
/// with [authControllerProvider].
final dioProvider = Provider<Dio>((ref) {
  final dio = createApiClient(ref.watch(appConfigProvider));
  dio.interceptors.add(
    AuthInterceptor(
      tokens: ref.watch(tokenManagerProvider),
      retryClient: dio,
      onSessionExpired: () =>
          ref.read(authControllerProvider.notifier).sessionExpired(),
    ),
  );
  ref.onDispose(dio.close);
  return dio;
});

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => DioAuthRepository(
    publicClient: ref.watch(publicDioProvider),
    authedClient: ref.watch(dioProvider),
  ),
);

// ---------------------------------------------------------------------------
// Session state
// ---------------------------------------------------------------------------

sealed class AuthState {
  const AuthState();
}

/// App just started; checking for a saved session.
final class AuthUnknown extends AuthState {
  const AuthUnknown();
}

enum SignedOutReason { initial, manual, expired }

final class AuthSignedOut extends AuthState {
  const AuthSignedOut([this.reason = SignedOutReason.initial]);
  final SignedOutReason reason;
}

final class AuthSignedIn extends AuthState {
  const AuthSignedIn(this.user, {this.verified = true});
  final CurrentUser user;

  /// false = the server could not be reached at startup, so [user] is the last
  /// known copy. The server still enforces everything on every request.
  final bool verified;
}

class AuthController extends Notifier<AuthState> {
  Future<void>? _restoring;

  @override
  AuthState build() {
    Future.microtask(restore);
    return const AuthUnknown();
  }

  /// Safe to call more than once; runs a single time.
  Future<void> restore() => _restoring ??= _restore();

  Future<void> _restore() async {
    final tokens = await ref.read(tokenManagerProvider).current();
    if (tokens == null) {
      state = const AuthSignedOut();
      return;
    }
    final userStore = ref.read(currentUserStoreProvider);
    final cached = await userStore.read();
    try {
      final user = await ref.read(authRepositoryProvider).fetchMe();
      await userStore.write(user);
      state = AuthSignedIn(user);
    } on AuthException catch (e) {
      if (state is AuthSignedOut) return; // already expired by the interceptor
      switch (e.kind) {
        case AuthFailureKind.network:
        case AuthFailureKind.server:
        case AuthFailureKind.throttled:
          // Offline or server trouble: stay in with the last known identity.
          state = cached != null
              ? AuthSignedIn(cached, verified: false)
              : const AuthSignedOut();
        case AuthFailureKind.invalidCredentials:
        case AuthFailureKind.invalidCode:
          await _clearLocal();
          state = const AuthSignedOut(SignedOutReason.expired);
      }
    }
  }

  /// Completes sign-in once tokens are obtained. Confirms them with `/auth/me`;
  /// if that fails nothing is left behind.
  Future<void> signIn(TokenPair tokens) async {
    await ref.read(tokenManagerProvider).save(tokens);
    try {
      final user = await ref.read(authRepositoryProvider).fetchMe();
      await ref.read(currentUserStoreProvider).write(user);
      state = AuthSignedIn(user);
    } catch (_) {
      await _clearLocal();
      rethrow;
    }
  }

  /// Explicit sign-out: also deletes this user's unsent outbox items (the UI
  /// warns first). Expiry and failed sign-ins never do.
  Future<void> signOut() async {
    final key = sessionKeyOf(state);
    try {
      await ref.read(authRepositoryProvider).logout().timeout(
            const Duration(seconds: 5),
          );
    } catch (_) {
      // Best effort: even if the server can't be told (offline), the device
      // forgets the session. The refresh token expires server-side anyway.
    }
    await _clearLocal();
    if (key != null) {
      try {
        await ref.read(outboxPurgeProvider)(key);
      } catch (_) {}
    }
    state = const AuthSignedOut(SignedOutReason.manual);
  }

  /// Called by the HTTP layer when the server rejects the refresh token.
  Future<void> sessionExpired() async {
    if (state is AuthSignedOut) return;
    await _clearLocal();
    state = const AuthSignedOut(SignedOutReason.expired);
  }

  Future<void> _clearLocal() async {
    await ref.read(tokenManagerProvider).clear();
    try {
      await ref.read(currentUserStoreProvider).clear();
    } catch (_) {}
    // Sign-out must remove cached business data from the device. A failure
    // here must not trap the user in a signed-in state, so it is not rethrown.
    try {
      await ref.read(localDataWipeProvider)();
    } catch (_) {}
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

/// Identity of whoever is signed in (`tenant/user`), or null when signed out.
///
/// Every provider that holds per-user data MUST `ref.watch` this so its
/// in-memory state is discarded on sign-out / sign-in. Otherwise the next
/// person to sign in on the same phone would briefly see the previous user's
/// data. Riverpod only notifies on a changed value, so the background
/// "verified" flip of the same user does not reset anything.
final sessionKeyProvider = Provider<String?>(
  (ref) => sessionKeyOf(ref.watch(authControllerProvider)),
);

/// `tenant/user` of a signed-in state, else null.
String? sessionKeyOf(AuthState auth) =>
    auth is AuthSignedIn ? '${auth.user.tenantId}/${auth.user.userId}' : null;

/// Pure routing rule (unit-tested): where should [location] redirect for [auth]?
/// Returns null to stay.
String? authRedirect(AuthState auth, String location) {
  return switch (auth) {
    AuthUnknown() => location == '/splash' ? null : '/splash',
    AuthSignedOut() => location == '/login' ? null : '/login',
    AuthSignedIn() =>
      (location == '/login' || location == '/splash') ? '/' : null,
  };
}
