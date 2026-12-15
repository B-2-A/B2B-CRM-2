import 'package:dio/dio.dart';

import '../../../core/storage/token_store.dart';
import '../domain/auth_models.dart';

abstract interface class AuthRepository {
  Future<LoginResult> login({
    required String email,
    required String password,
    String? tenantSlug,
  });
  Future<TokenPair> verifyMfa({required String mfaToken, required String code});
  Future<CurrentUser> fetchMe();
  Future<void> logout();
}

/// Talks to `/v1/auth/*`.
///
/// [publicClient] has no auth interceptor: login, MFA and refresh must never
/// trigger the refresh machinery. [authedClient] carries the bearer token.
/// Request bodies (passwords, codes, tokens) are never logged or echoed in
/// exceptions: every failure is reduced to an [AuthFailureKind].
class DioAuthRepository implements AuthRepository {
  DioAuthRepository({required Dio publicClient, required Dio authedClient})
      : _public = publicClient,
        _authed = authedClient;

  final Dio _public;
  final Dio _authed;

  @override
  Future<LoginResult> login({
    required String email,
    required String password,
    String? tenantSlug,
  }) async {
    try {
      final res = await _public.post<Object?>('/auth/login', data: {
        'email': email.trim(),
        'password': password,
        if (tenantSlug != null && tenantSlug.isNotEmpty) 'tenantSlug': tenantSlug,
      });
      final data = res.data;
      if (data is Map && data['mfaRequired'] == true && data['mfaToken'] is String) {
        return LoginMfaRequired(data['mfaToken'] as String);
      }
      return LoginSuccess(TokenPair.fromJson(data));
    } on DioException catch (e) {
      final selection = _tenantSelection(e);
      if (selection != null) return selection;
      throw _map(e, mfa: false);
    } on FormatException {
      throw const AuthException(AuthFailureKind.server);
    }
  }

  @override
  Future<TokenPair> verifyMfa({
    required String mfaToken,
    required String code,
  }) async {
    try {
      final res = await _public.post<Object?>(
        '/auth/mfa/login',
        data: {'mfaToken': mfaToken, 'code': code},
      );
      return TokenPair.fromJson(res.data);
    } on DioException catch (e) {
      throw _map(e, mfa: true);
    } on FormatException {
      throw const AuthException(AuthFailureKind.server);
    }
  }

  @override
  Future<CurrentUser> fetchMe() async {
    try {
      final res = await _authed.get<Object?>('/auth/me');
      return CurrentUser.fromJson(res.data);
    } on DioException catch (e) {
      throw _map(e, mfa: false);
    } on FormatException {
      throw const AuthException(AuthFailureKind.server);
    }
  }

  @override
  Future<void> logout() async {
    try {
      await _authed.post<Object?>('/auth/logout');
    } on DioException catch (e) {
      throw _map(e, mfa: false);
    }
  }

  LoginTenantSelection? _tenantSelection(DioException e) {
    if (e.response?.statusCode != 409) return null;
    final data = e.response?.data;
    if (data is! Map || data['code'] != 'TENANT_SELECTION_REQUIRED') return null;
    final raw = data['tenants'];
    if (raw is! List) return null;
    final tenants = <TenantOption>[
      for (final t in raw)
        if (t is Map && t['slug'] is String && t['name'] is String)
          TenantOption(slug: t['slug'] as String, name: t['name'] as String),
    ];
    return tenants.isEmpty ? null : LoginTenantSelection(tenants);
  }

  AuthException _map(DioException e, {required bool mfa}) {
    switch (e.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
      case DioExceptionType.unknown:
        return const AuthException(AuthFailureKind.network);
      case DioExceptionType.badResponse:
        final code = e.response?.statusCode;
        if (code == 401) {
          return AuthException(
            mfa ? AuthFailureKind.invalidCode : AuthFailureKind.invalidCredentials,
          );
        }
        if (code == 429) return const AuthException(AuthFailureKind.throttled);
        return const AuthException(AuthFailureKind.server);
      case DioExceptionType.badCertificate:
      case DioExceptionType.cancel:
        return const AuthException(AuthFailureKind.server);
    }
  }
}
