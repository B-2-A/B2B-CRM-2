import 'package:dio/dio.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/http/api_client.dart';
import 'package:field_crm/core/http/auth_interceptor.dart';
import 'package:field_crm/core/http/token_manager.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

class _Rig {
  _Rig(this.server, this.dio, this.expired);
  final FakeServer server;
  final Dio dio;
  final List<int> expired; // one entry per onSessionExpired call
}

/// A server where the protected route accepts only `Bearer access2`, and the
/// refresh route behaves according to [refresh].
Future<_Rig> _rig({
  required ResponseBody Function(RequestOptions) refresh,
  bool protectedAlways401 = false,
  bool withTokens = true,
}) async {
  final server = FakeServer((o) async {
    if (o.uri.path == '/v1/auth/refresh') {
      await Future<void>.delayed(const Duration(milliseconds: 15));
      return refresh(o);
    }
    final ok = o.headers['Authorization'] == 'Bearer access2' && !protectedAlways401;
    return jsonResponse(ok ? {'ok': true} : {'message': 'Unauthorized'}, ok ? 200 : 401);
  });

  final config = AppConfig.resolve(url: '', isRelease: false);
  final store = InMemoryTokenStore();
  if (withTokens) await store.write(testTokens);

  final plain = createApiClient(config)..httpClientAdapter = server;
  final manager = TokenManager(store: store, refreshClient: plain);

  final dio = createApiClient(config)..httpClientAdapter = server;
  final expired = <int>[];
  dio.interceptors.add(AuthInterceptor(
    tokens: manager,
    retryClient: dio,
    onSessionExpired: () async => expired.add(1),
  ));
  return _Rig(server, dio, expired);
}

ResponseBody _goodRefresh(RequestOptions _) => jsonResponse({
      'accessToken': 'access2',
      'refreshToken': 'refresh2',
      'expiresIn': 900,
      'tokenType': 'Bearer',
    });

void main() {
  test('attaches the bearer token to normal requests', () async {
    final r = await _rig(refresh: _goodRefresh);
    await r.dio.get<Object?>('/customers'); // access1 is rejected, then retried with access2
    expect(r.server.authorizations.first, 'Bearer access1'); // what was sent first
    expect(r.server.authorizations.last, 'Bearer access2'); // the retry after refresh
  });

  test('expired token: refreshes once and the original request succeeds', () async {
    final r = await _rig(refresh: _goodRefresh);
    final res = await r.dio.get<Object?>('/customers');
    expect(res.statusCode, 200);
    expect(r.server.count('/v1/auth/refresh'), 1);
    expect(r.server.count('/v1/customers'), 2); // 401, then the retry
    expect(r.expired, isEmpty);
  });

  test('five parallel expired requests share ONE refresh and all succeed', () async {
    final r = await _rig(refresh: _goodRefresh);
    final results = await Future.wait([
      for (var i = 0; i < 5; i++) r.dio.get<Object?>('/customers'),
    ]);
    expect(results.map((e) => e.statusCode), everyElement(200));
    expect(r.server.count('/v1/auth/refresh'), 1);
    expect(r.expired, isEmpty);
  });

  test('refresh rejected: one refresh call, every caller reports expiry, 401 surfaces', () async {
    final r = await _rig(
      refresh: (_) => jsonResponse({'message': 'Invalid refresh token'}, 401),
    );
    final results = await Future.wait([
      for (var i = 0; i < 3; i++)
        r.dio.get<Object?>('/customers').then<int>((_) => 200, onError: (Object e) {
          return (e as DioException).response?.statusCode ?? -1;
        }),
    ]);
    expect(results, everyElement(401));
    expect(r.server.count('/v1/auth/refresh'), 1);
    expect(r.expired.length, 3); // each caller reports; the controller ignores repeats
  });

  test('offline during refresh: the 401 surfaces but the user is NOT signed out', () async {
    final r = await _rig(refresh: (o) => throw connectionError(o));
    await expectLater(
      r.dio.get<Object?>('/customers'),
      throwsA(isA<DioException>().having((e) => e.response?.statusCode, 'status', 401)),
    );
    expect(r.expired, isEmpty);
  });

  test('server error during refresh: user stays signed in', () async {
    final r = await _rig(refresh: (_) => jsonResponse({'message': 'boom'}, 500));
    await expectLater(r.dio.get<Object?>('/customers'), throwsA(isA<DioException>()));
    expect(r.expired, isEmpty);
  });

  test('a retried request that 401s again is not retried again (no loop)', () async {
    final r = await _rig(refresh: _goodRefresh, protectedAlways401: true);
    await expectLater(r.dio.get<Object?>('/customers'), throwsA(isA<DioException>()));
    expect(r.server.count('/v1/customers'), 2); // original + exactly one retry
    expect(r.server.count('/v1/auth/refresh'), 1);
    expect(r.expired, isEmpty);
  });

  test('requests marked skip_auth get no header and no refresh on 401', () async {
    final r = await _rig(refresh: _goodRefresh);
    await expectLater(
      r.dio.get<Object?>(
        '/customers',
        options: Options(extra: {AuthInterceptor.skipAuthKey: true}),
      ),
      throwsA(isA<DioException>()),
    );
    expect(r.server.requests.single.headers.containsKey('Authorization'), isFalse);
    expect(r.server.count('/v1/auth/refresh'), 0);
  });

  test('no saved session: no header, and a 401 reports session expiry', () async {
    final r = await _rig(refresh: _goodRefresh, withTokens: false);
    await expectLater(r.dio.get<Object?>('/customers'), throwsA(isA<DioException>()));
    expect(r.server.requests.first.headers.containsKey('Authorization'), isFalse);
    expect(r.server.count('/v1/auth/refresh'), 0);
    expect(r.expired, isNotEmpty);
  });

  test('non-401 errors are left alone', () async {
    final server = FakeServer((_) => jsonResponse({'message': 'nope'}, 404));
    final config = AppConfig.resolve(url: '', isRelease: false);
    final store = InMemoryTokenStore();
    await store.write(testTokens);
    final dio = createApiClient(config)..httpClientAdapter = server;
    dio.interceptors.add(AuthInterceptor(
      tokens: TokenManager(store: store, refreshClient: dio),
      retryClient: dio,
      onSessionExpired: () async => fail('must not expire on 404'),
    ));
    await expectLater(
      dio.get<Object?>('/customers/x'),
      throwsA(isA<DioException>().having((e) => e.response?.statusCode, 's', 404)),
    );
    expect(server.requests.length, 1);
  });
}
