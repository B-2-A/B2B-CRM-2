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

/// Log a visit / call / meeting / note against a customer.
class ActivityFormScreen extends ConsumerStatefulWidget {
  const ActivityFormScreen({super.key, required this.customerId});
  final String customerId;

  @override
  ConsumerState<ActivityFormScreen> createState() => _ActivityFormScreenState();
}

class _ActivityFormScreenState extends ConsumerState<ActivityFormScreen> {
  final _form = GlobalKey<FormState>();
  final _summary = TextEditingController();
  final _outcome = TextEditingController();
  String _type = 'visit';
  String? _contactId;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _summary.dispose();
    _outcome.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || !(_form.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    final key = newIdempotencyKey();
    final draft = ActivityDraft(
      type: _type,
      summary: _summary.text,
      outcome: _outcome.text,
      contactId: _contactId,
      occurredAt: DateTime.now(),
    );
    try {
      await ref.read(crmApiProvider).createActivity(widget.customerId, draft, idempotencyKey: key);
      ref.invalidate(activityListProvider(widget.customerId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.activityLogged)));
      context.pop();
    } on CustomersException catch (e) {
      if (e.kind == CustomersFailure.network &&
          await ref.read(outboxProvider.notifier).enqueue(
                kind: OutboxKind.activity,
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
    final contacts = ref.watch(contactsProvider(widget.customerId)).value ?? const [];
    // A contact that is no longer in the list must not stay selected.
    final contactValue = contacts.any((c) => c.id == _contactId) ? _contactId : null;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.logActivity)),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsetsDirectional.all(16),
            children: [
              Text(l10n.fieldType, style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in activityTypes)
                    ChoiceChip(
                      avatar: Icon(activityTypeIcon(t), size: 18),
                      label: Text(activityTypeLabel(l10n, t)),
                      selected: _type == t,
                      onSelected: _submitting ? null : (_) => setState(() => _type = t),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _summary,
                enabled: !_submitting,
                minLines: 3,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l10n.fieldSummary,
                  border: const OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
                validator: (v) => requiredText(l10n, v, max: 4000),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _outcome,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: l10n.fieldOutcome,
                  border: const OutlineInputBorder(),
                ),
                validator: (v) => optionalText(l10n, v, max: 1000),
              ),
              if (contacts.isNotEmpty) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String?>(
                  isExpanded: true, // long names/labels must ellipsize, not overflow
                  initialValue: contactValue,
                  decoration: InputDecoration(
                    labelText: l10n.fieldContact,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem<String?>(value: null, child: Text(l10n.noContactChoice)),
                    for (final c in contacts)
                      DropdownMenuItem<String?>(value: c.id, child: Text(c.fullName)),
                  ],
                  onChanged: _submitting ? null : (v) => setState(() => _contactId = v),
                ),
              ],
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
