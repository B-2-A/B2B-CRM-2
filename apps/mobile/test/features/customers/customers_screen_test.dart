import 'dart:async';

import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

const _offline = CustomersException(CustomersFailure.network);

Future<(FakeCustomerApi, InMemoryCustomerCache)> _open(
  WidgetTester tester, {
  required FutureOr<CustomerPage> Function(CustomerFilters f, String? cursor) onList,
  Future<Customer> Function(String id)? onGet,
  Map<String, Object> prefs = const {'app_locale': 'en'},
}) async {
  final api = FakeCustomerApi();
  api.onList = (f, c) async => onList(f, c);
  api.onGet = onGet;
  final cache = InMemoryCustomerCache();
  await pumpApp(
    tester,
    repo: FakeAuthRepository(),
    signedInTokens: testTokens,
    customerApi: api,
    customerCache: cache,
    prefs: prefs,
  );
  return (api, cache);
}

void main() {
  testWidgets('shows the customers with city/category and a status chip', (tester) async {
    await _open(tester, onList: (_, _) => CustomerPage(items: [
          makeCustomer(2, name: 'Globex', city: 'Dubai', category: 'Retail', status: 'lead'),
          makeCustomer(1, name: 'Acme'),
        ], nextCursor: null));
    expect(find.text('Globex'), findsOneWidget);
    expect(find.text('Dubai • Retail'), findsOneWidget);
    expect(find.text('Lead'), findsWidgets);
    expect(find.text('Acme'), findsOneWidget);
  });

  testWidgets('empty list, no filters: friendly empty state', (tester) async {
    await _open(tester, onList: (_, _) => const CustomerPage(items: [], nextCursor: null));
    expect(find.text('No customers yet'), findsOneWidget);
    expect(find.text('Customers assigned to you will appear here.'), findsOneWidget);
  });

  testWidgets('server error with nothing loaded: message + Retry that works', (tester) async {
    var fail = true;
    await _open(tester, onList: (_, _) {
      if (fail) throw const CustomersException(CustomersFailure.server);
      return CustomerPage(items: [makeCustomer(1, name: 'Acme')], nextCursor: null);
    });
    expect(find.text('Something went wrong loading customers.'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Acme'), findsOneWidget);
  });

  testWidgets('status chips filter on the server and reset to page one', (tester) async {
    final (api, _) = await _open(tester, onList: (f, _) => CustomerPage(
          items: [makeCustomer(f.status == 'lead' ? 2 : 1, name: f.status == 'lead' ? 'LeadCo' : 'AnyCo')],
          nextCursor: null,
        ));
    expect(find.text('AnyCo'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Lead'));
    await tester.pumpAndSettle();
    expect(api.listFilters.last.status, 'lead');
    expect(api.listCursors.last, isNull);
    expect(find.text('LeadCo'), findsOneWidget);
    expect(find.text('AnyCo'), findsNothing);
  });

  testWidgets('search is debounced into ONE request, then clearing restores the list',
      (tester) async {
    final (api, _) = await _open(tester, onList: (f, _) => CustomerPage(
          items: [makeCustomer(1, name: f.query.isEmpty ? 'Everyone' : 'Found: ${f.query}')],
          nextCursor: null,
        ));
    final before = api.listFilters.length;
    await tester.enterText(find.byType(TextField), 'a');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'ac');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'acme');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(api.listFilters.length, before + 1); // not one per keystroke
    expect(api.listFilters.last.query, 'acme');
    expect(find.text('Found: acme'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(api.listFilters.last.query, '');
    expect(find.text('Everyone'), findsOneWidget);
  });

  testWidgets('no matches with filters: offers to clear them', (tester) async {
    await _open(tester, onList: (f, _) => f.query.isEmpty
        ? CustomerPage(items: [makeCustomer(1, name: 'Acme')], nextCursor: null)
        : const CustomerPage(items: [], nextCursor: null));
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('No customers match'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Acme'), findsOneWidget);
  });

  testWidgets('filters sheet applies category, city, tag and archived to the query',
      (tester) async {
    final (api, _) = await _open(tester,
        onList: (_, _) => const CustomerPage(items: [], nextCursor: null));
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Category'), 'Retail');
    await tester.enterText(find.widgetWithText(TextField, 'City'), 'Dubai');
    await tester.enterText(find.widgetWithText(TextField, 'Tag'), 'VIP');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    final f = api.listFilters.last;
    expect(f.toQuery(), {
      'category': 'Retail',
      'city': 'Dubai',
      'tag': 'vip',
      'include_archived': 'true',
    });
  });

  testWidgets('infinite scroll loads the next page and de-duplicates', (tester) async {
    final all = [for (var i = 60; i >= 1; i--) makeCustomer(i)];
    final (api, _) = await _open(tester, onList: (_, cursor) {
      final start = cursor == null ? 0 : int.parse(cursor);
      final slice = all.skip(start).take(30).toList();
      final next = start + 30;
      return CustomerPage(
        items: slice,
        nextCursor: next < all.length ? '$next' : null,
      );
    });
    expect(find.text('Customer 60'), findsOneWidget);
    expect(find.text('Customer 1'), findsNothing);
    await tester.fling(find.byType(ListView).last, const Offset(0, -6000), 6000);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(ListView).last, const Offset(0, -6000), 6000);
    await tester.pumpAndSettle();
    expect(api.listCursors, [null, '30']);
    expect(find.text('Customer 1'), findsOneWidget);
  });

  testWidgets('a failed "load more" keeps the loaded rows and offers a retry',
      (tester) async {
    final all = [for (var i = 40; i >= 1; i--) makeCustomer(i)];
    var failMore = true;
    await _open(tester, onList: (_, cursor) {
      if (cursor != null) {
        if (failMore) throw const CustomersException(CustomersFailure.server);
        return CustomerPage(items: all.skip(30).toList(), nextCursor: null);
      }
      return CustomerPage(items: all.take(30).toList(), nextCursor: '30');
    });
    await tester.fling(find.byType(ListView).last, const Offset(0, -6000), 6000);
    await tester.pumpAndSettle();
    expect(find.text("Couldn't load more. Tap to retry."), findsOneWidget);
    expect(find.text('Customer 40'), findsNothing); // scrolled past, but still loaded
    failMore = false;
    await tester.tap(find.text("Couldn't load more. Tap to retry."));
    await tester.pumpAndSettle();
    await tester.fling(find.byType(ListView).last, const Offset(0, -6000), 6000);
    await tester.pumpAndSettle();
    expect(find.text('Customer 1'), findsOneWidget);
  });

  testWidgets('offline: serves the saved list with a notice; then recovers on refresh',
      (tester) async {
    var online = true;
    await _open(tester, onList: (_, _) {
      if (!online) throw _offline;
      return CustomerPage(items: [makeCustomer(1, name: 'Acme')], nextCursor: null);
    });
    expect(find.textContaining('Offline'), findsNothing);

    // pull-to-refresh while the network is gone
    online = false;
    await tester.fling(find.byType(ListView).last, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Acme'), findsOneWidget); // still visible, from cache
    expect(find.textContaining('Offline: showing saved customers from'), findsOneWidget);

    online = true;
    await tester.fling(find.byType(ListView).last, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.textContaining('Offline'), findsNothing);
  });

  testWidgets('offline with nothing saved: explains, does not pretend there are none',
      (tester) async {
    await _open(tester, onList: (_, _) => throw _offline);
    expect(find.text('No customers match'), findsOneWidget);
    expect(find.text('Nothing saved on this device matches. Connect to load customers.'),
        findsOneWidget);
    expect(find.text('No customers yet'), findsNothing);
  });

  testWidgets('a slow response for OLD filters cannot overwrite the newer list',
      (tester) async {
    final slow = Completer<CustomerPage>();
    await _open(tester, onList: (f, _) {
      if (f.status == 'lead') return slow.future; // old request, still pending
      return CustomerPage(items: [makeCustomer(1, name: f.status == null ? 'All' : 'Active')],
          nextCursor: null);
    });
    await tester.tap(find.widgetWithText(ChoiceChip, 'Lead'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Active'));
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsWidgets);
    slow.complete(CustomerPage(items: [makeCustomer(9, name: 'STALE')], nextCursor: null));
    await tester.pumpAndSettle();
    expect(find.text('STALE'), findsNothing);
  });

  testWidgets('Arabic: list is right-to-left with Arabic strings', (tester) async {
    await _open(
      tester,
      prefs: {'app_locale': 'ar'},
      onList: (_, _) => const CustomerPage(items: [], nextCursor: null),
    );
    expect(find.text('العملاء'), findsOneWidget);
    expect(find.text('لا يوجد عملاء بعد'), findsOneWidget);
    expect(Directionality.of(tester.element(find.text('العملاء'))), TextDirection.rtl);
  });
}
