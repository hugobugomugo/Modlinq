import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';

/// Takes the place of the next mod: a click or a drop adds one.
class AddModTile extends StatelessWidget {
  /// Lit up while files hover over the window.
  final bool dropping;
  final VoidCallback onPressed;

  const AddModTile({
    super.key,
    required this.dropping,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = HudColors.of(context);
    return OutlinedButton(
      style: hudButtonStyle(
        colors,
        fill: dropping ? colors.raised : Colors.transparent,
        hoverFill: colors.raised,
        ink: dropping ? colors.strong : colors.soft,
        hoverInk: colors.strong,
        edge: dropping ? colors.accent : colors.faint,
        hoverEdge: dropping ? colors.accent : colors.line,
        focusEdge: colors.accent,
      ),
      onPressed: onPressed,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            dropping ? Icons.file_download_sharp : Icons.add_sharp,
            size: 20,
          ),
          const SizedBox(height: 8),
          Text(
            loc.t(dropping ? 'mods.empty.prompt' : 'mods.empty.cta'),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            loc.t(dropping ? 'mods.empty.add_folders' : 'mods.empty.drag'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: HudText.note.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }
}
