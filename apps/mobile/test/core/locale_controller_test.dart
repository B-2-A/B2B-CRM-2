import 'dart:ui';

import 'package:field_crm/core/l10n/locale_controller.dart';
import 'package:field_crm/core/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ProviderContainer> _container(Map<String, Object> initial) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('defaults to following the device (null)', () async {
    final c = await _container({});
    expect(c.read(localeProvider), isNull);
  });

  test('restores a saved supported language', () async {
    final c = await _container({LocaleController.prefsKey: 'ar'});
    expect(c.read(localeProvider), const Locale('ar'));
  });

  test('ignores a saved unsupported language', () async {
    final c = await _container({LocaleController.prefsKey: 'xx'});
    expect(c.read(localeProvider), isNull);
  });

  test('setLanguage updates state and persists', () async {
    final c = await _container({});
    await c.read(localeProvider.notifier).setLanguage('ar');
    expect(c.read(localeProvider), const Locale('ar'));
    final prefs = c.read(sharedPreferencesProvider);
    expect(prefs.getString(LocaleController.prefsKey), 'ar');
  });

  test('setLanguage rejects unsupported codes', () async {
    final c = await _container({});
    expect(
      () => c.read(localeProvider.notifier).setLanguage('fr'),
      throwsArgumentError,
    );
  });

  test('Arabic is RTL, English is LTR', () {
    expect(isRtl(const Locale('ar')), isTrue);
    expect(isRtl(const Locale('en')), isFalse);
  });
}
