import 'package:dio/dio.dart';

import '../../customers/data/customer_api.dart' show mapDioError;
import '../../customers/domain/customer_models.dart';
import '../domain/crm_models.dart';

/// Contacts, activities and tasks. All calls are online-only in M4; M5 adds a
/// queue for creates. Failures are `CustomersException`s (shared kinds).
abstract interface class CrmApi {
  Future<List<Contact>> contacts(String customerId);
  Future<Contact> createContact(String customerId, ContactDraft draft, {String? idempotencyKey});
  Future<Contact> updateContact(String id, int version, ContactDraft draft);

  Future<Paged<Activity>> activities(String customerId, {String? cursor});
  Future<Activity> createActivity(String customerId, ActivityDraft draft, {String? idempotencyKey});

  Future<Paged<TaskItem>> tasks(TaskView view, {String? cursor});
  Future<TaskItem> createTask(TaskDraft draft, {String? idempotencyKey});
  Future<TaskItem> completeTask(String id, int version);

  /// Delivers a queued create (see the outbox). The body is sent exactly as
  /// stored and [idempotencyKey] makes the delivery safe to repeat.
  Future<void> sendQueued(String path, Map<String, Object?> body, String idempotencyKey);
}

class DioCrmApi implements CrmApi {
  DioCrmApi(this._dio);
  final Dio _dio;

  static const pageSize = 30;

  Future<T> _run<T>(Future<T> Function() op) async {
    try {
      return await op();
    } on DioException catch (e) {
      throw mapDioError(e);
    } on FormatException {
      // A 2xx with an unexpected body: treat as a server fault, never crash.
      throw const CustomersException(CustomersFailure.server);
    }
  }

  String _id(String id) => Uri.encodeComponent(id);

  Options? _key(String? key) =>
      key == null ? null : Options(headers: {'Idempotency-Key': key});

  @override
  Future<void> sendQueued(String path, Map<String, Object?> body, String idempotencyKey) =>
      _run(() async {
        await _dio.post<Object?>(path, data: body, options: _key(idempotencyKey));
      });

  @override
  Future<List<Contact>> contacts(String customerId) => _run(() async {
        final r = await _dio.get<Object?>('/customers/${_id(customerId)}/contacts');
        return Paged<Contact>.fromJson(r.data, Contact.fromJson).items;
      });

  @override
  Future<Contact> createContact(String customerId, ContactDraft d, {String? idempotencyKey}) =>
      _run(() async {
        final r = await _dio.post<Object?>(
          '/customers/${_id(customerId)}/contacts',
          data: d.toJson(includeEmpty: false),
          options: _key(idempotencyKey),
        );
        return Contact.fromJson(r.data);
      });

  @override
  Future<Contact> updateContact(String id, int version, ContactDraft d) => _run(() async {
        final r = await _dio.patch<Object?>(
          '/contacts/${_id(id)}',
          data: {...d.toJson(includeEmpty: true), 'version': version},
        );
        return Contact.fromJson(r.data);
      });

  @override
  Future<Paged<Activity>> activities(String customerId, {String? cursor}) => _run(() async {
        final r = await _dio.get<Object?>(
          '/customers/${_id(customerId)}/activities',
          queryParameters: {'limit': '$pageSize', 'cursor': ?cursor},
        );
        return Paged<Activity>.fromJson(r.data, Activity.fromJson);
      });

  @override
  Future<Activity> createActivity(String customerId, ActivityDraft d, {String? idempotencyKey}) =>
      _run(() async {
        final r = await _dio.post<Object?>(
          '/customers/${_id(customerId)}/activities',
          data: d.toJson(),
          options: _key(idempotencyKey),
        );
        return Activity.fromJson(r.data);
      });

  @override
  Future<Paged<TaskItem>> tasks(TaskView view, {String? cursor}) => _run(() async {
        final r = await _dio.get<Object?>(
          '/tasks',
          queryParameters: {
            'limit': '$pageSize',
            ...switch (view) {
              TaskView.open => {'status': 'open'},
              TaskView.overdue => {'overdue': 'true'},
              TaskView.done => {'status': 'done'},
            },
            'cursor': ?cursor,
          },
        );
        return Paged<TaskItem>.fromJson(r.data, TaskItem.fromJson);
      });

  @override
  Future<TaskItem> createTask(TaskDraft d, {String? idempotencyKey}) => _run(() async {
        final r = await _dio.post<Object?>('/tasks', data: d.toJson(), options: _key(idempotencyKey));
        return TaskItem.fromJson(r.data);
      });

  @override
  Future<TaskItem> completeTask(String id, int version) => _run(() async {
        final r = await _dio.post<Object?>(
          '/tasks/${_id(id)}/complete',
          data: {'version': version},
        );
        return TaskItem.fromJson(r.data);
      });
}
