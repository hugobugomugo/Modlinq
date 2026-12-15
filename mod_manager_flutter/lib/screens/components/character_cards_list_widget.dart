import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import '../../core/constants.dart';
import '../../models/character_info.dart';
import '../../l10n/app_localizations.dart';
import 'keybinds_widget.dart';

class CharacterCardsListWidget extends ConsumerStatefulWidget {
  final List<CharacterInfo> characters;
  final int selectedIndex;
  final Function(int) onCharacterSelected;
  final Function(String, String) onCharacterTagSaved;
  final Map<String, String> modCharacterTags;

  const CharacterCardsListWidget({
    super.key,
    required this.characters,
    required this.selectedIndex,
    required this.onCharacterSelected,
    required this.onCharacterTagSaved,
    required this.modCharacterTags,
  });

  @override
  ConsumerState<CharacterCardsListWidget> createState() =>
      _CharacterCardsListWidgetState();
}

class _CharacterCardsListWidgetState
    extends ConsumerState<CharacterCardsListWidget> {
  late final ScrollController _scrollController;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;

    if (widget.characters.isEmpty) return _buildEmpty(loc);

    final visibleCharacters = _visibleCharacters();
    return Row(
      children: [
        _buildSearchField(loc),
        Expanded(
          child: visibleCharacters.isEmpty
              ? _buildEmpty(loc)
              : _buildList(context, visibleCharacters),
        ),
      ],
    );
  }

  Widget _buildEmpty(AppLocalizations loc) {
    return Center(
      child: Text(
        loc.t('mods.characters.empty'),
        style: TextStyle(fontSize: 14, color: Colors.grey[600]),
      ),
    );
  }

  /// Characters matching the search, each with its index in the full list.
  List<(int, CharacterInfo)> _visibleCharacters() {
    final characters = widget.characters;
    final query = _query.trim().toLowerCase();
    final visible = <(int, CharacterInfo)>[];
    for (var i = 0; i < characters.length; i++) {
      final c = characters[i];
      if (query.isEmpty ||
          c.name.toLowerCase().contains(query) ||
          c.id.toLowerCase().contains(query)) {
        visible.add((i, c));
      }
    }
    return visible;
  }

  Widget _buildSearchField(AppLocalizations loc) {
    return Padding(
      padding: EdgeInsets.only(left: AppConstants.defaultPadding),
      child: SizedBox(
        width: 170,
        child: TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          style: const TextStyle(fontSize: 13),
          decoration: InputDecoration(
            hintText: loc.t('mods.characters.search'),
            prefixIcon: const Icon(Icons.search, size: 16),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear, size: 14),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 8,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
    );
  }

  static const _dragDevices = <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  Widget _buildList(
    BuildContext context,
    List<(int, CharacterInfo)> visibleCharacters,
  ) {
    return Listener(
      onPointerSignal: _scrollWithWheel,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: _dragDevices,
          physics: const BouncingScrollPhysics(),
        ),
        child: AnimationLimiter(
          child: ListView.builder(
            controller: _scrollController,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(
              horizontal: AppConstants.defaultPadding,
            ),
            itemCount: visibleCharacters.length,
            itemBuilder: (context, index) {
              final (originalIndex, character) = visibleCharacters[index];
              return AnimationConfiguration.staggeredList(
                position: index,
                duration: AppConstants.fastAnimationDuration,
                child: SlideAnimation(
                  horizontalOffset: 30.0,
                  child: FadeInAnimation(
                    child: _buildCharacterCard(
                      context,
                      character,
                      originalIndex,
                      originalIndex == widget.selectedIndex,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// A vertical wheel scrolls the horizontal strip.
  void _scrollWithWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;

    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _scrollController.position;
    final newOffset = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _scrollController.jumpTo(newOffset);
  }

  Widget _buildCharacterCard(
    BuildContext context,
    CharacterInfo character,
    int index,
    bool isSelected,
  ) {
    return DragTarget<ModInfo>(
      onWillAcceptWithDetails: (_) => character.id != 'favorites',
      onAcceptWithDetails: (details) =>
          _assignTag(context, details.data, character),
      builder: (context, candidateData, rejectedData) => _buildCardBody(
        character,
        index,
        isSelected,
        candidateData.isNotEmpty,
      ),
    );
  }

  void _assignTag(BuildContext context, ModInfo mod, CharacterInfo character) {
    if (character.id == 'favorites') {
      return;
    }
    final loc = context.loc;
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(_savingSnackBar(loc));
    }

    widget.onCharacterTagSaved(mod.id, character.id);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        _assignedSnackBar(loc, mod, character),
      );
    }
  }

  SnackBar _savingSnackBar(AppLocalizations loc) {
    return SnackBar(
      content: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          SizedBox(width: 12),
          Text(loc.t('mods.dialog.saving_tag')),
        ],
      ),
      backgroundColor: const Color(0xFF6366F1),
      duration: const Duration(seconds: 1),
    );
  }

  SnackBar _assignedSnackBar(
    AppLocalizations loc,
    ModInfo mod,
    CharacterInfo character,
  ) {
    return SnackBar(
      content: Row(
        children: [
          Icon(Icons.check_circle, color: Colors.white, size: 16),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              loc.t(
                'mods.dialog.mod_assigned',
                params: {'mod': mod.name, 'character': character.name},
              ),
            ),
          ),
        ],
      ),
      backgroundColor: const Color(0xFF10B981),
      duration: const Duration(seconds: 2),
    );
  }

  Widget _buildCardBody(
    CharacterInfo character,
    int index,
    bool isSelected,
    bool isHovering,
  ) {
    final scale = isSelected ? 1.05 : (isHovering ? 1.03 : 1.0);
    final keybinds = character.keybinds;

    return GestureDetector(
      onTap: () {
        // Immediate response for character selection - no debounce needed
        widget.onCharacterSelected(index);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        margin: EdgeInsets.only(
          right: AppConstants.characterCardMarginRight,
        ),
        transform: Matrix4.identity()..scaleByDouble(scale, scale, scale, 1.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  width: AppConstants.characterCardWidth,
                  height: AppConstants.characterCardHeight,
                  decoration: _portraitDecoration(isSelected, isHovering),
                  child: ClipOval(child: _buildPortrait(character)),
                ),
                if (keybinds != null && keybinds.keybinds.isNotEmpty)
                  Positioned(
                    bottom: -4,
                    right: -4,
                    child: KeybindsBadge(keybinds: keybinds, scaleFactor: 0.8),
                  ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: (isSelected || isHovering)
                  ? _buildName(character, isSelected, isHovering)
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _portraitDecoration(bool isSelected, bool isHovering) {
    return BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: isHovering
            ? const Color(AppConstants.activeModCountColor)
            : isSelected
            ? const Color(AppConstants.activeModBorderColor)
            : Colors.grey.withValues(alpha: 0.3),
        width: isHovering
            ? AppConstants.characterCardBorderWidthHover
            : isSelected
            ? AppConstants.characterCardBorderWidthSelected
            : AppConstants.characterCardBorderWidth,
      ),
      boxShadow: _portraitShadows(isSelected, isHovering),
    );
  }

  List<BoxShadow>? _portraitShadows(bool isSelected, bool isHovering) {
    if (isHovering) {
      return [
        BoxShadow(
          color: const Color(
            AppConstants.activeModCountColor,
          ).withValues(alpha: 0.4),
          blurRadius: AppConstants.characterCardBlurRadius,
          spreadRadius: AppConstants.characterCardSpreadRadiusHover,
        ),
      ];
    }
    if (!isSelected) return null;
    return [
      BoxShadow(
        color: const Color(
          AppConstants.activeModBorderColor,
        ).withValues(alpha: 0.4),
        blurRadius: AppConstants.characterCardBlurRadius + 5,
        spreadRadius: AppConstants.characterCardSpreadRadiusSelected,
      ),
      BoxShadow(
        color: const Color(
          AppConstants.activeModBorderColor,
        ).withValues(alpha: 0.2),
        blurRadius: AppConstants.characterCardBlurRadius + 10,
        spreadRadius: AppConstants.characterCardSpreadRadiusSelected + 2,
      ),
    ];
  }

  Widget _buildPortrait(CharacterInfo character) {
    final iconSize = AppConstants.characterCardWidth * 0.5;
    final placeholder = Container(
      color: Colors.grey.withValues(alpha: 0.2),
      child: Icon(Icons.person, size: iconSize, color: Colors.grey[600]),
    );

    if (character.id == 'all') {
      return _gradientIcon(
        Icons.apps,
        const [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
        iconSize,
      );
    }
    if (character.id == 'favorites') {
      return _gradientIcon(
        Icons.star,
        const [Color(0xFFF97316), Color(0xFFFACC15)],
        iconSize,
      );
    }
    final iconPath = character.iconPath;
    if (iconPath == null) return placeholder;
    return Image.file(
      File(iconPath),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder,
    );
  }

  Widget _gradientIcon(IconData icon, List<Color> colors, double size) {
    return Container(
      decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
      child: Icon(icon, size: size, color: Colors.white),
    );
  }

  Widget _buildName(CharacterInfo character, bool isSelected, bool isHovering) {
    return Column(
      children: [
        SizedBox(height: AppConstants.tinyPadding),
        AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          style: TextStyle(
            fontSize: AppConstants.smallCaptionTextSize,
            fontWeight: FontWeight.w600,
            color: isHovering
                ? const Color(AppConstants.activeModCountColor)
                : (isSelected
                      ? const Color(AppConstants.activeModBorderColor)
                      : Colors.grey[700]),
          ),
          child: Text(
            character.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}
