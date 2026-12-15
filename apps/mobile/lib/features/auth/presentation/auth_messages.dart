import '../../../l10n/app_localizations.dart';
import '../domain/auth_models.dart';

String authFailureMessage(AppLocalizations l10n, AuthFailureKind kind) {
  return switch (kind) {
    AuthFailureKind.invalidCredentials => l10n.errInvalidCredentials,
    AuthFailureKind.invalidCode => l10n.errInvalidCode,
    AuthFailureKind.throttled => l10n.errThrottled,
    AuthFailureKind.network => l10n.errNetwork,
    AuthFailureKind.server => l10n.errServer,
  };
}
