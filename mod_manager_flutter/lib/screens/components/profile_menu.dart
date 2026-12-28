import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/mod_profiles.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_widgets.dart';

enum ProfileAction { select, create, delete }

typedef ProfileChoice = ({ProfileAction action, String name});

/// Shows the profile in use and opens the list of all of them.
class ProfileMenuButton extends StatelessWidget {
  final ModProfiles profiles;
  final ValueChanged<ProfileChoice> onChoice;

  const ProfileMenuButton({
    super.key,
    required this.profiles,
    required this.onChoice,
  });

  /// A longer name is cut off, so the other actions keep their place.
  static const double _widestName = 180;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = HudColors.of(context);
    final name = profiles.current;
    return Tooltip(
      message: profiles.switching
          ? loc.t('mods.profiles.unfinished', params: {'name': name})
          : loc.t('mods.profiles.tooltip'),
      child: OutlinedButton(
        onPressed: () => unawaited(_open(context)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (profiles.switching) ...[
              Icon(Icons.warning_sharp, size: 14, color: colors.warning),
              const SizedBox(width: 6),
            ],
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _widestName),
              child: Text(
                loc.t('mods.profiles.current', params: {'name': name}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down_sharp, size: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    final loc = context.loc;
    final current = profiles.current;
    final choice = await showHudMenu<ProfileChoice>(
      context,
      items: [
        for (final name in profiles.names)
          hudMenuItem(
            (action: ProfileAction.select, name: name),
            name,
            checked: name == current,
          ),
        const PopupMenuDivider(height: 10),
        hudMenuItem(
          (action: ProfileAction.create, name: current),
          loc.t('mods.profiles.create'),
        ),
        hudMenuItem(
          (action: ProfileAction.delete, name: current),
          loc.t('mods.profiles.delete', params: {'name': current}),
          enabled: profiles.names.length > 1,
          danger: profiles.names.length > 1,
        ),
      ],
    );
    if (choice != null) onChoice(choice);
  }
}

/// Asks for the name of a new profile. Pops with the name, or null.
class NewProfileDialog extends StatefulWidget {
  final ModProfiles profiles;

  const NewProfileDialog({super.key, required this.profiles});

  @override
  State<NewProfileDialog> createState() => _NewProfileDialogState();
}

class _NewProfileDialogState extends State<NewProfileDialog> {
  final TextEditingController _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final problem = widget.profiles.problemWith(_name.text);
    if (problem != null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.of(context).pop(_name.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return AlertDialog(
      title: Text(loc.t('mods.profiles.create')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            loc.t(
              'mods.profiles.create_hint',
              params: {'name': widget.profiles.current},
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: ModProfiles.maxNameLength,
            decoration: InputDecoration(
              labelText: loc.t('mods.profiles.name'),
              errorText: _problem,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(loc.t('mods.profiles.create_button')),
        ),
      ],
    );
  }
}
