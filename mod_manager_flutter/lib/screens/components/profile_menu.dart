import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/mod_profiles.dart';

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

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = Theme.of(context).colorScheme;
    final name = profiles.current;
    return PopupMenuButton<ProfileChoice>(
      tooltip: profiles.switching
          ? loc.t('mods.profiles.unfinished', params: {'name': name})
          : loc.t('mods.profiles.tooltip'),
      position: PopupMenuPosition.under,
      onSelected: onChoice,
      itemBuilder: _items,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: colors.onSurface.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (profiles.switching)
              Icon(Icons.warning_amber, size: 18, color: colors.error)
            else
              const Icon(Icons.bookmarks_outlined, size: 18),
            const SizedBox(width: 8),
            Flexible(child: Text(name, overflow: TextOverflow.ellipsis)),
            const Icon(Icons.arrow_drop_down, size: 20),
          ],
        ),
      ),
    );
  }

  List<PopupMenuEntry<ProfileChoice>> _items(BuildContext context) {
    final loc = context.loc;
    final current = profiles.current;
    return [
      for (final name in profiles.names)
        CheckedPopupMenuItem(
          value: (action: ProfileAction.select, name: name),
          checked: name == current,
          child: Text(name, overflow: TextOverflow.ellipsis),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: (action: ProfileAction.create, name: current),
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.add),
          title: Text(loc.t('mods.profiles.create')),
        ),
      ),
      PopupMenuItem(
        enabled: profiles.names.length > 1,
        value: (action: ProfileAction.delete, name: current),
        child: ListTile(
          enabled: profiles.names.length > 1,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_outline),
          title: Text(
            loc.t('mods.profiles.delete', params: {'name': current}),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    ];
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
