import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/deadlock/deadlock_detection.dart';
import '../../games/silver_palace/silver_palace_detection.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/config_service.dart';
import '../../services/nte_game_detection.dart';
import '../../utils/state_providers.dart';

/// Entry point for a copy-based game's tab (NTE, Deadlock, Silver Palace).
///
/// Locates the install, then hands over to the mod library. Until a valid
/// game folder is known it shows detection and a manual folder picker.
class NteSetupPanel extends ConsumerStatefulWidget {
  /// Called once a valid game folder is stored, so the mod grid can load.
  final VoidCallback onInstallReady;

  /// Which game's folder this panel finds and stores.
  final GameType game;

  const NteSetupPanel({
    super.key,
    required this.game,
    required this.onInstallReady,
  });

  @override
  ConsumerState<NteSetupPanel> createState() => _NteSetupPanelState();
}

class _NteSetupPanelState extends ConsumerState<NteSetupPanel> {
  bool _isDetecting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedOrDetect());
  }

  Future<void> _loadSavedOrDetect() async {
    final configService = await ApiService.getConfigService();
    final savedPath = _savedPath(configService);

    if (savedPath != null && savedPath.isNotEmpty) {
      if (_isValid(savedPath)) {
        widget.onInstallReady();
        return;
      }
    }

    await _detect();
  }

  Future<void> _detect() async {
    setState(() => _isDetecting = true);

    // Detection walks Steam libraries and Wine prefixes off the UI thread.
    final found = await Future(() => _autoDetect());

    if (found != null && await _persist(found)) widget.onInstallReady();
    if (mounted) setState(() => _isDetecting = false);
  }

  Future<void> _pickFolder() async {
    final picked = await FilePicker.getDirectoryPath();
    if (picked == null) return;

    if (_isValid(picked)) {
      if (await _persist(picked)) widget.onInstallReady();
      return;
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.loc.t(
              'nte.setup.invalid_folder',
              params: {'game': widget.game.displayName},
            ),
          ),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  String? _savedPath(ConfigService config) => switch (widget.game) {
    GameType.nte => config.nteGamePath,
    GameType.deadlock => config.deadlockGamePath,
    _ => config.gamePathOf(widget.game.key),
  };

  bool _isValid(String path) => switch (widget.game) {
    GameType.deadlock => DeadlockDetection.validate(path).valid,
    GameType.silverPalace => SilverPalaceDetection.validate(path).valid,
    _ => NteGameDetection.validate(path).valid,
  };

  /// Install folder found without asking, or null.
  String? _autoDetect() {
    switch (widget.game) {
      case GameType.deadlock:
        final install = DeadlockDetection.autoDetect();
        return install.valid && install.path.isNotEmpty ? install.path : null;
      case GameType.silverPalace:
        final install = SilverPalaceDetection.autoDetect();
        return install.valid && install.path.isNotEmpty ? install.path : null;
      default:
        final install = NteGameDetection.autoDetect();
        return install.valid && install.path.isNotEmpty ? install.path : null;
    }
  }

  Future<bool> _persist(String gamePath) async {
    if (gamePath.isEmpty) throw ArgumentError.value(gamePath, 'gamePath');
    final config = await ApiService.getConfigService();
    final saved = switch (widget.game) {
      GameType.nte => await config.setNteGamePath(gamePath),
      GameType.deadlock => await config.setDeadlockGamePath(gamePath),
      _ => await config.setGamePathOf(widget.game.key, gamePath),
    };
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the game folder')),
      );
    }
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.game.displayName,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 24),
              if (_isDetecting)
                const Center(child: CircularProgressIndicator())
              else
                _buildNotFound(loc),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNotFound(AppLocalizations loc) {
    return Column(
      children: [
        const Icon(Icons.search_off, size: 40, color: Colors.grey),
        const SizedBox(height: 12),
        Text(
          loc.t(
            'nte.setup.not_found',
            params: {'game': widget.game.displayName},
          ),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: Colors.grey[600]),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _detect,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(loc.t('nte.setup.detect_again')),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: _pickFolder,
              icon: const Icon(Icons.folder_open, size: 16),
              label: Text(loc.t('nte.setup.select_folder')),
            ),
          ],
        ),
      ],
    );
  }
}
