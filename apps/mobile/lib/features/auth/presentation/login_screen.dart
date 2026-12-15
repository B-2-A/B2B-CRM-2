import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/language_switcher.dart';
import '../../../l10n/app_localizations.dart';
import '../application/auth_controller.dart';
import '../application/login_controller.dart';
import 'auth_messages.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _credentialsKey = GlobalKey<FormState>();
  final _mfaKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  String? _tenantSlug;
  bool _obscure = true;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _submitCredentials() async {
    if (!(_credentialsKey.currentState?.validate() ?? false)) return;
    await ref.read(loginControllerProvider.notifier).submitCredentials(
          email: _email.text,
          password: _password.text,
          tenantSlug: _tenantSlug,
        );
  }

  Future<void> _submitCode() async {
    if (!(_mfaKey.currentState?.validate() ?? false)) return;
    await ref.read(loginControllerProvider.notifier).submitMfa(_code.text);
    if (mounted) _code.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final login = ref.watch(loginControllerProvider);
    final auth = ref.watch(authControllerProvider);

    // The password is no longer needed once the server has asked for the code.
    ref.listen(loginControllerProvider, (prev, next) {
      if (prev?.needsMfa != true && next.needsMfa) _password.clear();
    });

    final expired =
        auth is AuthSignedOut && auth.reason == SignedOutReason.expired;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.appName)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 24),
          children: [
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: LanguageSwitcher(),
            ),
            const SizedBox(height: 24),
            Text(
              login.needsMfa ? l10n.mfaTitle : l10n.signInTitle,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 16),
            if (expired && !login.needsMfa) ...[
              _Notice(text: l10n.sessionExpired, isError: false),
              const SizedBox(height: 16),
            ],
            if (login.failure != null) ...[
              _Notice(
                text: authFailureMessage(l10n, login.failure!),
                isError: true,
              ),
              const SizedBox(height: 16),
            ],
            if (login.needsMfa)
              _buildMfa(l10n, login)
            else
              _buildCredentials(l10n, login),
          ],
        ),
      ),
    );
  }

  Widget _buildCredentials(AppLocalizations l10n, LoginUiState login) {
    final needsTenant = login.tenants.isNotEmpty;
    final canSubmit = !login.submitting && (!needsTenant || _tenantSlug != null);
    return Form(
      key: _credentialsKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _email,
            decoration: InputDecoration(
              labelText: l10n.email,
              border: const OutlineInputBorder(),
            ),
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.username],
            autocorrect: false,
            enableSuggestions: false,
            validator: (v) {
              final value = v?.trim() ?? '';
              if (value.isEmpty) return l10n.emailRequired;
              if (!value.contains('@') || value.startsWith('@') || value.endsWith('@')) {
                return l10n.emailInvalid;
              }
              return null;
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _password,
            decoration: InputDecoration(
              labelText: l10n.password,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: _obscure ? l10n.showPassword : l10n.hidePassword,
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            autocorrect: false,
            enableSuggestions: false,
            onFieldSubmitted: (_) => canSubmit ? _submitCredentials() : null,
            validator: (v) =>
                (v == null || v.isEmpty) ? l10n.passwordRequired : null,
          ),
          if (needsTenant) ...[
            const SizedBox(height: 24),
            Text(l10n.chooseCompany,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(l10n.chooseCompanyHelp),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in login.tenants)
                  ChoiceChip(
                    label: Text(t.name),
                    selected: _tenantSlug == t.slug,
                    onSelected: (_) => setState(() => _tenantSlug = t.slug),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          FilledButton(
            onPressed: canSubmit ? _submitCredentials : null,
            child: login.submitting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.signInButton),
          ),
        ],
      ),
    );
  }

  Widget _buildMfa(AppLocalizations l10n, LoginUiState login) {
    return Form(
      key: _mfaKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.mfaHelp),
          const SizedBox(height: 16),
          TextFormField(
            controller: _code,
            decoration: InputDecoration(
              labelText: l10n.mfaCodeLabel,
              border: const OutlineInputBorder(),
              counterText: '',
            ),
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            autofillHints: const [AutofillHints.oneTimeCode],
            autocorrect: false,
            enableSuggestions: false,
            onFieldSubmitted: (_) => login.submitting ? null : _submitCode(),
            validator: (v) =>
                (v != null && RegExp(r'^\d{6}$').hasMatch(v)) ? null : l10n.mfaCodeInvalid,
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: login.submitting ? null : _submitCode,
            child: login.submitting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n.verify),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: login.submitting
                ? null
                : () {
                    _code.clear();
                    ref.read(loginControllerProvider.notifier).backToCredentials();
                  },
            child: Text(l10n.back),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, required this.isError});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsetsDirectional.all(12),
        decoration: BoxDecoration(
          color: isError ? scheme.errorContainer : scheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: isError ? scheme.onErrorContainer : scheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}
