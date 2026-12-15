import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../customers/domain/customer_models.dart';
import '../../customers/presentation/customer_labels.dart';
import '../../outbox/application/outbox_controller.dart';
import '../../outbox/domain/outbox_models.dart';
import '../application/crm_providers.dart';
import '../domain/crm_models.dart';
import 'crm_labels.dart';

/// New task, optionally linked to a customer (`customerId`).
class TaskFormScreen extends ConsumerStatefulWidget {
  const TaskFormScreen({super.key, this.customerId});
  final String? customerId;

  @override
  ConsumerState<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends ConsumerState<TaskFormScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _details = TextEditingController();
  DateTime? _due;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _due ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null && mounted) {
      // End of the chosen day, local time, so "due today" is not already overdue.
      setState(() => _due = DateTime(picked.year, picked.month, picked.day, 23, 59));
    }
  }

  Future<void> _submit() async {
    if (_submitting || !(_form.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    final key = newIdempotencyKey();
    final draft = TaskDraft(
      title: _title.text,
      details: _details.text,
      dueAt: _due,
      customerId: widget.customerId,
    );
    try {
      await ref.read(crmApiProvider).createTask(draft, idempotencyKey: key);
      ref.invalidate(taskListProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.taskCreated)));
      context.pop();
    } on CustomersException catch (e) {
      if (e.kind == CustomersFailure.network &&
          await ref.read(outboxProvider.notifier).enqueue(
                kind: OutboxKind.task,
                body: draft.toJson(),
                key: key,
                customerId: widget.customerId,
              )) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.outboxSavedOffline)));
        context.pop();
        return;
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = saveFailureMessage(l10n, e.kind);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.newTask)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsetsDirectional.all(16),
            children: [
              TextFormField(
                controller: _title,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l10n.taskTitleField,
                  border: const OutlineInputBorder(),
                ),
                validator: (v) => requiredText(l10n, v, max: 300),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _details,
                enabled: !_submitting,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l10n.taskDetailsField,
                  border: const OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
                validator: (v) => optionalText(l10n, v, max: 4000),
              ),
              const SizedBox(height: 16),
              InputDecorator(
                decoration: InputDecoration(
                  labelText: l10n.dueDateField,
                  border: const OutlineInputBorder(),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: _submitting ? null : _pickDate,
                        style: TextButton.styleFrom(alignment: AlignmentDirectional.centerStart),
                        child: Text(_due == null ? l10n.noDueDate : formatDay(context, _due!)),
                      ),
                    ),
                    if (_due != null)
                      IconButton(
                        tooltip: l10n.clearDate,
                        icon: const Icon(Icons.clear),
                        onPressed: _submitting ? null : () => setState(() => _due = null),
                      ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.save),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
