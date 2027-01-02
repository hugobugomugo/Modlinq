import 'package:flutter/material.dart';

import '../../services/gamebanana_client.dart';
import '../../theme/hud_widgets.dart';
import 'mod_cover_image.dart';

/// What was picked: a character, or null for mods of any character.
typedef CharacterChoice = ({GameBananaCategory? character});

/// Asks whose mods the marketplace should show.
class CharacterFilterDialog extends StatefulWidget {
  final Future<List<GameBananaCategory>> characters;
  final GameBananaCategory? current;

  const CharacterFilterDialog({
    super.key,
    required this.characters,
    required this.current,
  });

  @override
  State<CharacterFilterDialog> createState() => _CharacterFilterDialogState();
}

class _CharacterFilterDialogState extends State<CharacterFilterDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(GameBananaCategory? character) =>
      Navigator.of(context).pop<CharacterChoice>((character: character));

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Only show one character'),
    content: SizedBox(
      width: 640,
      height: 420,
      child: FutureBuilder(
        future: widget.characters,
        builder: (context, answer) {
          if (answer.hasError) {
            return HudNotice(
              title: 'GameBanana did not answer',
              text: '${answer.error}',
            );
          }
          final all = answer.data;
          if (all == null) return const HudLoading('Loading characters');
          return ValueListenableBuilder(
            valueListenable: _name,
            builder: (context, typed, _) => _list(all, typed.text),
          );
        },
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => _pick(null),
          child: const Text('Any character'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );

  Widget _list(List<GameBananaCategory> all, String typed) {
    final part = typed.trim().toLowerCase();
    // "ell" means Ellen before it means Belle.
    bool starts(GameBananaCategory character) =>
        ' ${character.name.toLowerCase()}'.contains(' $part');
    final found = [
      ...all.where(starts),
      for (final character in all)
        if (!starts(character) && character.name.toLowerCase().contains(part))
          character,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HudField(
          label: 'Name',
          controller: _name,
          autofocus: true,
          onSubmitted: (_) {
            if (part.isNotEmpty && found.isNotEmpty) _pick(found.first);
          },
        ),
        const SizedBox(height: 12),
        Expanded(
          child: found.isEmpty
              ? const HudNotice(title: 'Nobody by that name')
              : SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [for (final character in found) _chip(character)],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _chip(GameBananaCategory character) {
    final icon = character.iconUrl;
    return HudChip(
      icon: icon == null
          ? null
          : ModCoverImage.network(
              icon,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
      label: character.name,
      count: character.modCount,
      selected: character.id == widget.current?.id,
      onPressed: () => _pick(character),
    );
  }
}
