import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../utils/game_roster.dart';
import '../../utils/state_providers.dart';
import 'settings_widgets.dart';

const Color _violet = Color(0xFF8B5CF6);

/// Tags every untagged mod of [game] with the character its name points to.
///
/// [ApiService.autoTagAllMods] works on the game selected in the sidebar,
/// so the button only runs on that game's page.
class AutoTagSection extends ConsumerStatefulWidget {
  final GameModule game;

  const AutoTagSection({super.key, required this.game});

  @override
  ConsumerState<AutoTagSection> createState() => _AutoTagSectionState();
}

class _AutoTagSectionState extends ConsumerState<AutoTagSection> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final selected = ref.watch(selectedGameProvider) == widget.game.type;
    final characterCount = GameRoster.of(widget.game.type).characterIds.length;
    if (widget.game.displayName.isEmpty) throw StateError('game without a name');

    return FeatureCard(
      children: [
        FeatureHeader(
          icon: Icons.auto_awesome,
          gradient: const [_violet, Color(0xFFA855F7)],
          title: loc.t('settings.auto_tag.title'),
        ),
        const SizedBox(height: 16),
        FeatureDescription(loc.t('settings.auto_tag.description')),
        const SizedBox(height: 16),
        RequirementRow(icon: '✓', text: loc.t('settings.auto_tag.import_hint'), color: Colors.green),
        const SizedBox(height: 8),
        RequirementRow(
          icon: '✓',
          text: loc.t('settings.auto_tag.characters_supported', params: {'count': '$characterCount'}),
          color: Colors.green,
        ),
        const SizedBox(height: 8),
        RequirementRow(icon: '✓', text: loc.t('settings.auto_tag.naming_hint'), color: Colors.blue),
        const SizedBox(height: 16),
        _example(loc),
        const SizedBox(height: 16),
        _runButton(loc, enabled: selected && !_busy),
        if (!selected) ...[
          const SizedBox(height: 8),
          SettingNote('Select ${widget.game.displayName} in the sidebar to tag its mods.'),
        ],
        const SizedBox(height: 8),
        Text(
          loc.t('settings.auto_tag.note'),
          style: TextStyle(fontSize: 12, color: Colors.grey[500], fontStyle: FontStyle.italic),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _example(AppLocalizations loc) {
    final text = loc.t('settings.auto_tag.example');
    if (text.isEmpty) throw StateError('auto-tag example missing');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _violet.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _violet.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.lightbulb_outline, color: _violet, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: TextStyle(fontSize: 13, color: Colors.grey[700]))),
        ],
      ),
    );
  }

  Widget _runButton(AppLocalizations loc, {required bool enabled}) {
    final label = loc.t('settings.auto_tag.run_action');
    if (label.isEmpty) throw StateError('auto-tag action label missing');
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: enabled ? () => unawaited(_run()) : null,
        icon: const Icon(Icons.auto_awesome, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: _violet,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  Future<void> _run() async {
    if (_busy) return;
    if (ref.read(selectedGameProvider) != widget.game.type) return;
    final loc = context.loc;
    setState(() => _busy = true);
    var dialogShown = true;
    unawaited(_showProgress(loc));

    try {
      final autoTags = await ApiService.autoTagAllMods();
      if (mounted && dialogShown) {
        Navigator.of(context).pop();
        dialogShown = false;
      }
      if (!mounted) return;
      if (autoTags.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.t('settings.auto_tag.no_mods')),
            backgroundColor: Colors.orange,
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        unawaited(_showSummary(loc, autoTags));
      }
    } catch (e) {
      // The progress dialog cannot be dismissed by hand, so leaving it up
      // would lock the whole window.
      if (mounted && dialogShown) Navigator.of(context).pop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.t('settings.auto_tag.error', params: {'message': '$e'})),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showProgress(AppLocalizations loc) {
    if (!mounted) return Future<void>.value();
    final title = loc.t('settings.auto_tag.dialog_title');
    if (title.isEmpty) throw StateError('auto-tag dialog title missing');
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 50,
                height: 50,
                child: CircularProgressIndicator(
                  strokeWidth: 4,
                  valueColor: AlwaysStoppedAnimation<Color>(_violet),
                ),
              ),
              const SizedBox(height: 24),
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Text(
                loc.t('settings.auto_tag.dialog_message'),
                style: TextStyle(fontSize: 13, color: Colors.grey[600]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSummary(AppLocalizations loc, Map<String, String> autoTags) {
    if (autoTags.isEmpty) throw ArgumentError.value(autoTags, 'autoTags', 'must not be empty');
    if (!mounted) return Future<void>.value();
    final tagLabel = autoTags.length == 1
        ? loc.t('settings.auto_tag.tag_single')
        : loc.t('settings.auto_tag.tag_plural');
    final summaryText = loc.t(
      'settings.auto_tag.summary',
      params: {'count': '${autoTags.length}', 'plural': tagLabel},
    );

    return showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.auto_awesome, color: _violet, size: 28),
            const SizedBox(width: 8),
            Text(loc.t('settings.auto_tag.success_title')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(summaryText, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            _tagList(loc, autoTags),
            const SizedBox(height: 12),
            Text(
              loc.t('settings.auto_tag.success_message'),
              style: TextStyle(fontSize: 13, color: Colors.grey[600]),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            style: FilledButton.styleFrom(backgroundColor: _violet),
            child: Text(loc.t('settings.auto_tag.ok')),
          ),
        ],
      ),
    );
  }

  /// The first five tags handed out, and how many more there were.
  Widget _tagList(AppLocalizations loc, Map<String, String> autoTags) {
    if (autoTags.isEmpty) throw ArgumentError.value(autoTags, 'autoTags', 'must not be empty');
    final roster = GameRoster.of(widget.game.type);
    final title = loc.t('settings.auto_tag.list_title');
    if (title.isEmpty) throw StateError('auto-tag list title missing');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _violet.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _violet.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.label, color: _violet, size: 18),
              const SizedBox(width: 6),
              Text(
                title,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _violet),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final entry in autoTags.entries.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '• ${entry.key} → ${roster.displayNameOf(entry.value)}',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          if (autoTags.length > 5)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                loc.t('mods.import.auto_tag_and_more', params: {'count': '${autoTags.length - 5}'}),
                style: TextStyle(fontSize: 11, color: Colors.grey[600]),
              ),
            ),
        ],
      ),
    );
  }
}
