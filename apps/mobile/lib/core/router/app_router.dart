import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/auth/presentation/login_screen.dart';
import '../../features/auth/presentation/splash_screen.dart';
import '../../features/crm/presentation/activity_form_screen.dart';
import '../../features/crm/presentation/contact_form_screen.dart';
import '../../features/crm/presentation/task_form_screen.dart';
import '../../features/crm/presentation/tasks_screen.dart';
import '../../features/customers/presentation/customer_detail_screen.dart';
import '../../features/customers/presentation/customers_screen.dart';
import '../../features/outbox/presentation/outbox_screen.dart';
import '../../features/settings/settings_screen.dart';

/// Route table with an auth guard: the redirect rule is [authRedirect]
/// (unit-tested), re-evaluated whenever the session state changes.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (_, _) => refresh.value++);

  final router = GoRouter(
    initialLocation: '/splash',
    refreshListenable: refresh,
    redirect: (context, state) =>
        authRedirect(ref.read(authControllerProvider), state.matchedLocation),
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/', builder: (_, _) => const CustomersScreen()),
      GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      GoRoute(path: '/tasks', builder: (_, _) => const TasksScreen()),
      GoRoute(path: '/outbox', builder: (_, _) => const OutboxScreen()),
      GoRoute(
        path: '/tasks/new',
        builder: (_, state) =>
            TaskFormScreen(customerId: state.uri.queryParameters['customer']),
      ),
      GoRoute(
        path: '/customers/:id',
        builder: (_, state) =>
            CustomerDetailScreen(customerId: state.pathParameters['id']!),
        routes: [
          GoRoute(
            path: 'log',
            builder: (_, state) =>
                ActivityFormScreen(customerId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'contacts/new',
            builder: (_, state) =>
                ContactFormScreen(customerId: state.pathParameters['id']!),
          ),
          GoRoute(
            path: 'contacts/:contactId/edit',
            builder: (_, state) => ContactFormScreen(
              customerId: state.pathParameters['id']!,
              contactId: state.pathParameters['contactId'],
            ),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});
