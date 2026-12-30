import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/game_roster.dart';
import '../../utils/state_providers.dart';
import '../components/mod_dialogs.dart';
import 'settings_widgets.dart';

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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FeatureDescription(loc.t('settings.auto_tag.description')),
        const SizedBox(height: 8),
        RequirementRow(loc.t('settings.auto_tag.import_hint')),
        const SizedBox(height: 4),
        RequirementRow(
          loc.t('settings.auto_tag.characters_supported', params: {'count': '$characterCount'}),
        ),
        const SizedBox(height: 4),
        RequirementRow(loc.t('settings.auto_tag.naming_hint')),
        const SizedBox(height: 4),
        RequirementRow(loc.t('settings.auto_tag.example')),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: selected && !_busy ? () => unawaited(_run()) : null,
          child: Text(loc.t('settings.auto_tag.run_action')),
        ),
        const SizedBox(height: 8),
        SettingNote(
          selected
              ? loc.t('settings.auto_tag.note')
              : 'Select ${widget.game.displayName} in the sidebar to tag its mods.',
        ),
      ],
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(hudSnackBar(context, loc.t('settings.auto_tag.no_mods')));
      } else {
        unawaited(_showSummary(loc, autoTags));
      }
    } catch (e) {
      // The progress dialog cannot be dismissed by hand, so leaving it up
      // would lock the whole window.
      if (mounted && dialogShown) Navigator.of(context).pop();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          hudSnackBar(
            context,
            loc.t('settings.auto_tag.error', params: {'message': '$e'}),
            failed: true,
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
      builder: (_) => BusyDialog(title: title, text: loc.t('settings.auto_tag.dialog_message')),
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
        title: Text(loc.t('settings.auto_tag.success_title')),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(summaryText),
              const SizedBox(height: 12),
              TagSummary(
                title: loc.t('settings.auto_tag.list_title'),
                tags: autoTags,
                roster: GameRoster.of(widget.game.type),
              ),
              const SizedBox(height: 12),
              SettingNote(loc.t('settings.auto_tag.success_message')),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(loc.t('settings.auto_tag.ok')),
          ),
        ],
      ),
    );
  }
}
