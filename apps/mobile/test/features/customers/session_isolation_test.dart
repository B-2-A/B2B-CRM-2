import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/app_harness.dart';
import '../../support/fakes.dart';

/// Regression: found on the emulator. After user A signed out and user B signed
/// in, B was shown A's in-memory customer list (and A's search text) because
/// the providers outlived the session. A shared phone must never do that.
void main() {
  testWidgets('the next user never sees the previous user\'s list, search or filters',
      (tester) async {
    var serving = 'A';
    CurrentUser current = const CurrentUser(
        userId: 'userA', tenantId: 't1', role: 'rep', permissions: ['customers.read']);

    final repo = FakeAuthRepository();
    repo.onFetchMe = () async => current;
    repo.onLogin = (_, _, _) async => const LoginSuccess(testTokens);

    final api = FakeCustomerApi();
    api.onList = (f, _) async => CustomerPage(
          items: [makeCustomer(serving == 'A' ? 1 : 2, name: 'Only ${serving}s customer')],
          nextCursor: null,
        );
    final cache = InMemoryCustomerCache();

    await pumpApp(tester,
        repo: repo, signedInTokens: testTokens, customerApi: api, customerCache: cache);

    // User A: sees their customer and sets a search + a status filter.
    expect(find.text("Only As customer"), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'cairo');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Lead'));
    await tester.pumpAndSettle();
    expect(api.listFilters.last.query, 'cairo');
    expect(api.listFilters.last.status, 'lead');

    // A signs out.
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    final callsAfterSignOut = api.listFilters.length;

    // B signs in on the same device. The server now answers with B's data.
    serving = 'B';
    current = const CurrentUser(
        userId: 'userB', tenantId: 't1', role: 'manager', permissions: ['customers.read']);
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'b@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'correct-horse-battery');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text("Only As customer"), findsNothing);
    expect(find.text("Only Bs customer"), findsOneWidget);
    // B starts clean: A's search text and status filter are gone, and the
    // first request B's session made carried no filters at all.
    expect(find.widgetWithText(TextField, 'cairo'), findsNothing);
    expect(api.listFilters.last.toQuery(), isEmpty);
    // Nothing was fetched while nobody was signed in.
    expect(api.listFilters.length, callsAfterSignOut + 1);
  });
}
