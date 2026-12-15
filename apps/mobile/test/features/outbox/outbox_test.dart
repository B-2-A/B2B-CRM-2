import 'dart:math';

import 'package:field_crm/features/auth/application/auth_controller.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:field_crm/features/outbox/application/outbox_controller.dart';
import 'package:field_crm/features/outbox/data/outbox_store.dart';
import 'package:field_crm/features/outbox/domain/outbox_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

final _customer = makeCustomer(1, name: 'Acme Trading');
const _session = 't1/u1';

OutboxItem _item(String id, {OutboxKind kind = OutboxKind.activity, String session = _session, int minute = 0}) =>
    OutboxItem(
      id: id,
      sessionKey: session,
      kind: kind,
      customerId: kind == OutboxKind.task ? null : 'c1',
      path: outboxPath(kind, kind == OutboxKind.task ? null : 'c1'),
      body: switch (kind) {
        OutboxKind.contact => {'full_name': 'Sara'},
        OutboxKind.activity => {'type': 'visit', 'summary': 'Met $id', 'occurred_at': '2026-06-01T10:00:00.000Z'},
        OutboxKind.task => {'title': 'Task $id'},
      },
      createdAt: DateTime.utc(2026, 6, 1, 10, minute),
    );

void main() {
  sqfliteFfiInit();

  group('models', () {
    test('idempotency keys match the server rule and do not repeat', () {
      final re = RegExp(r'^[A-Za-z0-9_\-:.]{8,128}$');
      final keys = {for (var i = 0; i < 200; i++) newIdempotencyKey()};
      expect(keys.length, 200);
      expect(keys.every(re.hasMatch), isTrue);
      expect(newIdempotencyKey(Random(1)), newIdempotencyKey(Random(1))); // deterministic given a seed
    });

    test('backoff doubles from 15 s and stops at 5 minutes', () {
      expect([for (var i = 0; i < 7; i++) outboxBackoff(i).inSeconds], [15, 30, 60, 120, 240, 300, 300]);
    });

    test('paths and titles per kind', () {
      expect(outboxPath(OutboxKind.contact, 'a/b'), '/customers/a%2Fb/contacts');
      expect(outboxPath(OutboxKind.activity, 'c1'), '/customers/c1/activities');
      expect(outboxPath(OutboxKind.task, null), '/tasks');
      expect(_item('x', kind: OutboxKind.contact).title, 'Sara');
      expect(_item('x', kind: OutboxKind.task).title, 'Task x');
    });

    test('a row round-trips; an unreadable row is skipped, not thrown', () {
      final i = _item('k1').copyWith(attempts: 2, lastError: 'network', nextAttemptAt: DateTime.utc(2026, 6, 1, 11));
      final back = OutboxItem.fromRow(i.toRow())!;
      expect((back.id, back.attempts, back.lastError, back.body['summary'], back.nextAttemptAt),
          ('k1', 2, 'network', 'Met k1', DateTime.utc(2026, 6, 1, 11)));
      expect(OutboxItem.fromRow({...i.toRow(), 'body': 'not json'}), isNull);
      expect(OutboxItem.fromRow({...i.toRow(), 'kind': 'bogus'}), isNull);
    });
  });

  group('SQLite store (real engine)', () {
    late SqliteOutboxStore store;
    setUp(() async {
      databaseFactory = databaseFactoryFfi;
      final db = await SqliteOutboxStore.openAt(inMemoryDatabasePath);
      addTearDown(db.close);
      store = SqliteOutboxStore(open: () async => db);
    });

    test('keeps order, separates sessions, updates and deletes', () async {
      await store.insert(_item('b', minute: 2));
      await store.insert(_item('a', minute: 1));
      await store.insert(_item('z', session: 't2/u9'));
      expect((await store.list(_session)).map((i) => i.id), ['a', 'b']);
      expect((await store.list('t2/u9')).map((i) => i.id), ['z']);

      await store.update((await store.list(_session)).first.copyWith(status: OutboxStatus.failed, lastError: 'invalid'));
      final a = (await store.list(_session)).first;
      expect((a.status, a.lastError), (OutboxStatus.failed, 'invalid'));

      await store.delete('a');
      expect((await store.list(_session)).map((i) => i.id), ['b']);
    });

    test('deleteSession removes only that session', () async {
      await store.insert(_item('a'));
      await store.insert(_item('z', session: 't2/u9'));
      await store.deleteSession(_session);
      expect(await store.list(_session), isEmpty);
      expect((await store.list('t2/u9')).length, 1);
    });

    test('the same id cannot be inserted twice (the key is unique)', () async {
      await store.insert(_item('a'));
      await expectLater(store.insert(_item('a')), throwsA(anything));
    });
  });

  group('controller', () {
    late FakeCrmApi crm;
    late InMemoryOutboxStore store;

    Future<ProviderContainer> boot(WidgetTester tester) async {
      crm = FakeCrmApi();
      crm.onSendQueued = (_, _, _) async {}; // tests override; `end` relies on a working default
      store = InMemoryOutboxStore();
      final c = await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm, outboxStore: store);
      return c;
    }

    OutboxController ctl(ProviderContainer c) => c.read(outboxProvider.notifier);
    Future<bool> enqueue(ProviderContainer c, String key, {OutboxKind kind = OutboxKind.activity}) => ctl(c).enqueue(
          kind: kind,
          key: key,
          customerId: kind == OutboxKind.task ? null : 'c1',
          body: _item(key, kind: kind).body,
        );

    // Stop the retry timer so no timer outlives the test.
    Future<void> end(WidgetTester tester, ProviderContainer c) async {
      for (final i in List.of(store.rows.values)) {
        store.rows.remove(i.id);
      }
      await ctl(c).flush(force: true);
      await tester.pump();
    }

    testWidgets('delivers in order with the stored key and body, then removes the items', (tester) async {
      final c = await boot(tester);
      crm.onSendQueued = (_, _, _) async {};
      await enqueue(c, 'key-aaaa-0001');
      await enqueue(c, 'key-bbbb-0002', kind: OutboxKind.task);
      await enqueue(c, 'key-cccc-0003', kind: OutboxKind.contact);
      expect(c.read(outboxProvider).pending, 3);

      await ctl(c).flush(force: true);
      expect(crm.queuedSends.map((s) => s.key), ['key-aaaa-0001', 'key-bbbb-0002', 'key-cccc-0003']);
      expect(crm.queuedSends.map((s) => s.path), ['/customers/c1/activities', '/tasks', '/customers/c1/contacts']);
      expect(crm.queuedSends.first.body['occurred_at'], '2026-06-01T10:00:00.000Z');
      expect(store.rows, isEmpty);
      expect(c.read(outboxProvider).items, isEmpty);
      await end(tester, c);
    });

    testWidgets('no connection: keeps the item, counts the attempt, stops the queue', (tester) async {
      final c = await boot(tester);
      crm.onSendQueued = (_, _, _) async => throw const CustomersException(CustomersFailure.network);
      await enqueue(c, 'key-aaaa-0001');
      await enqueue(c, 'key-bbbb-0002');
      await ctl(c).flush(force: true);
      expect(crm.queuedSends.length, 1); // the second one waits behind the first
      final first = store.rows['key-aaaa-0001']!;
      expect((first.status, first.attempts, first.lastError), (OutboxStatus.pending, 1, 'network'));
      expect(first.nextAttemptAt!.isAfter(DateTime.now().toUtc()), isTrue);
      expect(store.rows.length, 2);
      await end(tester, c);
    });

    testWidgets('a retry after a lost response reuses the SAME key and body', (tester) async {
      final c = await boot(tester);
      var fail = true;
      crm.onSendQueued = (_, _, _) async {
        if (fail) throw const CustomersException(CustomersFailure.network);
      };
      await enqueue(c, 'key-aaaa-0001');
      await ctl(c).flush(force: true);
      fail = false;
      await ctl(c).flush(force: true);
      expect(crm.queuedSends.map((s) => s.key), ['key-aaaa-0001', 'key-aaaa-0001']);
      expect(crm.queuedSends[0].body, crm.queuedSends[1].body);
      expect(store.rows, isEmpty);
      await end(tester, c);
    });

    testWidgets('not due yet: a normal flush sends nothing until the backoff has passed', (tester) async {
      final c = await boot(tester);
      crm.onSendQueued = (_, _, _) async {};
      await enqueue(c, 'key-aaaa-0001'); // first attempt is scheduled 15 s ahead
      await ctl(c).flush();
      expect(crm.queuedSends, isEmpty);
      await ctl(c).flush(force: true);
      expect(crm.queuedSends.length, 1);
      await end(tester, c);
    });

    testWidgets('server trouble and throttling keep the item pending', (tester) async {
      final c = await boot(tester);
      for (final kind in [CustomersFailure.server, CustomersFailure.throttled]) {
        crm.onSendQueued = (_, _, _) async => throw CustomersException(kind);
        await enqueue(c, 'key-${kind.name}-0001');
        await ctl(c).flush(force: true);
        expect(store.rows['key-${kind.name}-0001']!.status, OutboxStatus.pending);
        expect(store.rows['key-${kind.name}-0001']!.lastError, kind.name);
        await ctl(c).discard('key-${kind.name}-0001');
      }
      await end(tester, c);
    });

    testWidgets('a rejected item is marked failed, the rest still go, and nothing is dropped', (tester) async {
      final c = await boot(tester);
      crm.onSendQueued = (path, body, key) async {
        if (key == 'key-aaaa-0001') throw const CustomersException(CustomersFailure.notFound);
      };
      await enqueue(c, 'key-aaaa-0001');
      await enqueue(c, 'key-bbbb-0002');
      await ctl(c).flush(force: true);
      expect(crm.queuedSends.length, 2);
      expect(store.rows.keys, ['key-aaaa-0001']);
      expect((store.rows['key-aaaa-0001']!.status, store.rows['key-aaaa-0001']!.lastError),
          (OutboxStatus.failed, 'notFound'));
      expect(c.read(outboxProvider).failed, 1);

      // A failed item is not retried automatically ...
      await ctl(c).flush(force: true);
      expect(crm.queuedSends.length, 2);
      // ... only when the user says so.
      crm.onSendQueued = (_, _, _) async {};
      await ctl(c).retry('key-aaaa-0001');
      expect(crm.queuedSends.length, 3);
      expect(store.rows, isEmpty);
      await end(tester, c);
    });

    testWidgets('discard deletes only that item', (tester) async {
      final c = await boot(tester);
      await enqueue(c, 'key-aaaa-0001');
      await enqueue(c, 'key-bbbb-0002');
      await ctl(c).discard('key-aaaa-0001');
      expect(store.rows.keys, ['key-bbbb-0002']);
      await end(tester, c);
    });

    testWidgets('an unauthorized answer keeps the item for after the user signs in again', (tester) async {
      final c = await boot(tester);
      crm.onSendQueued = (_, _, _) async => throw const CustomersException(CustomersFailure.unauthorized);
      await enqueue(c, 'key-aaaa-0001');
      await ctl(c).flush(force: true);
      expect(store.rows['key-aaaa-0001']!.status, OutboxStatus.pending);
      await end(tester, c);
    });

    testWidgets('the queue is capped; a full queue refuses instead of growing forever', (tester) async {
      final c = await boot(tester);
      for (var i = 0; i < outboxMaxItems; i++) {
        expect(await enqueue(c, 'key-fill-${i.toString().padLeft(4, '0')}'), isTrue);
      }
      expect(await enqueue(c, 'key-over-0000'), isFalse);
      await end(tester, c);
    });

    testWidgets('a broken store refuses to queue (the form then shows the normal error)', (tester) async {
      final c = await boot(tester);
      store.failing = true;
      expect(await enqueue(c, 'key-aaaa-0001'), isFalse);
      store.failing = false;
      await end(tester, c);
    });

    testWidgets('other users\' items are never shown or sent', (tester) async {
      crm = FakeCrmApi();
      crm.onSendQueued = (_, _, _) async {};
      store = InMemoryOutboxStore()..rows['other'] = _item('other', session: 't9/u9');
      final c = await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm, outboxStore: store);
      await tester.pump();
      expect(c.read(outboxProvider).items, isEmpty);
      await ctl(c).flush(force: true);
      expect(crm.queuedSends, isEmpty);
      expect(store.rows.containsKey('other'), isTrue);
    });

    testWidgets('items saved earlier are loaded and sent on the next start', (tester) async {
      crm = FakeCrmApi();
      crm.onSendQueued = (_, _, _) async {};
      store = InMemoryOutboxStore()..rows['k1'] = _item('k1');
      final c = await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm, outboxStore: store);
      await tester.pumpAndSettle();
      expect(crm.queuedSends.map((s) => s.key), ['k1']);
      expect(store.rows, isEmpty);
      await end(tester, c);
    });
  });

  group('forms save offline', () {
    late FakeCrmApi crm;
    late InMemoryOutboxStore store;

    Future<ProviderContainer> open(WidgetTester tester) async {
      const down = CustomersException(CustomersFailure.network);
      crm = FakeCrmApi();
      crm.onContacts = (_) async => [];
      crm.onCreateActivity = (_, _) async => throw down;
      crm.onCreateTask = (_) async => throw down;
      crm.onCreateContact = (_, _) async => throw down;
      crm.onSendQueued = (_, _, _) async => throw down;
      store = InMemoryOutboxStore();
      final api = FakeCustomerApi();
      api.onList = (_, _) async => CustomerPage(items: [_customer], nextCursor: null);
      api.onGet = (_) async => _customer;
      final c = await pumpApp(tester,
          repo: FakeAuthRepository(), signedInTokens: testTokens, customerApi: api, crmApi: crm, outboxStore: store);
      await tester.tap(find.text('Acme Trading'));
      await tester.pumpAndSettle();
      return c;
    }

    Future<void> finish(WidgetTester tester, ProviderContainer c) async {
      store.rows.clear();
      await c.read(outboxProvider.notifier).flush(force: true);
      await tester.pump();
    }

    testWidgets('activity: no connection saves it on the device with the real time and the first key', (tester) async {
      final c = await open(tester);
      final before = DateTime.now().toUtc();
      await tester.tap(find.text('Log activity'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'What happened?'), 'Met the buyer');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Saved on this device'), findsOneWidget);
      expect(find.text('Log activity'), findsOneWidget); // back on the detail screen
      final item = store.rows.values.single;
      expect(item.kind, OutboxKind.activity);
      expect(item.id, crm.keys.single); // the queued key IS the key of the first attempt
      expect(item.path, '/customers/${_customer.id}/activities');
      final at = DateTime.parse(item.body['occurred_at']! as String);
      expect(at.isBefore(before), isFalse);
      expect(at.isAfter(DateTime.now().toUtc().add(const Duration(seconds: 1))), isFalse);
      await tester.pageBack(); // customers list: the outbox badge is shown
      await tester.pumpAndSettle();
      expect(find.byTooltip('Waiting to sync'), findsOneWidget);
      await finish(tester, c);
    });

    testWidgets('task and new contact queue too', (tester) async {
      final c = await open(tester);
      await tester.tap(find.text('Add task'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Title'), 'Send the quote');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add contact'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Sara Buyer');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(store.rows.values.map((i) => (i.kind, i.title)),
          [(OutboxKind.task, 'Send the quote'), (OutboxKind.contact, 'Sara Buyer')]);
      expect(store.rows.values.first.body['customer_id'], _customer.id);
      await finish(tester, c);
    });

    testWidgets('editing a contact is NOT queued: the user sees the error and keeps the form', (tester) async {
      crm = FakeCrmApi();
      crm.onContacts = (_) async => [makeContact(1, name: 'Sara')];
      crm.onUpdateContact = (_, _, _) async => throw const CustomersException(CustomersFailure.network);
      store = InMemoryOutboxStore();
      final api = FakeCustomerApi();
      api.onList = (_, _) async => CustomerPage(items: [_customer], nextCursor: null);
      api.onGet = (_) async => _customer;
      await pumpApp(tester,
          repo: FakeAuthRepository(), signedInTokens: testTokens, customerApi: api, crmApi: crm, outboxStore: store);
      await tester.tap(find.text('Acme Trading'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sara'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save. Check your connection and try again."), findsOneWidget);
      expect(store.rows, isEmpty);
    });

    testWidgets('a full or broken queue falls back to the normal error and keeps what was typed', (tester) async {
      final c = await open(tester);
      store.failing = true;
      await tester.tap(find.text('Log activity'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'What happened?'), 'Important notes');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save. Check your connection and try again."), findsOneWidget);
      expect(find.text('Important notes'), findsOneWidget);
      store.failing = false;
      await finish(tester, c);
    });
  });

  group('outbox screen', () {
    Future<(ProviderContainer, InMemoryOutboxStore, FakeCrmApi)> open(WidgetTester tester, {String locale = 'en'}) async {
      final crm = FakeCrmApi();
      crm.onSendQueued = (_, _, _) async => throw const CustomersException(CustomersFailure.network);
      final store = InMemoryOutboxStore()
        ..rows['a'] = _item('a', minute: 1)
        ..rows['b'] = _item('b', kind: OutboxKind.task, minute: 2).copyWith(status: OutboxStatus.failed, lastError: 'notFound');
      final c = await pumpApp(tester,
          repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm, outboxStore: store, prefs: {'app_locale': locale});
      await tester.pump();
      await tester.tap(find.byTooltip(locale == 'en' ? 'Waiting to sync' : 'بانتظار المزامنة'));
      await tester.pumpAndSettle();
      return (c, store, crm);
    }

    testWidgets('lists pending and failed items; failed ones offer Retry', (tester) async {
      final (c, store, _) = await open(tester);
      expect(find.text('New activity'), findsOneWidget);
      expect(find.text('New task'), findsOneWidget);
      expect(find.text('Waiting to send'), findsOneWidget);
      expect(find.text('Needs attention'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Retry'), findsOneWidget);
      store.rows.clear();
      await c.read(outboxProvider.notifier).flush(force: true);
      await tester.pump();
    });

    testWidgets('discard asks first, then deletes only that item', (tester) async {
      final (c, store, _) = await open(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Discard').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('cannot be recovered'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(store.rows.length, 2);

      await tester.tap(find.widgetWithText(TextButton, 'Discard').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Discard'));
      await tester.pumpAndSettle();
      expect(store.rows.keys, ['b']);
      store.rows.clear();
      await c.read(outboxProvider.notifier).flush(force: true);
      await tester.pump();
    });

    testWidgets('Arabic: right-to-left and translated', (tester) async {
      final (c, store, _) = await open(tester, locale: 'ar');
      expect(find.text('بانتظار المزامنة'), findsWidgets);
      expect(find.text('نشاط جديد'), findsOneWidget);
      expect(find.text('يحتاج إلى انتباهك'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('نشاط جديد'))), TextDirection.rtl);
      store.rows.clear();
      await c.read(outboxProvider.notifier).flush(force: true);
      await tester.pump();
    });
  });

  group('sign-out and session rules', () {
    Future<(ProviderContainer, InMemoryOutboxStore)> open(WidgetTester tester, {bool withItem = true}) async {
      final crm = FakeCrmApi();
      crm.onSendQueued = (_, _, _) async => throw const CustomersException(CustomersFailure.network);
      final store = InMemoryOutboxStore();
      if (withItem) store.rows['a'] = _item('a');
      final c = await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm, outboxStore: store);
      await tester.pump();
      return (c, store);
    }

    Future<void> clean(WidgetTester tester, ProviderContainer c, InMemoryOutboxStore s) async {
      s.rows.clear();
      if (c.read(sessionKeyProvider) != null) await c.read(outboxProvider.notifier).flush(force: true);
      await tester.pump();
    }

    testWidgets('signing out with unsent items warns first; Cancel keeps the session and the items', (tester) async {
      final (c, store) = await open(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 item has not been sent yet'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(c.read(authControllerProvider), isA<AuthSignedIn>());
      expect(store.rows.length, 1);
      await clean(tester, c, store);
    });

    testWidgets('confirming deletes the unsent items and signs out', (tester) async {
      final (c, store) = await open(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out and delete'));
      await tester.pumpAndSettle();
      expect(c.read(authControllerProvider), isA<AuthSignedOut>());
      expect(store.rows, isEmpty);
    });

    testWidgets('signing out with nothing unsent does not ask', (tester) async {
      final (c, store) = await open(tester, withItem: false);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      expect(c.read(authControllerProvider), isA<AuthSignedOut>());
      expect(store.rows, isEmpty);
    });

    testWidgets('session expiry keeps the unsent items (nothing the user wrote is lost)', (tester) async {
      final (c, store) = await open(tester);
      await c.read(authControllerProvider.notifier).sessionExpired();
      await tester.pumpAndSettle();
      expect(c.read(authControllerProvider), isA<AuthSignedOut>());
      expect(store.rows.keys, ['a']);
    });
  });
}
