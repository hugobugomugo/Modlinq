import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../services/app_log.dart';
import '../../utils/state_providers.dart';

/// Most hidden mods listed for one game.
const int _maxHidden = 5000;

/// What the user hid in one game's grid, with a way back.
///
/// It sits on the game's own page because a hidden mod belongs to one game;
/// showing NTE's hidden mods while Deadlock is selected was the bug this
/// replaces.
class HiddenModsList extends ConsumerStatefulWidget {
  final GameModule game;

  const HiddenModsList({super.key, required this.game});

  @override
  ConsumerState<HiddenModsList> createState() => _HiddenModsListState();
}

class _HiddenModsListState extends ConsumerState<HiddenModsList> {
  List<String>? _hidden;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (widget.game.key.isEmpty) throw StateError('game without a key');
    final config = await ref.read(configServiceProvider.future);
    final hidden = config.hiddenMods(widget.game.key);
    if (hidden.length > _maxHidden) {
      AppLog.warn('Listing the first $_maxHidden hidden mods', details: widget.game.key);
    }
    if (!mounted) return;
    setState(() => _hidden = hidden.take(_maxHidden).toList());
  }

  Future<void> _unhide(String name) async {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'must not be empty');
    final config = await ref.read(configServiceProvider.future);
    final saved = await config.setModHidden(widget.game.key, name, false);
    if (!mounted) return;
    if (!saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not show $name again')),
      );
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = _hidden;
    if (hidden == null) return const SizedBox.shrink();
    if (hidden.length > _maxHidden) throw StateError('too many hidden mods listed');
    final note = TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4);

    if (hidden.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(
          'Nothing is hidden for ${widget.game.displayName}. Right-click a mod card '
          'and pick Hide to take it out of the grid without deleting it.',
          style: note,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in hidden)
              InputChip(
                label: Text(name, style: const TextStyle(fontSize: 12)),
                deleteIcon: const Icon(Icons.visibility_rounded, size: 16),
                onDeleted: () => unawaited(_unhide(name)),
                onPressed: () => unawaited(_unhide(name)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            'Click to show it again. A mod you also uninstalled comes back '
            'disabled - the copy in your library was never touched.',
            style: note,
          ),
        ),
      ],
    );
  }
}
