import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/marketplace_queue.dart';
import '../../services/mod_updates.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';

/// Says on a cover that there is a newer upload. A click updates the mod, and
/// until that is through the badge says how far it is.
class UpdateBadge extends StatelessWidget {
  final ModUpdate update;
  final String gameKey;
  final MarketplaceQueue queue;
  final VoidCallback onUpdate;

  const UpdateBadge({
    super.key,
    required this.update,
    required this.gameKey,
    required this.queue,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: queue,
    builder: (context, _) {
      final loc = context.loc;
      final job = queue.pending
          .where((job) => job.gameKey == gameKey && job.replaces == update.name)
          .firstOrNull;
      if (job == null) return _button(context, loc);
      final progress = job.progress;
      final text = job.status == MarketplaceJobStatus.queued
          ? loc.t('mods.updates.queued')
          : progress == null
          ? loc.t('mods.updates.running')
          : '${(progress.clamp(0, 1) * 100).round()}%';
      // Takes the click, or it would switch the mod below.
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: _ignore,
        child: HudBadge(text),
      );
    },
  );

  static void _ignore() {}

  Widget _button(BuildContext context, AppLocalizations loc) {
    final colors = HudColors.of(context);
    return Tooltip(
      message: loc.t('mods.updates.tooltip'),
      child: OutlinedButton(
        style: hudButtonStyle(
          colors,
          fill: colors.accent,
          hoverFill: colors.accent,
          ink: colors.onAccent,
          edge: Colors.transparent,
          focusEdge: colors.strong,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          minimumSize: const Size(0, 18),
          textStyle: HudText.meta,
        ),
        onPressed: onUpdate,
        child: Text(loc.t('mods.updates.badge')),
      ),
    );
  }
}
