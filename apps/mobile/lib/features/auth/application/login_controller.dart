import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/auth_models.dart';
import 'auth_controller.dart';

@immutable
class LoginUiState {
  const LoginUiState({
    this.submitting = false,
    this.failure,
    this.tenants = const [],
    this.mfaToken,
  });

  final bool submitting;
  final AuthFailureKind? failure;

  /// Non-empty when the email belongs to several companies and one must be picked.
  final List<TenantOption> tenants;

  /// Non-null while the MFA code step is showing. Memory only, never persisted.
  final String? mfaToken;

  bool get needsMfa => mfaToken != null;

  LoginUiState copyWith({
    bool? submitting,
    AuthFailureKind? failure,
    bool clearFailure = false,
    List<TenantOption>? tenants,
    String? mfaToken,
    bool clearMfa = false,
  }) {
    return LoginUiState(
      submitting: submitting ?? this.submitting,
      failure: clearFailure ? null : (failure ?? this.failure),
      tenants: tenants ?? this.tenants,
      mfaToken: clearMfa ? null : (mfaToken ?? this.mfaToken),
    );
  }
}

/// Drives the login screen. Passwords and codes are passed straight through to
/// the repository and never stored in state.
class LoginController extends Notifier<LoginUiState> {
  @override
  LoginUiState build() => const LoginUiState();

  Future<void> submitCredentials({
    required String email,
    required String password,
    String? tenantSlug,
  }) async {
    if (state.submitting) return;
    state = state.copyWith(submitting: true, clearFailure: true);
    try {
      final result = await ref.read(authRepositoryProvider).login(
            email: email,
            password: password,
            tenantSlug: tenantSlug,
          );
      switch (result) {
        case LoginSuccess(:final tokens):
          await ref.read(authControllerProvider.notifier).signIn(tokens);
          state = const LoginUiState();
        case LoginMfaRequired(:final mfaToken):
          state = state.copyWith(submitting: false, mfaToken: mfaToken);
        case LoginTenantSelection(:final tenants):
          state = state.copyWith(submitting: false, tenants: tenants);
      }
    } on AuthException catch (e) {
      state = state.copyWith(submitting: false, failure: e.kind);
    }
  }

  Future<void> submitMfa(String code) async {
    final token = state.mfaToken;
    if (token == null || state.submitting) return;
    state = state.copyWith(submitting: true, clearFailure: true);
    try {
      final tokens = await ref
          .read(authRepositoryProvider)
          .verifyMfa(mfaToken: token, code: code);
      await ref.read(authControllerProvider.notifier).signIn(tokens);
      state = const LoginUiState();
    } on AuthException catch (e) {
      state = state.copyWith(submitting: false, failure: e.kind);
    }
  }

  /// Leaves the code step (e.g. the code expired) and returns to the form.
  void backToCredentials() => state = state.copyWith(clearMfa: true, clearFailure: true);
}

final loginControllerProvider =
    NotifierProvider<LoginController, LoginUiState>(LoginController.new);
