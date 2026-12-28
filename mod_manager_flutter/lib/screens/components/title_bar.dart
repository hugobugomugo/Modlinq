import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/pixel_border.dart';

/// Takes the place of the system's title bar: drag it to move the window,
/// double-click it to maximise.
class TitleBar extends StatelessWidget {
  const TitleBar({super.key});

  static const double _height = 32;

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return DragToMoveArea(
      child: Container(
        height: _height + PixelBorder.width,
        decoration: BoxDecoration(
          color: colors.rail,
          border: Border(
            bottom: BorderSide(color: colors.line, width: PixelBorder.width),
          ),
        ),
        // Like the buttons of the system, these take no keyboard focus.
        child: ExcludeFocus(
          child: Row(
            children: [
              const SizedBox(width: 16),
              Text(
                context.loc.t('app.title'),
                style: HudText.label.copyWith(color: colors.soft),
              ),
              const Spacer(),
              _button(
                colors,
                Icons.remove_sharp,
                'Minimize',
                windowManager.minimize,
              ),
              _button(
                colors,
                Icons.crop_square_sharp,
                'Maximize',
                _toggleMaximized,
              ),
              _button(
                colors,
                Icons.close_sharp,
                'Close',
                windowManager.close,
                closes: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _toggleMaximized() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  static Widget _button(
    HudColors colors,
    IconData icon,
    String label,
    Future<void> Function() action, {
    bool closes = false,
  }) => IconButton(
    style: hudButtonStyle(
      colors,
      fill: Colors.transparent,
      hoverFill: closes ? colors.warning : colors.faint,
      ink: colors.soft,
      hoverInk: closes ? colors.onWarning : colors.strong,
      edge: Colors.transparent,
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, _height),
    ),
    onPressed: () => unawaited(action()),
    icon: Icon(icon, semanticLabel: label),
  );
}
