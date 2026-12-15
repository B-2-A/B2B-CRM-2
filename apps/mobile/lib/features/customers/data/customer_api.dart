import 'package:dio/dio.dart';

import '../domain/customer_models.dart';

abstract interface class CustomerApi {
  Future<CustomerPage> list(CustomerFilters filters, {String? cursor, int limit});
  Future<Customer> get(String id);
}

/// `GET /v1/customers` and `GET /v1/customers/:id`. The server decides what the
/// caller may see (a rep gets only their own customers; anything else is a
/// 404, never a 403), so the client never filters by permission itself.
class DioCustomerApi implements CustomerApi {
  DioCustomerApi(this._dio);
  final Dio _dio;

  static const pageSize = 30;

  @override
  Future<CustomerPage> list(
    CustomerFilters filters, {
    String? cursor,
    int limit = pageSize,
  }) async {
    try {
      final res = await _dio.get<Object?>(
        '/customers',
        queryParameters: {
          ...filters.toQuery(),
          'cursor': ?cursor,
          'limit': '$limit',
        },
      );
      return CustomerPage.fromJson(res.data);
    } on DioException catch (e) {
      throw _map(e);
    } on FormatException {
      throw const CustomersException(CustomersFailure.server);
    }
  }

  @override
  Future<Customer> get(String id) async {
    try {
      final res = await _dio.get<Object?>('/customers/${Uri.encodeComponent(id)}');
      return Customer.fromJson(res.data);
    } on DioException catch (e) {
      throw _map(e);
    } on FormatException {
      throw const CustomersException(CustomersFailure.server);
    }
  }

  CustomersException _map(DioException e) => mapDioError(e);
}

/// Maps a transport/HTTP failure to the app's failure kinds. Shared by every
/// CRM API client (customers, contacts, activities, tasks). A 409 carries the
/// server's current copy of the record in `current` so the UI can show it.
CustomersException mapDioError(DioException e) {
  switch (e.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.transformTimeout:
    case DioExceptionType.unknown:
      return const CustomersException(CustomersFailure.network);
    case DioExceptionType.badResponse:
      final status = e.response?.statusCode;
      if (status == 409) {
        final body = e.response?.data;
        return CustomersException(
          CustomersFailure.conflict,
          current: body is Map ? body['current'] : null,
        );
      }
      return CustomersException(switch (status) {
        400 || 422 => CustomersFailure.invalid,
        401 => CustomersFailure.unauthorized,
        403 => CustomersFailure.forbidden,
        404 => CustomersFailure.notFound,
        429 => CustomersFailure.throttled,
        _ => CustomersFailure.server,
      });
    case DioExceptionType.badCertificate:
    case DioExceptionType.cancel:
      return const CustomersException(CustomersFailure.server);
  }
}
