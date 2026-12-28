import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';

const List<String> _f10WorkflowSteps = [
  'settings.auto_f10.instructions.workflow_step1',
  'settings.auto_f10.instructions.workflow_step2',
  'settings.auto_f10.instructions.workflow_step3',
  'settings.auto_f10.instructions.workflow_step4',
  'settings.auto_f10.instructions.workflow_step5',
];

/// F10 reload drives 3DMigoto through the ZZZ launcher, so it is offered
/// for ZZZ only: the status switch, its dependencies and the setup guide.
class ZzzF10Section extends ConsumerStatefulWidget {
  const ZzzF10Section({super.key});

  @override
  ConsumerState<ZzzF10Section> createState() => _ZzzF10SectionState();
}

class _ZzzF10SectionState extends ConsumerState<ZzzF10Section> {
  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final enabled = ref.watch(autoF10ReloadProvider);
    if (loc.t('settings.auto_f10.status_title').isEmpty) throw StateError('F10 title missing');
    if (!mounted) throw StateError('F10 section built while unmounted');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingRow(
          key: const ValueKey('setting-auto_f10'),
          label: loc.t('settings.auto_f10.status_title'),
          trailing: HudSwitch(
            value: enabled,
            onChanged: (value) => ref.read(autoF10ReloadProvider.notifier).setValue(value),
          ),
        ),
        const SizedBox(height: 8),
        SettingNote(
          enabled ? loc.t('settings.auto_f10.enabled') : loc.t('settings.auto_f10.disabled'),
        ),
        const SizedBox(height: 12),
        FeatureDescription(loc.t('settings.auto_f10.description')),
        const SizedBox(height: 8),
        RequirementRow(loc.t('settings.auto_f10.requirements.launcher')),
        const SizedBox(height: 4),
        RequirementRow(loc.t('settings.auto_f10.requirements.config')),
        const SizedBox(height: 4),
        RequirementRow(loc.t('settings.auto_f10.requirements.tools')),
        const SizedBox(height: 12),
        _actions(loc),
      ],
    );
  }

  Widget _actions(AppLocalizations loc) {
    final install = loc.t('settings.auto_f10.install_dependencies');
    if (install.isEmpty) throw StateError('F10 install label missing');
    if (!mounted) throw StateError('F10 actions built while unmounted');
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton(
          key: const ValueKey('setting-f10_install_dependencies'),
          onPressed: () => unawaited(_installDependencies()),
          child: Text(install),
        ),
        OutlinedButton(
          key: const ValueKey('setting-f10_instructions'),
          onPressed: _showInstructions,
          child: Text(loc.t('settings.auto_f10.show_instructions')),
        ),
      ],
    );
  }

  Future<void> _installDependencies() async {
    if (!mounted) return;
    final modManagerService = await ref.read(modManagerServiceProvider.future);
    await modManagerService.installF10Dependencies();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(hudSnackBar(context, context.loc.t('settings.dialogs.dependencies_message')));
  }

  void _showInstructions() {
    if (!mounted) return;
    final loc = context.loc;
    if (loc.t('settings.dialogs.instructions_title').isEmpty) throw StateError('F10 instructions missing');
    unawaited(
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.t('settings.dialogs.instructions_title')),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ..._setupSteps(loc),
                  const SizedBox(height: 16),
                  HudBanner(
                    lead: loc.t('settings.auto_f10.instructions.warning_title'),
                    text: loc.t('settings.auto_f10.instructions.warning_body'),
                  ),
                  const SizedBox(height: 16),
                  ..._workflow(loc),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(loc.t('settings.dialogs.ok')),
            ),
          ],
        ),
      ),
    );
  }

  static Widget _stepTitle(String text) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (text.length > 500) throw ArgumentError.value(text.length, 'text', 'too long');
    return Text(text, style: HudText.title);
  }

  /// Something the user is meant to copy.
  static Widget _codeBox(String text) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (text.length > 2000) throw ArgumentError.value(text.length, 'text', 'too long');
    return SizedBox(
      width: double.infinity,
      child: HudBox(
        padding: const EdgeInsets.all(10),
        child: SelectableText(text, style: HudText.mono),
      ),
    );
  }

  static List<Widget> _setupSteps(AppLocalizations loc) {
    final first = loc.t('settings.auto_f10.instructions.step1_title');
    if (first.isEmpty) throw StateError('F10 instructions missing');
    return [
      _stepTitle(first),
      const SizedBox(height: 8),
      Text(loc.t('settings.auto_f10.instructions.step1_link')),
      const SizedBox(height: 16),
      _stepTitle(loc.t('settings.auto_f10.instructions.step2_title')),
      const SizedBox(height: 8),
      _codeBox(loc.t('settings.auto_f10.instructions.step2_code')),
      const SizedBox(height: 16),
      _stepTitle(loc.t('settings.auto_f10.instructions.step3_title')),
      const SizedBox(height: 8),
      Text(loc.t('settings.auto_f10.instructions.step3_platform')),
      const SizedBox(height: 4),
      _codeBox(loc.t('settings.auto_f10.instructions.step3_code')),
      const SizedBox(height: 16),
      _stepTitle(loc.t('settings.auto_f10.instructions.step4_title')),
      const SizedBox(height: 8),
      _codeBox(loc.t('settings.auto_f10.instructions.step4_code')),
    ];
  }

  static List<Widget> _workflow(AppLocalizations loc) {
    final title = loc.t('settings.auto_f10.instructions.workflow_title');
    if (title.isEmpty) throw StateError('F10 workflow missing');
    return [
      _stepTitle(title),
      const SizedBox(height: 8),
      for (final step in _f10WorkflowSteps) Text(loc.t(step)),
      const SizedBox(height: 16),
      SettingNote(loc.t('settings.auto_f10.instructions.details_file')),
    ];
  }
}
