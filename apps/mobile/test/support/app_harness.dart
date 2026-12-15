import 'package:field_crm/app.dart';
import 'package:field_crm/core/config/app_config.dart';
import 'package:field_crm/core/providers.dart';
import 'package:field_crm/core/storage/token_store.dart';
import 'package:field_crm/features/auth/application/auth_controller.dart';
import 'package:field_crm/features/auth/data/current_user_store.dart';
import 'package:field_crm/features/auth/domain/auth_models.dart';
import 'package:field_crm/features/crm/application/crm_providers.dart';
import 'package:field_crm/features/customers/application/customer_providers.dart';
import 'package:field_crm/features/customers/domain/customer_models.dart';
import 'package:field_crm/features/outbox/application/outbox_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes.dart';

/// Pumps the whole app with in-memory storage and a fake auth repository.
/// Pass [signedInTokens] to start with a saved session.
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  required FakeAuthRepository repo,
  Map<String, Object> prefs = const {'app_locale': 'en'},
  TokenPair? signedInTokens,
  CurrentUser? cachedUser,
  bool apiOk = true,
  FakeCustomerApi? customerApi,
  InMemoryCustomerCache? customerCache,
  FakeCrmApi? crmApi,
  InMemoryOutboxStore? outboxStore,
}) async {
  final crm = crmApi ?? FakeCrmApi();
  final api = customerApi ??
      (FakeCustomerApi()..onList = (_, _) async => const CustomerPage(items: [], nextCursor: null));
  final cache = customerCache ?? InMemoryCustomerCache();
  final outbox = outboxStore ?? InMemoryOutboxStore();
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final tokenStore = InMemoryTokenStore();
  if (signedInTokens != null) await tokenStore.write(signedInTokens);
  final userStore = InMemoryCurrentUserStore();
  if (cachedUser != null) await userStore.write(cachedUser);

  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(
        AppConfig.resolve(url: '', isRelease: false),
      ),
      sharedPreferencesProvider.overrideWithValue(sp),
      tokenStoreProvider.overrideWithValue(tokenStore),
      currentUserStoreProvider.overrideWithValue(userStore),
      authRepositoryProvider.overrideWithValue(repo),
      apiHealthProvider.overrideWith((ref) async => apiOk),
      customerApiProvider.overrideWithValue(api),
      crmApiProvider.overrideWithValue(crm),
      customerCacheProvider.overrideWithValue(cache),
      localDataWipeProvider.overrideWithValue(cache.clear),
      outboxStoreProvider.overrideWithValue(outbox),
      outboxPurgeProvider.overrideWithValue(outbox.deleteSession),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const FieldCrmApp()),
  );
  await tester.pumpAndSettle();
  return container;
}
