import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:field_crm/features/auth/data/auth_repository.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/crm/data/crm_api.dart';
import 'package:field_crm/features/outbox/data/outbox_store.dart';
import 'package:field_crm/features/outbox/domain/outbox_models.dart';
import 'package:field_crm/features/crm/domain/crm_models.dart';
import 'package:field_crm/features/customers/data/customer_api.dart';
import 'package:field_crm/features/customers/data/customer_cache.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';

/// A scriptable HTTP server behind a real Dio, so tests exercise the real
/// interceptor / token logic instead of mocking it.
class FakeServer implements HttpClientAdapter {
  FakeServer(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  /// The Authorization header as it was when each request was SENT (a retry
  /// reuses and mutates the same RequestOptions object, so `requests` alone
  /// would show the later value).
  final List<Object?> authorizations = [];

  int count(String path) =>
      requests.where((r) => r.uri.path == path).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    authorizations.add(options.headers['Authorization']);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody jsonResponse(Object? data, [int status = 200]) =>
    ResponseBody.fromString(
      jsonEncode(data),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

DioException connectionError(RequestOptions o) =>
    DioException.connectionError(requestOptions: o, reason: 'offline');

Customer makeCustomer(
  int n, {
  String? name,
  String status = 'active',
  String? city,
  String? category,
  List<String> tags = const [],
  DateTime? archivedAt,
}) =>
    Customer(
      id: '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}',
      name: name ?? 'Customer $n',
      status: status,
      version: 1,
      city: city,
      category: category,
      tags: tags,
      archivedAt: archivedAt,
      // higher n = newer, like the server's newest-first order
      createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: n)),
    );

/// Scriptable customer API.
class FakeCustomerApi implements CustomerApi {
  Future<CustomerPage> Function(CustomerFilters f, String? cursor)? onList;
  Future<Customer> Function(String id)? onGet;
  final List<CustomerFilters> listFilters = [];
  final List<String?> listCursors = [];

  @override
  Future<CustomerPage> list(CustomerFilters filters, {String? cursor, int limit = 30}) {
    listFilters.add(filters);
    listCursors.add(cursor);
    return onList!(filters, cursor);
  }

  @override
  Future<Customer> get(String id) => onGet!(id);
}

Contact makeContact(int n, {String customerId = 'c1', String? name, bool primary = false, int version = 1}) =>
    Contact(
      id: '10000000-0000-4000-8000-${n.toString().padLeft(12, '0')}',
      customerId: customerId,
      fullName: name ?? 'Contact $n',
      version: version,
      isPrimary: primary,
    );

TaskItem makeTask(int n, {String status = 'open', DateTime? due, int version = 1, String? customerId}) =>
    TaskItem(
      id: '20000000-0000-4000-8000-${n.toString().padLeft(12, '0')}',
      title: 'Task $n',
      status: status,
      version: version,
      dueAt: due,
      customerId: customerId,
    );

Activity makeActivity(int n, {String type = 'visit', String customerId = 'c1'}) => Activity(
      id: '30000000-0000-4000-8000-${n.toString().padLeft(12, '0')}',
      customerId: customerId,
      type: type,
      summary: 'Activity $n',
      occurredAt: DateTime.utc(2026, 6, 1).add(Duration(hours: n)),
    );

/// Scriptable contacts/activities/tasks API. Defaults: everything empty / succeeds.
class FakeCrmApi implements CrmApi {
  Future<List<Contact>> Function(String customerId) onContacts = (_) async => [];
  Future<Contact> Function(String customerId, ContactDraft d)? onCreateContact;
  Future<Contact> Function(String id, int version, ContactDraft d)? onUpdateContact;
  Future<Paged<Activity>> Function(String customerId, String? cursor) onActivities =
      (_, _) async => const Paged(items: [], nextCursor: null);
  Future<Activity> Function(String customerId, ActivityDraft d)? onCreateActivity;
  Future<Paged<TaskItem>> Function(TaskView v, String? cursor) onTasks =
      (_, _) async => const Paged(items: [], nextCursor: null);
  Future<TaskItem> Function(TaskDraft d)? onCreateTask;
  Future<TaskItem> Function(String id, int version)? onComplete;

  final List<ActivityDraft> activityDrafts = [];
  final List<ContactDraft> contactDrafts = [];
  final List<TaskDraft> taskDrafts = [];
  final List<TaskView> taskViews = [];
  final List<int> updateVersions = [];

  /// Idempotency keys received by the create calls, in order.
  final List<String?> keys = [];

  /// Queued deliveries (outbox): what a real server would receive.
  Future<void> Function(String path, Map<String, Object?> body, String key)? onSendQueued;
  final List<({String path, Map<String, Object?> body, String key})> queuedSends = [];

  @override
  Future<void> sendQueued(String path, Map<String, Object?> body, String idempotencyKey) {
    queuedSends.add((path: path, body: body, key: idempotencyKey));
    return onSendQueued!(path, body, idempotencyKey);
  }

  @override
  Future<List<Contact>> contacts(String customerId) => onContacts(customerId);

  @override
  Future<Contact> createContact(String customerId, ContactDraft d, {String? idempotencyKey}) {
    contactDrafts.add(d);
    keys.add(idempotencyKey);
    return onCreateContact!(customerId, d);
  }

  @override
  Future<Contact> updateContact(String id, int version, ContactDraft d) {
    contactDrafts.add(d);
    updateVersions.add(version);
    return onUpdateContact!(id, version, d);
  }

  @override
  Future<Paged<Activity>> activities(String customerId, {String? cursor}) =>
      onActivities(customerId, cursor);

  @override
  Future<Activity> createActivity(String customerId, ActivityDraft d, {String? idempotencyKey}) {
    activityDrafts.add(d);
    keys.add(idempotencyKey);
    return onCreateActivity!(customerId, d);
  }

  @override
  Future<Paged<TaskItem>> tasks(TaskView view, {String? cursor}) {
    taskViews.add(view);
    return onTasks(view, cursor);
  }

  @override
  Future<TaskItem> createTask(TaskDraft d, {String? idempotencyKey}) {
    taskDrafts.add(d);
    keys.add(idempotencyKey);
    return onCreateTask!(d);
  }

  @override
  Future<TaskItem> completeTask(String id, int version) => onComplete!(id, version);
}

/// Map-backed cache with the same semantics as the SQLite one (used where the
/// SQLite engine is not the thing under test).
class InMemoryCustomerCache implements CustomerCache {
  final Map<String, Customer> rows = {};
  final Map<String, CachedPage> pages = {};
  DateTime stamp = DateTime.utc(2026, 6, 1, 10);
  bool cleared = false;
  bool failing = false;

  void _check() {
    if (failing) throw StateError('cache broken');
  }

  @override
  Future<void> saveFirstPage(String key, List<Customer> items, String? nextCursor) async {
    _check();
    for (final c in items) {
      rows[c.id] = c;
    }
    pages[key] = CachedPage(items: items, nextCursor: nextCursor, fetchedAt: stamp);
  }

  @override
  Future<CachedPage?> readFirstPage(String key) async {
    _check();
    return pages[key];
  }

  @override
  Future<void> upsert(List<Customer> customers) async {
    _check();
    for (final c in customers) {
      rows[c.id] = c;
    }
  }

  @override
  Future<CachedCustomer?> read(String id) async {
    _check();
    final c = rows[id];
    return c == null ? null : CachedCustomer(customer: c, fetchedAt: stamp);
  }

  @override
  Future<void> remove(String id) async {
    _check();
    rows.remove(id);
  }

  @override
  Future<CachedPage> searchLocal(CustomerFilters filters) async {
    _check();
    final q = filters.query.toLowerCase();
    final hits = rows.values
        .where((c) => q.isEmpty || c.name.toLowerCase().contains(q))
        .toList();
    return CachedPage(items: hits, nextCursor: null, fetchedAt: stamp);
  }

  @override
  Future<void> clear() async {
    rows.clear();
    pages.clear();
    cleared = true;
  }
}

const testUser = CurrentUser(
  userId: 'u1',
  tenantId: 't1',
  role: 'sales_rep',
  permissions: repPermissions,
);

/// What a real sales rep can do (mirrors the API's role table).
const repPermissions = [
  'customers.read',
  'customers.write',
  'contacts.read',
  'contacts.write',
  'activities.read',
  'activities.write',
  'tasks.read',
  'tasks.write',
];

const testTokens = TokenPair(accessToken: 'access1', refreshToken: 'refresh1');

/// Token store whose read can be made to fail, to test corrupt storage.
class ThrowingTokenStore implements TokenStore {
  bool cleared = false;

  @override
  Future<TokenPair?> read() async => throw StateError('keystore corrupt');

  @override
  Future<void> write(TokenPair tokens) async {}

  @override
  Future<void> clear() async => cleared = true;
}

/// Hand-written fake: each method delegates to an overridable closure.
class FakeAuthRepository implements AuthRepository {
  Future<LoginResult> Function(String email, String password, String? tenantSlug)?
      onLogin;
  Future<TokenPair> Function(String mfaToken, String code)? onVerifyMfa;
  Future<CurrentUser> Function()? onFetchMe;
  Future<void> Function()? onLogout;

  final List<String> calls = [];
  final List<String?> tenantSlugs = [];

  @override
  Future<LoginResult> login({
    required String email,
    required String password,
    String? tenantSlug,
  }) {
    calls.add('login');
    tenantSlugs.add(tenantSlug);
    return onLogin!(email, password, tenantSlug);
  }

  @override
  Future<TokenPair> verifyMfa({required String mfaToken, required String code}) {
    calls.add('verifyMfa');
    return onVerifyMfa!(mfaToken, code);
  }

  @override
  Future<CurrentUser> fetchMe() {
    calls.add('fetchMe');
    return onFetchMe != null ? onFetchMe!() : Future.value(testUser);
  }

  @override
  Future<void> logout() {
    calls.add('logout');
    return onLogout != null ? onLogout!() : Future.value();
  }
}

/// Map-backed outbox store with the same semantics as the SQLite one.
class InMemoryOutboxStore implements OutboxStore {
  final Map<String, OutboxItem> rows = {};
  bool failing = false;

  void _check() {
    if (failing) throw StateError('outbox broken');
  }

  @override
  Future<List<OutboxItem>> list(String sessionKey) async {
    _check();
    final l = rows.values.where((i) => i.sessionKey == sessionKey).toList()
      ..sort((a, b) {
        final c = a.createdAt.compareTo(b.createdAt);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return l;
  }

  @override
  Future<void> insert(OutboxItem item) async {
    _check();
    if (rows.containsKey(item.id)) throw StateError('duplicate id');
    rows[item.id] = item;
  }

  @override
  Future<void> update(OutboxItem item) async {
    _check();
    rows[item.id] = item;
  }

  @override
  Future<void> delete(String id) async {
    _check();
    rows.remove(id);
  }

  @override
  Future<void> deleteSession(String sessionKey) async {
    _check();
    rows.removeWhere((_, i) => i.sessionKey == sessionKey);
  }
}
