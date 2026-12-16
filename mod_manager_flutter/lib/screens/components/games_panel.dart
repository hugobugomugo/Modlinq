import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../games/game_registry.dart';
import '../../packs/pack_contents.dart';
import '../../packs/pack_store.dart';
import '../../packs/packs_provider.dart';
import '../../utils/format_bytes.dart';
import 'pack_health_bar.dart';
import 'remove_game_dialog.dart';

/// Every supported game with its pack state: install, repair, retry,
/// cancel or remove. Installed games first, the rest under "Not installed".
///
/// Shown in Settings, from the rail's `+`, and as the main screen when no
/// game is installed.
class GamesPanel extends ConsumerWidget {
  const GamesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(packsProvider);
    if (!packs.ready) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (GameRegistry.modules.length > packKeys.length) throw StateError('a game has no pack');

    final installed = <GameModule>[];
    final rest = <GameModule>[];
    for (final module in GameRegistry.modules) {
      final running = packs.jobs[module.key]?.running ?? false;
      (packs.statuses.containsKey(module.key) || running ? installed : rest).add(module);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final module in installed) _GameRow(module: module, packs: packs),
        if (rest.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: installed.isEmpty ? 0 : 16, bottom: 4),
            child: Text(
              'Not installed',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey[600]),
            ),
          ),
        for (final module in rest) _GameRow(module: module, packs: packs),
      ],
    );
  }
}

/// What a row says about its game: the state, plus a detail for damage.
class _RowText {
  final String? state;
  final String? detail;

  const _RowText(this.state, [this.detail]);

  static _RowText of(PackStatus? status, PackJob? job) {
    if (job != null && job.running) {
      if (job.progress < 0 || job.progress > 1) throw StateError('progress out of range');
      return _RowText('Downloading ${(job.progress * 100).round()}%');
    }
    if (job?.error != null) return _RowText('Failed: ${job!.error}');
    return switch (status?.state) {
      null => const _RowText(null),
      PackState.ok => const _RowText('Installed'),
      PackState.outdated => const _RowText('Update pending'),
      PackState.missing => const _RowText('Not downloaded'),
      PackState.damaged => _RowText('Damaged', status?.detail),
    };
  }
}

class _GameRow extends ConsumerWidget {
  final GameModule module;
  final PacksState packs;

  const _GameRow({required this.module, required this.packs});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    final status = packs.statuses[module.key];
    final job = packs.jobs[module.key];
    final text = _RowText.of(status, job);
    final muted = TextStyle(fontSize: 12, color: Colors.grey[600]);
    final size = status?.bytes;
    final bar = _bar(status, job);

    return Padding(
      key: ValueKey('game-row-${module.key}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 40,
            child: Text(module.shortLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          Expanded(child: _texts(text, muted)),
          if (size != null || bar != null) ...[
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (size != null) Text(formatBytes(size), style: muted),
                if (size != null && bar != null) const SizedBox(height: 4),
                ?bar,
              ],
            ),
          ],
          const SizedBox(width: 12),
          ..._actions(context, ref, status, job),
        ],
      ),
    );
  }

  /// The game's name over its state and damage detail.
  Widget _texts(_RowText text, TextStyle muted) {
    if (module.displayName.isEmpty) throw StateError('${module.key} has no name');
    if (text.state == null && text.detail != null) throw StateError('detail without a state');
    final state = text.state;
    final detail = text.detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          module.displayName,
          style: const TextStyle(fontWeight: FontWeight.w600),
          overflow: TextOverflow.ellipsis,
        ),
        if (state != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(child: _stateText(state, muted)),
              if (detail != null) ...[
                const SizedBox(width: 12),
                Flexible(child: _stateText(detail, muted)),
              ],
            ],
          ),
      ],
    );
  }

  /// Up to three lines, the whole text on hover.
  static Widget _stateText(String text, TextStyle style) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (style.fontSize == null) throw ArgumentError.value(style, 'style', 'needs a font size');
    return Tooltip(
      message: text,
      child: Text(text, style: style, maxLines: 3, overflow: TextOverflow.ellipsis),
    );
  }

  /// Download progress while a job runs, pack health once installed.
  static Widget? _bar(PackStatus? status, PackJob? job) {
    if (job != null && job.running) {
      if (job.progress < 0 || job.progress > 1) throw StateError('progress out of range');
      return PackHealthBar(value: job.progress, label: 'Download');
    }
    if (status == null) return null;
    return PackHealthBar(value: status.health, label: 'Pack health');
  }

  List<Widget> _actions(BuildContext context, WidgetRef ref, PackStatus? status, PackJob? job) {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    final game = module.displayName;
    if (job != null && job.running) return [_button('Cancel', game, () => _cancel(ref))];
    final installed = status != null;
    if (!installed) return [_button('Install', game, () => _install(ref))];

    final fix = job?.error != null
        ? 'Retry'
        : (status.usable ? null : 'Repair');
    return [
      if (fix != null) ...[_button(fix, game, () => _install(ref)), const SizedBox(width: 8)],
      _button('Remove…', game, () => unawaited(RemoveGameDialog.run(context, module))),
    ];
  }

  void _install(WidgetRef ref) {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    final notifier = ref.read(packsProvider.notifier);
    unawaited(notifier.install(module.key));
  }

  void _cancel(WidgetRef ref) {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    final notifier = ref.read(packsProvider.notifier);
    unawaited(notifier.cancel(module.key));
  }

  /// [game] goes into what a screen reader says, so five Install buttons
  /// are told apart.
  static Widget _button(String label, String game, VoidCallback onPressed) {
    if (label.isEmpty) throw ArgumentError.value(label, 'label');
    if (game.isEmpty) throw ArgumentError.value(game, 'game');
    return OutlinedButton(
      onPressed: onPressed,
      child: Text(label, semanticsLabel: '$label $game'),
    );
  }
}
