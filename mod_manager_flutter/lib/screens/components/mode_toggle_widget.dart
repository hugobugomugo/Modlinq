import 'package:flutter/material.dart';

import '../../theme/hud_colors.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';

/// Switches between one mod per character and several at once.
class ModeToggleWidget extends StatelessWidget {
  final ActivationMode activationMode;
  final ValueChanged<ActivationMode> onModeChanged;

  const ModeToggleWidget({
    super.key,
    required this.activationMode,
    required this.onModeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return HudBox(
      padding: EdgeInsets.zero,
      fill: colors.control,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(colors, 'Single', ActivationMode.single),
          _segment(colors, 'Multi', ActivationMode.multi),
        ],
      ),
    );
  }

  Widget _segment(HudColors colors, String label, ActivationMode mode) {
    final picked = mode == activationMode;
    return MergeSemantics(
      child: Semantics(
        selected: picked,
        child: OutlinedButton(
          style:
              hudButtonStyle(
                colors,
                fill: picked ? colors.line : Colors.transparent,
                hoverFill: picked ? colors.line : colors.faint,
                ink: picked ? colors.strong : colors.muted,
                hoverInk: picked ? colors.strong : colors.text,
                edge: Colors.transparent,
                minimumSize: const Size(0, 28),
              ).copyWith(
                shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
              ),
          onPressed: () {
            if (!picked) onModeChanged(mode);
          },
          child: Text(label),
        ),
      ),
    );
  }
}
