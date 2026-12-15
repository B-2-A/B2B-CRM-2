import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../application/customer_providers.dart';

Future<void> showFiltersSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _FiltersSheet(),
  );
}

class _FiltersSheet extends ConsumerStatefulWidget {
  const _FiltersSheet();

  @override
  ConsumerState<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends ConsumerState<_FiltersSheet> {
  late final TextEditingController _category;
  late final TextEditingController _city;
  late final TextEditingController _tag;
  late bool _archived;

  @override
  void initState() {
    super.initState();
    final f = ref.read(customerFiltersProvider);
    _category = TextEditingController(text: f.category);
    _city = TextEditingController(text: f.city);
    _tag = TextEditingController(text: f.tag);
    _archived = f.includeArchived;
  }

  @override
  void dispose() {
    _category.dispose();
    _city.dispose();
    _tag.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController c, String label) => Padding(
        padding: const EdgeInsetsDirectional.only(bottom: 12),
        child: TextField(
          controller: c,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(customerFiltersProvider.notifier);
    return Padding(
      // Lifts the sheet above the keyboard.
      padding: EdgeInsetsDirectional.fromSTEB(
        16, 0, 16, MediaQuery.of(context).viewInsets.bottom + 16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.filters, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _field(_category, l10n.category),
            _field(_city, l10n.city),
            _field(_tag, l10n.tag),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.showArchived),
              value: _archived,
              onChanged: (v) => setState(() => _archived = v),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      notifier.clearFilters();
                      Navigator.of(context).pop();
                    },
                    child: Text(l10n.clearFilters),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      notifier.apply(
                        category: _category.text.trim(),
                        city: _city.text.trim(),
                        tag: _tag.text.trim(),
                        includeArchived: _archived,
                      );
                      Navigator.of(context).pop();
                    },
                    child: Text(l10n.applyFilters),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
