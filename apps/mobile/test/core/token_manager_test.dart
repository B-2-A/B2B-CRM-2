import 'package:dio/dio.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/http/api_client.dart';
import 'package:field_crm/core/http/token_manager.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';

Dio _client(FakeServer server) {
  final dio = createApiClient(AppConfig.resolve(url: '', isRelease: false));
  dio.httpClientAdapter = server;
  return dio;
}

Future<ResponseBody> _okRefresh() async {
  await Future<void>.delayed(const Duration(milliseconds: 20)); // widen the race window
  return jsonResponse({
    'accessToken': 'access2',
    'refreshToken': 'refresh2',
    'expiresIn': 900,
    'tokenType': 'Bearer',
  });
}

Future<TokenManager> _manager(FakeServer server, {TokenStore? store}) async {
  final s = store ?? InMemoryTokenStore();
  if (store == null) await s.write(testTokens);
  return TokenManager(store: s, refreshClient: _client(server));
}

void main() {
  test('concurrent rejections trigger exactly ONE refresh (single-flight)', () async {
    final server = FakeServer((_) => _okRefresh());
    final m = await _manager(server);

    final results = await Future.wait([
      for (var i = 0; i < 10; i++) m.refreshAfterRejection('access1'),
    ]);

    expect(server.count('/v1/auth/refresh'), 1);
    for (final r in results) {
      expect(r, isA<RefreshSucceeded>());
      expect((r as RefreshSucceeded).tokens.accessToken, 'access2');
    }
    expect((await m.current())?.refreshToken, 'refresh2');
  });

  test('sends the CURRENT refresh token in the body', () async {
    final server = FakeServer((_) => _okRefresh());
    final m = await _manager(server);
    await m.refreshAfterRejection('access1');
    expect(server.requests.single.data, {'refreshToken': 'refresh1'});
  });

  test('a request signed with an already-replaced token reuses the new pair', () async {
    final server = FakeServer((_) => _okRefresh());
    final m = await _manager(server);
    await m.refreshAfterRejection('access1');
    final late = await m.refreshAfterRejection('access1'); // slow request that failed earlier
    expect(late, isA<RefreshSucceeded>());
    expect(server.count('/v1/auth/refresh'), 1); // no second rotation (would look like token theft)
  });

  test('a new refresh is allowed once the previous one has finished', () async {
    final server = FakeServer((_) => _okRefresh());
    final m = await _manager(server);
    await m.refreshAfterRejection('access1');
    await m.refreshAfterRejection('access2'); // access2 itself got rejected later
    expect(server.count('/v1/auth/refresh'), 2);
  });

  test('401 from refresh means the session is over (rejected), tokens untouched', () async {
    final server = FakeServer((_) => jsonResponse({'message': 'Invalid refresh token'}, 401));
    final m = await _manager(server);
    expect(await m.refreshAfterRejection('access1'), isA<RefreshRejected>());
    expect((await m.current())?.refreshToken, 'refresh1'); // caller decides to clear
  });

  test('offline / 5xx / 429 are "unavailable", never "rejected"', () async {
    for (final handler in <ResponseBody Function(RequestOptions)>[
      (o) => throw connectionError(o),
      (_) => jsonResponse({'message': 'x'}, 500),
      (_) => jsonResponse({'message': 'x'}, 503),
      (_) => jsonResponse({'message': 'x'}, 429),
    ]) {
      final m = await _manager(FakeServer(handler));
      expect(await m.refreshAfterRejection('access1'), isA<RefreshUnavailable>());
    }
  });

  test('a malformed 200 body is unavailable and does not overwrite tokens', () async {
    final server = FakeServer((_) => jsonResponse({'oops': true}));
    final m = await _manager(server);
    expect(await m.refreshAfterRejection('access1'), isA<RefreshUnavailable>());
    expect((await m.current())?.accessToken, 'access1');
  });

  test('no saved tokens -> rejected without any network call', () async {
    final server = FakeServer((_) => _okRefresh());
    final m = TokenManager(store: InMemoryTokenStore(), refreshClient: _client(server));
    expect(await m.refreshAfterRejection('x'), isA<RefreshRejected>());
    expect(server.requests, isEmpty);
  });

  test('signing out during a refresh does not resurrect the session', () async {
    final server = FakeServer((_) => _okRefresh());
    final store = InMemoryTokenStore();
    await store.write(testTokens);
    final m = TokenManager(store: store, refreshClient: _client(server));

    final pending = m.refreshAfterRejection('access1');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await m.clear(); // user signs out while the refresh is in flight

    expect(await pending, isA<RefreshRejected>());
    expect(await store.read(), isNull);
    expect(await m.current(), isNull);
  });

  test('corrupt secure storage behaves as signed out and is reset', () async {
    final store = ThrowingTokenStore();
    final m = TokenManager(
      store: store,
      refreshClient: _client(FakeServer((_) => _okRefresh())),
    );
    expect(await m.current(), isNull);
    expect(store.cleared, isTrue);
  });
}
