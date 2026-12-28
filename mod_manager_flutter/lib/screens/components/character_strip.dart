import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/character_info.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/pixel_border.dart';
import '../../utils/mod_categories.dart';
import 'mod_cover_image.dart';

/// The characters of a game as small portraits. One of them is picked, and a
/// mod dropped on another one is moved there.
class CharacterStrip extends StatefulWidget {
  final List<CharacterInfo> characters;
  final int selectedIndex;

  /// Only characters whose name has this in it are shown.
  final String query;
  final ValueChanged<int> onSelected;
  final void Function(ModInfo mod, CharacterInfo character) onAssign;

  const CharacterStrip({
    super.key,
    required this.characters,
    required this.selectedIndex,
    this.query = '',
    required this.onSelected,
    required this.onAssign,
  });

  @override
  State<CharacterStrip> createState() => _CharacterStripState();
}

class _CharacterStripState extends State<CharacterStrip> {
  static const double _portrait = 34;
  static const double _nameTop = _portrait + 3;
  static const double _height = _nameTop + 12;

  final ScrollController _scroll = ScrollController();

  /// Character a dragged mod is held over.
  int? _target;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible();
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 8),
      child: SizedBox(
        height: _height,
        child: visible.isEmpty ? _empty(context) : _list(context, visible),
      ),
    );
  }

  Widget _empty(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(
        context.loc.t('mods.characters.empty'),
        style: HudText.small.copyWith(color: HudColors.of(context).muted),
      ),
    ),
  );

  /// Places in the full list of the characters that match the search.
  List<int> _visible() {
    final query = widget.query.trim().toLowerCase();
    return [
      for (final (i, character) in widget.characters.indexed)
        if (character.name.toLowerCase().contains(query) ||
            character.id.toLowerCase().contains(query))
          i,
    ];
  }

  Widget _list(BuildContext context, List<int> visible) => Listener(
    onPointerSignal: _scrollWithWheel,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(
        context,
      ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: ListView.separated(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: visible.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, place) => _entry(context, visible[place]),
      ),
    ),
  );

  /// A vertical wheel scrolls the horizontal strip.
  void _scrollWithWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scroll.hasClients) return;

    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _scroll.position;
    _scroll.jumpTo(
      (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  Widget _entry(BuildContext context, int index) {
    final character = widget.characters[index];
    return DragTarget<ModInfo>(
      onWillAcceptWithDetails: (_) {
        if (character.id == 'favorites') return false;
        setState(() => _target = index);
        return true;
      },
      onLeave: (_) => setState(() => _target = null),
      onAcceptWithDetails: (details) {
        setState(() => _target = null);
        widget.onAssign(details.data, character);
      },
      builder: (context, _, _) => _portraitWithName(context, index, character),
    );
  }

  Widget _portraitWithName(
    BuildContext context,
    int index,
    CharacterInfo character,
  ) {
    final colors = HudColors.of(context);
    final lit = index == (_target ?? widget.selectedIndex);
    return SizedBox(
      width: _portrait,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          SizedBox(
            height: _portrait,
            child: _button(context, colors, index, character),
          ),
          if (lit && character.id != 'all')
            // Runs on under its neighbours, so no name pushes them away.
            Positioned(
              top: _nameTop,
              left: 0,
              width: 160,
              child: Text(
                character.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HudText.meta.copyWith(color: colors.accent),
              ),
            ),
        ],
      ),
    );
  }

  Widget _button(
    BuildContext context,
    HudColors colors,
    int index,
    CharacterInfo character,
  ) {
    final selected = index == widget.selectedIndex;
    final lit = selected || index == _target;
    // Without a picture the whole square can show that it is picked.
    final filled = selected && character.iconPath == null;
    final keybinds = character.keybinds?.keybinds.length ?? 0;
    return Tooltip(
      message: [
        character.name,
        if (keybinds > 0)
          context.loc.t(
            'mods.characters.keybinds',
            params: {'count': '$keybinds'},
          ),
      ].join('\n'),
      child: MergeSemantics(
        child: Semantics(
          selected: selected,
          label: character.name,
          child: OutlinedButton(
            style: hudButtonStyle(
              colors,
              fill: filled ? colors.accent : colors.control,
              hoverFill: filled ? colors.accent : colors.faint,
              ink: filled ? colors.onAccent : colors.soft,
              hoverInk: filled ? colors.onAccent : colors.strong,
              edge: filled
                  ? colors.accentEdge
                  : lit
                  ? colors.accent
                  : colors.line,
              hoverEdge: filled
                  ? colors.accentEdge
                  : lit
                  ? colors.accent
                  : colors.muted,
              focusEdge: selected ? colors.strong : colors.accent,
              padding: const EdgeInsets.all(PixelBorder.width),
              minimumSize: const Size.square(_portrait),
            ),
            onPressed: () => widget.onSelected(index),
            child: _face(colors, character, lit: lit, keybinds: keybinds > 0),
          ),
        ),
      ),
    );
  }

  Widget _face(
    HudColors colors,
    CharacterInfo character, {
    required bool lit,
    required bool keybinds,
  }) => Stack(
    fit: StackFit.expand,
    children: [
      Opacity(opacity: lit ? 1 : 0.7, child: _picture(character)),
      if (keybinds)
        Align(
          alignment: Alignment.bottomRight,
          child: ColoredBox(
            color: colors.rail,
            child: Icon(Icons.keyboard_sharp, size: 12, color: colors.text),
          ),
        ),
    ],
  );

  Widget _picture(CharacterInfo character) {
    final name = character.name;
    final short = Center(
      child: ExcludeSemantics(
        child: Text(
          name.substring(0, min(name.length, name.length == 3 ? 3 : 2)),
          style: HudText.meta,
        ),
      ),
    );
    final path = character.iconPath;
    return switch (character.id) {
      'all' => short,
      'favorites' => const Icon(Icons.star_sharp, size: 16),
      ModCategories.misc => const Icon(Icons.folder_sharp, size: 16),
      ModCategories.unknown => const Icon(Icons.question_mark_sharp, size: 16),
      _ when path == null => short,
      _ => ModCoverImage.file(File(path), errorBuilder: (_, _, _) => short),
    };
  }
}
