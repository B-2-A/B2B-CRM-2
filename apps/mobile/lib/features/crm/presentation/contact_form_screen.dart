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

/// Add a contact (`contactId == null`) or edit an existing one.
class ContactFormScreen extends ConsumerWidget {
  const ContactFormScreen({super.key, required this.customerId, this.contactId});
  final String customerId;
  final String? contactId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final title = Text(contactId == null ? l10n.addContact : l10n.editContact);
    if (contactId == null) {
      return _ContactForm(customerId: customerId, title: title);
    }
    // Editing: the contact comes from the already-loaded list.
    return ref.watch(contactsProvider(customerId)).when(
          loading: () => Scaffold(
            appBar: AppBar(title: title),
            body: const Center(child: CircularProgressIndicator()),
          ),
          error: (_, _) => Scaffold(
            appBar: AppBar(title: title),
            body: Center(
              child: TextButton(
                onPressed: () => ref.invalidate(contactsProvider(customerId)),
                child: Text(l10n.errSectionLoad),
              ),
            ),
          ),
          data: (list) {
            final match = list.where((c) => c.id == contactId);
            if (match.isEmpty) {
              return Scaffold(
                appBar: AppBar(title: title),
                body: Center(child: Text(l10n.errCustomerNotFound)),
              );
            }
            return _ContactForm(customerId: customerId, title: title, initial: match.first);
          },
        );
  }
}

class _ContactForm extends ConsumerStatefulWidget {
  const _ContactForm({required this.customerId, required this.title, this.initial});
  final String customerId;
  final Widget title;
  final Contact? initial;

  @override
  ConsumerState<_ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends ConsumerState<_ContactForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initial?.fullName);
  late final _job = TextEditingController(text: widget.initial?.jobTitle);
  late final _phone = TextEditingController(text: widget.initial?.phone);
  late final _email = TextEditingController(text: widget.initial?.email);
  late final _notes = TextEditingController(text: widget.initial?.notes);
  late bool _primary = widget.initial?.isPrimary ?? false;

  /// The version this form was based on. Replaced by the server's current
  /// version after a conflict, so the next Save is a deliberate overwrite of
  /// what the user has just seen.
  late int _version = widget.initial?.version ?? 1;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _job, _phone, _email, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  void _load(Contact c) {
    _name.text = c.fullName;
    _job.text = c.jobTitle ?? '';
    _phone.text = c.phone ?? '';
    _email.text = c.email ?? '';
    _notes.text = c.notes ?? '';
    _primary = c.isPrimary;
    _version = c.version;
  }

  Future<void> _submit() async {
    if (_submitting || !(_form.currentState?.validate() ?? false)) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _submitting = true;
      _error = null;
    });
    final draft = ContactDraft(
      fullName: _name.text,
      jobTitle: _job.text,
      phone: _phone.text,
      email: _email.text,
      notes: _notes.text,
      isPrimary: _primary,
    );
    final api = ref.read(crmApiProvider);
    final key = newIdempotencyKey();
    try {
      if (widget.initial == null) {
        await api.createContact(widget.customerId, draft, idempotencyKey: key);
      } else {
        await api.updateContact(widget.initial!.id, _version, draft);
      }
      ref.invalidate(contactsProvider(widget.customerId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.contactSaved)));
      context.pop();
    } on CustomersException catch (e) {
      // Only NEW contacts are queued; edits stay online-only (conflicts need a
      // person to look at them).
      if (widget.initial == null &&
          e.kind == CustomersFailure.network &&
          await ref.read(outboxProvider.notifier).enqueue(
                kind: OutboxKind.contact,
                body: draft.toJson(includeEmpty: false),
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
        if (e.kind == CustomersFailure.conflict) {
          // Show what is on the server now instead of silently overwriting it.
          try {
            _load(Contact.fromJson(e.current));
          } on FormatException {
            ref.invalidate(contactsProvider(widget.customerId));
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    InputDecoration deco(String label) =>
        InputDecoration(labelText: label, border: const OutlineInputBorder());

    return Scaffold(
      appBar: AppBar(title: widget.title),
      body: SafeArea(
        child: Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsetsDirectional.all(16),
            children: [
              TextFormField(
                controller: _name,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: deco(l10n.fieldFullName),
                validator: (v) => requiredText(l10n, v, max: 200),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _job,
                enabled: !_submitting,
                textCapitalization: TextCapitalization.words,
                decoration: deco(l10n.fieldJobTitle),
                validator: (v) => optionalText(l10n, v, max: 120),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _phone,
                enabled: !_submitting,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: deco(l10n.fieldPhoneOptional),
                validator: (v) => optionalPhone(l10n, v),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _email,
                enabled: !_submitting,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                decoration: deco(l10n.fieldEmailOptional),
                validator: (v) => optionalEmail(l10n, v),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _notes,
                enabled: !_submitting,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: deco(l10n.fieldNotesOptional),
                validator: (v) => optionalText(l10n, v, max: 5000),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.fieldPrimary),
                value: _primary,
                onChanged: _submitting ? null : (v) => setState(() => _primary = v),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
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
