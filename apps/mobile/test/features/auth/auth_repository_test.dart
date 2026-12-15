import 'package:dio/dio.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/http/api_client.dart';
import 'package:field_crm/features/auth/data/auth_repository.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';

DioAuthRepository _repo(FakeServer server) {
  final dio = createApiClient(AppConfig.resolve(url: '', isRelease: false))
    ..httpClientAdapter = server;
  return DioAuthRepository(publicClient: dio, authedClient: dio);
}

Future<AuthFailureKind> _failure(Future<Object?> Function() call) async {
  try {
    await call();
  } on AuthException catch (e) {
    return e.kind;
  }
  fail('expected an AuthException');
}

const _tokens = {
  'accessToken': 'a',
  'refreshToken': 'r',
  'expiresIn': 900,
  'tokenType': 'Bearer',
};

void main() {
  group('login', () {
    test('success returns tokens; email is trimmed; tenantSlug omitted when empty', () async {
      final server = FakeServer((_) => jsonResponse(_tokens));
      final result = await _repo(server)
          .login(email: '  rep@example.com ', password: 'pw', tenantSlug: '');
      expect(result, isA<LoginSuccess>());
      expect((result as LoginSuccess).tokens.accessToken, 'a');
      final body = server.requests.single.data as Map;
      expect(body['email'], 'rep@example.com');
      expect(body.containsKey('tenantSlug'), isFalse);
      expect(server.requests.single.uri.path, '/v1/auth/login');
    });

    test('tenantSlug is sent when provided', () async {
      final server = FakeServer((_) => jsonResponse(_tokens));
      await _repo(server).login(email: 'a@b.co', password: 'pw', tenantSlug: 'acme');
      expect((server.requests.single.data as Map)['tenantSlug'], 'acme');
    });

    test('MFA-enabled account returns the MFA step', () async {
      final server = FakeServer(
        (_) => jsonResponse({'mfaRequired': true, 'mfaToken': 'mfa-jwt'}),
      );
      final result = await _repo(server).login(email: 'a@b.co', password: 'pw');
      expect(result, isA<LoginMfaRequired>());
      expect((result as LoginMfaRequired).mfaToken, 'mfa-jwt');
      expect(result.toString(), isNot(contains('mfa-jwt')));
    });

    test('409 TENANT_SELECTION_REQUIRED returns the company list', () async {
      final server = FakeServer((_) => jsonResponse({
            'statusCode': 409,
            'code': 'TENANT_SELECTION_REQUIRED',
            'tenants': [
              {'slug': 'acme', 'name': 'Acme'},
              {'slug': 'globex', 'name': 'Globex'},
            ],
          }, 409));
      final result = await _repo(server).login(email: 'a@b.co', password: 'pw');
      expect(result, isA<LoginTenantSelection>());
      expect((result as LoginTenantSelection).tenants.map((t) => t.slug), ['acme', 'globex']);
    });

    test('other 409s are a server failure, not a company picker', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'x'}, 409));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.server);
    });

    test('401 -> invalidCredentials', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'Invalid credentials'}, 401));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.invalidCredentials);
    });

    test('429 -> throttled', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'ThrottlerException'}, 429));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.throttled);
    });

    test('500 -> server', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'x'}, 500));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.server);
    });

    test('connection failure -> network', () async {
      final server = FakeServer((o) => throw connectionError(o));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.network);
    });

    test('malformed 200 -> server', () async {
      final server = FakeServer((_) => jsonResponse({'unexpected': 1}));
      expect(await _failure(() => _repo(server).login(email: 'a@b.co', password: 'p')),
          AuthFailureKind.server);
    });

    test('failures never carry the password or email', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'Invalid credentials'}, 401));
      try {
        await _repo(server).login(email: 'secret@x.io', password: 'hunter2hunter2');
      } on AuthException catch (e) {
        expect(e.toString(), isNot(contains('hunter2')));
        expect(e.toString(), isNot(contains('secret@x.io')));
      }
    });
  });

  group('verifyMfa', () {
    test('success returns tokens and posts mfaToken + code', () async {
      final server = FakeServer((_) => jsonResponse(_tokens));
      final t = await _repo(server).verifyMfa(mfaToken: 'm', code: '123456');
      expect(t.refreshToken, 'r');
      expect(server.requests.single.uri.path, '/v1/auth/mfa/login');
      expect(server.requests.single.data, {'mfaToken': 'm', 'code': '123456'});
    });

    test('401 -> invalidCode (wrong or expired)', () async {
      final server = FakeServer((_) => jsonResponse({'message': 'Invalid code'}, 401));
      expect(await _failure(() => _repo(server).verifyMfa(mfaToken: 'm', code: '000000')),
          AuthFailureKind.invalidCode);
    });
  });

  group('fetchMe', () {
    test('parses the identity', () async {
      final server = FakeServer((_) => jsonResponse({
            'userId': 'u1',
            'tenantId': 't1',
            'role': 'sales_rep',
            'permissions': ['customers.read', 7, null],
          }));
      final me = await _repo(server).fetchMe();
      expect(me.role, 'sales_rep');
      expect(me.permissions, ['customers.read']); // non-strings dropped
      expect(me.can('customers.read'), isTrue);
      expect(me.can('customers.export'), isFalse);
    });

    test('malformed body -> server failure', () async {
      final server = FakeServer((_) => jsonResponse({'userId': 1}));
      expect(await _failure(() => _repo(server).fetchMe()), AuthFailureKind.server);
    });
  });

  test('logout posts to /auth/logout', () async {
    final server = FakeServer((_) => ResponseBody.fromString('', 204));
    await _repo(server).logout();
    expect(server.requests.single.uri.path, '/v1/auth/logout');
    expect(server.requests.single.method, 'POST');
  });
}
