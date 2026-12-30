import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../games/game_registry.dart';
import '../../services/gamebanana_client.dart';
import '../../services/marketplace_queue.dart';
import '../../services/mod_updates.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/mod_updates_provider.dart';
import '../../utils/state_providers.dart';
import '../settings/settings_widgets.dart';
import 'marketplace_tile.dart';
import 'pack_health_bar.dart';

/// A mod with several new files, of which only the user knows the right one.
typedef ModVariants = ({
  GameBananaMod mod,
  List<GameBananaFile> files,
  String name,
});

/// The mod at full size, because a tile cannot show either the art or the
/// name properly.
class MarketplacePreview extends StatelessWidget {
  final GameBananaMod mod;
  final ValueListenable<Set<String>> installed;

  /// The install button, which follows the queue while the dialog is open.
  final Widget action;
  final VoidCallback onOpenPage;

  const MarketplacePreview({
    super.key,
    required this.mod,
    required this.installed,
    required this.action,
    required this.onOpenPage,
  });

  @override
  Widget build(BuildContext context) {
    if (mod.name.isEmpty) throw ArgumentError.value(mod.name, 'mod');
    final artHeight = min(380.0, MediaQuery.sizeOf(context).height * 0.45);
    return AlertDialog(
      title: Text(mod.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 700,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: artHeight, child: _art()),
              const SizedBox(height: 12),
              Wrap(spacing: 24, runSpacing: 8, children: _facts(context)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (mod.profileUrl.isNotEmpty)
          OutlinedButton(
            onPressed: onOpenPage,
            child: const Text('Open on GameBanana'),
          ),
        action,
      ],
    );
  }

  /// Whole, not cropped: the point of opening this is seeing the picture,
  /// including the parts the tile cut away.
  Widget _art() => MarketplaceFrame(
    child: Stack(
      fit: StackFit.expand,
      children: [
        MarketplaceArt(
          url: mod.previewUrl ?? mod.thumbnailUrl,
          fit: BoxFit.contain,
        ),
        Positioned(
          left: 6,
          top: 6,
          right: 6,
          child: ValueListenableBuilder(
            valueListenable: installed,
            builder: (_, ids, _) => MarketplaceMarks(
              mod: mod,
              installed: ids.contains('${mod.id}'),
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _facts(BuildContext context) {
    final quiet = HudText.note.copyWith(color: HudColors.of(context).muted);
    final updated = mod.updatedAt;
    final facts = {
      'By': mod.author,
      'Category': ?mod.category,
      'Character': ?mod.subCategory,
      if (mod.likes > 0) 'Likes': '${mod.likes}',
      if (mod.views > 0) 'Views': '${mod.views}',
      if (updated != null) 'Updated': _dateOf(updated),
    };
    if (facts.length > 6) throw StateError('more facts than known');
    return [
      for (final fact in facts.entries)
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(fact.key, style: quiet),
            Text(fact.value, style: HudText.body),
          ],
        ),
    ];
  }

  static String _dateOf(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}.'
      '${value.month.toString().padLeft(2, '0')}.${value.year}';
}

/// Everything the queue is working on, or already finished this session.
///
/// The button in the header only says how many are left; this says which, how
/// far along each one is and what went wrong with the ones that failed. Each
/// job can be taken out again.
class MarketplaceQueueDialog extends StatefulWidget {
  final MarketplaceQueue queue;
  final ValueChanged<MarketplaceJob> onRetry;

  const MarketplaceQueueDialog({
    super.key,
    required this.queue,
    required this.onRetry,
  });

  @override
  State<MarketplaceQueueDialog> createState() => _MarketplaceQueueDialogState();
}

class _MarketplaceQueueDialogState extends State<MarketplaceQueueDialog> {
  void _remove(MarketplaceJob job) {
    if (widget.queue.remove(job.mod.id, job.gameKey)) return;
    // Its files are on their way into the library: the button says so then.
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.queue,
    builder: (context, _) {
      final jobs = widget.queue.value.reversed.toList();
      final waiting = jobs.where(
        (job) => job.status == MarketplaceJobStatus.queued,
      );
      return AlertDialog(
        title: const Text('Download queue'),
        content: SizedBox(
          width: 560,
          child: jobs.isEmpty
              ? const Text('Nothing queued.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: jobs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => _row(context, jobs[index]),
                ),
        ),
        actions: [
          if (waiting.length > 1)
            TextButton(
              onPressed: widget.queue.clearWaiting,
              child: const Text('Clear waiting'),
            ),
          if (jobs.any((job) => job.isFinished))
            TextButton(
              onPressed: widget.queue.clearFinished,
              child: const Text('Clear finished'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );

  Widget _row(BuildContext context, MarketplaceJob job) {
    final colors = HudColors.of(context);
    final game = GameRegistry.of(GameTypeX.fromKey(job.gameKey));
    final failed = job.status == MarketplaceJobStatus.failed;
    if (game.shortLabel.isEmpty) throw StateError('${job.gameKey} has no code');
    return HudBox(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
      child: Row(
        spacing: 12,
        children: [
          SizedBox(
            width: 32,
            child: Text(
              game.shortLabel,
              semanticsLabel: game.displayName,
              style: HudText.label.copyWith(color: colors.accent),
            ),
          ),
          SizedBox(
            width: 54,
            height: 34,
            child: ColoredBox(
              color: colors.control,
              child: MarketplaceArt(url: job.mod.thumbnailUrl),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  job.mod.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HudText.title,
                ),
                Text(
                  _statusOf(job),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: HudText.note.copyWith(
                    color: failed ? colors.danger : colors.muted,
                  ),
                ),
              ],
            ),
          ),
          if (job.status == MarketplaceJobStatus.running &&
              job.progress != null)
            PackHealthBar(value: job.progress!.clamp(0, 1), label: 'Download'),
          if (failed)
            OutlinedButton(
              onPressed: () => widget.onRetry(job),
              child: const Text('Try again'),
            ),
          if (job.status != MarketplaceJobStatus.done) _removeButton(job),
        ],
      ),
    );
  }

  Widget _removeButton(MarketplaceJob job) {
    final running = job.status == MarketplaceJobStatus.running;
    if (running && _isMoving(job)) {
      return const OutlinedButton(onPressed: null, child: Text('Finishing'));
    }
    return OutlinedButton(
      onPressed: () => _remove(job),
      child: Text(running ? 'Cancel' : 'Remove'),
    );
  }

  /// Past the point where the install can still be stopped.
  static bool _isMoving(MarketplaceJob job) => job.cancel?.isSealed ?? false;

  static String _statusOf(MarketplaceJob job) {
    final progress = job.progress;
    if (job.mod.name.isEmpty) throw ArgumentError.value(job, 'job');
    return switch (job.status) {
      MarketplaceJobStatus.queued => 'Waiting',
      MarketplaceJobStatus.running when _isMoving(job) =>
        'Moving into your library, this cannot be stopped',
      MarketplaceJobStatus.running =>
        progress == null
            ? 'Downloading'
            : 'Downloading, ${(progress * 100).round()}%',
      MarketplaceJobStatus.done =>
        'Installed as "${job.installedAs ?? job.mod.name}"',
      MarketplaceJobStatus.failed => job.error ?? 'Failed',
    };
  }
}

/// Queues [updates] and returns how many of them. Which file to take is asked
/// first for the mods that have several.
Future<int> queueUpdates(
  BuildContext context,
  ModUpdatesNotifier queue,
  Iterable<ModUpdate> updates,
) async {
  final variants = [
    for (final update in updates)
      if (update.files.length > 1)
        (mod: update.mod, files: update.files, name: update.name),
  ];
  var picked = const <String, GameBananaFile?>{};
  if (variants.isNotEmpty) {
    picked =
        await showDialog<Map<String, GameBananaFile?>>(
          context: context,
          builder: (_) => PickVariantsDialog(variants: variants),
        ) ??
        const {};
  }
  var queued = 0;
  for (final update in updates) {
    final file = update.files.length > 1 ? picked[update.name] : update.newest;
    if (file != null && queue.install(update.name, file: file)) queued++;
  }
  return queued;
}

/// One choice per mod with several new files, the first file picked.
///
/// Pops the chosen file per library name; null means skip that mod, and
/// cancelling skips them all.
class PickVariantsDialog extends StatefulWidget {
  final List<ModVariants> variants;

  const PickVariantsDialog({super.key, required this.variants});

  @override
  State<PickVariantsDialog> createState() => _PickVariantsDialogState();
}

class _PickVariantsDialogState extends State<PickVariantsDialog> {
  late final Map<String, GameBananaFile?> _picked = {
    for (final variant in widget.variants) variant.name: variant.files.first,
  };

  static String _labelOf(GameBananaFile file) {
    if (file.name.isEmpty) throw ArgumentError.value(file.name, 'file');
    final description = file.description?.trim() ?? '';
    return description.isEmpty ? file.name : '$description (${file.name})';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.variants.isEmpty) throw StateError('nothing to pick from');
    return AlertDialog(
      title: const Text('Pick variants to update'),
      content: SizedBox(
        width: 640,
        child: ListView(
          shrinkWrap: true,
          children: [
            const SettingNote(
              'These mods have several new files. Which variant you had is '
              'not recorded, so check each pick.',
            ),
            for (final variant in widget.variants) ...[
              const SizedBox(height: 12),
              Text(variant.name, style: HudText.title),
              const SizedBox(height: 4),
              _choice(variant),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Skip these'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_picked),
          child: const Text('Update'),
        ),
      ],
    );
  }

  Widget _choice(ModVariants variant) {
    if (variant.files.isEmpty) throw StateError('${variant.name} has no files');
    return HudDropdown<GameBananaFile?>(
      value: _picked[variant.name],
      onChanged: (file) => _picked[variant.name] = file,
      items: [
        for (final file in variant.files)
          DropdownMenuItem(
            value: file,
            child: Text(_labelOf(file), overflow: TextOverflow.ellipsis),
          ),
        const DropdownMenuItem(value: null, child: Text('Skip this mod')),
      ],
    );
  }
}
