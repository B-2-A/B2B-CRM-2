import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/providers.dart';
import 'features/customers/application/customer_providers.dart';
import 'features/customers/data/customer_cache.dart';
import 'features/outbox/application/outbox_controller.dart';
import 'features/outbox/data/outbox_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Throws on an invalid/insecure release configuration (see AppConfig).
  final config = AppConfig.fromEnvironment();
  final prefs = await SharedPreferences.getInstance();

  // Composition root: every store of cached business data is listed in the
  // wipe below, so sign-out removes all of it from the device. Later
  // milestones (contacts, activities, tasks, outbox) add their stores here.
  final customerCache = SqliteCustomerCache();
  // The outbox holds UNSENT user work, so it is NOT part of the cache wipe:
  // it is deleted only by an explicit, confirmed sign-out (outboxPurgeProvider).
  final outboxStore = SqliteOutboxStore();

  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        sharedPreferencesProvider.overrideWithValue(prefs),
        customerCacheProvider.overrideWithValue(customerCache),
        outboxStoreProvider.overrideWithValue(outboxStore),
        outboxPurgeProvider.overrideWithValue(outboxStore.deleteSession),
        localDataWipeProvider.overrideWithValue(() async {
          await customerCache.clear();
        }),
      ],
      child: const FieldCrmApp(),
    ),
  );
}
