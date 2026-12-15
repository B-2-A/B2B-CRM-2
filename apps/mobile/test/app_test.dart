import 'package:field_crm/features/customers/presentation/customers_screen.dart';
import 'package:field_crm/features/settings/settings_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/app_harness.dart';
import 'support/fakes.dart';

TextDirection _direction(WidgetTester tester, Type screen) =>
    Directionality.of(tester.element(find.byType(screen)));

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.byTooltip(
    tester.any(find.byTooltip('Settings')) ? 'Settings' : 'الإعدادات',
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('signed-in English app opens on the customers list, left-to-right',
      (tester) async {
    await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens);
    expect(find.text('Customers'), findsOneWidget);
    expect(_direction(tester, CustomersScreen), TextDirection.ltr);
  });

  testWidgets('signed-in Arabic app renders right-to-left', (tester) async {
    await pumpApp(
      tester,
      repo: FakeAuthRepository(),
      signedInTokens: testTokens,
      prefs: {'app_locale': 'ar'},
    );
    expect(find.text('العملاء'), findsOneWidget);
    expect(find.text('Customers'), findsNothing);
    expect(_direction(tester, CustomersScreen), TextDirection.rtl);
  });

  testWidgets('settings shows the role; switching language flips text and direction, and persists',
      (tester) async {
    await pumpApp(tester, repo: FakeAuthRepository(), signedInTokens: testTokens);
    await _openSettings(tester);
    expect(find.text('Role: sales_rep'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(_direction(tester, SettingsScreen), TextDirection.ltr);

    await tester.tap(find.text('العربية'));
    await tester.pumpAndSettle();
    expect(find.text('الإعدادات'), findsOneWidget);
    expect(_direction(tester, SettingsScreen), TextDirection.rtl);
    final sp = await SharedPreferences.getInstance();
    expect(sp.getString('app_locale'), 'ar');

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsWidgets);
    expect(_direction(tester, SettingsScreen), TextDirection.ltr);
  });

  testWidgets('settings shows the unreachable state when the API check fails',
      (tester) async {
    await pumpApp(
      tester,
      repo: FakeAuthRepository(),
      signedInTokens: testTokens,
      apiOk: false,
    );
    await _openSettings(tester);
    expect(find.text('Cannot reach the server'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
