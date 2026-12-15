import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../games/game_module.dart';
import '../../games/game_registry.dart';
import '../../packs/game_removal.dart';
import '../../packs/pack_store.dart';
import '../../packs/packs_provider.dart';
import '../../services/api_service.dart';
import '../../services/app_log.dart';
import '../../services/update_service.dart';
import '../../utils/format_bytes.dart';
import '../../utils/path_helper.dart';
import '../../utils/state_providers.dart';

/// Mods and bytes in one game's library.
class LibrarySize {
  final int mods;
  final int bytes;

  const LibrarySize(this.mods, this.bytes);

  /// Most entries looked at. Past it the numbers are a lower bound, which is
  /// still the honest answer to "how much is in there".
  static const int maxEntries = 500000;

  /// Counts on a background isolate: a big library takes seconds to walk.
  static Future<LibrarySize> measure(String path) {
    if (path.trim().isEmpty) throw ArgumentError.value(path, 'path');
    if (!Directory(path).existsSync()) return Future.value(const LibrarySize(0, 0));
    return Isolate.run(() => walk(path));
  }

  /// One mod per folder directly in the library; bytes of every file below.
  /// An unreadable folder ends the walk with what was counted so far.
  static Future<LibrarySize> walk(String path) async {
    if (path.trim().isEmpty) throw ArgumentError.value(path, 'path');
    final root = Directory(path);
    if (!root.existsSync()) return const LibrarySize(0, 0);

    var mods = 0;
    var bytes = 0;
    var seen = 0;
    try {
      await for (final entry in root.list(recursive: true, followLinks: false)) {
        seen++;
        if (seen > maxEntries) break;
        if (entry is Directory && p.equals(p.dirname(entry.path), root.path)) mods++;
        if (entry is File) bytes += _lengthOf(entry);
      }
    } on FileSystemException catch (e) {
      AppLog.warn('Stopped measuring mod library early', details: '$path: $e');
    }
    return LibrarySize(mods, bytes);
  }

  static int _lengthOf(File file) {
    if (file.path.isEmpty) throw ArgumentError.value(file.path, 'file');
    try {
      final length = file.lengthSync();
      return length < 0 ? 0 : length;
    } on FileSystemException {
      return 0; // gone since the listing
    }
  }
}

/// Asks how to remove one game. Pops `true` to keep the mods, `false` to
/// delete them, null when cancelled.
class RemoveGameDialog extends StatefulWidget {
  final GameModule module;
  final String? libraryPath;

  const RemoveGameDialog({super.key, required this.module, required this.libraryPath});

  /// The whole removal: ask, remove, report, and move the selection off the
  /// removed game.
  static Future<void> run(BuildContext context, GameModule module) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final config = await ApiService.getConfigService();
    if (!context.mounted) return;

    final keepMods = await showDialog<bool>(
      context: context,
      builder: (_) => RemoveGameDialog(module: module, libraryPath: module.libraryPath(config)),
    );
    if (keepMods == null) return;

    final report = await GameRemoval(
      config: config,
      store: PackStore(PackStore.defaultRoot()),
      protectedPaths: [PathHelper.getAppDataPath(), UpdateService.installDir().path],
    ).remove(module, keepMods: keepMods);
    if (report.refusedRunning) {
      messenger?.showSnackBar(SnackBar(content: Text('Close ${module.displayName} first')));
      return;
    }

    await container.read(packsProvider.notifier).refresh();
    final remaining = GameRegistry.installed(config);
    if (remaining.isNotEmpty && container.read(selectedGameProvider) == module.type) {
      await ApiService.setCurrentGame(GameTypeX.fromKey(config.currentGame));
    }
    if (report.failed.isNotEmpty) {
      final steps = [for (final entry in report.failed.entries) '${entry.key}: ${entry.value}'];
      AppLog.warn('Removing ${module.key} left steps undone', details: steps.join('\n'));
      messenger?.showSnackBar(
        SnackBar(content: Text('${module.displayName} removed, but not all of it: ${steps.join('; ')}')),
      );
    }
  }

  @override
  State<RemoveGameDialog> createState() => _RemoveGameDialogState();
}

class _RemoveGameDialogState extends State<RemoveGameDialog> {
  bool _keep = true;
  LibrarySize? _size;

  @override
  void initState() {
    super.initState();
    final path = widget.libraryPath;
    if (path != null && path.trim().isNotEmpty) unawaited(_measure(path));
  }

  Future<void> _measure(String path) async {
    if (path.trim().isEmpty) throw ArgumentError.value(path, 'path');
    try {
      final size = await LibrarySize.measure(path);
      if (mounted) setState(() => _size = size);
    } catch (e) {
      AppLog.warn('Could not measure mod library', details: '$path: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = _size;
    final path = widget.libraryPath;
    if (widget.module.displayName.isEmpty) throw StateError('game has no name');
    final keepLabel = size == null
        ? 'Keep my mods for later'
        : 'Keep my mods for later (${size.mods} mods, ${formatBytes(size.bytes)})';

    return AlertDialog(
      title: Text('Remove ${widget.module.displayName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            value: _keep,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(keepLabel),
            onChanged: (value) => setState(() => _keep = value ?? true),
          ),
          if (!_keep && path != null && path.isNotEmpty)
            Text('Deletes $path', style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_keep), child: const Text('Remove')),
      ],
    );
  }
}
