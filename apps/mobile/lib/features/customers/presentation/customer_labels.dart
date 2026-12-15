import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../domain/customer_models.dart';

String statusLabel(AppLocalizations l10n, String status) => switch (status) {
      'lead' => l10n.statusLead,
      'active' => l10n.statusActive,
      'inactive' => l10n.statusInactive,
      _ => status,
    };

String customersFailureMessage(AppLocalizations l10n, CustomersFailure f) => switch (f) {
      CustomersFailure.network => l10n.errCustomersNetwork,
      CustomersFailure.forbidden => l10n.errCustomersForbidden,
      CustomersFailure.notFound => l10n.errCustomerNotFound,
      CustomersFailure.unauthorized ||
      CustomersFailure.throttled ||
      CustomersFailure.conflict ||
      CustomersFailure.invalid ||
      CustomersFailure.server =>
        l10n.errCustomersServer,
    };

/// Message for a failed SAVE (create/update), as opposed to a failed load.
String saveFailureMessage(AppLocalizations l10n, CustomersFailure f) => switch (f) {
      CustomersFailure.network => l10n.errSaveNetwork,
      CustomersFailure.forbidden => l10n.errSaveForbidden,
      CustomersFailure.notFound => l10n.errCustomerNotFound,
      CustomersFailure.invalid => l10n.errSaveInvalid,
      CustomersFailure.conflict => l10n.errConflict,
      CustomersFailure.throttled => l10n.errSaveThrottled,
      CustomersFailure.unauthorized || CustomersFailure.server => l10n.errSaveServer,
    };

/// "12 Dec 2026, 11:35 PM" in the active UI language.
String formatWhen(BuildContext context, DateTime when) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  return DateFormat.yMMMd(locale).add_jm().format(when.toLocal());
}

Color statusColor(ColorScheme s, String status) => switch (status) {
      'active' => s.primaryContainer,
      'lead' => s.tertiaryContainer,
      _ => s.surfaceContainerHighest,
    };

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: statusColor(scheme, status),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        statusLabel(AppLocalizations.of(context), status),
        style: Theme.of(context).textTheme.labelMedium,
      ),
    );
  }
}

/// Informational strip shown above content that came from the offline cache.
class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.text, this.isError = false});
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 10),
        color: isError ? scheme.errorContainer : scheme.secondaryContainer,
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
