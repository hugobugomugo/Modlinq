import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/mod_filter.dart';
import '../../utils/shown_mods_provider.dart';
import '../../utils/state_providers.dart';

/// The search over the mods and the filters beside it, one picked at a time.
class ModFilterBar extends ConsumerWidget {
  final TextEditingController search;

  /// Gets Esc before the search does, see [HudSearchField.onEscape].
  final bool Function() onEscape;

  /// Buttons behind the filters, for the one that is picked.
  final List<Widget> actions;

  const ModFilterBar({
    super.key,
    required this.search,
    required this.onEscape,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loc = context.loc;
    final picked = ref.watch(modFilterProvider);
    final counts = ref.watch(shownModsProvider).counts;
    if (counts.length != ModFilter.values.length) {
      throw StateError('${counts.length} counts for the filters');
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          HudSearchField(
            controller: search,
            hint: loc.t('mods.filter.search'),
            onChanged: ref.read(searchQueryProvider.notifier).setValue,
            onEscape: onEscape,
          ),
          for (final filter in ModFilter.values)
            HudChip(
              key: ValueKey('filter-${filter.name}'),
              label: loc.t('mods.filter.${filter.name}'),
              count: counts[filter],
              selected: filter == picked,
              onPressed: () =>
                  ref.read(modFilterProvider.notifier).setValue(filter),
            ),
          ...actions,
        ],
      ),
    );
  }
}
