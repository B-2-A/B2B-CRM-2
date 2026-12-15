import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config/app_config.dart';
import 'http/api_client.dart';
import 'storage/token_store.dart';

/// Overridden in `main()` (and in tests) with real instances.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider not overridden'),
);

final appConfigProvider = Provider<AppConfig>(
  (ref) => throw UnimplementedError('appConfigProvider not overridden'),
);

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

/// Removes ALL locally cached business data (customers now; contacts,
/// activities, tasks and the outbox in later milestones). Called on sign-out
/// and session expiry. Wired once in `main()`; the default deliberately throws
/// so a forgotten wiring fails loudly instead of leaving data on the device.
final localDataWipeProvider = Provider<Future<void> Function()>(
  (ref) => throw UnimplementedError('localDataWipeProvider not overridden'),
);

/// Deletes the unsent outbox items of one session (`tenant/user`). Called ONLY
/// on an explicit sign-out the user confirmed; session expiry keeps the queue
/// so nothing the user wrote is lost. Wired in `main()`.
final outboxPurgeProvider = Provider<Future<void> Function(String sessionKey)>(
  (ref) => throw UnimplementedError('outboxPurgeProvider not overridden'),
);

/// HTTP client WITHOUT the auth interceptor: for public endpoints (health,
/// login, MFA, refresh). Authenticated calls use `dioProvider`
/// (features/auth/application/auth_providers.dart).
final publicDioProvider = Provider<Dio>((ref) {
  final dio = createApiClient(ref.watch(appConfigProvider));
  ref.onDispose(dio.close);
  return dio;
});

/// Connectivity probe shown on the home screen. Returns a bool and never
/// throws, so Riverpod's automatic retry of failed providers is not involved.
final apiHealthProvider = FutureProvider.autoDispose<bool>(
  (ref) => checkApiHealth(ref.watch(publicDioProvider)),
);
