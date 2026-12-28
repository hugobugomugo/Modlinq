import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants.dart';
import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';
import '../../theme/pixel_border.dart';
import 'mod_cover_image.dart';

/// One mod. A click switches it on or off, holding it drags it onto a
/// character, a right click or the menu key opens its menu.
class ModTile extends StatelessWidget {
  final ModInfo mod;

  /// Name of the character or category the mod belongs to, null for none.
  final String? group;

  /// GameBanana id, null for a mod that was added by hand.
  final int? marketplaceId;
  final VoidCallback onToggle;
  final VoidCallback onFavorite;
  final ValueChanged<Offset> onMenu;

  const ModTile({
    super.key,
    required this.mod,
    this.group,
    this.marketplaceId,
    required this.onToggle,
    required this.onFavorite,
    required this.onMenu,
  });

  /// Height of a tile without its cover: two lines of name and the states.
  static const double footerHeight = 60;

  /// Width divided by height of a cover that is cropped.
  static const double coverRatio = 1.1;

  static const double _dragWidth = 150;

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    final face = _TileFace(
      mod: mod,
      group: group,
      marketplaceId: marketplaceId,
      onFavorite: onFavorite,
    );
    return LongPressDraggable<ModInfo>(
      data: mod,
      delay: AppConstants.dragDelay,
      feedback: SizedBox(
        width: _dragWidth,
        height: _dragWidth / coverRatio + footerHeight,
        child: _still(face, colors.accent),
      ),
      childWhenDragging: Opacity(opacity: 0.5, child: _still(face, null)),
      child: Tooltip(
        message: '${mod.name}\n${context.loc.t('mods.tooltips.card')}',
        waitDuration: const Duration(milliseconds: 800),
        // On a touch screen, holding the tile has to start the drag.
        triggerMode: TooltipTriggerMode.manual,
        positionDelegate: _underTile,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
                _openMenu(context),
            const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
                _openMenu(context),
          },
          child: GestureDetector(
            onSecondaryTapDown: (details) => onMenu(details.globalPosition),
            child: _button(colors, face),
          ),
        ),
      ),
    );
  }

  /// Leaves the name on the tile readable.
  static Offset _underTile(TooltipPositionContext tip) => positionDependentBox(
    size: tip.overlaySize,
    childSize: tip.tooltipSize,
    target: tip.target,
    verticalOffset: tip.targetSize.height / 2 + 4,
    preferBelow: true,
  );

  void _openMenu(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    onMenu(box.localToGlobal(box.size.center(Offset.zero)));
  }

  /// The tile while it is dragged, where it was and under the pointer.
  Widget _still(Widget face, Color? edge) => Material(
    type: MaterialType.transparency,
    child: HudBox(
      padding: const EdgeInsets.all(PixelBorder.width),
      edge: edge,
      child: face,
    ),
  );

  Widget _button(HudColors colors, Widget face) {
    final on = mod.isActive;
    return Semantics(
      toggled: on,
      child: OutlinedButton(
        style: hudButtonStyle(
          colors,
          fill: colors.surface,
          hoverFill: colors.raised,
          ink: on ? colors.strong : colors.text,
          edge: on ? colors.accent : colors.line,
          hoverEdge: on ? colors.accent : colors.muted,
          focusEdge: on ? colors.accent : colors.line,
          padding: const EdgeInsets.all(PixelBorder.width),
        ).copyWith(foregroundBuilder: _withFocusRing),
        onPressed: onToggle,
        child: face,
      ),
    );
  }

  /// The outline already says on or off, so the focus gets one of its own
  /// around the tile.
  static Widget _withFocusRing(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    const outside = -PixelBorder.width * 3;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: child ?? const SizedBox.shrink()),
        if (states.contains(WidgetState.focused))
          Positioned.fill(
            left: outside,
            top: outside,
            right: outside,
            bottom: outside,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: PixelBorder.of(HudColors.of(context).accent),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// What a tile shows inside its outline.
class _TileFace extends StatelessWidget {
  final ModInfo mod;
  final String? group;
  final int? marketplaceId;
  final VoidCallback onFavorite;

  const _TileFace({
    required this.mod,
    required this.group,
    required this.marketplaceId,
    required this.onFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: colors.control, child: _cover(colors)),
              Positioned(
                left: 6,
                right: 6,
                bottom: 6,
                child: _marks(context, colors),
              ),
            ],
          ),
        ),
        SizedBox(height: ModTile.footerHeight, child: _footer(context, colors)),
      ],
    );
  }

  Widget _cover(HudColors colors) {
    final none = Icon(
      Icons.image_not_supported_sharp,
      size: 20,
      color: colors.line,
    );
    final path = mod.imagePath;
    if (path == null) return none;
    return ModCoverImage.file(
      File(path),
      // Heads are in the upper half of an upright picture.
      alignment: const Alignment(0, -0.5),
      errorBuilder: (_, _, _) => none,
    );
  }

  /// Everything about the mod that has no line of its own.
  Widget _marks(BuildContext context, HudColors colors) {
    final loc = context.loc;
    final keybinds = mod.keybinds?.length ?? 0;
    final notes = mod.notes?.isNotEmpty ?? false;
    return Row(
      spacing: 4,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: group == null ? null : HudBadge(group!, tone: HudTone.plain),
          ),
        ),
        if (keybinds > 0)
          Tooltip(
            message: loc.t(
              'mods.tile.keybinds',
              params: {'count': '$keybinds'},
            ),
            child: HudBadge(
              '$keybinds',
              tone: HudTone.plain,
              icon: Icons.keyboard_sharp,
            ),
          ),
        if (notes)
          Tooltip(
            message: loc.t('mods.tile.notes'),
            child: const HudBadge(
              '',
              tone: HudTone.plain,
              icon: Icons.description_sharp,
            ),
          ),
        _favorite(loc, colors),
      ],
    );
  }

  Widget _favorite(AppLocalizations loc, HudColors colors) {
    final marked = mod.isFavorite;
    return IconButton(
      onPressed: onFavorite,
      tooltip: loc.t(
        marked
            ? 'mods.context_menu.favorite_remove'
            : 'mods.context_menu.favorite_add',
      ),
      style: hudButtonStyle(
        colors,
        fill: colors.rail,
        hoverFill: colors.raised,
        ink: marked ? colors.accent : colors.soft,
        hoverInk: marked ? colors.accent : colors.strong,
        edge: Colors.transparent,
        focusEdge: colors.accent,
        padding: const EdgeInsets.all(3),
        minimumSize: const Size(20, 20),
      ),
      icon: Icon(marked ? Icons.star_sharp : Icons.star_border_sharp),
    );
  }

  Widget _footer(BuildContext context, HudColors colors) {
    final loc = context.loc;
    final on = mod.isActive;
    final quiet = HudText.meta.copyWith(color: colors.muted);
    final source = marketplaceId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Text(
              mod.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: HudText.button.copyWith(
                color: on ? colors.strong : colors.text,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Expanded(
                child: Text(
                  loc.t(on ? 'mods.tile.on' : 'mods.tile.off'),
                  style: on ? quiet.copyWith(color: colors.accent) : quiet,
                ),
              ),
              Text(
                source == null ? loc.t('mods.tile.local') : 'GB $source',
                style: quiet,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
