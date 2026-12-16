import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../utils/state_providers.dart';

/// Most characters a piece of settings copy may hold.
const int _maxCopy = 2000;

void _checkCopy(String text, String name) {
  if (text.trim().isEmpty) throw ArgumentError.value(text, name, 'must not be empty');
  if (text.length > _maxCopy) throw ArgumentError.value(text.length, name, 'too long');
}

/// Heading above a group of settings.
class SettingsSectionTitle extends StatelessWidget {
  final String title;

  const SettingsSectionTitle(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(title, 'title');
    if (title.contains('\n')) throw ArgumentError.value(title, 'title', 'one line only');
    return Text(
      title,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 0.5),
    );
  }
}

/// Small grey explanation under a setting.
class SettingNote extends StatelessWidget {
  final String text;

  const SettingNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('note built without a context');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4)),
    );
  }
}

/// A labelled row with a control at its end, such as a switch.
class SettingRow extends ConsumerWidget {
  final String label;
  final Widget trailing;

  const SettingRow({super.key, required this.label, required this.trailing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          trailing,
        ],
      ),
    );
  }
}

/// Framed block for one feature: header, description and actions.
class FeatureCard extends ConsumerWidget {
  final List<Widget> children;

  const FeatureCard({super.key, required this.children});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (children.isEmpty) throw ArgumentError.value(children, 'children', 'must not be empty');
    if (children.length > 64) throw ArgumentError.value(children.length, 'children', 'too many');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode ? Colors.grey[850] : Colors.grey[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDarkMode ? Colors.grey[700]! : Colors.grey[200]!),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}

/// Icon tile and title at the top of a [FeatureCard].
class FeatureHeader extends ConsumerWidget {
  final IconData icon;
  final List<Color> gradient;
  final String title;

  const FeatureHeader({super.key, required this.icon, required this.gradient, required this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _checkCopy(title, 'title');
    if (gradient.length < 2) throw ArgumentError.value(gradient, 'gradient', 'needs two colors');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: gradient),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 12),
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isDarkMode ? Colors.white : Colors.black87,
          ),
        ),
      ],
    );
  }
}

/// Body text of a [FeatureCard].
class FeatureDescription extends StatelessWidget {
  final String text;

  const FeatureDescription(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('description built without a context');
    return Text(text, style: TextStyle(fontSize: 14, color: Colors.grey[600], height: 1.5));
  }
}

/// One line of a requirements list: a status glyph and what it means.
class RequirementRow extends StatelessWidget {
  final String icon;
  final String text;
  final Color color;

  const RequirementRow({super.key, required this.icon, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    _checkCopy(icon, 'icon');
    _checkCopy(text, 'text');
    return Row(
      children: [
        Container(
          width: 20,
          alignment: Alignment.center,
          child: Text(
            icon,
            style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13, color: Colors.grey[600])),
        ),
      ],
    );
  }
}

/// The full-width Save button under a page's paths.
class SettingsSaveButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;

  const SettingsSaveButton({super.key, required this.onPressed, required this.label});

  @override
  Widget build(BuildContext context) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.save_outlined, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF0EA5E9),
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}

/// Asks for a folder. Null when the user closed the picker.
Future<String?> pickFolder() async {
  final picked = await FilePicker.getDirectoryPath();
  if (picked == null) return null;
  return picked.trim().isEmpty ? null : picked;
}

/// The floating "saved" note a page shows after Save.
void showSettingsSaved(BuildContext context) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(context.loc.t('settings.save_success')),
      behavior: SnackBarBehavior.floating,
      width: 200,
    ),
  );
}

/// A red note for a setting that could not be saved.
void showSettingsError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(context.loc.t('settings.errors.generic', params: {'message': '$error'})),
      backgroundColor: Colors.red,
    ),
  );
}

/// What the XXMI games' Save does to the folders, in a blue info box.
class SymlinkInfo extends StatelessWidget {
  const SymlinkInfo({super.key});

  @override
  Widget build(BuildContext context) {
    final text = context.loc.t('settings.info.symlinks');
    if (text.isEmpty) throw StateError('symlink note missing from the translations');
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0EA5E9).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF0EA5E9).withValues(alpha: 0.1)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 20, color: Color(0xFF0EA5E9)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: Colors.grey[600])),
          ),
        ],
      ),
    );
  }
}

const String _persistLabel = 'Persist settings across skin swaps';

/// The General switch: whether 3DMigoto mod state survives a skin swap in
/// any game. Each XXMI game also has its own toggle under it.
class PersistModSettingsRow extends ConsumerWidget {
  const PersistModSettingsRow({super.key});

  Future<void> _set(BuildContext context, WidgetRef ref, bool value) async {
    if (!context.mounted) return;
    final saved = await ref.read(persistModSettingsProvider.notifier).set(value);
    if (saved || !context.mounted) return;
    showSettingsError(context, StateError('could not save $_persistLabel'));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(persistModSettingsProvider).value;
    if (_persistLabel.isEmpty) throw StateError('persist row without a label');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingRow(
          label: _persistLabel,
          trailing: Switch(
            value: value ?? true,
            onChanged: value == null ? null : (next) => _set(context, ref, next),
          ),
        ),
        const SizedBox(height: 8),
        const SettingNote(
          'When enabled (default), in-game settings changed via keybinds are saved by 3DMigoto and restored when you switch back to a mod. Disable to always reset to defaults on deactivation.',
        ),
      ],
    );
  }
}

/// One game's own persist toggle. It only counts while the General switch
/// is on, so it is disabled, with a note, while that is off.
class GamePersistModSettingsRow extends ConsumerStatefulWidget {
  final GameModule game;

  const GamePersistModSettingsRow({super.key, required this.game});

  @override
  ConsumerState<GamePersistModSettingsRow> createState() => _GamePersistModSettingsRowState();
}

class _GamePersistModSettingsRowState extends ConsumerState<GamePersistModSettingsRow> {
  bool? _value;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (widget.game.key.isEmpty) throw StateError('game without a key');
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    setState(() => _value = config.persistModSettingsOf(widget.game.key));
  }

  Future<void> _set(bool value) async {
    final before = _value;
    if (before == null) return;
    setState(() => _value = value);
    final config = await ref.read(configServiceProvider.future);
    final saved = await config.setPersistModSettingsOf(widget.game.key, value);
    if (saved || !mounted) return;
    setState(() => _value = before);
    showSettingsError(context, StateError('could not save $_persistLabel'));
  }

  @override
  Widget build(BuildContext context) {
    final global = ref.watch(persistModSettingsProvider).value;
    final value = _value;
    final usable = global == true && value != null;
    if (widget.game.key.isEmpty) throw StateError('game without a key');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingRow(
          label: _persistLabel,
          trailing: Switch(
            value: value ?? true,
            onChanged: usable ? (next) => unawaited(_set(next)) : null,
          ),
        ),
        if (global == false) ...[const SizedBox(height: 8), const SettingNote('Turned off in General')],
      ],
    );
  }
}
