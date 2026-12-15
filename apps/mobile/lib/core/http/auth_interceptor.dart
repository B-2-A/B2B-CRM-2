import 'package:dio/dio.dart';

import 'token_manager.dart';

/// Attaches the bearer token and transparently recovers from an expired
/// access token: on 401 it refreshes (single-flight, see [TokenManager]) and
/// retries the original request exactly once.
///
///  * refresh rejected  -> [onSessionExpired] (sign out) and the 401 propagates
///  * refresh unavailable (offline/5xx) -> the original 401 propagates, the
///    user stays signed in
///  * a retried request that 401s again is NOT retried again (no loops)
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.tokens,
    required this.retryClient,
    required this.onSessionExpired,
  });

  static const retriedKey = 'auth_retried';
  static const skipAuthKey = 'skip_auth';

  final TokenManager tokens;
  final Dio retryClient;
  final Future<void> Function() onSessionExpired;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra[skipAuthKey] != true) {
      final t = await tokens.current();
      if (t != null) options.headers['Authorization'] = 'Bearer ${t.accessToken}';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final req = err.requestOptions;
    if (err.response?.statusCode != 401 ||
        req.extra[skipAuthKey] == true ||
        req.extra[retriedKey] == true) {
      return handler.next(err);
    }

    final header = req.headers['Authorization'];
    final stale = header is String && header.startsWith('Bearer ')
        ? header.substring(7)
        : null;

    final outcome = await tokens.refreshAfterRejection(stale);
    switch (outcome) {
      case RefreshSucceeded(:final tokens):
        req.extra[retriedKey] = true;
        req.headers['Authorization'] = 'Bearer ${tokens.accessToken}';
        try {
          handler.resolve(await retryClient.fetch<Object?>(req));
        } on DioException catch (e) {
          handler.next(e);
        }
      case RefreshRejected():
        await onSessionExpired();
        handler.next(err);
      case RefreshUnavailable():
        handler.next(err);
    }
  }
}
