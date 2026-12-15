import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../../customers/domain/customer_models.dart';
import '../data/crm_api.dart';
import '../domain/crm_models.dart';

final crmApiProvider = Provider<CrmApi>((ref) => DioCrmApi(ref.watch(dioProvider)));

/// Permissions of the signed-in user (empty when signed out). The server is
/// the real gatekeeper; this only hides buttons the user could not use.
final permissionsProvider = Provider<Set<String>>((ref) {
  final auth = ref.watch(authControllerProvider);
  return auth is AuthSignedIn ? auth.user.permissions.toSet() : const {};
});

/// Contacts of one customer. Every per-user provider watches [sessionKeyProvider]
/// so nothing survives a sign-out (see the M3 isolation regression test).
final contactsProvider = FutureProvider.autoDispose.family<List<Contact>, String>(
  (ref, customerId) {
    ref.watch(sessionKeyProvider);
    return ref.watch(crmApiProvider).contacts(customerId);
  },
  retry: (_, _) => null,
);

// --------------------------------------------------------- activity timeline

@immutable
class ActivityListState {
  const ActivityListState({
    this.items = const [],
    this.nextCursor,
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.loadMoreFailed = false,
  });
  final List<Activity> items;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final CustomersFailure? error;
  final bool loadMoreFailed;

  ActivityListState copyWith({
    List<Activity>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? loading,
    bool? loadingMore,
    CustomersFailure? error,
    bool clearError = false,
    bool? loadMoreFailed,
  }) =>
      ActivityListState(
        items: items ?? this.items,
        nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
      );
}

class ActivityListController extends Notifier<ActivityListState> {
  ActivityListController(this.customerId);
  final String customerId;
  int _gen = 0;

  @override
  ActivityListState build() {
    final session = ref.watch(sessionKeyProvider);
    final gen = ++_gen;
    if (session == null) return const ActivityListState(loading: false);
    Future.microtask(() => _loadFirst(gen));
    return const ActivityListState();
  }

  Future<void> refresh() async {
    final gen = ++_gen;
    state = state.copyWith(loading: true, clearError: true, loadMoreFailed: false);
    await _loadFirst(gen);
  }

  Future<void> _loadFirst(int gen) async {
    try {
      final p = await ref.read(crmApiProvider).activities(customerId);
      if (gen != _gen) return;
      state = ActivityListState(items: p.items, nextCursor: p.nextCursor, loading: false);
    } on CustomersException catch (e) {
      if (gen != _gen) return;
      state = state.copyWith(loading: false, error: e.kind);
    }
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.loading || state.loadingMore) return;
    final gen = _gen;
    state = state.copyWith(loadingMore: true, loadMoreFailed: false);
    try {
      final p = await ref.read(crmApiProvider).activities(customerId, cursor: cursor);
      if (gen != _gen) return;
      final seen = state.items.map((a) => a.id).toSet();
      state = state.copyWith(
        items: [...state.items, ...p.items.where((a) => !seen.contains(a.id))],
        nextCursor: p.nextCursor,
        clearCursor: p.nextCursor == null,
        loadingMore: false,
      );
    } on CustomersException {
      if (gen != _gen) return;
      state = state.copyWith(loadingMore: false, loadMoreFailed: true);
    }
  }
}

final activityListProvider = NotifierProvider.autoDispose
    .family<ActivityListController, ActivityListState, String>(ActivityListController.new);

// -------------------------------------------------------------------- tasks

class TaskViewController extends Notifier<TaskView> {
  @override
  TaskView build() {
    ref.watch(sessionKeyProvider);
    return TaskView.open;
  }

  void set(TaskView v) => state = v;
}

final taskViewProvider = NotifierProvider<TaskViewController, TaskView>(TaskViewController.new);

@immutable
class TaskListState {
  const TaskListState({
    this.items = const [],
    this.nextCursor,
    this.loading = true,
    this.loadingMore = false,
    this.error,
    this.loadMoreFailed = false,
    this.completing = const {},
  });
  final List<TaskItem> items;
  final String? nextCursor;
  final bool loading;
  final bool loadingMore;
  final CustomersFailure? error;
  final bool loadMoreFailed;

  /// Ids with a "mark done" request in flight (prevents double taps).
  final Set<String> completing;

  TaskListState copyWith({
    List<TaskItem>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? loading,
    bool? loadingMore,
    CustomersFailure? error,
    bool clearError = false,
    bool? loadMoreFailed,
    Set<String>? completing,
  }) =>
      TaskListState(
        items: items ?? this.items,
        nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
        completing: completing ?? this.completing,
      );
}

class TaskListController extends Notifier<TaskListState> {
  int _gen = 0;

  @override
  TaskListState build() {
    final view = ref.watch(taskViewProvider);
    final session = ref.watch(sessionKeyProvider);
    final gen = ++_gen;
    if (session == null) return const TaskListState(loading: false);
    Future.microtask(() => _loadFirst(view, gen));
    return const TaskListState();
  }

  TaskView get _view => ref.read(taskViewProvider);

  Future<void> refresh() async {
    final gen = ++_gen;
    state = state.copyWith(loading: true, clearError: true, loadMoreFailed: false);
    await _loadFirst(_view, gen);
  }

  Future<void> _loadFirst(TaskView view, int gen) async {
    try {
      final p = await ref.read(crmApiProvider).tasks(view);
      if (gen != _gen) return;
      state = TaskListState(items: p.items, nextCursor: p.nextCursor, loading: false);
    } on CustomersException catch (e) {
      if (gen != _gen) return;
      state = state.copyWith(loading: false, error: e.kind);
    }
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.loading || state.loadingMore) return;
    final gen = _gen;
    state = state.copyWith(loadingMore: true, loadMoreFailed: false);
    try {
      final p = await ref.read(crmApiProvider).tasks(_view, cursor: cursor);
      if (gen != _gen) return;
      final seen = state.items.map((t) => t.id).toSet();
      state = state.copyWith(
        items: [...state.items, ...p.items.where((t) => !seen.contains(t.id))],
        nextCursor: p.nextCursor,
        clearCursor: p.nextCursor == null,
        loadingMore: false,
      );
    } on CustomersException {
      if (gen != _gen) return;
      state = state.copyWith(loadingMore: false, loadMoreFailed: true);
    }
  }

  /// Marks a task done. Returns null on success, else the failure.
  /// On a version conflict the list is reloaded so the user sees the truth.
  Future<CustomersFailure?> complete(TaskItem task) async {
    if (state.completing.contains(task.id)) return null;
    final gen = _gen;
    state = state.copyWith(completing: {...state.completing, task.id});
    try {
      await ref.read(crmApiProvider).completeTask(task.id, task.version);
      if (gen != _gen) return null;
      // Open/overdue lists no longer contain it; "done" never offers the action.
      state = state.copyWith(
        items: state.items.where((t) => t.id != task.id).toList(),
        completing: {...state.completing}..remove(task.id),
      );
      return null;
    } on CustomersException catch (e) {
      if (gen == _gen) {
        state = state.copyWith(completing: {...state.completing}..remove(task.id));
        if (e.kind == CustomersFailure.conflict || e.kind == CustomersFailure.notFound) {
          await refresh();
        }
      }
      return e.kind;
    }
  }
}

final taskListProvider =
    NotifierProvider<TaskListController, TaskListState>(TaskListController.new);
