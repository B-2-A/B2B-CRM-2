import 'dart:async';

import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/crm/domain/crm_models.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

final _customer = makeCustomer(1, name: 'Acme Trading');

/// Opens the app signed in, on the detail screen of [_customer].
Future<FakeCrmApi> _openDetail(
  WidgetTester tester, {
  FakeCrmApi? crm,
  Customer? customer,
  List<String>? permissions,
  Map<String, Object> prefs = const {'app_locale': 'en'},
}) async {
  final c = customer ?? _customer;
  final api = FakeCustomerApi();
  api.onList = (_, _) async => CustomerPage(items: [c], nextCursor: null);
  api.onGet = (_) async => c;
  final repo = FakeAuthRepository();
  if (permissions != null) {
    repo.onFetchMe = () async => CurrentUser(
        userId: 'u1', tenantId: 't1', role: 'rep', permissions: permissions);
  }
  final fake = crm ?? FakeCrmApi();
  await pumpApp(tester,
      repo: repo, signedInTokens: testTokens, customerApi: api, prefs: prefs, crmApi: fake);
  await tester.tap(find.text(c.name));
  await tester.pumpAndSettle();
  return fake;
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 300, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  group('customer detail: contacts and activity', () {
    testWidgets('lists contacts (primary flagged) and the activity timeline', (tester) async {
      final crm = FakeCrmApi();
      crm.onContacts = (_) async => [makeContact(1, name: 'Sara Buyer', primary: true), makeContact(2, name: 'Omar')];
      crm.onActivities = (_, _) async => Paged(
          items: [makeActivity(2, type: 'call'), makeActivity(1)], nextCursor: null);
      await _openDetail(tester, crm: crm);
      await _scrollTo(tester, find.text('Activity 1'));
      expect(find.text('Sara Buyer'), findsOneWidget);
      expect(find.text('Omar'), findsOneWidget);
      expect(find.text('Primary'), findsOneWidget);
      expect(find.text('Activity 2'), findsOneWidget);
      expect(find.textContaining('Call •'), findsOneWidget);
    });

    testWidgets('empty states', (tester) async {
      await _openDetail(tester);
      await _scrollTo(tester, find.text('No activity yet. Log your first visit or call.'));
      expect(find.text('No contacts yet.'), findsOneWidget);
    });

    testWidgets('a failing section shows Retry without breaking the rest', (tester) async {
      var fail = true;
      final crm = FakeCrmApi();
      crm.onContacts = (_) async {
        if (fail) throw const CustomersException(CustomersFailure.network);
        return [makeContact(1, name: 'Sara')];
      };
      await _openDetail(tester, crm: crm);
      expect(find.text('Acme Trading'), findsOneWidget); // details still there
      await _scrollTo(tester, find.text("Couldn't load. Tap to retry."));
      fail = false;
      await tester.tap(find.text("Couldn't load. Tap to retry.").first);
      await tester.pumpAndSettle();
      expect(find.text('Sara'), findsOneWidget);
    });

    testWidgets('activity "Load more" appends the next page', (tester) async {
      final crm = FakeCrmApi();
      crm.onActivities = (_, cursor) async => cursor == null
          ? Paged(items: [makeActivity(2)], nextCursor: 'N')
          : Paged(items: [makeActivity(1)], nextCursor: null);
      await _openDetail(tester, crm: crm);
      await _scrollTo(tester, find.text('Load more'));
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Activity 1'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
    });

    testWidgets('read-only user: no action buttons, contacts are not editable', (tester) async {
      final crm = FakeCrmApi();
      crm.onContacts = (_) async => [makeContact(1, name: 'Sara')];
      await _openDetail(tester,
          crm: crm, permissions: ['customers.read', 'contacts.read', 'activities.read', 'tasks.read']);
      expect(find.text('Log activity'), findsNothing);
      expect(find.text('Add task'), findsNothing);
      expect(find.byTooltip('Add contact'), findsNothing);
    });

    testWidgets('archived customer: no way to add records', (tester) async {
      await _openDetail(tester, customer: makeCustomer(1, name: 'Acme Trading', archivedAt: DateTime.utc(2026, 1, 1)));
      expect(find.text('Log activity'), findsNothing);
      expect(find.text('Add task'), findsNothing);
      expect(find.byTooltip('Add contact'), findsNothing);
    });
  });

  group('log activity', () {
    Future<FakeCrmApi> openForm(WidgetTester tester, {FakeCrmApi? crm}) async {
      final fake = crm ?? FakeCrmApi();
      fake.onContacts = (_) async => [makeContact(1, name: 'Sara')];
      await _openDetail(tester, crm: fake);
      await tester.tap(find.text('Log activity'));
      await tester.pumpAndSettle();
      return fake;
    }

    testWidgets('an empty summary is rejected locally, nothing is sent', (tester) async {
      final crm = await openForm(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('This field is required'), findsOneWidget);
      expect(crm.activityDrafts, isEmpty);
    });

    testWidgets('saves type, summary, outcome and contact, returns and refreshes the timeline',
        (tester) async {
      final crm = FakeCrmApi();
      var listCalls = 0;
      crm.onActivities = (_, _) async {
        listCalls++;
        return const Paged(items: [], nextCursor: null);
      };
      crm.onCreateActivity = (_, d) async => makeActivity(9);
      await openForm(tester, crm: crm);
      final before = listCalls;

      await tester.tap(find.widgetWithText(ChoiceChip, 'Call'));
      await tester.enterText(_field('What happened?'), '  Agreed a trial order  ');
      await tester.enterText(_field('Outcome (optional)'), 'Positive');
      await tester.tap(find.byType(DropdownButtonFormField<String?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sara').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final d = crm.activityDrafts.single;
      expect((d.type, d.summary.trim(), d.outcome, d.contactId),
          ('call', 'Agreed a trial order', 'Positive', makeContact(1).id));
      expect(find.text('Log activity'), findsOneWidget); // back on the detail screen (button)
      expect(find.text('Activity logged'), findsOneWidget);
      expect(listCalls, greaterThan(before)); // timeline reloaded
    });

    testWidgets('double tap sends exactly one request', (tester) async {
      final gate = Completer<Activity>();
      final crm = FakeCrmApi();
      crm.onCreateActivity = (_, _) => gate.future;
      await openForm(tester, crm: crm);
      await tester.enterText(_field('What happened?'), 'Visit');
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.tap(save);
      await tester.pump();
      await tester.tap(find.byType(FilledButton), warnIfMissed: false);
      await tester.pump();
      expect(crm.activityDrafts.length, 1);
      gate.complete(makeActivity(1));
      await tester.pumpAndSettle();
    });

    testWidgets('a server error keeps what was typed and says why; trying again works', (tester) async {
      final crm = FakeCrmApi();
      crm.onCreateActivity = (_, _) async => throw const CustomersException(CustomersFailure.server);
      await openForm(tester, crm: crm);
      await tester.enterText(_field('What happened?'), 'Important visit notes');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Something went wrong saving. Try again.'), findsOneWidget);
      expect(find.text('Important visit notes'), findsOneWidget);
      crm.onCreateActivity = (_, _) async => makeActivity(1);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(crm.activityDrafts.length, 2);
      expect(find.text('Activity logged'), findsOneWidget);
    });

    testWidgets('server validation and permission errors have their own messages', (tester) async {
      final crm = FakeCrmApi();
      await openForm(tester, crm: crm);
      for (final (kind, text) in [
        (CustomersFailure.invalid, 'The server rejected some values. Check the form and try again.'),
        (CustomersFailure.forbidden, "You don't have permission to do this."),
        (CustomersFailure.notFound, "This customer isn't available anymore."),
      ]) {
        crm.onCreateActivity = (_, _) async => throw CustomersException(kind);
        await tester.enterText(_field('What happened?'), 'x');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget, reason: kind.name);
      }
    });
  });

  group('contacts', () {
    testWidgets('add: validates phone/email, then creates', (tester) async {
      final crm = FakeCrmApi();
      crm.onCreateContact = (_, _) async => makeContact(1);
      await _openDetail(tester, crm: crm);
      await tester.tap(find.byTooltip('Add contact'));
      await tester.pumpAndSettle();

      await tester.enterText(_field('Phone (optional)'), 'abc');
      await tester.enterText(_field('Email (optional)'), 'nope');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('This field is required'), findsOneWidget);
      expect(find.text('Enter a valid phone number'), findsOneWidget);
      expect(find.text('Enter a valid email address'), findsOneWidget);
      expect(crm.contactDrafts, isEmpty);

      await tester.enterText(_field('Full name'), 'Sara Buyer');
      await tester.enterText(_field('Phone (optional)'), '+971 4 123 4567');
      await tester.enterText(_field('Email (optional)'), 'sara@acme.test');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(crm.contactDrafts.single.fullName, 'Sara Buyer');
      expect(find.text('Contact saved'), findsOneWidget);
    });

    testWidgets('edit pre-fills and sends the loaded version', (tester) async {
      final crm = FakeCrmApi();
      crm.onContacts = (_) async => [makeContact(1, name: 'Sara', version: 4)];
      crm.onUpdateContact = (_, _, _) async => makeContact(1, version: 5);
      await _openDetail(tester, crm: crm);
      await _scrollTo(tester, find.text('Sara'));
      await tester.tap(find.text('Sara'));
      await tester.pumpAndSettle();
      expect(find.text('Edit contact'), findsOneWidget);
      expect(tester.widget<TextFormField>(_field('Full name')).controller?.text, 'Sara');
      await tester.enterText(_field('Full name'), 'Sara K.');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(crm.updateVersions, [4]);
    });

    testWidgets('409 shows the server version and the next save uses ITS version',
        (tester) async {
      final crm = FakeCrmApi();
      crm.onContacts = (_) async => [makeContact(1, name: 'Sara', version: 4)];
      var first = true;
      crm.onUpdateContact = (_, version, _) async {
        if (first) {
          first = false;
          throw const CustomersException(CustomersFailure.conflict, current: {
            'id': '10000000-0000-4000-8000-000000000001',
            'customer_id': 'c1',
            'full_name': 'Sara (edited by manager)',
            'version': 7,
          });
        }
        return makeContact(1, version: 8);
      };
      await _openDetail(tester, crm: crm);
      await _scrollTo(tester, find.text('Sara'));
      await tester.tap(find.text('Sara'));
      await tester.pumpAndSettle();
      await tester.enterText(_field('Full name'), 'My edit');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Someone else changed this'), findsOneWidget);
      expect(tester.widget<TextFormField>(_field('Full name')).controller?.text,
          'Sara (edited by manager)'); // not silently overwritten, not lost: shown
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(crm.updateVersions, [4, 7]);
    });
  });

  group('tasks', () {
    Future<FakeCrmApi> openTasks(WidgetTester tester, FakeCrmApi crm) async {
      await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens, crmApi: crm);
      await tester.tap(find.byTooltip('Tasks'));
      await tester.pumpAndSettle();
      return crm;
    }

    testWidgets('open tasks list with overdue flagged; views change the query', (tester) async {
      final crm = FakeCrmApi();
      crm.onTasks = (v, _) async => Paged(items: [
            if (v == TaskView.done) makeTask(3, status: 'done'),
            if (v == TaskView.open) ...[
              makeTask(2, due: DateTime.now().subtract(const Duration(days: 3))),
              makeTask(1, due: DateTime.now().add(const Duration(days: 3))),
            ],
          ], nextCursor: null);
      await openTasks(tester, crm);
      expect(find.text('Task 2'), findsOneWidget);
      expect(find.text('Overdue'), findsNWidgets(2)); // chip + the overdue task's badge
      expect(find.byTooltip('Mark done'), findsNWidgets(2));

      await tester.tap(find.widgetWithText(ChoiceChip, 'Done'));
      await tester.pumpAndSettle();
      expect(crm.taskViews.last, TaskView.done);
      expect(find.text('Task 3'), findsOneWidget);
      expect(find.byTooltip('Mark done'), findsNothing); // nothing to complete here
    });

    testWidgets('empty states per view', (tester) async {
      await openTasks(tester, FakeCrmApi());
      expect(find.text('No open tasks.'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Overdue'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing is overdue.'), findsOneWidget);
    });

    testWidgets('mark done sends the version, removes the row, confirms', (tester) async {
      final crm = FakeCrmApi();
      crm.onTasks = (_, _) async => Paged(items: [makeTask(1, version: 3)], nextCursor: null);
      String? sent;
      crm.onComplete = (id, v) async {
        sent = '$id@$v';
        return makeTask(1, status: 'done', version: 4);
      };
      await openTasks(tester, crm);
      await tester.tap(find.byTooltip('Mark done'));
      await tester.pumpAndSettle();
      expect(sent, '${makeTask(1).id}@3');
      expect(find.text('Task 1'), findsNothing);
      expect(find.text('Task completed'), findsOneWidget);
    });

    testWidgets('a conflict refreshes the list and explains; no double complete',
        (tester) async {
      final crm = FakeCrmApi();
      var loads = 0;
      crm.onTasks = (_, _) async {
        loads++;
        return Paged(items: loads == 1 ? [makeTask(1)] : [], nextCursor: null);
      };
      final gate = Completer<TaskItem>();
      var completes = 0;
      crm.onComplete = (_, _) {
        completes++;
        return gate.future;
      };
      await openTasks(tester, crm);
      await tester.tap(find.byTooltip('Mark done'));
      await tester.pump();
      expect(find.byTooltip('Mark done'), findsNothing); // spinner while in flight
      gate.completeError(const CustomersException(CustomersFailure.conflict));
      await tester.pumpAndSettle();
      expect(completes, 1);
      expect(loads, 2);
      expect(find.text('This task was changed elsewhere. The list was refreshed.'), findsOneWidget);
      expect(find.text('Task 1'), findsNothing);
    });

    testWidgets('a network failure keeps the task and says so', (tester) async {
      final crm = FakeCrmApi();
      crm.onTasks = (_, _) async => Paged(items: [makeTask(1)], nextCursor: null);
      crm.onComplete = (_, _) async => throw const CustomersException(CustomersFailure.network);
      await openTasks(tester, crm);
      await tester.tap(find.byTooltip('Mark done'));
      await tester.pumpAndSettle();
      expect(find.text('Task 1'), findsOneWidget);
      expect(find.text("Couldn't save. Check your connection and try again."), findsOneWidget);
      expect(find.byTooltip('Mark done'), findsOneWidget); // can retry
    });

    testWidgets('new task: title required, sends due date as UTC, links the customer',
        (tester) async {
      final crm = FakeCrmApi();
      crm.onCreateTask = (_) async => makeTask(1);
      await _openDetail(tester, crm: crm);
      await tester.tap(find.text('Add task'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('This field is required'), findsOneWidget);
      expect(crm.taskDrafts, isEmpty);

      await tester.enterText(_field('Title'), 'Send the quote');
      await tester.tap(find.text('No due date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      final d = crm.taskDrafts.single;
      expect(d.title, 'Send the quote');
      expect(d.customerId, _customer.id);
      expect(d.dueAt, isNotNull);
      expect(d.toJson()['due_at'], endsWith('Z'));
      expect(find.text('Task created'), findsOneWidget);
    });

    testWidgets('a user without tasks.write has no New task button or Mark done',
        (tester) async {
      final crm = FakeCrmApi();
      crm.onTasks = (_, _) async => Paged(items: [makeTask(1)], nextCursor: null);
      final repo = FakeAuthRepository();
      repo.onFetchMe = () async => const CurrentUser(
          userId: 'u', tenantId: 't', role: 'viewer', permissions: ['customers.read', 'tasks.read']);
      await pumpApp(tester, repo: repo, signedInTokens: testTokens, crmApi: crm);
      await tester.tap(find.byTooltip('Tasks'));
      await tester.pumpAndSettle();
      expect(find.text('Task 1'), findsOneWidget);
      expect(find.text('New task'), findsNothing);
      expect(find.byTooltip('Mark done'), findsNothing);
    });

    testWidgets('Arabic: tasks screen is right-to-left and translated', (tester) async {
      await pumpApp(tester,
          repo: FakeAuthRepository(),
          signedInTokens: testTokens,
          prefs: {'app_locale': 'ar'},
          crmApi: FakeCrmApi());
      await tester.tap(find.byTooltip('المهام'));
      await tester.pumpAndSettle();
      expect(find.text('لا توجد مهام مفتوحة.'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('لا توجد مهام مفتوحة.'))), TextDirection.rtl);
    });
  });

  testWidgets('the next user never sees the previous user\'s tasks or task view',
      (tester) async {
    var who = 'A';
    final crm = FakeCrmApi();
    crm.onTasks = (v, _) async => Paged(items: [
          TaskItem(id: '20000000-0000-4000-8000-00000000000${who == 'A' ? 1 : 2}',
              title: "$who's ${v.name} task", status: v == TaskView.done ? 'done' : 'open', version: 1),
        ], nextCursor: null);
    var current = const CurrentUser(
        userId: 'userA', tenantId: 't1', role: 'rep', permissions: repPermissions);
    final repo = FakeAuthRepository();
    repo.onFetchMe = () async => current;
    repo.onLogin = (_, _, _) async => const LoginSuccess(testTokens);
    await pumpApp(tester, repo: repo, signedInTokens: testTokens, crmApi: crm);

    await tester.tap(find.byTooltip('Tasks'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Done'));
    await tester.pumpAndSettle();
    expect(find.text("A's done task"), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    who = 'B';
    current = const CurrentUser(
        userId: 'userB', tenantId: 't1', role: 'rep', permissions: repPermissions);
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'b@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'correct-horse-battery');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tasks'));
    await tester.pumpAndSettle();

    expect(find.text("A's done task"), findsNothing);
    expect(find.text("B's open task"), findsOneWidget); // back on the default Open view
  });
}
