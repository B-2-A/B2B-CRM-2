import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/providers.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:field_crm/features/auth/application/auth_controller.dart';
import 'package:field_crm/features/auth/data/current_user_store.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';

class _Env {
  _Env({TokenPair? tokens, CurrentUser? cachedUser}) {
    if (tokens != null) tokenStore.write(tokens);
    if (cachedUser != null) userStore.write(cachedUser);
    container = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(AppConfig.resolve(url: '', isRelease: false)),
      tokenStoreProvider.overrideWithValue(tokenStore),
      currentUserStoreProvider.overrideWithValue(userStore),
      authRepositoryProvider.overrideWithValue(repo),
      localDataWipeProvider.overrideWithValue(() async => wipes++),
    ]);
    addTearDown(container.dispose);
  }

  int wipes = 0;
  final tokenStore = InMemoryTokenStore();
  final userStore = InMemoryCurrentUserStore();
  final repo = FakeAuthRepository();
  late final ProviderContainer container;

  AuthController get controller => container.read(authControllerProvider.notifier);
  AuthState get state => container.read(authControllerProvider);
}

void main() {
  group('restore on app start', () {
    test('no saved tokens -> signed out, no network call', () async {
      final e = _Env();
      await e.controller.restore();
      expect(e.state, isA<AuthSignedOut>());
      expect((e.state as AuthSignedOut).reason, SignedOutReason.initial);
      expect(e.repo.calls, isEmpty);
    });

    test('saved tokens + valid session -> signed in (verified) and user cached', () async {
      final e = _Env(tokens: testTokens);
      await e.controller.restore();
      expect(e.state, isA<AuthSignedIn>());
      expect((e.state as AuthSignedIn).verified, isTrue);
      expect((await e.userStore.read())?.role, 'sales_rep');
    });

    test('offline with a cached user -> signed in, flagged unverified', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      e.repo.onFetchMe = () async => throw const AuthException(AuthFailureKind.network);
      await e.controller.restore();
      final s = e.state as AuthSignedIn;
      expect(s.verified, isFalse);
      expect(s.user.userId, 'u1');
      expect(await e.tokenStore.read(), isNotNull); // tokens kept
    });

    test('offline with no cached user -> signed out but tokens kept', () async {
      final e = _Env(tokens: testTokens);
      e.repo.onFetchMe = () async => throw const AuthException(AuthFailureKind.network);
      await e.controller.restore();
      expect(e.state, isA<AuthSignedOut>());
      expect(await e.tokenStore.read(), isNotNull);
    });

    test('server error is treated like offline (never a forced logout)', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      e.repo.onFetchMe = () async => throw const AuthException(AuthFailureKind.server);
      await e.controller.restore();
      expect(e.state, isA<AuthSignedIn>());
    });

    test('server says unauthenticated -> tokens and user wiped, "expired" notice', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      e.repo.onFetchMe = () async => throw const AuthException(AuthFailureKind.invalidCredentials);
      await e.controller.restore();
      expect((e.state as AuthSignedOut).reason, SignedOutReason.expired);
      expect(await e.tokenStore.read(), isNull);
      expect(await e.userStore.read(), isNull);
    });

    test('restore runs only once even if called repeatedly', () async {
      final e = _Env(tokens: testTokens);
      await Future.wait([e.controller.restore(), e.controller.restore()]);
      expect(e.repo.calls.where((c) => c == 'fetchMe').length, 1);
    });
  });

  group('signIn', () {
    test('saves tokens, loads the user, becomes signed in', () async {
      final e = _Env();
      await e.controller.signIn(testTokens);
      expect(e.state, isA<AuthSignedIn>());
      expect((await e.tokenStore.read())?.accessToken, 'access1');
      expect((await e.userStore.read())?.userId, 'u1');
    });

    test('if /me fails, nothing is left behind and the error propagates', () async {
      final e = _Env();
      e.repo.onFetchMe = () async => throw const AuthException(AuthFailureKind.server);
      await expectLater(e.controller.signIn(testTokens), throwsA(isA<AuthException>()));
      expect(await e.tokenStore.read(), isNull);
      expect(await e.userStore.read(), isNull);
    });
  });

  group('signOut and expiry', () {
    test('signOut calls the server, wipes tokens + user, state is manual', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      await e.controller.restore();
      await e.controller.signOut();
      expect(e.repo.calls, contains('logout'));
      expect(await e.tokenStore.read(), isNull);
      expect(await e.userStore.read(), isNull);
      expect((e.state as AuthSignedOut).reason, SignedOutReason.manual);
      expect(e.wipes, 1); // cached business data removed from the device
    });

    test('a failing local-data wipe never traps the user signed in', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      final c = ProviderContainer(overrides: [
        appConfigProvider.overrideWithValue(AppConfig.resolve(url: '', isRelease: false)),
        tokenStoreProvider.overrideWithValue(e.tokenStore),
        currentUserStoreProvider.overrideWithValue(e.userStore),
        authRepositoryProvider.overrideWithValue(e.repo),
        localDataWipeProvider.overrideWithValue(() async => throw StateError('disk error')),
      ]);
      addTearDown(c.dispose);
      await c.read(authControllerProvider.notifier).restore();
      await c.read(authControllerProvider.notifier).signOut();
      expect(c.read(authControllerProvider), isA<AuthSignedOut>());
      expect(await e.tokenStore.read(), isNull);
    });

    test('signOut still clears the device when the server cannot be reached', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      await e.controller.restore();
      e.repo.onLogout = () async => throw const AuthException(AuthFailureKind.network);
      await e.controller.signOut();
      expect(await e.tokenStore.read(), isNull);
      expect(e.state, isA<AuthSignedOut>());
    });

    test('sessionExpired wipes local data once and is idempotent', () async {
      final e = _Env(tokens: testTokens, cachedUser: testUser);
      await e.controller.restore();
      await e.controller.sessionExpired();
      expect((e.state as AuthSignedOut).reason, SignedOutReason.expired);
      expect(await e.tokenStore.read(), isNull);
      expect(e.wipes, 1); // expiry also removes cached data
      await e.controller.signOut(); // user taps sign out afterwards
      await e.controller.sessionExpired(); // late duplicate from another request
      expect((e.state as AuthSignedOut).reason, SignedOutReason.manual); // not overwritten
    });
  });

  group('authRedirect', () {
    test('unknown state parks on the splash screen', () {
      expect(authRedirect(const AuthUnknown(), '/'), '/splash');
      expect(authRedirect(const AuthUnknown(), '/login'), '/splash');
      expect(authRedirect(const AuthUnknown(), '/splash'), isNull);
    });

    test('signed out can only see /login', () {
      const out = AuthSignedOut();
      expect(authRedirect(out, '/'), '/login');
      expect(authRedirect(out, '/splash'), '/login');
      expect(authRedirect(out, '/login'), isNull);
    });

    test('signed in leaves login/splash and may use everything else', () {
      const inn = AuthSignedIn(testUser);
      expect(authRedirect(inn, '/login'), '/');
      expect(authRedirect(inn, '/splash'), '/');
      expect(authRedirect(inn, '/'), isNull);
      expect(authRedirect(inn, '/customers'), isNull);
    });
  });
}
