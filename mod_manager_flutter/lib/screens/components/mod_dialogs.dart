import 'dart:io';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../models/keybind_info.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/dialog_close.dart';
import '../../utils/game_roster.dart';
import '../../utils/mod_categories.dart';
import '../settings/settings_widgets.dart';
import 'mod_cover_image.dart';

/// Asks one question. True only when the user picked [action].
///
/// Without [cancel] the dialog is a notice with a single button.
Future<bool> askUser(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String? cancel,
  bool danger = false,
}) async {
  if (title.isEmpty || text.isEmpty) {
    throw ArgumentError('a question needs a title and a text');
  }
  if (action.isEmpty) throw ArgumentError.value(action, 'action');
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) {
      void yes() => Navigator.of(context).pop(true);
      return AlertDialog(
        title: Text(title),
        content: SizedBox(width: 420, child: Text(text)),
        actions: [
          if (cancel != null)
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(cancel),
            ),
          if (danger)
            OutlinedButton(
              style: hudDangerButton(context),
              onPressed: yes,
              child: Text(action),
            )
          else
            FilledButton(onPressed: yes, child: Text(action)),
        ],
      );
    },
  );
  return answer ?? false;
}

/// Covers the window while something runs that must not be interrupted. The
/// caller closes it.
class BusyDialog extends StatelessWidget {
  final String title;
  final String? text;

  const BusyDialog({super.key, required this.title, this.text});

  @override
  Widget build(BuildContext context) {
    if (title.isEmpty) throw ArgumentError.value(title, 'title');
    final text = this.text;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (text != null) ...[Text(text), const SizedBox(height: 12)],
              const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first five mods that got a character on their own, and how many more
/// there were.
class TagSummary extends StatelessWidget {
  static const int _shown = 5;

  final String title;

  /// Mod name to character id.
  final Map<String, String> tags;
  final GameRoster roster;

  const TagSummary({
    super.key,
    required this.title,
    required this.tags,
    required this.roster,
  });

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) throw ArgumentError.value(tags, 'tags');
    final rest = tags.length - _shown;
    return FeatureCard(
      children: [
        HudLabel(title),
        const SizedBox(height: 6),
        for (final tag in tags.entries.take(_shown))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              spacing: 12,
              children: [
                Expanded(child: Text(tag.key, overflow: TextOverflow.ellipsis)),
                Text(roster.displayNameOf(tag.value), style: HudText.title),
              ],
            ),
          ),
        if (rest > 0) ...[
          const SizedBox(height: 4),
          SettingNote(
            context.loc.t(
              'mods.import.auto_tag_and_more',
              params: {'count': '$rest'},
            ),
          ),
        ],
      ],
    );
  }
}

/// Names every file that was dropped but cannot be unpacked.
class UnsupportedFilesDialog extends StatelessWidget {
  final List<String> names;

  /// The formats that do work on this machine.
  final String formats;

  const UnsupportedFilesDialog({
    super.key,
    required this.names,
    required this.formats,
  });

  @override
  Widget build(BuildContext context) {
    if (names.isEmpty) throw ArgumentError.value(names, 'names');
    final loc = context.loc;
    return AlertDialog(
      title: Text(loc.t('mods.dialog.unsupported_title')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.t('mods.dialog.unsupported_body')),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final name in names) Text(name, style: HudText.mono),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SettingNote(
              loc.t(
                'mods.dialog.unsupported_formats',
                params: {'formats': formats},
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.got_it')),
        ),
      ],
    );
  }
}

/// Asks where new mods come from. Pops `folder` or `archive`.
class AddModsDialog extends StatelessWidget {
  const AddModsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    if (!context.mounted) throw StateError('dialog built while unmounted');
    return AlertDialog(
      title: Text(loc.t('mods.dialog.add_mods_title')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.t('mods.dialog.add_mods_description')),
            const SizedBox(height: 8),
            SettingNote(loc.t('mods.dialog.hint')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.cancel')),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop('archive'),
          child: Text(loc.t('mods.add.archive')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop('folder'),
          child: Text(loc.t('mods.add.folder')),
        ),
      ],
    );
  }
}

/// How many mods an import added and which got a character on their own.
class ImportedDialog extends StatelessWidget {
  final int count;
  final Map<String, String> autoTags;
  final GameRoster roster;

  const ImportedDialog({
    super.key,
    required this.count,
    required this.autoTags,
    required this.roster,
  });

  @override
  Widget build(BuildContext context) {
    if (count < 1) throw ArgumentError.value(count, 'count');
    final loc = context.loc;
    final added = count == 1
        ? 'mods.import.success_single'
        : 'mods.import.success_plural';
    return AlertDialog(
      title: Text(loc.t('mods.snackbar.import_success_title')),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.t(added, params: {'count': '$count'})),
            if (autoTags.isNotEmpty) ...[
              const SizedBox(height: 12),
              TagSummary(
                title: loc.t('mods.dialog.import_auto_tags'),
                tags: autoTags,
                roster: roster,
              ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.great')),
        ),
      ],
    );
  }
}

/// Asks whether hiding a mod also takes it out of the game. Null when
/// cancelled.
class HideModDialog extends StatelessWidget {
  final String modName;

  const HideModDialog({super.key, required this.modName});

  @override
  Widget build(BuildContext context) {
    if (modName.isEmpty) throw ArgumentError.value(modName, 'modName');
    if (!context.mounted) throw StateError('dialog built while unmounted');
    return AlertDialog(
      title: Text('Hide "$modName"'),
      content: const SizedBox(
        width: 420,
        child: Text(
          'The mod disappears from the grid. Its files in the game are left '
          'alone unless you also uninstall it. Both can be undone in '
          'settings.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Hide and uninstall'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Hide only'),
        ),
      ],
    );
  }
}

/// Asks for the new name of a mod.
class RenameModDialog extends StatefulWidget {
  final String modName;

  const RenameModDialog({super.key, required this.modName});

  @override
  State<RenameModDialog> createState() => _RenameModDialogState();
}

class _RenameModDialogState extends State<RenameModDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.modName,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_name.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename mod'),
      content: SizedBox(
        width: 360,
        child: HudField(
          label: 'New name',
          controller: _name,
          autofocus: true,
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Rename')),
      ],
    );
  }
}

/// Picks the character a mod belongs to. Pops the character's id.
class EditTagDialog extends StatefulWidget {
  final String modName;
  final String characterId;
  final GameRoster roster;

  const EditTagDialog({
    super.key,
    required this.modName,
    required this.characterId,
    required this.roster,
  });

  @override
  State<EditTagDialog> createState() => _EditTagDialogState();
}

class _EditTagDialogState extends State<EditTagDialog> {
  late String _picked = widget.characterId;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final colors = HudColors.of(context);
    final options = widget.roster.assignableIds;
    if (options.isEmpty) throw StateError('nothing to assign a mod to');
    return AlertDialog(
      title: Text(loc.t('mods.dialog.edit_title')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.modName, style: HudText.title),
            const SizedBox(height: 12),
            Text(
              loc.t('mods.dialog.character_tag'),
              style: HudText.small.copyWith(color: colors.muted),
            ),
            const SizedBox(height: 4),
            DropdownButtonFormField<String>(
              initialValue: options.contains(_picked) ? _picked : options.first,
              elevation: 0,
              borderRadius: BorderRadius.zero,
              dropdownColor: colors.raised,
              icon: const Icon(Icons.expand_more_sharp, size: 16),
              style: HudText.body.copyWith(color: colors.text),
              items: [for (final id in options) _option(loc, id)],
              onChanged: (id) => _picked = id ?? _picked,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(loc.t('mods.dialog.cancel')),
        ),
        FilledButton(onPressed: _save, child: Text(loc.t('mods.dialog.save'))),
      ],
    );
  }

  void _save() {
    final _ = closeIfCurrent(
      Navigator.of(context),
      ModalRoute.of(context),
      _picked,
    );
  }

  DropdownMenuItem<String> _option(AppLocalizations loc, String id) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id');
    final roster = widget.roster;
    final fallback = ModCategories.isSpecial(id)
        ? Icons.folder_sharp
        : Icons.person_sharp;
    return DropdownMenuItem(
      value: id,
      child: Row(
        spacing: 8,
        children: [
          SizedBox.square(
            dimension: 24,
            child: ModCoverImage.file(
              File(roster.iconPathFor(id)),
              errorBuilder: (_, _, _) => Icon(fallback, size: 16),
            ),
          ),
          Text(
            roster.labelFor(
              id,
              miscLabel: loc.t('mods.categories.misc'),
              unknownLabel: loc.t('mods.categories.unknown'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Every keybind of a mod. Pops the one the user wants to edit.
class KeybindsDialog extends StatelessWidget {
  final String modName;
  final List<KeybindInfo> keybinds;

  const KeybindsDialog({
    super.key,
    required this.modName,
    required this.keybinds,
  });

  @override
  Widget build(BuildContext context) {
    if (keybinds.isEmpty) throw ArgumentError.value(keybinds, 'keybinds');
    return AlertDialog(
      title: Text('Keybinds: $modName'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final bind in keybinds) _button(context, bind)],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static Widget _button(BuildContext context, KeybindInfo bind) {
    final key = bind.keyValue ?? '';
    if (key.isEmpty) throw ArgumentError.value(bind, 'bind', 'has no key');
    return Tooltip(
      message: 'Edit',
      child: OutlinedButton(
        onPressed: () => Navigator.of(context).pop(bind),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            Flexible(
              child: Text(bind.displayName, overflow: TextOverflow.ellipsis),
            ),
            Text(
              key,
              style: HudText.mono.copyWith(color: HudColors.of(context).accent),
            ),
          ],
        ),
      ),
    );
  }
}

/// Edits the values of one keybind. Pops every value that is not empty.
class EditKeybindDialog extends StatefulWidget {
  final KeybindInfo keybind;

  const EditKeybindDialog({super.key, required this.keybind});

  @override
  State<EditKeybindDialog> createState() => _EditKeybindDialogState();
}

class _EditKeybindDialogState extends State<EditKeybindDialog> {
  late final Map<String, TextEditingController> _values = {
    for (final entry in widget.keybind.keys.entries)
      entry.key: TextEditingController(text: entry.value),
  };

  @override
  void dispose() {
    for (final value in _values.values) {
      value.dispose();
    }
    super.dispose();
  }

  void _save() {
    final edited = {
      for (final entry in _values.entries)
        if (entry.value.text.trim().isNotEmpty)
          entry.key: entry.value.text.trim(),
    };
    final _ = closeIfCurrent(
      Navigator.of(context),
      ModalRoute.of(context),
      edited,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit keybind: ${widget.keybind.displayName}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              const SettingNote(
                r'For cycle variables (e.g. $swapvar = 0, 1, 2), move your '
                'preferred default to the first position to keep that variant '
                'across reloads.',
              ),
              for (final entry in _values.entries)
                _field(entry.key, entry.value),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  static Widget _field(String name, TextEditingController value) {
    if (name.isEmpty) throw ArgumentError.value(name, 'name');
    final isKey = name.toLowerCase() == 'key';
    return HudField(
      label: name,
      controller: value,
      autofocus: isKey,
      hint: isKey ? 'e.g. VK_F1, CTRL VK_A' : null,
    );
  }
}
