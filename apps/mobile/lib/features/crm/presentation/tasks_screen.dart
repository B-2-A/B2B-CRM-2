import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../customers/domain/customer_models.dart';
import '../../customers/presentation/customer_labels.dart';
import '../application/crm_providers.dart';
import '../domain/crm_models.dart';
import 'crm_labels.dart';

class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 320) {
      ref.read(taskListProvider.notifier).loadMore();
    }
  }

  Future<void> _complete(TaskItem t) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final failure = await ref.read(taskListProvider.notifier).complete(t);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(switch (failure) {
        null => l10n.taskCompleted,
        CustomersFailure.conflict || CustomersFailure.notFound => l10n.errTaskChanged,
        final f => saveFailureMessage(l10n, f),
      }),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(taskViewProvider);
    final s = ref.watch(taskListProvider);
    final canWrite = ref.watch(permissionsProvider).contains('tasks.write');

    ref.listen(taskListProvider, (_, next) {
      if (next.nextCursor != null && !next.loading && !next.loadingMore && !next.loadMoreFailed) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
      }
    });

    return Scaffold(
      appBar: AppBar(title: Text(l10n.tasksTitle)),
      floatingActionButton: canWrite
          ? FloatingActionButton.extended(
              icon: const Icon(Icons.add),
              label: Text(l10n.newTask),
              onPressed: () => context.push('/tasks/new'),
            )
          : null,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 8),
                children: [
                  for (final (v, label) in [
                    (TaskView.open, l10n.viewOpen),
                    (TaskView.overdue, l10n.viewOverdue),
                    (TaskView.done, l10n.viewDone),
                  ])
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: view == v,
                        onSelected: (_) => ref.read(taskViewProvider.notifier).set(v),
                      ),
                    ),
                ],
              ),
            ),
            if (s.error != null && s.items.isNotEmpty)
              InfoBanner(text: l10n.refreshFailedBanner, isError: true),
            Expanded(child: _body(context, l10n, s, view)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppLocalizations l10n, TaskListState s, TaskView view) {
    if (s.loading && s.items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (s.error != null && s.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(customersFailureMessage(l10n, s.error!), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => ref.read(taskListProvider.notifier).refresh(),
              child: Text(l10n.retry),
            ),
          ],
        ),
      );
    }
    if (s.items.isEmpty) {
      return Center(
        child: Text(switch (view) {
          TaskView.open => l10n.noTasksOpen,
          TaskView.overdue => l10n.noTasksOverdue,
          TaskView.done => l10n.noTasksDone,
        }),
      );
    }
    final showFooter = s.loadingMore || s.loadMoreFailed;
    return RefreshIndicator(
      onRefresh: () => ref.read(taskListProvider.notifier).refresh(),
      child: ListView.separated(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: s.items.length + (showFooter ? 1 : 0),
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) {
          if (i >= s.items.length) {
            return s.loadMoreFailed
                ? TextButton(
                    onPressed: () => ref.read(taskListProvider.notifier).loadMore(),
                    child: Text(l10n.loadMoreFailed),
                  )
                : const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
          }
          final t = s.items[i];
          return _TaskTile(
            task: t,
            busy: s.completing.contains(t.id),
            onComplete: ref.read(permissionsProvider).contains('tasks.write') && t.isOpen
                ? () => _complete(t)
                : null,
          );
        },
      ),
    );
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.busy, required this.onComplete});
  final TaskItem task;
  final bool busy;
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final overdue = task.isOverdue(DateTime.now());
    final subtitle = <Widget>[
      if (task.dueAt != null)
        Text(
          l10n.dueOn(formatDay(context, task.dueAt!)),
          style: overdue ? TextStyle(color: theme.colorScheme.error) : null,
        ),
      if (overdue) Text(l10n.overdueBadge, style: TextStyle(color: theme.colorScheme.error)),
      if (task.details != null) Text(task.details!, maxLines: 2, overflow: TextOverflow.ellipsis),
    ];
    return ListTile(
      minTileHeight: 72,
      title: Text(
        task.title,
        style: task.isOpen ? null : const TextStyle(decoration: TextDecoration.lineThrough),
      ),
      subtitle: subtitle.isEmpty
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: subtitle),
      trailing: onComplete == null
          ? null
          : busy
              ? const SizedBox(
                  height: 24,
                  width: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : IconButton(
                  tooltip: l10n.markDone,
                  icon: const Icon(Icons.check_circle_outline),
                  onPressed: onComplete,
                ),
    );
  }
}
