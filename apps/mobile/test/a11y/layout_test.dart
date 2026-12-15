import 'package:field_crm/core/router/app_router.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/crm/domain/crm_models.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:field_crm/features/outbox/application/outbox_controller.dart';
import 'package:field_crm/features/outbox/domain/outbox_models.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Scaffold;
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import '../support/fakes.dart';

/// Layout audit on a 360 dp wide phone: every screen, English and Arabic, at
/// normal and at 2x text size. A RenderFlex overflow or any other framework
/// exception fails the test. Text direction is asserted for Arabic.
final _longName = 'Al Mukhtar International Trading & Distribution Company LLC';
final _customer = makeCustomer(1, name: _longName, city: 'Dubai');
final _cid = _customer.id;

final _screens = <String, String>{
  'customers list': '/',
  'customer detail': '/customers/$_cid',
  'log activity': '/customers/$_cid/log',
  'new contact': '/customers/$_cid/contacts/new',
  'edit contact': '/customers/$_cid/contacts/${makeContact(1).id}/edit',
  'new task': '/tasks/new?customer=$_cid',
  'tasks': '/tasks',
  'outbox': '/outbox',
  'settings': '/settings',
};

void main() {
  for (final locale in ['en', 'ar']) {
    for (final scale in [1.0, 2.0]) {
      for (final entry in _screens.entries) {
        testWidgets('${entry.key} | $locale | text x$scale lays out without overflow', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final crm = FakeCrmApi();
          crm.onContacts = (_) async => [
                makeContact(1, name: 'Sara Mohammed Al Hashimi-Buyer', primary: true),
                makeContact(2, name: 'Omar'),
              ];
          crm.onActivities = (_, _) async => Paged(
              items: [makeActivity(2, type: 'call'), makeActivity(1)], nextCursor: 'more');
          crm.onTasks = (_, _) async => Paged(items: [
                makeTask(1, due: DateTime.now().subtract(const Duration(days: 2)), customerId: _cid),
                makeTask(2),
              ], nextCursor: null);
          crm.onSendQueued = (_, _, _) async => throw const CustomersException(CustomersFailure.network);
          final api = FakeCustomerApi();
          api.onList = (_, _) async => CustomerPage(items: [_customer, makeCustomer(2, name: 'Zed')], nextCursor: null);
          api.onGet = (_) async => _customer;
          final store = InMemoryOutboxStore();
          store.rows['a'] = OutboxItem(
            id: 'a', sessionKey: 't1/u1', kind: OutboxKind.activity, customerId: _cid,
            path: '/x', body: {'summary': 'A long summary of a visit that waited offline for a while ' * 2},
            createdAt: DateTime.utc(2026, 6, 1, 10), lastError: 'network',
          );
          store.rows['b'] = OutboxItem(
            id: 'b', sessionKey: 't1/u1', kind: OutboxKind.task, path: '/tasks', body: {'title': 'Rejected task'},
            createdAt: DateTime.utc(2026, 6, 1, 11), status: OutboxStatus.failed, lastError: 'notFound',
          );

          final c = await pumpApp(tester,
              repo: FakeAuthRepository(), signedInTokens: testTokens, customerApi: api, crmApi: crm,
              outboxStore: store, prefs: {'app_locale': locale});
          c.read(routerProvider).go(entry.value);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          if (locale == 'ar') {
            final dir = Directionality.of(tester.element(find.byType(Scaffold).last));
            expect(dir, TextDirection.rtl);
          }
          // Stop the outbox retry timer.
          store.rows.clear();
          crm.onSendQueued = (_, _, _) async {};
          await c.read(outboxProvider.notifier).flush(force: true);
          await tester.pump();
        });
      }
    }
  }

  group('Arabic content', () {
    testWidgets('settings shows the built-in role in Arabic; a custom role shows its key', (tester) async {
      for (final (role, shown) in [('manager', 'الدور: مدير'), ('rep', 'الدور: مندوب مبيعات'), ('custom_x', 'الدور: custom_x')]) {
        final repo = FakeAuthRepository();
        repo.onFetchMe = () async => CurrentUser(userId: 'u1', tenantId: 't1', role: role, permissions: repPermissions);
        final c = await pumpApp(tester, repo: repo, signedInTokens: testTokens, prefs: {'app_locale': 'ar'});
        c.read(routerProvider).go('/settings');
        await tester.pumpAndSettle();
        expect(find.text(shown), findsOneWidget, reason: role);
        await tester.pumpWidget(const SizedBox());
        c.dispose();
      }
    });

    final expected = <String, List<String>>{
      '/customers/$_cid': ['جهات الاتصال', 'تسجيل نشاط', 'إضافة مهمة'],
      '/customers/$_cid/log': ['تسجيل نشاط', 'ماذا حدث؟', 'حفظ'],
      '/customers/$_cid/contacts/new': ['إضافة جهة اتصال', 'حفظ'],
      '/tasks/new?customer=$_cid': ['مهمة جديدة', 'العنوان', 'حفظ'],
    };
    for (final e in expected.entries) {
      testWidgets('${e.key} shows Arabic labels, no English leftovers for them', (tester) async {
        final crm = FakeCrmApi();
        crm.onContacts = (_) async => [];
        final api = FakeCustomerApi();
        api.onList = (_, _) async => CustomerPage(items: [_customer], nextCursor: null);
        api.onGet = (_) async => _customer;
        final c = await pumpApp(tester,
            repo: FakeAuthRepository(), signedInTokens: testTokens, customerApi: api, crmApi: crm,
            prefs: {'app_locale': 'ar'});
        c.read(routerProvider).go(e.key);
        await tester.pumpAndSettle();
        for (final text in e.value) {
          expect(find.text(text), findsWidgets, reason: text);
        }
        for (final english in ['Log activity', 'Add task', 'Save', 'Contacts', 'New task']) {
          expect(find.text(english), findsNothing, reason: english);
        }
      });
    }
  });
}
