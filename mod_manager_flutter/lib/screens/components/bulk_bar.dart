import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';

enum BulkAction { enable, disable, assign, delete }

/// How many mods are ticked, and what can be done with all of them.
class BulkBar extends StatelessWidget {
  final int selected;

  /// How many of them the search or a filter keeps off the screen.
  final int hidden;

  /// Null while something else runs.
  final ValueChanged<BulkAction>? onAction;
  final VoidCallback onClear;

  const BulkBar({
    super.key,
    required this.selected,
    required this.hidden,
    required this.onAction,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    if (selected < 1 || hidden < 0 || hidden > selected) {
      throw StateError('$hidden of $selected mods not shown');
    }
    final loc = context.loc;
    final colors = HudColors.of(context);
    return HudBox(
      fill: colors.raised,
      edge: Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    loc.t(
                      'mods.bulk.selected',
                      params: {'count': '$selected'},
                    ),
                    style: HudText.label.copyWith(color: colors.text),
                  ),
                ),
                for (final action in BulkAction.values)
                  _button(context, loc, action),
                // Last, so no button moves under the pointer when it comes up.
                if (hidden > 0)
                  Text(
                    loc.t('mods.bulk.hidden', params: {'count': '$hidden'}),
                    style: HudText.label.copyWith(color: colors.text),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: onClear,
            child: Text(loc.t('mods.bulk.clear')),
          ),
        ],
      ),
    );
  }

  Widget _button(
    BuildContext context,
    AppLocalizations loc,
    BulkAction action,
  ) {
    final run = onAction;
    return OutlinedButton(
      key: ValueKey('bulk-${action.name}'),
      style: action == BulkAction.delete ? hudDangerButton(context) : null,
      onPressed: run == null ? null : () => run(action),
      child: Text(loc.t('mods.bulk.${action.name}')),
    );
  }
}
