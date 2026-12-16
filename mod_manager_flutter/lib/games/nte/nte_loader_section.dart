import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../packs/packs_provider.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../services/app_log.dart';
import '../../services/nte_bundled_mods.dart';
import '../../services/nte_game_detection.dart';
import '../../services/nte_loader_installer.dart';
import '../../services/nte_loader_service.dart';
import '../../services/nte_mod_manager.dart';
import '../../utils/state_providers.dart';

enum _NteLoaderAction { install, uninstall, clean, anticensor, hideUid }

/// Most `.asi` files a clean collects from the library.
const int _maxAsiNames = 1000;

/// NTE's mod loader in the saved game folder: status, Anticensor and Hide
/// UID, install, remove and clean. Rebuilt with a new key when the saved
/// game folder changes.
class NteLoaderSection extends ConsumerStatefulWidget {
  const NteLoaderSection({super.key});

  @override
  ConsumerState<NteLoaderSection> createState() => _NteLoaderSectionState();
}

class _NteLoaderSectionState extends ConsumerState<NteLoaderSection> {
  NteLoaderService? _loader;
  NteLoaderStatus? _status;
  bool _loaded = false;
  bool _anticensor = false;
  bool _hideUid = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted || _loaded) return;
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    _loader = NteLoaderService.fromConfig(config);
    _loaded = true;
    _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    if (!_loaded) return;
    final loader = _loader;
    setState(() {
      _status = loader?.status;
      _anticensor = loader?.isBundledModInstalled(NteBundledMod.anticensor) ?? false;
      _hideUid = loader?.isBundledModInstalled(NteBundledMod.hideUid) ?? false;
    });
  }

  /// Turns a Flutter asset failure into something a user can act on.
  ///
  /// `Unable to load asset: ...` is what antivirus removal looks like from
  /// inside the app, and it tells the user nothing at all.
  static String _friendlyError(Object error) {
    final text = '$error';
    if (text.trim().isEmpty) return 'Unknown error';
    if (!text.contains('Unable to load asset')) return text;

    return 'A file Modlinq ships is missing, which almost always means '
        'antivirus removed it. Use "Check files" under Maintenance.';
  }

  Future<void> _run(
    _NteLoaderAction action, {
    bool enable = false,
    List<String> asiNames = const [],
  }) async {
    final loader = _loader;
    if (loader == null || _busy) return;
    if (asiNames.length > _maxAsiNames) throw ArgumentError.value(asiNames.length, 'asiNames');

    setState(() => _busy = true);
    try {
      await _apply(loader, action, enable, asiNames);
    } catch (e, stack) {
      // Only ever shown in a snackbar before, so a user report arrived with
      // an error nobody could look up afterwards.
      AppLog.error('Loader action failed', error: e, stack: stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      _refresh();
    }
  }

  Future<void> _apply(
    NteLoaderService loader,
    _NteLoaderAction action,
    bool enable,
    List<String> asiNames,
  ) async {
    if (asiNames.length > _maxAsiNames) throw ArgumentError.value(asiNames.length, 'asiNames');
    final config = await ref.read(configServiceProvider.future);
    switch (action) {
      case _NteLoaderAction.install:
        final _ = await loader.install();
      case _NteLoaderAction.uninstall:
        final _ = await loader.uninstall();
      case _NteLoaderAction.clean:
        final _ = await loader.clean(installedAsiNames: asiNames);
      case _NteLoaderAction.anticensor:
        if (!await config.setNteAnticensor(enable)) AppLog.warn('Could not save anticensor_nte');
        final _ = await loader.setBundledMod(NteBundledMod.anticensor, enable);
      case _NteLoaderAction.hideUid:
        if (!await config.setNteHideUid(enable)) AppLog.warn('Could not save hide_uid_nte');
        final _ = await loader.setBundledMod(NteBundledMod.hideUid, enable);
    }
  }

  /// File names of `.asi` mods in the library. They live next to the loader,
  /// so wiping `~mods` alone would leave them running.
  Future<List<String>> _installedAsiNames() async {
    final config = await ref.read(configServiceProvider.future);
    final manager = NteModManager.fromConfig(config);
    if (manager == null) return const [];

    final names = manager
        .listMods()
        .where((mod) => mod.isAsi)
        .expand((mod) => mod.files.map(p.basename))
        .take(_maxAsiNames + 1)
        .toList();
    if (names.length > _maxAsiNames) throw StateError('more than $_maxAsiNames .asi files');
    return names;
  }

  Future<void> _confirmClean() async {
    if (_loader == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clean game folder'),
        content: const Text(
          'Removes every installed mod, the loader, Anticensor and Hide UID '
          'from the game folder. Your mod library is not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Clean'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final asiNames = await _installedAsiNames();
    await _run(_NteLoaderAction.clean, asiNames: asiNames);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final loader = _loader;
    final status = _status;
    if (loader == null) return const SettingNote('Set a valid game folder to manage the mod loader.');

    final installed = status?.valid ?? false;
    final packUsable = ref.watch(packsProvider).statuses['nte']?.usable ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionTitle('Mod loader'),
        const SizedBox(height: 8),
        if (!packUsable) ...[const SettingNote(nteFilesDamagedMessage), const SizedBox(height: 8)],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            installed
                ? 'Installed for ${loader.edition.key.toUpperCase()} (${status!.proxyNames.join(', ')})'
                : 'Missing: ${status?.missingFiles.join(', ') ?? 'unknown'}. '
                      'Installs automatically when you enable a mod.',
            style: TextStyle(
              fontSize: 12,
              color: installed ? Colors.green[600] : Colors.grey[600],
              height: 1.4,
            ),
          ),
        ),
        const SizedBox(height: 16),
        _bundledSwitch('Anticensor', _anticensor, _NteLoaderAction.anticensor, enabled: packUsable),
        const SizedBox(height: 8),
        _bundledSwitch('Hide UID', _hideUid, _NteLoaderAction.hideUid, enabled: packUsable),
        const SizedBox(height: 16),
        _buttons(installed, packUsable: packUsable),
      ],
    );
  }

  Widget _bundledSwitch(String label, bool value, _NteLoaderAction action, {required bool enabled}) {
    if (label.isEmpty) throw ArgumentError.value(label, 'label');
    if (action != _NteLoaderAction.anticensor && action != _NteLoaderAction.hideUid) {
      throw ArgumentError.value(action, 'action', 'not a bundled mod');
    }
    return SettingRow(
      label: label,
      trailing: Switch(
        value: value,
        // Installing a bundled mod needs the NTE pack's files.
        onChanged: _busy || !enabled ? null : (enable) => unawaited(_run(action, enable: enable)),
      ),
    );
  }

  Widget _buttons(bool installed, {required bool packUsable}) {
    if (_loader == null) throw StateError('loader buttons without a loader');
    if (!mounted) throw StateError('loader buttons built while unmounted');
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          // Removing and cleaning need no pack files, installing does.
          onPressed: _busy || !packUsable ? null : () => unawaited(_run(_NteLoaderAction.install)),
          child: Text(installed ? 'Reinstall loader' : 'Install loader'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => unawaited(_run(_NteLoaderAction.uninstall)),
          child: const Text('Remove loader'),
        ),
        OutlinedButton(
          onPressed: _busy ? null : () => unawaited(_confirmClean()),
          child: const Text('Clean game folder'),
        ),
      ],
    );
  }
}
