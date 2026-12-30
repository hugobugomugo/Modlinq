import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/app_log.dart';
import '../../services/uninstall_service.dart';
import '../../services/uninstall_wiring.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/format_bytes.dart';
import '../../utils/state_providers.dart';
import 'settings_widgets.dart';

/// The Uninstall card: today's text, the per-step questions, the summary
/// and the exit once Modlinq is gone.
class UninstallCard extends ConsumerStatefulWidget {
  const UninstallCard({super.key});

  @override
  ConsumerState<UninstallCard> createState() => _UninstallCardState();
}

const String _uninstallLabel = 'Uninstall Modlinq';

class _UninstallCardState extends ConsumerState<UninstallCard> {
  bool _uninstallBusy = false;

  @override
  Widget build(BuildContext context) {
    if (!mounted) throw StateError('uninstall card built while unmounted');
    if (_uninstallLabel.isEmpty) throw StateError('uninstall button without a label');
    return FeatureCard(
      children: [
        const SettingNote(
          'Removes Modlinq and, if you want, everything it put on this '
          'machine. Each part is asked separately, and nothing is removed '
          'until you confirm the summary.',
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: _uninstallBusy ? null : _startUninstall,
          style: hudDangerButton(context),
          child: const Text(_uninstallLabel),
        ),
      ],
    );
  }

  /// Walks the user through the uninstall one step at a time.
  ///
  /// Every step is its own question because they are not equally reversible:
  /// the mod library can be gigabytes of imports, the config is throwaway.
  Future<void> _startUninstall() async {
    setState(() => _uninstallBusy = true);
    try {
      final config = await ref.read(configServiceProvider.future);
      final service = await UninstallWiring.forApp(config);
      final plan = service.plan();

      if (plan.tasks.isEmpty) {
        _showSnack('Nothing found to remove');
        return;
      }

      final selected = <UninstallStep>{};
      for (var i = 0; i < plan.tasks.length; i++) {
        if (!mounted) return;

        final task = plan.tasks[i];
        final answer = await _askStep(task, i + 1, plan.tasks.length);
        if (answer == null) return; // cancelled the whole thing
        if (answer) selected.add(task.step);
      }

      if (selected.isEmpty) {
        _showSnack('Nothing selected, nothing removed');
        return;
      }

      if (!mounted) return;
      final go = await _confirmUninstall(plan, selected);
      if (go != true) return;

      final outcome = await service.run(plan, selected);

      // The app removal is already running detached and is waiting for this
      // process to let go of its own folder.
      if (outcome.completed.contains(UninstallStep.application)) {
        exit(0);
      }

      if (!mounted) return;
      _showSnack(
        outcome.clean
            ? 'Removed: ${outcome.completed.map((s) => s.name).join(', ')}'
            : 'Finished with problems: '
                  '${outcome.failures.map((f) => '${f.step.name}: ${f.error}').join(' | ')}',
        isError: !outcome.clean,
      );
    } catch (e, stack) {
      AppLog.error('Uninstall failed', error: e, stack: stack);
      if (mounted) _showSnack('$e', isError: true);
    } finally {
      if (mounted) setState(() => _uninstallBusy = false);
    }
  }

  /// True to include the step, false to skip it, null to abandon.
  Future<bool?> _askStep(UninstallTask task, int index, int total) {
    return showDialog<bool?>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: Text('Step $index of $total'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(task.label),
                if (task.bytes > 0) ...[
                  const SizedBox(height: 8),
                  Text(formatBytes(task.bytes), style: HudText.title),
                ],
                if (task.paths.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final path in task.paths)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: SelectableText(path, style: HudText.mono),
                    ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: const Text('Cancel everything'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Skip'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: hudDangerButton(dialogContext),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }

  /// Last look before anything is touched, listing only what was chosen.
  Future<bool?> _confirmUninstall(UninstallPlan plan, Set<UninstallStep> selected) {
    final chosen = plan.tasks.where((t) => selected.contains(t.step)).toList();
    final total = chosen.fold(0, (sum, t) => sum + t.bytes);

    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm uninstall'),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('This cannot be undone:'),
                const SizedBox(height: 10),
                for (final task in chosen)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: RequirementRow(task.label),
                  ),
                if (total > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Frees about ${formatBytes(total)}.',
                    style: HudText.title,
                  ),
                ],
                if (selected.contains(UninstallStep.application)) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Modlinq will close as soon as the removal starts.',
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: hudDangerButton(dialogContext),
            child: const Text('Uninstall'),
          ),
        ],
      ),
    );
  }

  void _showSnack(String message, {bool isError = false}) {
    if (message.isEmpty) throw ArgumentError.value(message, 'message', 'must not be empty');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(hudSnackBar(context, message, failed: isError));
  }
}
