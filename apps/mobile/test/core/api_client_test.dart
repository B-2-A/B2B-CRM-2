import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/http/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    last = options;
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(String body, int status) => ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

Dio _dioWith(_StubAdapter adapter) {
  final dio = createApiClient(AppConfig.resolve(url: '', isRelease: false));
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  test('client targets the versioned API root and never logs', () {
    final dio = createApiClient(AppConfig.resolve(url: '', isRelease: false));
    expect(dio.options.baseUrl, 'http://10.0.2.2:3001/v1');
    expect(dio.options.connectTimeout, isNotNull);
    expect(dio.interceptors.whereType<LogInterceptor>(), isEmpty);
  });

  test('health is true only for 200 + {"status":"ok"}', () async {
    final adapter = _StubAdapter((_) async => _json('{"status":"ok"}', 200));
    expect(await checkApiHealth(_dioWith(adapter)), isTrue);
    expect(adapter.last?.uri.path, '/v1/health');
  });

  test('health is false for a wrong body', () async {
    final adapter = _StubAdapter((_) async => _json('{"status":"down"}', 200));
    expect(await checkApiHealth(_dioWith(adapter)), isFalse);
  });

  test('health is false (and does not throw) for HTTP 500', () async {
    final adapter = _StubAdapter((_) async => _json('{"message":"x"}', 500));
    expect(await checkApiHealth(_dioWith(adapter)), isFalse);
  });

  test('health is false (and does not throw) when the network fails', () async {
    final adapter = _StubAdapter((o) async => throw DioException.connectionError(
          requestOptions: o,
          reason: 'offline',
        ));
    expect(await checkApiHealth(_dioWith(adapter)), isFalse);
  });
}
