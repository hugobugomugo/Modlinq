import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../services/app_log.dart';
import '../../services/platform_service_factory.dart';
import '../../utils/state_providers.dart';
import 'everlight_installer.dart';
import 'everlight_pins.dart';
import 'silver_palace_detection.dart';
import 'silver_palace_module.dart';

/// `qnetworklistmanager=d` keeps the game's own launcher from crashing under
/// Proton, `dbghelp=n,b` lets the Everlight wrapper load.
const String _launchOption =
    'WINEDLLOVERRIDES="qnetworklistmanager=d;dbghelp=n,b" %command%';
const String _creditUrl = 'https://github.com/Daturaxoxo/Aurora';
const String _confirmBody =
    'Everlight injects code into Silver Palace. AntiCheatExpert can detect it and ban your account.';

/// Everlight loader in the saved Silver Palace folder: status, install,
/// repair and remove. Rebuilt with a new key when the saved folder changes.
class EverlightSection extends ConsumerStatefulWidget {
  /// Only tests pass their own pins.
  final Map<String, EverlightPin> pins;

  const EverlightSection({super.key, this.pins = everlightPins});

  @override
  ConsumerState<EverlightSection> createState() => _EverlightSectionState();
}

class _EverlightSectionState extends ConsumerState<EverlightSection> {
  EverlightInstaller? _installer;
  EverlightStatus? _status;
  bool _loaded = false;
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
    final path = config.gamePathOf(const SilverPalaceModule().key) ?? '';
    final install = SilverPalaceDetection.validate(path);
    setState(() {
      _installer = install.valid
          ? EverlightInstaller(install: install, pins: widget.pins)
          : null;
      _loaded = true;
    });
    await _refresh();
  }

  Future<void> _refresh() async {
    final installer = _installer;
    if (!mounted || !_loaded) return;
    if (installer == null) return;
    try {
      final status = await installer.status();
      if (mounted) setState(() => _status = status);
    } catch (e, stack) {
      AppLog.error('Everlight status failed', error: e, stack: stack);
      if (mounted) _snack('$e');
    }
  }

  void _snack(String message) {
    if (message.trim().isEmpty) throw ArgumentError.value(message, 'message');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm() async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Install Everlight?'),
        content: const Text(_confirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Install'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _install() async {
    if (_installer == null || _busy) return;
    if (!await _confirm()) return;
    await _run(remove: false);
  }

  Future<void> _run({required bool remove}) async {
    final installer = _installer;
    if (installer == null || _busy || !mounted) return;
    setState(() => _busy = true);
    try {
      if (remove) {
        final kept = await installer.remove();
        if (kept.isNotEmpty) {
          _snack('Left in place, not installed by Modlinq: ${kept.join(', ')}');
        }
      } else {
        final _ = await installer.install();
      }
    } on EverlightRefusal catch (e) {
      _snack(e.message);
    } catch (e, stack) {
      AppLog.error('Everlight action failed', error: e, stack: stack);
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
      await _refresh();
    }
  }

  Future<void> _copyLaunchOption() async {
    if (!mounted) return;
    await Clipboard.setData(const ClipboardData(text: _launchOption));
    if (mounted) _snack('Copied');
  }

  Future<void> _openCredit() async {
    final opened = await PlatformServiceFactory.getInstance().openUrlInBrowser(_creditUrl);
    if (!opened) AppLog.warn('Could not open $_creditUrl');
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    if (_installer == null) {
      return const SettingNote('Set a valid game folder to manage Everlight.');
    }
    final status = _status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionTitle('Everlight loader'),
        const SizedBox(height: 8),
        if (status == null)
          const SettingNote('Checking…')
        else ...[
          _statusLine(status),
          const SizedBox(height: 12),
          _buttons(status),
        ],
        if (Platform.isLinux) ...[const SizedBox(height: 16), _launchOptionRow()],
        if (status != null) ...[const SizedBox(height: 12), _lastLoad(status)],
        const SizedBox(height: 16),
        _credit(),
      ],
    );
  }

  Widget _statusLine(EverlightStatus status) {
    final colors = HudColors.of(context);
    final (String text, Color color) = switch (status.state) {
      EverlightState.notInstalled => ('Not installed', colors.muted),
      EverlightState.installed => ('Installed', colors.accent),
      EverlightState.missingFiles => ('Installed, missing files', colors.warning),
      EverlightState.unsupported => ('Game version not supported', colors.warning),
    };
    final unsupported = status.state == EverlightState.unsupported;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: HudText.small.copyWith(color: color)),
          if (unsupported && status.anyPresent)
            Text(
              'Everlight is installed for another game version. Remove it before you start the game.',
              style: HudText.small.copyWith(color: colors.warning),
            )
          else if (unsupported)
            SettingNote(everlightUnsupportedMessage(status.gameVersion)),
        ],
      ),
    );
  }

  Widget _buttons(EverlightStatus status) {
    final present = status.anyPresent;
    final blocked = _busy || status.state == EverlightState.unsupported;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          onPressed: blocked ? null : () => unawaited(_install()),
          child: Text(present ? 'Repair' : 'Install'),
        ),
        if (present)
          OutlinedButton(
            onPressed: _busy ? null : () => unawaited(_run(remove: true)),
            child: const Text('Remove'),
          ),
      ],
    );
  }

  Widget _launchOptionRow() {
    if (_launchOption.isEmpty) throw StateError('launch option missing');
    if (!mounted) throw StateError('launch option built while unmounted');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Flexible(child: SelectableText(_launchOption, style: HudText.mono)),
            IconButton(
              tooltip: 'Copy launch option',
              icon: const Icon(Icons.copy_sharp, size: 16),
              onPressed: () => unawaited(_copyLaunchOption()),
            ),
          ],
        ),
        const SettingNote(
          "Under Proton, Everlight needs this in the game's launch options in Steam (Properties, General, Launch options). If options are already there, keep them and only add ;dbghelp=n,b to the value of WINEDLLOVERRIDES.",
        ),
      ],
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  Widget _lastLoad(EverlightStatus status) {
    final at = status.lastLoad?.toLocal();
    if (at == null) {
      return const SettingNote(
        'Never loaded yet. Start the game once; if this stays, set the launch option above.',
      );
    }
    final stamp = '${at.year}-${_two(at.month)}-${_two(at.day)} ${_two(at.hour)}:${_two(at.minute)}';
    return SettingNote('Everlight last loaded: $stamp');
  }

  Widget _credit() {
    if (_creditUrl.isEmpty) throw StateError('credit url missing');
    if (!mounted) throw StateError('credit built while unmounted');
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const SettingNote('Everlight by Daturaxoxo (Aurora), used under the Aurora Application License'),
        TextButton(
          onPressed: () => unawaited(_openCredit()),
          child: const Text('github.com/Daturaxoxo/Aurora'),
        ),
      ],
    );
  }
}
