import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/deadlock/deadlock_detection.dart';
import '../../games/silver_palace/silver_palace_detection.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/nte_game_detection.dart';
import '../../theme/hud_widgets.dart';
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
    final savedPath = configService.gamePathOf(widget.game.key);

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
        hudSnackBar(
          context,
          context.loc.t(
            'nte.setup.invalid_folder',
            params: {'game': widget.game.displayName},
          ),
          failed: true,
        ),
      );
    }
  }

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
    // game_path_<key> is also where NTE and Deadlock keep theirs.
    final saved = await config.setGamePathOf(widget.game.key, gamePath);
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        hudSnackBar(context, 'Could not save the game folder', failed: true),
      );
    }
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final game = {'game': widget.game.displayName};
    if (_isDetecting) {
      return HudLoading(loc.t('nte.setup.detecting', params: game));
    }
    return HudNotice(
      title: widget.game.displayName,
      text: loc.t('nte.setup.not_found', params: game),
      actions: [
        FilledButton(
          onPressed: _pickFolder,
          child: Text(loc.t('nte.setup.select_folder')),
        ),
        OutlinedButton(
          onPressed: _detect,
          child: Text(loc.t('nte.setup.detect_again')),
        ),
      ],
    );
  }
}
