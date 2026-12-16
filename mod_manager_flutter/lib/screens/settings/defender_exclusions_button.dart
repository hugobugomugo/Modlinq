import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_log.dart';
import '../../services/config_service.dart';
import '../../services/defender_exclusions.dart';
import '../../services/update_service.dart';
import '../../utils/path_helper.dart';
import '../../utils/state_providers.dart';

/// What the antivirus dialog was answered with.
enum _DefenderChoice { add, remove }

/// Adds or removes the Windows Defender exclusions the loader needs.
class DefenderExclusionsButton extends ConsumerStatefulWidget {
  const DefenderExclusionsButton({super.key});

  @override
  ConsumerState<DefenderExclusionsButton> createState() => _DefenderExclusionsButtonState();
}

class _DefenderExclusionsButtonState extends ConsumerState<DefenderExclusionsButton> {
  bool _defenderBusy = false;

  static const _buttonSpinner = SizedBox(
    width: 16,
    height: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  static const _monoSmall = TextStyle(fontSize: 11, fontFamily: 'monospace');

  @override
  Widget build(BuildContext context) {
    if (!mounted) throw StateError('defender button built while unmounted');
    if (!DefenderExclusions().supported) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: _defenderBusy ? null : () => unawaited(_manageDefenderExclusions()),
      icon: _defenderBusy ? _buttonSpinner : const Icon(Icons.shield_outlined, size: 16),
      label: const Text('Antivirus exclusions'),
    );
  }

  /// Adds or removes the antivirus exclusions the loader needs.
  ///
  /// Turning off protection for a folder is a real trade, so the dialog says
  /// exactly what stops being scanned rather than asking a vague "are you
  /// sure". The manual commands stay on offer for anyone who would rather
  /// not let an app touch their antivirus settings.
  Future<void> _manageDefenderExclusions() async {
    setState(() => _defenderBusy = true);
    try {
      final defender = DefenderExclusions();
      if (!defender.supported) {
        _showSnack('Windows Defender exclusions are a Windows feature');
        return;
      }

      final paths = _exclusionPaths(await ref.read(configServiceProvider.future));
      final missing = await defender.missing(paths);
      if (!mounted) return;

      final choice = await _askDefender(paths, missing);
      if (choice == null || !mounted) return;

      if (choice == _DefenderChoice.add) {
        if (missing.isEmpty) {
          _showSnack('All exclusions are already in place');
          return;
        }
        await defender.add(missing);
        if (mounted) {
          _showSnack('Added ${missing.length} exclusion(s). Run "Check files" next.');
        }
      } else {
        await defender.remove(paths);
        if (mounted) {
          _showSnack('Removed ${paths.length} exclusion(s). Antivirus will '
              'scan these folders again.');
        }
      }
    } catch (e, stack) {
      AppLog.error('Defender exclusion change failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _defenderBusy = false);
    }
  }

  Future<_DefenderChoice?> _askDefender(
    List<String> paths,
    List<String> missing,
  ) {
    if (!mounted) throw StateError('antivirus dialog while unmounted');
    if (paths.isEmpty || missing.length > paths.length) {
      throw ArgumentError('${missing.length} missing of ${paths.length} exclusions');
    }
    return showDialog<_DefenderChoice>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Change antivirus exclusions?'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: _buildDefenderExplanation(paths, missing),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(
              ClipboardData(text: _exclusionCommands(paths)),
            ),
            child: const Text('Copy commands'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(_DefenderChoice.remove),
            child: const Text('Remove exclusions'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: missing.isEmpty
                ? null
                : () => Navigator.of(dialogContext).pop(_DefenderChoice.add),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFDC2626),
            ),
            child: Text(
              missing.isEmpty
                  ? 'Nothing to add'
                  : 'Add ${missing.length} exclusion(s)',
            ),
          ),
        ],
      ),
    );
  }

  /// Why the exclusions are wanted, which folders they cover, and what the
  /// user gives up by adding them.
  Widget _buildDefenderExplanation(List<String> paths, List<String> missing) {
    if (paths.isEmpty) throw ArgumentError.value(paths, 'paths', 'must not be empty');
    if (missing.length > paths.length) throw ArgumentError.value(missing.length, 'missing');
    final alreadySet = paths.length - missing.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _stepTitle('Why this is needed'),
        const SizedBox(height: 4),
        const Text(
          'The NTE mod loader is a DLL injector. Windows Defender '
          'removes that kind of file on sight, both from the game and '
          'from Modlinq\'s own folder. Without an exclusion your mods '
          'stop loading after the first game start, and every repair '
          'is undone within minutes.',
        ),
        const SizedBox(height: 14),
        _stepTitle('What stops being scanned'),
        const SizedBox(height: 4),
        for (final path in paths)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: SelectableText(
              '${missing.contains(path) ? '+ ' : '. '}$path',
              style: _monoSmall,
            ),
          ),
        if (alreadySet > 0) ...[
          const SizedBox(height: 4),
          Text(
            '$alreadySet of ${paths.length} already excluded.',
            style: TextStyle(fontSize: 12, color: Colors.grey[600]),
          ),
        ],
        const SizedBox(height: 14),
        _stepTitle('Possible side effects'),
        const SizedBox(height: 4),
        const Text(
          '• Nothing inside those folders is scanned any more. Real '
          'malware placed there would not be caught.\n'
          '• The game folder holds executable code, and mods you '
          'install land in it. Downloaded mods are therefore never '
          'scanned either — only install mods from sources you trust.\n'
          '• The change is machine-wide, not just for Modlinq.\n'
          '• Changing this needs administrator rights, so Windows '
          'will ask for confirmation.\n'
          '• Reversible at any time with "Remove exclusions" here, or '
          'in Windows Security.',
        ),
        const SizedBox(height: 14),
        const Text(
          'Prefer to do it yourself? Copy the commands and run them '
          'in PowerShell as administrator.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }

  /// Every folder the loader files pass through.
  static List<String> _exclusionPaths(ConfigService config) {
    final gamePath = (config.nteGamePath ?? '').trim();
    final installDir = UpdateService.installDir().path;
    if (installDir.isEmpty) throw StateError('no install folder');

    return DefenderExclusions.pathsFor(
      installDir: installDir,
      appDataDir: PathHelper.getAppDataPath(),
      nteGamePath: gamePath.isEmpty ? null : gamePath,
    );
  }

  static Widget _stepTitle(String text) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (text.length > 500) throw ArgumentError.value(text.length, 'text', 'too long');
    return Text(text, style: const TextStyle(fontWeight: FontWeight.bold));
  }

  static String _exclusionCommands(List<String> paths) {
    if (paths.isEmpty) throw ArgumentError.value(paths, 'paths', 'must not be empty');
    if (paths.length > 64) throw ArgumentError.value(paths.length, 'paths', 'too many');
    return paths.map((path) => 'Add-MpPreference -ExclusionPath "$path"').join('\n');
  }

  void _showSnack(String message, {bool isError = false}) {
    if (message.isEmpty) throw ArgumentError.value(message, 'message', 'must not be empty');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? const Color(0xFFDC2626) : null,
      ),
    );
  }
}
