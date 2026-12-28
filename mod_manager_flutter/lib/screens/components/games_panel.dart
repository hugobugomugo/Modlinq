import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../games/game_registry.dart';
import '../../packs/pack_contents.dart';
import '../../packs/pack_store.dart';
import '../../packs/packs_provider.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/format_bytes.dart';
import 'pack_health_bar.dart';
import 'remove_game_dialog.dart';

/// Every supported game with its pack state: install, repair, retry,
/// cancel or remove. Installed games first, the rest under "Not installed".
///
/// Shown in Settings, from the rail's `+`, and as the main screen when no
/// game is installed.
class GamesPanel extends ConsumerWidget {
  /// From this width on, size and health get a column each. Below it the
  /// size stands over the bar.
  static const double _columnsFrom = 640;

  const GamesPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final packs = ref.watch(packsProvider);
    if (!packs.ready) return const HudLoading('Loading games');
    if (GameRegistry.modules.length > packKeys.length) throw StateError('a game has no pack');

    final installed = <GameModule>[];
    final rest = <GameModule>[];
    for (final module in GameRegistry.modules) {
      final running = packs.jobs[module.key]?.running ?? false;
      (packs.statuses.containsKey(module.key) || running ? installed : rest).add(module);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _columnsFrom;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final module in installed) _GameRow(module: module, packs: packs, wide: wide),
            if (rest.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: installed.isEmpty ? 0 : 8, bottom: 8),
                child: const HudLabel('Not installed'),
              ),
            for (final module in rest) _GameRow(module: module, packs: packs, wide: wide),
          ],
        );
      },
    );
  }
}

/// What a row says about its game: the state, plus a detail for damage.
class _RowText {
  final String? state;
  final String? detail;

  /// Something broke, so the text stands out.
  final bool bad;

  const _RowText(this.state, {this.detail, this.bad = false});

  static _RowText of(PackStatus? status, PackJob? job) {
    if (job != null && job.running) {
      if (job.progress < 0 || job.progress > 1) throw StateError('progress out of range');
      return _RowText('Downloading ${(job.progress * 100).round()}%');
    }
    if (job?.error != null) return _RowText('Failed: ${job!.error}', bad: true);
    return switch (status?.state) {
      null => const _RowText(null),
      PackState.ok => const _RowText('Installed'),
      PackState.outdated => const _RowText('Update pending'),
      PackState.missing => const _RowText('Not downloaded'),
      PackState.damaged => _RowText('Damaged', detail: status?.detail, bad: true),
    };
  }
}

class _GameRow extends ConsumerWidget {
  final GameModule module;
  final PacksState packs;
  final bool wide;

  const _GameRow({required this.module, required this.packs, required this.wide});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!packKeys.contains(module.key)) throw StateError('no pack for ${module.key}');
    final status = packs.statuses[module.key];
    final job = packs.jobs[module.key];
    final running = job?.running ?? false;
    final present = status != null || running;
    final colors = HudColors.of(context);
    final bytes = status?.bytes;
    final size = bytes == null
        ? null
        : Text(formatBytes(bytes), style: HudText.mono.copyWith(color: colors.muted));

    return Padding(
      key: ValueKey('game-row-${module.key}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: HudBox(
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        fill: present ? null : Colors.transparent,
        edge: present ? null : colors.faint,
        child: Row(
          children: [
            SizedBox(
              width: 56,
              child: Text(
                module.shortLabel,
                style: HudText.label.copyWith(color: present ? colors.accent : colors.muted),
              ),
            ),
            Expanded(child: _texts(colors, _RowText.of(status, job), present: present)),
            const SizedBox(width: 12),
            ..._numbers(size, _bar(status, job)),
            ConstrainedBox(
              // Room for two buttons, so the columns line up across the rows.
              constraints: BoxConstraints(minWidth: wide ? 176 : 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: _actions(context, ref, status, job),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Pack size and its bar, side by side or stacked.
  List<Widget> _numbers(Widget? size, Widget? bar) {
    if (wide) return [SizedBox(width: 90, child: size), SizedBox(width: 60, child: bar)];
    if (size == null && bar == null) return const [];
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 4,
        children: [?size, ?bar],
      ),
      const SizedBox(width: 12),
    ];
  }

  /// The game's name over its state and damage detail.
  Widget _texts(HudColors colors, _RowText text, {required bool present}) {
    if (module.displayName.isEmpty) throw StateError('${module.key} has no name');
    if (text.state == null && text.detail != null) throw StateError('detail without a state');
    final state = text.state;
    final detail = text.detail;
    final note = HudText.note.copyWith(color: text.bad ? colors.danger : colors.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          module.displayName,
          style: HudText.title.copyWith(color: present ? colors.text : colors.muted),
          overflow: TextOverflow.ellipsis,
        ),
        if (state != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(child: _stateText(state, note)),
              if (detail != null) ...[
                const SizedBox(width: 12),
                Flexible(child: _stateText(detail, note)),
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
    if (!installed) return [_button('Install', game, () => _install(ref), primary: true)];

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
  static Widget _button(
    String label,
    String game,
    VoidCallback onPressed, {
    bool primary = false,
  }) {
    if (label.isEmpty) throw ArgumentError.value(label, 'label');
    if (game.isEmpty) throw ArgumentError.value(game, 'game');
    final text = Text(label, semanticsLabel: '$label $game');
    if (primary) return FilledButton(onPressed: onPressed, child: text);
    return OutlinedButton(onPressed: onPressed, child: text);
  }
}
