// LIVE test against a running API (not part of `flutter test`: it lives outside
// test/). It drives the app's REAL HTTP stack (Dio, AuthInterceptor,
// TokenManager, DioCrmApi) with no mocks.
//
// Needs: the API running with a SHORT access-token lifetime
// (JWT_ACCESS_TTL_SECONDS=8), and LIVE_CREDS pointing at a JSON file
// {email,password,adminEmail,adminPassword} of a throwaway rep and admin in
// the same company, plus one customer owned by the rep.
//
//   flutter test test_live/live_api_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/http/api_client.dart';
import 'package:field_crm/core/http/auth_interceptor.dart';
import 'package:field_crm/core/http/token_manager.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:field_crm/features/crm/data/crm_api.dart';
import 'package:field_crm/features/crm/domain/crm_models.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemStore implements TokenStore {
  TokenPair? value;
  @override
  Future<TokenPair?> read() async => value;
  @override
  Future<void> write(TokenPair t) async => value = t;
  @override
  Future<void> clear() async => value = null;
}

void main() {
  final base = Platform.environment['LIVE_API'] ?? 'http://127.0.0.1:3001';
  final credPath = Platform.environment['LIVE_CREDS'];
  if (credPath == null) {
    test('skipped: LIVE_CREDS not set', () {}, skip: true);
    return;
  }
  final creds = jsonDecode(File(credPath).readAsStringSync()) as Map<String, dynamic>;
  final config = AppConfig.resolve(url: base, isRelease: false);

  late Dio publicDio;
  late Dio authed;
  late TokenManager tokens;
  late _MemStore store;
  late CrmApi crm;
  var refreshCalls = 0;
  var expiredCalls = 0;

  Future<TokenPair> login(String email, String password) async {
    final r = await publicDio.post<Object?>('/auth/login', data: {'email': email, 'password': password});
    return TokenPair.fromJson(r.data);
  }

  setUp(() async {
    refreshCalls = 0;
    expiredCalls = 0;
    publicDio = createApiClient(config);
    publicDio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/auth/refresh') refreshCalls++;
      h.next(o);
    }));
    store = _MemStore();
    tokens = TokenManager(store: store, refreshClient: publicDio);
    authed = createApiClient(config);
    authed.interceptors.add(AuthInterceptor(
      tokens: tokens,
      retryClient: authed,
      onSessionExpired: () async => expiredCalls++,
    ));
    crm = DioCrmApi(authed);
    await tokens.save(await login(creds['email'] as String, creds['password'] as String));
  });

  test('an expired access token is refreshed transparently and the call succeeds', () async {
    final before = (await tokens.current())!.accessToken;
    await Future<void>.delayed(const Duration(seconds: 10)); // TTL is 8 s
    final page = await crm.tasks(TaskView.open);
    expect(page.items, isA<List<TaskItem>>());
    expect(refreshCalls, 1);
    expect((await tokens.current())!.accessToken, isNot(before));
    expect(expiredCalls, 0);
  });

  test('five parallel calls after expiry cause exactly ONE refresh', () async {
    await Future<void>.delayed(const Duration(seconds: 10));
    final results = await Future.wait([for (var i = 0; i < 5; i++) crm.tasks(TaskView.open)]);
    expect(results.length, 5);
    expect(refreshCalls, 1); // a second refresh would trip reuse detection and kill the session
    // The session must still be alive afterwards.
    await crm.tasks(TaskView.open);
    expect(expiredCalls, 0);
  });

  test('queued delivery is idempotent against the real server', () async {
    final customers = await authed.get<Map<String, dynamic>>('/customers', queryParameters: {'limit': '1'});
    final cid = (customers.data!['items'] as List).first['id'] as String;
    const key = 'live-key-0001-fixed-for-this-test';
    final key2 = '$key-${DateTime.now().millisecondsSinceEpoch}';
    final body = {
      'type': 'visit',
      'summary': 'live replay ${DateTime.now().microsecondsSinceEpoch}',
      'occurred_at': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
    };
    await crm.sendQueued('/customers/$cid/activities', body, key2);
    await crm.sendQueued('/customers/$cid/activities', body, key2); // lost-response replay
    final list = await crm.activities(cid);
    expect(list.items.where((a) => a.summary == body['summary']).length, 1);
    // Same key, different content: refused, and nothing new is created.
    await expectLater(
      crm.sendQueued('/customers/$cid/activities', {...body, 'summary': 'different'}, key2),
      throwsA(isA<CustomersException>().having((e) => e.kind, 'kind', CustomersFailure.invalid)),
    );
  });

  test('a revoked session is reported as expired once, and the next call fails with unauthorized', () async {
    final admin = await login(creds['adminEmail'] as String, creds['adminPassword'] as String);
    final h = Options(headers: {'Authorization': 'Bearer ${admin.accessToken}'});
    final members = await publicDio.get<List<dynamic>>('/members', options: h);
    final me = members.data!.firstWhere((m) => (m as Map)['email'] == creds['email']) as Map;
    await publicDio.post<Object?>('/members/${me['id']}/revoke-sessions', options: h);

    await expectLater(
      crm.tasks(TaskView.open),
      throwsA(isA<CustomersException>().having((e) => e.kind, 'kind', CustomersFailure.unauthorized)),
    );
    expect(expiredCalls, 1);
    expect(refreshCalls, 1);
  });
}
