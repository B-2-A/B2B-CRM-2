import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';

String activityTypeLabel(AppLocalizations l10n, String type) => switch (type) {
      'visit' => l10n.typeVisit,
      'call' => l10n.typeCall,
      'meeting' => l10n.typeMeeting,
      'note' => l10n.typeNote,
      _ => type,
    };

IconData activityTypeIcon(String type) => switch (type) {
      'visit' => Icons.place,
      'call' => Icons.call,
      'meeting' => Icons.groups,
      _ => Icons.sticky_note_2,
    };

/// "Dec 13, 2026" in the active UI language.
String formatDay(BuildContext context, DateTime when) {
  final locale = Localizations.localeOf(context).toLanguageTag();
  return DateFormat.yMMMd(locale).format(when.toLocal());
}

// Mirror the server's rules so obvious mistakes are caught before a round trip.
final _phoneRe = RegExp(r'^[+()\-.\s0-9]{3,40}$');
final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

String? requiredText(AppLocalizations l10n, String? v, {required int max}) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return l10n.errRequired;
  if (t.length > max) return l10n.errTooLong;
  return null;
}

String? optionalText(AppLocalizations l10n, String? v, {required int max}) =>
    (v ?? '').trim().length > max ? l10n.errTooLong : null;

String? optionalPhone(AppLocalizations l10n, String? v) {
  final t = (v ?? '').trim();
  return t.isEmpty || _phoneRe.hasMatch(t) ? null : l10n.errInvalidPhone;
}

String? optionalEmail(AppLocalizations l10n, String? v) {
  final t = (v ?? '').trim();
  if (t.isEmpty) return null;
  return t.length <= 320 && _emailRe.hasMatch(t) ? null : l10n.errInvalidEmail;
}
