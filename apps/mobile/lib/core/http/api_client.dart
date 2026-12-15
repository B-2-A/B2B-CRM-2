import 'package:dio/dio.dart';

import '../config/app_config.dart';

/// Creates the HTTP client for the CRM API.
///
/// Deliberately NO logging interceptor: request/response bodies and headers
/// carry tokens and customer data, which must never reach logs. The auth
/// interceptor (token attach + single-flight refresh) is added in M2.
Dio createApiClient(AppConfig config) {
  return Dio(
    BaseOptions(
      baseUrl: config.apiRoot,
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 20),
      headers: const {'Accept': 'application/json'},
      responseType: ResponseType.json,
    ),
  );
}

/// `GET /v1/health` (public). True only for HTTP 200 with `{"status":"ok"}`.
/// Never throws: any transport or HTTP error means "not reachable".
Future<bool> checkApiHealth(Dio dio) async {
  try {
    final response = await dio.get<Object?>(
      '/health',
      options: Options(
        sendTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    );
    final data = response.data;
    return response.statusCode == 200 && data is Map && data['status'] == 'ok';
  } on DioException {
    return false;
  }
}
