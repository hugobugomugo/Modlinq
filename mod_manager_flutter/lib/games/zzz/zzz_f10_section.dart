import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../screens/settings/settings_widgets.dart';
import '../../utils/state_providers.dart';

const Color _sky = Color(0xFF0EA5E9);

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
    final title = loc.t('settings.auto_f10.title');
    if (title.isEmpty) throw StateError('F10 title missing');
    if (!mounted) throw StateError('F10 section built while unmounted');

    return FeatureCard(
      children: [
        FeatureHeader(
          icon: Icons.keyboard,
          gradient: const [_sky, Color(0xFF06B6D4)],
          title: title,
        ),
        const SizedBox(height: 16),
        FeatureDescription(loc.t('settings.auto_f10.description')),
        const SizedBox(height: 16),
        RequirementRow(
          icon: '✓',
          text: loc.t('settings.auto_f10.requirements.launcher'),
          color: Colors.green,
        ),
        const SizedBox(height: 8),
        RequirementRow(
          icon: '✓',
          text: loc.t('settings.auto_f10.requirements.config'),
          color: Colors.green,
        ),
        const SizedBox(height: 8),
        RequirementRow(
          icon: '⚡',
          text: loc.t('settings.auto_f10.requirements.tools'),
          color: Colors.orange,
        ),
        const SizedBox(height: 16),
        KeyedSubtree(key: const ValueKey('setting-auto_f10'), child: _status(loc)),
        const SizedBox(height: 16),
        _actions(loc),
      ],
    );
  }

  Widget _actions(AppLocalizations loc) {
    final install = loc.t('settings.auto_f10.install_dependencies');
    if (install.isEmpty) throw StateError('F10 install label missing');
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const ValueKey('setting-f10_install_dependencies'),
            onPressed: () => unawaited(_installDependencies()),
            icon: const Icon(Icons.download, size: 16),
            label: Text(install),
            style: OutlinedButton.styleFrom(
              foregroundColor: _sky,
              side: const BorderSide(color: _sky),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey('setting-f10_instructions'),
            onPressed: _showInstructions,
            icon: const Icon(Icons.help_outline, size: 16),
            label: Text(loc.t('settings.auto_f10.show_instructions')),
            style: FilledButton.styleFrom(backgroundColor: _sky),
          ),
        ),
      ],
    );
  }

  Widget _status(AppLocalizations loc) {
    final enabled = ref.watch(autoF10ReloadProvider);
    final isDarkMode = ref.watch(isDarkModeProvider);
    final stateColor = enabled ? const Color(0xFF10B981) : const Color(0xFFEF4444);
    if (!mounted) throw StateError('F10 status built while unmounted');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: stateColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: stateColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: stateColor,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(color: stateColor.withValues(alpha: 0.4), blurRadius: 8, spreadRadius: 1),
              ],
            ),
            child: Icon(enabled ? Icons.power : Icons.power_off, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 16),
          Expanded(child: _statusLabel(loc, isDarkMode, enabled)),
          Switch(
            value: enabled,
            onChanged: (value) => ref.read(autoF10ReloadProvider.notifier).setValue(value),
            activeThumbColor: const Color(0xFF10B981),
            inactiveThumbColor: const Color(0xFFEF4444),
          ),
        ],
      ),
    );
  }

  Widget _statusLabel(AppLocalizations loc, bool isDarkMode, bool enabled) {
    final title = loc.t('settings.auto_f10.status_title');
    if (title.isEmpty) throw StateError('F10 status title missing');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isDarkMode ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          enabled ? loc.t('settings.auto_f10.enabled') : loc.t('settings.auto_f10.disabled'),
          style: TextStyle(fontSize: 13, color: Colors.grey[600], height: 1.4),
        ),
      ],
    );
  }

  Future<void> _installDependencies() async {
    if (!mounted) return;
    final modManagerService = await ref.read(modManagerServiceProvider.future);
    await modManagerService.installF10Dependencies();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.loc.t('settings.dialogs.dependencies_message')),
        backgroundColor: _sky,
      ),
    );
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
                  _warning(loc),
                  const SizedBox(height: 16),
                  ..._workflow(loc),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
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
    return Text(text, style: const TextStyle(fontWeight: FontWeight.bold));
  }

  /// Grey box with something the user is meant to copy.
  static Widget _codeBox(String text, {double? fontSize, EdgeInsets? margin}) {
    if (text.isEmpty) throw ArgumentError.value(text, 'text', 'must not be empty');
    if (fontSize != null && fontSize <= 0) throw ArgumentError.value(fontSize, 'fontSize');
    return Container(
      padding: const EdgeInsets.all(12),
      margin: margin,
      decoration: BoxDecoration(color: Colors.grey[100], borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(fontFamily: 'monospace', fontSize: fontSize)),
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
      _codeBox(
        loc.t('settings.auto_f10.instructions.step3_code'),
        fontSize: 12,
        margin: const EdgeInsets.only(top: 4, bottom: 8),
      ),
      const SizedBox(height: 16),
      _stepTitle(loc.t('settings.auto_f10.instructions.step4_title')),
      const SizedBox(height: 8),
      _codeBox(loc.t('settings.auto_f10.instructions.step4_code'), fontSize: 11),
    ];
  }

  static Widget _warning(AppLocalizations loc) {
    final title = loc.t('settings.auto_f10.instructions.warning_title');
    if (title.isEmpty) throw StateError('F10 warning missing');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange[200]!),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber, color: Colors.orange[700]),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontWeight: FontWeight.bold, color: Colors.orange[900])),
                const SizedBox(height: 4),
                Text(
                  loc.t('settings.auto_f10.instructions.warning_body'),
                  style: TextStyle(fontSize: 13, color: Colors.orange[900]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static List<Widget> _workflow(AppLocalizations loc) {
    final title = loc.t('settings.auto_f10.instructions.workflow_title');
    if (title.isEmpty) throw StateError('F10 workflow missing');
    return [
      _stepTitle(title),
      const SizedBox(height: 8),
      for (final step in _f10WorkflowSteps) Text(loc.t(step), style: const TextStyle(fontSize: 13)),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.blue[50],
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.blue[200]!),
        ),
        child: Text(
          loc.t('settings.auto_f10.instructions.details_file'),
          style: TextStyle(color: Colors.blue[900], fontSize: 12),
        ),
      ),
    ];
  }
}
