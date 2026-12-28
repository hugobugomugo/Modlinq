import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_module.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';

/// Most characters a piece of settings copy may hold.
const int _maxCopy = 2000;

void _checkCopy(String text, String name) {
  if (text.trim().isEmpty) throw ArgumentError.value(text, name, 'must not be empty');
  if (text.length > _maxCopy) throw ArgumentError.value(text.length, name, 'too long');
}

/// One page of settings: heading and content, scrolling as a whole.
class SettingsPageFrame extends StatelessWidget {
  /// Wider than this, a control ends up too far from its label.
  static const double _maxWidth = 760;

  final String title;

  /// Text that belongs to the heading and stands right under it.
  final String? lead;
  final Widget child;

  const SettingsPageFrame({super.key, required this.title, this.lead, required this.child});

  @override
  Widget build(BuildContext context) {
    _checkCopy(title, 'title');
    final lead = this.lead;
    if (lead != null) _checkCopy(lead, 'lead');
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: HudText.heading.copyWith(color: HudColors.of(context).strong),
                ),
              ),
              if (lead != null) ...[
                const SizedBox(height: 4),
                Align(alignment: Alignment.topLeft, child: SettingNote(lead)),
              ],
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

/// Heading above a group of settings.
class SettingsSectionTitle extends StatelessWidget {
  final String title;

  const SettingsSectionTitle(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(title, 'title');
    if (title.contains('\n')) throw ArgumentError.value(title, 'title', 'one line only');
    return Semantics(header: true, child: HudLabel(title));
  }
}

/// Small explanation under a setting.
class SettingNote extends StatelessWidget {
  final String text;

  const SettingNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('note built without a context');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Text(text, style: HudText.small.copyWith(color: HudColors.of(context).muted)),
    );
  }
}

/// A labelled row with a control at its end, such as a switch.
class SettingRow extends StatelessWidget {
  final String label;
  final Widget trailing;

  const SettingRow({super.key, required this.label, required this.trailing});

  @override
  Widget build(BuildContext context) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    return HudBox(
      padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            Expanded(child: Text(label, style: HudText.body)),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Framed block for one feature: description and actions.
class FeatureCard extends StatelessWidget {
  final List<Widget> children;

  const FeatureCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) throw ArgumentError.value(children, 'children', 'must not be empty');
    if (children.length > 64) throw ArgumentError.value(children.length, 'children', 'too many');
    return SizedBox(
      width: double.infinity,
      child: HudBox(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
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
    return Text(text, style: HudText.body);
  }
}

/// One line of a list of things a feature does or needs.
class RequirementRow extends StatelessWidget {
  final String text;

  const RequirementRow(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('requirement built without a context');
    final colors = HudColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 10, 0),
          child: SizedBox.square(dimension: 4, child: ColoredBox(color: colors.accent)),
        ),
        Expanded(child: Text(text, style: HudText.small.copyWith(color: colors.muted))),
      ],
    );
  }
}

/// The Save button under a page's paths.
class SettingsSaveButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;

  const SettingsSaveButton({super.key, required this.onPressed, required this.label});

  @override
  Widget build(BuildContext context) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    return FilledButton(onPressed: onPressed, child: Text(label));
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
  messenger.showSnackBar(hudSnackBar(context, context.loc.t('settings.save_success')));
}

/// A red note for a setting that could not be saved.
void showSettingsError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.showSnackBar(
    hudSnackBar(
      context,
      context.loc.t('settings.errors.generic', params: {'message': '$error'}),
      failed: true,
    ),
  );
}

/// What the XXMI games' Save does to the folders.
class SymlinkInfo extends StatelessWidget {
  const SymlinkInfo({super.key});

  @override
  Widget build(BuildContext context) {
    final text = context.loc.t('settings.info.symlinks');
    if (text.isEmpty) throw StateError('symlink note missing from the translations');
    return SettingNote(text);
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
          trailing: HudSwitch(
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
          trailing: HudSwitch(
            value: value ?? true,
            onChanged: usable ? (next) => unawaited(_set(next)) : null,
          ),
        ),
        if (global == false) ...[const SizedBox(height: 8), const SettingNote('Turned off in General')],
      ],
    );
  }
}
