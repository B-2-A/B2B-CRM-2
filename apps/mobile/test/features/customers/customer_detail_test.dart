import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

const _offline = CustomersException(CustomersFailure.network);

final _full = Customer(
  id: makeCustomer(1).id,
  name: 'Acme Trading',
  status: 'lead',
  version: 4,
  phone: '+971 4 123 4567',
  email: 'sales@acme.test',
  addressLine: '1 Main St',
  city: 'Dubai',
  country: 'AE',
  category: 'Retail',
  notes: 'Prefers morning visits',
  tags: const ['vip', 'retail'],
  createdAt: DateTime.utc(2026, 1, 2, 3, 4),
);

Future<FakeCustomerApi> _openDetail(
  WidgetTester tester, {
  required Future<Customer> Function(String id) onGet,
  Map<String, Object> prefs = const {'app_locale': 'en'},
  InMemoryCustomerCache? cache,
}) async {
  final api = FakeCustomerApi();
  api.onList = (_, _) async => CustomerPage(items: [_full], nextCursor: null);
  api.onGet = onGet;
  await pumpApp(
    tester,
    repo: FakeAuthRepository(),
    signedInTokens: testTokens,
    customerApi: api,
    customerCache: cache,
    prefs: prefs,
  );
  await tester.tap(find.text('Acme Trading'));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('tapping a customer opens the full details', (tester) async {
    await _openDetail(tester, onGet: (_) async => _full);
    expect(find.text('Customer details'), findsOneWidget);
    expect(find.text('+971 4 123 4567'), findsOneWidget);
    expect(find.text('sales@acme.test'), findsOneWidget);
    expect(find.text('1 Main St, Dubai, AE'), findsOneWidget);
    expect(find.text('Prefers morning visits'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'vip'), findsOneWidget);
    expect(find.textContaining('Offline'), findsNothing);
  });

  testWidgets('fields the customer does not have are not rendered as blanks', (tester) async {
    await _openDetail(
      tester,
      onGet: (_) async => makeCustomer(1, name: 'Acme Trading'),
    );
    expect(find.text('Phone'), findsNothing);
    expect(find.text('Website'), findsNothing);
    expect(find.text('Tags'), findsNothing);
  });

  testWidgets('offline: shows the saved copy with its age', (tester) async {
    var online = true;
    await _openDetail(tester, onGet: (_) async {
      if (!online) throw _offline;
      return _full;
    });
    // go back, then reopen while offline (the first visit cached the record)
    await tester.pageBack();
    await tester.pumpAndSettle();
    online = false;
    await tester.tap(find.text('Acme Trading'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Offline: showing saved details from'), findsOneWidget);
    expect(find.text('+971 4 123 4567'), findsOneWidget);
  });

  testWidgets('offline and never opened before: error with Retry', (tester) async {
    // The list itself caches each row it shows, so "never seen" needs a cache
    // that cannot store anything.
    await _openDetail(tester, cache: InMemoryCustomerCache()..failing = true,
        onGet: (_) async => throw _offline);
    expect(find.text("Can't load customers. Check your connection."), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('404: "not available" with a way back, no Retry', (tester) async {
    await _openDetail(
      tester,
      onGet: (_) async => throw const CustomersException(CustomersFailure.notFound),
    );
    expect(find.text("This customer isn't available anymore."), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Back to customers'));
    await tester.pumpAndSettle();
    expect(find.text('Customers'), findsOneWidget);
  });

  testWidgets('Arabic: phone/email stay left-to-right inside a right-to-left page',
      (tester) async {
    await _openDetail(tester, onGet: (_) async => _full, prefs: {'app_locale': 'ar'});
    expect(find.text('تفاصيل العميل'), findsOneWidget);
    final phone = tester.element(find.text('+971 4 123 4567'));
    expect(Directionality.of(phone), TextDirection.ltr);
    final label = tester.element(find.text('الهاتف'));
    expect(Directionality.of(label), TextDirection.rtl);
  });
}
