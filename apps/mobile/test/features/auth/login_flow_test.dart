import 'package:field_crm/features/auth/application/auth_controller.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/auth/presentation/login_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Future<void> _fill(WidgetTester t, {String email = 'rep@example.com', String pw = 'correct-horse-battery'}) async {
  await t.enterText(_field('Email'), email);
  await t.enterText(_field('Password'), pw);
}

Future<void> _tapSignIn(WidgetTester t) async {
  await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('no saved session shows the login form', (tester) async {
    await pumpApp(tester, repo: FakeAuthRepository());
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Sign in'), findsWidgets);
  });

  testWidgets('empty submit shows validation errors and makes no request', (tester) async {
    final repo = FakeAuthRepository();
    await pumpApp(tester, repo: repo);
    await _tapSignIn(tester);
    expect(find.text('Enter your email address'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(repo.calls, isNot(contains('login')));
  });

  testWidgets('malformed email is rejected before any request', (tester) async {
    final repo = FakeAuthRepository();
    await pumpApp(tester, repo: repo);
    await _fill(tester, email: 'not-an-email');
    await _tapSignIn(tester);
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  testWidgets('wrong credentials show a clear error and stay on the form', (tester) async {
    final repo = FakeAuthRepository()
      ..onLogin = (_, _, _) async => throw const AuthException(AuthFailureKind.invalidCredentials);
    await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);
    expect(find.text('Email or password is incorrect.'), findsOneWidget);
    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('offline and throttled errors have their own messages', (tester) async {
    final repo = FakeAuthRepository()
      ..onLogin = (_, _, _) async => throw const AuthException(AuthFailureKind.network);
    await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);
    expect(find.text('No connection. Check your internet and try again.'), findsOneWidget);

    repo.onLogin = (_, _, _) async => throw const AuthException(AuthFailureKind.throttled);
    await _tapSignIn(tester);
    expect(find.text('Too many attempts. Wait a minute and try again.'), findsOneWidget);
  });

  testWidgets('successful login lands on the home screen', (tester) async {
    final repo = FakeAuthRepository()
      ..onLogin = (_, _, _) async => const LoginSuccess(testTokens);
    final container = await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);
    expect(find.text('Customers'), findsOneWidget);
    expect(container.read(authControllerProvider), isA<AuthSignedIn>());
  });

  testWidgets('password field is obscured and can be revealed', (tester) async {
    await pumpApp(tester, repo: FakeAuthRepository());
    EditableText editable() => tester.widget<EditableText>(
        find.descendant(of: _field('Password'), matching: find.byType(EditableText)));
    expect(editable().obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(editable().obscureText, isFalse);
  });

  testWidgets('company picker: sign-in waits for a choice, then sends the slug', (tester) async {
    final repo = FakeAuthRepository();
    repo.onLogin = (_, _, slug) async => slug == null
        ? const LoginTenantSelection([
            TenantOption(slug: 'acme', name: 'Acme Trading'),
            TenantOption(slug: 'globex', name: 'Globex'),
          ])
        : const LoginSuccess(testTokens);
    await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);

    expect(find.text('Choose your company'), findsOneWidget);
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Sign in'));
    expect(button.onPressed, isNull); // disabled until a company is chosen

    await tester.tap(find.text('Globex'));
    await tester.pump();
    await _tapSignIn(tester);
    expect(repo.tenantSlugs.last, 'globex');
    expect(find.text('Customers'), findsOneWidget);
  });

  testWidgets('MFA: code step appears, password is cleared, wrong code shows an error',
      (tester) async {
    final repo = FakeAuthRepository();
    repo.onLogin = (_, _, _) async => const LoginMfaRequired('mfa-jwt');
    repo.onVerifyMfa = (_, _) async => throw const AuthException(AuthFailureKind.invalidCode);
    await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);

    expect(find.text('Verification code'), findsOneWidget);
    expect(_field('Email'), findsNothing);

    // short code is rejected locally
    await tester.enterText(_field('6-digit code'), '123');
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the 6-digit code'), findsOneWidget);
    expect(repo.calls, isNot(contains('verifyMfa')));

    await tester.enterText(_field('6-digit code'), '123456');
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    expect(find.textContaining('wrong or has expired'), findsOneWidget);

    // Back returns to the form, and the password was wiped when MFA began.
    await tester.tap(find.widgetWithText(TextButton, 'Back'));
    await tester.pumpAndSettle();
    final pw = tester.widget<TextFormField>(_field('Password'));
    expect(pw.controller?.text, isEmpty);
  });

  testWidgets('MFA: correct code signs in; non-digits are filtered', (tester) async {
    String? sentCode;
    final repo = FakeAuthRepository();
    repo.onLogin = (_, _, _) async => const LoginMfaRequired('mfa-jwt');
    repo.onVerifyMfa = (token, code) async {
      sentCode = code;
      expect(token, 'mfa-jwt');
      return testTokens;
    };
    await pumpApp(tester, repo: repo);
    await _fill(tester);
    await _tapSignIn(tester);

    await tester.enterText(_field('6-digit code'), '12ab34cd56');
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));
    await tester.pumpAndSettle();
    expect(sentCode, '123456');
    expect(find.text('Customers'), findsOneWidget);
  });

  testWidgets('expired saved session shows a notice on the login screen', (tester) async {
    final repo = FakeAuthRepository()
      ..onFetchMe = () async => throw const AuthException(AuthFailureKind.invalidCredentials);
    await pumpApp(tester, repo: repo, signedInTokens: testTokens);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Your session expired. Please sign in again.'), findsOneWidget);
  });

  testWidgets('sign out returns to the login screen', (tester) async {
    final repo = FakeAuthRepository();
    final cache = InMemoryCustomerCache()..rows['x'] = makeCustomer(1);
    await pumpApp(tester, repo: repo, signedInTokens: testTokens, customerCache: cache);
    expect(find.text('Customers'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(repo.calls, contains('logout'));
    expect(cache.cleared, isTrue); // cached customers are gone after sign-out
    expect(cache.rows, isEmpty);
  });

  testWidgets('offline start with a cached account shows the offline notice', (tester) async {
    // Relaunch with saved tokens + a cached account while the server is unreachable.
    final offline = FakeAuthRepository()
      ..onFetchMe = () async => throw const AuthException(AuthFailureKind.network);
    final container = await pumpApp(
      tester,
      repo: offline,
      signedInTokens: testTokens,
      cachedUser: testUser,
    );
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Offline: showing your last known account details.'), findsOneWidget);
    expect((container.read(authControllerProvider) as AuthSignedIn).verified, isFalse);
  });

  testWidgets('Arabic login screen is right-to-left with Arabic labels', (tester) async {
    await pumpApp(tester, repo: FakeAuthRepository(), prefs: {'app_locale': 'ar'});
    expect(find.text('تسجيل الدخول'), findsWidgets);
    expect(find.text('البريد الإلكتروني'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byType(LoginScreen))),
      TextDirection.rtl,
    );
  });
}
