import 'package:dio/dio.dart';
import 'package:field_crm/features/crm/data/crm_api.dart';
import 'package:field_crm/features/crm/domain/crm_models.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fakes.dart';

DioCrmApi _api(FakeServer s) =>
    DioCrmApi(Dio(BaseOptions(baseUrl: 'http://api.test/v1'))..httpClientAdapter = s);

const _cid = '00000000-0000-4000-8000-000000000001';
Map<String, Object?> _contact({int v = 1}) =>
    {'id': 'k1', 'customer_id': _cid, 'full_name': 'Sara', 'version': v, 'is_primary': true};

void main() {
  group('models', () {
    test('Contact parses; missing id/name/customer is rejected', () {
      final c = Contact.fromJson({..._contact(v: 3), 'phone': '+971 1', 'job_title': 'Buyer'});
      expect((c.fullName, c.version, c.isPrimary, c.phone, c.jobTitle), ('Sara', 3, true, '+971 1', 'Buyer'));
      expect(() => Contact.fromJson({'id': 'x'}), throwsFormatException);
      expect(() => Contact.fromJson(null), throwsFormatException);
    });

    test('Activity needs a valid occurred_at; unknown type falls back to note', () {
      final a = Activity.fromJson({
        'id': 'a', 'customer_id': _cid, 'summary': 'Met', 'occurred_at': '2026-06-01T10:00:00.000Z',
      });
      expect(a.type, 'note');
      expect(() => Activity.fromJson({'id': 'a', 'customer_id': _cid, 'summary': 'x'}), throwsFormatException);
    });

    test('TaskItem overdue only when open AND past due', () {
      final now = DateTime.utc(2026, 6, 1);
      TaskItem t(String status, DateTime? due) =>
          TaskItem(id: 'a', title: 't', status: status, version: 1, dueAt: due);
      expect(t('open', now.subtract(const Duration(days: 1))).isOverdue(now), isTrue);
      expect(t('open', now.add(const Duration(days: 1))).isOverdue(now), isFalse);
      expect(t('open', null).isOverdue(now), isFalse);
      expect(t('done', now.subtract(const Duration(days: 1))).isOverdue(now), isFalse);
    });

    test('ContactDraft: create omits empty fields, update sends them so they can be cleared', () {
      const d = ContactDraft(fullName: ' Sara ', phone: '  ', email: 'a@b.co');
      expect(d.toJson(includeEmpty: false), {'full_name': 'Sara', 'email': 'a@b.co', 'is_primary': false});
      expect(d.toJson(includeEmpty: true)['phone'], '');
      expect(d.toJson(includeEmpty: true)['job_title'], '');
    });

    test('ActivityDraft sends occurred_at in UTC when set; TaskDraft sends UTC ISO due date', () {
      expect(const ActivityDraft(type: 'call', summary: ' hi ').toJson(),
          {'type': 'call', 'summary': 'hi'});
      final at = DateTime.utc(2026, 7, 1, 9, 30);
      expect(ActivityDraft(type: 'visit', summary: 'x', occurredAt: at).toJson()['occurred_at'],
          '2026-07-01T09:30:00.000Z');
      final due = DateTime.utc(2026, 7, 1, 20, 59);
      final j = TaskDraft(title: ' T ', dueAt: due, customerId: _cid).toJson();
      expect(j, {'title': 'T', 'due_at': '2026-07-01T20:59:00.000Z', 'customer_id': _cid});
      expect(const TaskDraft(title: 'x').toJson(), {'title': 'x'});
    });
  });

  group('requests', () {
    test('contacts list: {items} without a cursor is fine', () async {
      final s = FakeServer((_) => jsonResponse({'items': [_contact()]}));
      final r = await _api(s).contacts(_cid);
      expect(r.single.fullName, 'Sara');
      expect(s.requests.single.uri.path, '/v1/customers/$_cid/contacts');
    });

    test('create contact posts only filled fields', () async {
      final s = FakeServer((_) => jsonResponse(_contact(), 201));
      await _api(s).createContact(_cid, const ContactDraft(fullName: 'Sara'));
      expect(s.requests.single.method, 'POST');
      expect(s.requests.single.data, {'full_name': 'Sara', 'is_primary': false});
    });

    test('update contact PATCHes every field plus the version', () async {
      final s = FakeServer((_) => jsonResponse(_contact(v: 5)));
      await _api(s).updateContact('k1', 4, const ContactDraft(fullName: 'Sara'));
      final r = s.requests.single;
      expect((r.method, r.uri.path), ('PATCH', '/v1/contacts/k1'));
      expect((r.data as Map)['version'], 4);
      expect((r.data as Map)['phone'], '');
    });

    test('activities: paged with cursor; create posts the draft', () async {
      final s = FakeServer((o) => o.method == 'GET'
          ? jsonResponse({'items': [], 'next_cursor': null})
          : jsonResponse({'id': 'a', 'customer_id': _cid, 'summary': 's', 'type': 'visit',
              'occurred_at': '2026-06-01T10:00:00.000Z'}, 201));
      await _api(s).activities(_cid, cursor: 'CUR');
      expect(s.requests.first.uri.queryParameters, {'limit': '30', 'cursor': 'CUR'});
      await _api(s).createActivity(_cid, const ActivityDraft(type: 'visit', summary: 's', contactId: 'k1'));
      expect(s.requests.last.data, {'type': 'visit', 'summary': 's', 'contact_id': 'k1'});
    });

    test('tasks views map to the right query', () async {
      final s = FakeServer((_) => jsonResponse({'items': [], 'next_cursor': null}));
      for (final v in TaskView.values) {
        await _api(s).tasks(v);
      }
      final q = s.requests.map((r) => r.uri.queryParameters).toList();
      expect(q[0]['status'], 'open');
      expect(q[1]['overdue'], 'true');
      expect(q[1].containsKey('status'), isFalse);
      expect(q[2]['status'], 'done');
    });

    test('complete task sends the version', () async {
      final s = FakeServer((_) => jsonResponse({'id': 't', 'title': 'x', 'status': 'done', 'version': 3}));
      await _api(s).completeTask('t', 2);
      expect(s.requests.single.uri.path, '/v1/tasks/t/complete');
      expect(s.requests.single.data, {'version': 2});
    });
  });

  group('errors', () {
    Future<CustomersException> failure(FakeServer s) async {
      try {
        await _api(s).completeTask('t', 1);
      } on CustomersException catch (e) {
        return e;
      }
      fail('expected failure');
    }

    test('409 is a conflict carrying the server copy', () async {
      final s = FakeServer((_) => jsonResponse(
          {'message': 'version_conflict', 'current': {'id': 't', 'version': 9}}, 409));
      final e = await failure(s);
      expect(e.kind, CustomersFailure.conflict);
      expect((e.current as Map)['version'], 9);
    });

    test('400/422 are "invalid"; 404, 403, 429, 5xx and offline map as before', () async {
      for (final (code, kind) in [
        (400, CustomersFailure.invalid),
        (422, CustomersFailure.invalid),
        (403, CustomersFailure.forbidden),
        (404, CustomersFailure.notFound),
        (429, CustomersFailure.throttled),
        (500, CustomersFailure.server),
      ]) {
        expect((await failure(FakeServer((_) => jsonResponse({}, code)))).kind, kind, reason: '$code');
      }
      expect((await failure(FakeServer((o) => throw connectionError(o)))).kind, CustomersFailure.network);
    });

    test('a malformed 2xx is a server failure, not a crash', () async {
      final s = FakeServer((_) => jsonResponse({'nope': true}));
      expect((await failure(s)).kind, CustomersFailure.server);
    });

    test('exception text never includes the server copy (PII)', () async {
      final s = FakeServer((_) => jsonResponse({'current': {'full_name': 'Secret Person'}}, 409));
      expect((await failure(s)).toString(), isNot(contains('Secret')));
    });
  });
}
