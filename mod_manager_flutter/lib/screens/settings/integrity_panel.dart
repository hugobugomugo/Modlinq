import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_version.dart';
import '../../games/game_registry.dart';
import '../../integrity/integrity_check.dart';
import '../../integrity/integrity_finding.dart';
import '../../integrity/integrity_provider.dart';
import '../../integrity/integrity_repair.dart';
import '../../models/update_info.dart';
import '../../services/app_log.dart';
import '../../services/update_service.dart';
import '../../utils/state_providers.dart';
import '../components/pack_health_bar.dart';
import '../components/update_dialog.dart';
import 'settings_widgets.dart';

/// Rows shown per scope. The diagnostics report has them all.
const int _maxRows = 100;

/// Below this width the buttons of a row go under its text.
const double _sideBySide = 520;

/// What the user is asked before [action] overwrites or deletes something.
({String title, String body, String verb}) questionFor(
  IntegrityFinding finding,
  FindingAction action,
) {
  final mod = finding.subject;
  if (mod.isEmpty) throw ArgumentError.value(mod, 'finding', 'has no mod');
  final files = finding.count == 1 ? '1 file' : '${finding.count} files';
  final target = finding.detail ?? 'another folder';
  final copy = finding.kind == FindingKind.secondCopy ? 'second' : 'partial';
  return switch (action) {
    FindingAction.copyFromLibrary => (
      title: 'Copy $mod from the library?',
      body:
          'The game copy differs from your library. It is replaced with the '
          'library copy.',
      verb: 'Copy',
    ),
    FindingAction.removeLeftover => (
      title: 'Remove the $copy copy of $mod?',
      body:
          'Deletes $files of $mod from the game folder. The library copy '
          'stays.',
      verb: 'Remove',
    ),
    FindingAction.repoint => (
      title: 'Relink $mod?',
      body:
          'The link points to $target. It is pointed at the library copy '
          'instead. Nothing in $target is deleted.',
      verb: 'Relink',
    ),
    FindingAction.downloadAgain => (
      title: 'Download $mod again?',
      body:
          'Your changed files are replaced with a fresh download from '
          'GameBanana.',
      verb: 'Download',
    ),
    FindingAction.deleteMod => (
      title: 'Delete $mod?',
      body:
          'Deletes the mod from your library and from the game folder. This '
          'cannot be undone.',
      verb: 'Delete',
    ),
    _ => throw ArgumentError.value(action, 'action', 'asks nothing here'),
  };
}

/// Why [info] cannot put the running version back, or null when it can.
String? reinstallProblem(UpdateInfo? info, InstallKind kind) {
  if (info == null) return 'Release v$appVersion is not on GitHub';
  if (kind != InstallKind.installed || info.installerUrl != null) return null;
  return 'Release v$appVersion ships no Windows installer';
}

/// Progress of "Check files", then what it found with a way to repair it.
class IntegrityPanel extends ConsumerWidget {
  const IntegrityPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(integrityProvider);
    final report = state.report;
    final error = state.error;
    final List<Widget> children;
    if (state.running) {
      children = _progress(ref, state.stage);
    } else if (report != null) {
      children = _results(report);
    } else if (error != null) {
      children = [_ErrorText('Check failed: $error')];
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: FeatureCard(children: children),
    );
  }

  List<Widget> _progress(WidgetRef ref, IntegrityStage? stage) {
    final value = (stage?.progress ?? 0).clamp(0.0, 1.0);
    final label = stage?.label ?? 'Checking files';
    return [
      Text('$label  ${(value * 100).floor()}%'),
      const SizedBox(height: 8),
      Row(
        children: [
          PackHealthBar(value: value, label: 'Check'),
          const SizedBox(width: 12),
          TextButton(
            onPressed: ref.read(integrityProvider.notifier).cancel,
            child: const Text('Cancel'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _results(IntegrityReport report) {
    if (report.took.isNegative) throw StateError('a check took no time');
    final stopped = report.cancelledWhile;
    return [
      SettingNote(
        stopped == null
            ? 'Checked in ${report.took.inSeconds} s'
            : '${stopped[0].toUpperCase()}${stopped.substring(1)}. '
                  'Results so far:',
      ),
      for (final scope in IntegrityScope.values) _ScopeResults(scope, report),
    ];
  }
}

/// The findings of one scope below its title.
class _ScopeResults extends ConsumerWidget {
  final IntegrityScope scope;
  final IntegrityReport report;

  const _ScopeResults(this.scope, this.report);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(integrityProvider);
    final findings = [
      for (final finding in report.findings)
        if (finding.scope == scope) finding,
    ];
    final hidden = max(0, findings.length - _maxRows);
    final safe = findings.where(_isSafe).map((finding) => finding.id).toSet();
    final selected = ref.watch(selectedGameProvider).key;
    final waits = {
      for (final finding in findings)
        for (final action in _actionsOf(finding))
          ?waitsForSelection(finding, action, selected),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: SettingsSectionTitle(scope.title)),
              if (safe.isNotEmpty)
                _KeepsPlace(
                  visible: !state.repaired.containsAll(safe),
                  child: OutlinedButton(
                    onPressed: state.repairing.isNotEmpty
                        ? null
                        : () => unawaited(
                            ref
                                .read(integrityProvider.notifier)
                                .repairScope(scope),
                          ),
                    child: const Text('Repair'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (findings.isEmpty)
            SettingNote(
              report.cancelledDuring == null
                  ? 'No problems found'
                  : 'No problems found so far',
            ),
          for (final note in waits) SettingNote(note),
          for (final finding in findings.take(_maxRows))
            _FindingRow(finding, report),
          if (hidden > 0)
            SettingNote(
              'And $hidden more. The full list is in the diagnostics report.',
            ),
          ..._appNote(findings),
        ],
      ),
    );
  }

  List<FindingAction> _actionsOf(IntegrityFinding finding) =>
      actionsFor(finding, appRepairable: report.appRepairable);

  bool _isSafe(IntegrityFinding finding) =>
      _actionsOf(finding).firstOrNull?.safe ?? false;

  /// Said only where a file of the app needs it.
  List<Widget> _appNote(List<IntegrityFinding> findings) {
    final note = report.appRepairNote;
    if (note == null || note.isEmpty) return const [];
    final needed = findings.any(
      (finding) => actionsFor(
        finding,
        appRepairable: true,
      ).contains(FindingAction.reinstallApp),
    );
    return [if (needed) SettingNote(note)];
  }
}

/// One finding with its actions, and what became of them.
class _FindingRow extends ConsumerWidget {
  final IntegrityFinding finding;
  final IntegrityReport report;

  const _FindingRow(this.finding, this.report);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = ref.watch(
      integrityProvider.select((state) => state.repairErrors[finding.id]),
    );
    final label = SizedBox(
      width: 44,
      child: Text(
        _label,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(finding.text, style: const TextStyle(fontSize: 13)),
        if (error != null) _ErrorText(error),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < _sideBySide
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label,
                      Expanded(child: text),
                    ],
                  ),
                  _outcome(context, ref, box.maxWidth),
                ],
              )
            : Row(
                children: [
                  label,
                  Expanded(child: text),
                  const SizedBox(width: 8),
                  _outcome(context, ref, box.maxWidth / 2),
                ],
              ),
      ),
    );
  }

  /// The buttons, or what became of the one that was pressed.
  Widget _outcome(BuildContext context, WidgetRef ref, double maxWidth) {
    final actions = actionsFor(finding, appRepairable: report.appRepairable);
    if (actions.isEmpty) return const SizedBox.shrink();
    final state = ref.watch(integrityProvider);
    final Widget? status;
    if (state.repairing.contains(finding.id)) {
      status = const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (state.repaired.contains(finding.id)) {
      status = const Text('Repaired', style: TextStyle(fontSize: 13));
    } else {
      status = null;
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          _KeepsPlace(
            visible: status == null,
            child: _buttons(context, ref, actions),
          ),
          if (status != null)
            Padding(padding: const EdgeInsets.only(right: 12), child: status),
        ],
      ),
    );
  }

  String get _label {
    final key = finding.gameKey;
    if (key == null) return 'APP';
    return GameRegistry.of(GameTypeX.fromKey(key)).shortLabel;
  }

  Widget _buttons(
    BuildContext context,
    WidgetRef ref,
    List<FindingAction> actions,
  ) {
    if (actions.isEmpty) throw ArgumentError.value(actions, 'actions', 'empty');
    final selected = ref.watch(selectedGameProvider).key;
    return Wrap(
      alignment: WrapAlignment.end,
      children: [
        for (final action in actions)
          TextButton(
            onPressed: waitsForSelection(finding, action, selected) != null
                ? null
                : () => unawaited(_start(context, ref, action)),
            child: Text(action.label),
          ),
      ],
    );
  }

  Future<void> _start(
    BuildContext context,
    WidgetRef ref,
    FindingAction action,
  ) async {
    if (action == FindingAction.reinstallApp) return _reinstall(context);
    if (action.asks && !await _confirmed(context, action)) return;
    if (!context.mounted) return;
    final _ = await ref
        .read(integrityProvider.notifier)
        .repair(finding, action);
  }

  Future<bool> _confirmed(BuildContext context, FindingAction action) async {
    final question = questionFor(finding, action);
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(question.title),
        content: SizedBox(width: 420, child: Text(question.body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(question.verb),
          ),
        ],
      ),
    );
    return answer ?? false;
  }

  /// Looks up the release of the running version and asks before fetching it.
  Future<void> _reinstall(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = UpdateService();
    String? problem;
    try {
      final info = await service.releaseForVersion(appVersion);
      final kind = await UpdateService.detectInstallKind();
      problem = reinstallProblem(info, kind);
      if (problem == null && context.mounted) {
        final result = UpdateCheckResult(
          availability: UpdateAvailability.available,
          kind: kind,
          info: info,
        );
        await UpdateDialog.show(
          context,
          result,
          service: service,
          reinstall: true,
        );
      }
    } on Exception catch (e) {
      AppLog.warn('Looking up the release of $appVersion failed', details: e);
      problem = 'GitHub did not answer, try again later';
    }
    if (problem == null) return;
    final _ = messenger.showSnackBar(SnackBar(content: Text(problem)));
  }
}

/// Hides a button without giving its place away: whatever is below would move
/// up, and a second click would hit something else.
class _KeepsPlace extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _KeepsPlace({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) => Visibility(
    visible: visible,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: child,
  );
}

class _ErrorText extends StatelessWidget {
  final String text;

  const _ErrorText(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
  );
}
