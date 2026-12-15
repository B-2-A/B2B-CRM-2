import 'package:flutter/foundation.dart';

import '../../../core/storage/token_store.dart';

/// Result of `GET /v1/auth/me`.
@immutable
class CurrentUser {
  const CurrentUser({
    required this.userId,
    required this.tenantId,
    required this.role,
    required this.permissions,
  });

  final String userId;
  final String tenantId;
  final String role;
  final List<String> permissions;

  factory CurrentUser.fromJson(Object? json) {
    if (json is Map) {
      final userId = json['userId'];
      final tenantId = json['tenantId'];
      final role = json['role'];
      final perms = json['permissions'];
      if (userId is String && tenantId is String && role is String && perms is List) {
        return CurrentUser(
          userId: userId,
          tenantId: tenantId,
          role: role,
          permissions: perms.whereType<String>().toList(growable: false),
        );
      }
    }
    throw const FormatException('Malformed user response');
  }

  Map<String, Object?> toJson() => {
        'userId': userId,
        'tenantId': tenantId,
        'role': role,
        'permissions': permissions,
      };

  bool can(String permission) => permissions.contains(permission);
}

@immutable
class TenantOption {
  const TenantOption({required this.slug, required this.name});
  final String slug;
  final String name;
}

/// Outcome of the first login step.
sealed class LoginResult {
  const LoginResult();
}

final class LoginSuccess extends LoginResult {
  const LoginSuccess(this.tokens);
  final TokenPair tokens;
}

/// The account has MFA on: a 6-digit code is needed. [mfaToken] is short-lived
/// (5 min server-side) and kept only in memory.
final class LoginMfaRequired extends LoginResult {
  const LoginMfaRequired(this.mfaToken);
  final String mfaToken;

  @override
  String toString() => 'LoginMfaRequired(<redacted>)';
}

/// The email belongs to several companies; the user must pick one.
final class LoginTenantSelection extends LoginResult {
  const LoginTenantSelection(this.tenants);
  final List<TenantOption> tenants;
}

enum AuthFailureKind {
  invalidCredentials,
  invalidCode,
  throttled,
  network,
  server,
}

class AuthException implements Exception {
  const AuthException(this.kind);
  final AuthFailureKind kind;

  @override
  String toString() => 'AuthException(${kind.name})';
}
