import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

const supportedLanguageCodes = ['en', 'ar'];

bool isRtl(Locale locale) => locale.languageCode == 'ar';

/// The user's chosen UI language. `null` means "follow the device"; the choice
/// is persisted (it is not sensitive, so SharedPreferences is appropriate).
class LocaleController extends Notifier<Locale?> {
  static const prefsKey = 'app_locale';

  @override
  Locale? build() {
    final code = ref.read(sharedPreferencesProvider).getString(prefsKey);
    return supportedLanguageCodes.contains(code) ? Locale(code!) : null;
  }

  Future<void> setLanguage(String languageCode) async {
    if (!supportedLanguageCodes.contains(languageCode)) {
      throw ArgumentError.value(languageCode, 'languageCode', 'unsupported');
    }
    state = Locale(languageCode);
    await ref.read(sharedPreferencesProvider).setString(prefsKey, languageCode);
  }
}

final localeProvider = NotifierProvider<LocaleController, Locale?>(
  LocaleController.new,
);
