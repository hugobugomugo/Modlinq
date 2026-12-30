import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/game_roster.dart';
import '../../utils/mod_conflicts.dart';
import '../../utils/name_list.dart';

/// Says above the tiles which mods may overwrite each other. It has the first
/// conflict, the others are behind a button.
class ConflictBanner extends StatelessWidget {
  final List<ModConflict> conflicts;
  final GameRoster roster;
  final VoidCallback onHide;

  const ConflictBanner({
    super.key,
    required this.conflicts,
    required this.roster,
    required this.onHide,
  });

  /// Whose mods they are, null when that is not what they share.
  static String? leadOf(ModConflict conflict, GameRoster roster) =>
      conflict.reason == ModConflictReason.character
      ? roster.displayNameOf(conflict.key)
      : null;

  static String textOf(ModConflict conflict, AppLocalizations loc) => loc.t(
    'mods.conflicts.${conflict.reason.name}',
    params: {
      'count': '${conflict.mods.length}',
      'mods': inWords(conflict.names),
    },
  );

  @override
  Widget build(BuildContext context) {
    if (conflicts.isEmpty) throw StateError('no conflict to show');
    final loc = context.loc;
    final more = conflicts.length - 1;
    return HudBanner(
      lead: leadOf(conflicts.first, roster),
      text: textOf(conflicts.first, loc),
      action: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          if (more > 0)
            OutlinedButton(
              onPressed: () => unawaited(_showAll(context)),
              child: Text(
                loc.t('mods.conflicts.more', params: {'count': '$more'}),
              ),
            ),
          OutlinedButton(
            onPressed: onHide,
            child: Text(loc.t('mods.conflicts.hide')),
          ),
        ],
      ),
    );
  }

  Future<void> _showAll(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => ConflictsDialog(conflicts: conflicts, roster: roster),
  );
}

/// Every conflict in full.
class ConflictsDialog extends StatelessWidget {
  final List<ModConflict> conflicts;
  final GameRoster roster;

  const ConflictsDialog({
    super.key,
    required this.conflicts,
    required this.roster,
  });

  @override
  Widget build(BuildContext context) {
    if (conflicts.isEmpty) throw StateError('no conflict to show');
    final loc = context.loc;
    return AlertDialog(
      title: Text(loc.t('mods.conflicts.title')),
      content: SizedBox(
        width: 520,
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: conflicts.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) => _entry(context, conflicts[index]),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.got_it')),
        ),
      ],
    );
  }

  Widget _entry(BuildContext context, ModConflict conflict) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        ConflictBanner.leadOf(conflict, roster) ??
            context.loc.t(
              'mods.conflicts.number',
              params: {'number': conflict.key},
            ),
        style: HudText.title,
      ),
      const SizedBox(height: 2),
      Text(
        conflict.names.join('\n'),
        style: HudText.small.copyWith(color: HudColors.of(context).muted),
      ),
    ],
  );
}
