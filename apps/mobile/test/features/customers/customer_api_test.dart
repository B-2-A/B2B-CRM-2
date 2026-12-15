import 'package:dio/dio.dart';
import 'package:field_crm/features/customers/data/customer_api.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';

DioCustomerApi _api(FakeServer server) {
  final dio = Dio(BaseOptions(baseUrl: 'http://api.test/v1'))
    ..httpClientAdapter = server;
  return DioCustomerApi(dio);
}

void main() {
  test('list sends only the set filters, the cursor and the page size', () async {
    final server = FakeServer((_) => jsonResponse({'items': [], 'next_cursor': null}));
    await _api(server).list(
      const CustomerFilters(query: 'acme', status: 'lead', tag: 'VIP'),
      cursor: 'CUR',
    );
    final r = server.requests.single;
    expect(r.uri.path, '/v1/customers');
    expect(r.uri.queryParameters, {
      'q': 'acme',
      'status': 'lead',
      'tag': 'vip',
      'cursor': 'CUR',
      'limit': '30',
    });
  });

  test('list without a cursor sends none; parses items and next cursor', () async {
    final server = FakeServer((_) => jsonResponse({
          'items': [
            {'id': 'a', 'name': 'A'},
            {'id': 'b', 'name': 'B'},
          ],
          'next_cursor': 'NEXT',
        }));
    final page = await _api(server).list(const CustomerFilters());
    expect(server.requests.single.uri.queryParameters.containsKey('cursor'), isFalse);
    expect(page.items.map((c) => c.id), ['a', 'b']);
    expect(page.nextCursor, 'NEXT');
  });

  test('get encodes the id into the path', () async {
    final server = FakeServer((_) => jsonResponse({'id': 'a/b', 'name': 'X'}));
    await _api(server).get('a/b');
    expect(server.requests.single.uri.path, '/v1/customers/a%2Fb');
  });

  group('error mapping', () {
    Future<CustomersFailure> kindOf(FakeServer s, Future<Object?> Function(DioCustomerApi) op) async {
      try {
        await op(_api(s));
      } on CustomersException catch (e) {
        return e.kind;
      }
      fail('expected a CustomersException');
    }

    test('HTTP statuses', () async {
      for (final (status, kind) in [
        (401, CustomersFailure.unauthorized),
        (403, CustomersFailure.forbidden),
        (404, CustomersFailure.notFound),
        (429, CustomersFailure.throttled),
        (500, CustomersFailure.server),
        (503, CustomersFailure.server),
      ]) {
        final s = FakeServer((_) => jsonResponse({'message': 'x'}, status));
        expect(await kindOf(s, (a) => a.get('a')), kind, reason: '$status');
      }
    });

    test('connection failures are "network" (and so eligible for the cache)', () async {
      final s = FakeServer((o) => throw connectionError(o));
      expect(await kindOf(s, (a) => a.list(const CustomerFilters())), CustomersFailure.network);
    });

    test('a 200 with a malformed body is a server failure, not a crash', () async {
      final s = FakeServer((_) => jsonResponse({'unexpected': true}));
      expect(await kindOf(s, (a) => a.list(const CustomerFilters())), CustomersFailure.server);
      final s2 = FakeServer((_) => jsonResponse({'id': 'a'}));
      expect(await kindOf(s2, (a) => a.get('a')), CustomersFailure.server);
    });

    test('exception text carries no server body or ids', () {
      expect(const CustomersException(CustomersFailure.notFound).toString(),
          'CustomersException(notFound)');
    });
  });
}
