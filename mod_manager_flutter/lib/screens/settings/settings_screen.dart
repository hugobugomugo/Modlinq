import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../games/game_registry.dart';
import '../../l10n/app_localizations.dart';
import '../../packs/packs_provider.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';
import 'games_page.dart';
import 'general_page.dart';
import 'maintenance_page.dart';
import 'settings_pages.dart';

/// One settings screen: a left column of pages and the open page beside it.
///
/// Every page stays mounted in an [IndexedStack], so an unsaved path typed
/// on one page is still there after a look at another, the way it survived
/// scrolling when settings were one long list.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// Wider than this, a control ends up too far from its label.
  static const double _pageWidth = 760;

  String? _wanted;

  @override
  Widget build(BuildContext context) {
    final packs = ref.watch(packsProvider);
    return packs.ready ? _body(packs) : HudLoading(context.loc.t('settings.loading'));
  }

  Widget _body(PacksState packs) {
    final ids = settingsPageIds(packs);
    final wanted = _wanted ?? initialSettingsPage(packs, ref.read(selectedGameProvider));
    final selected = visibleSettingsPage(wanted, ids);
    final index = ids.indexOf(selected);
    if (index < 0) throw StateError('page $selected is not listed');
    // A page that went away is replaced for good, so re-adding the game
    // does not jump back to it.
    _wanted = selected;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 180, child: _nav(packs, ids, selected)),
        const VerticalDivider(),
        Expanded(
          child: IndexedStack(
            index: index,
            children: [for (final id in ids) _pageSlot(id, visible: id == selected)],
          ),
        ),
      ],
    );
  }

  Widget _nav(PacksState packs, List<String> ids, String selected) {
    if (ids.length < 3) throw StateError('app pages missing');
    final total = GameRegistry.modules.length;
    if (packs.statuses.length > total) throw StateError('unknown games installed');

    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 12),
      children: [
        _group('App'),
        _entry(generalPage, selected),
        _entry(gamesPage, selected, state: '${packs.statuses.length}/$total'),
        _entry(maintenancePage, selected),
        if (ids.length > 3) _group('Game settings'),
        for (final id in ids.skip(3))
          _entry(id, selected, state: _progressOf(packs, id), dimmed: _progressOf(packs, id) != null),
      ],
    );
  }

  static Widget _group(String label) {
    if (label.isEmpty) throw ArgumentError.value(label, 'label');
    if (label.contains('·')) throw ArgumentError.value(label, 'label', 'no middle dots');
    return Padding(padding: const EdgeInsets.fromLTRB(10, 14, 10, 6), child: HudLabel(label));
  }

  Widget _entry(String id, String selected, {String? state, bool dimmed = false}) {
    if (id.isEmpty) throw ArgumentError('nav entry needs an id');
    if (!mounted) throw StateError('nav built while unmounted');
    return HudNavEntry(
      key: ValueKey('settings-nav-$id'),
      label: _titleOf(id),
      state: state == null ? null : Text(state),
      selected: id == selected,
      dimmed: dimmed,
      onPressed: () => setState(() => _wanted = id),
    );
  }

  /// Download progress of a game whose pack is being fetched.
  static String? _progressOf(PacksState packs, String id) {
    final job = packs.jobs[id];
    if (job == null || !job.running) return null;
    if (job.progress < 0 || job.progress > 1) throw StateError('progress out of range');
    return '${(job.progress * 100).round()}%';
  }

  static String _titleOf(String id) {
    if (id == generalPage) return 'General';
    if (id == gamesPage) return 'Games';
    if (id == maintenancePage) return 'Maintenance';
    final module = GameRegistry.byKey(id);
    if (module == null) throw StateError('no game $id');
    return module.displayName;
  }

  static Widget _pageOf(String id) {
    if (id == generalPage) return const GeneralSettingsPage();
    if (id == gamesPage) return const GamesSettingsPage();
    if (id == maintenancePage) return const MaintenanceSettingsPage();
    final module = GameRegistry.byKey(id);
    if (module == null) throw StateError('no settings page for $id');
    return module.buildSettingsPage();
  }

  Widget _pageSlot(String id, {required bool visible}) {
    final title = _titleOf(id);
    if (title.isEmpty) throw StateError('page $id has no title');
    return KeyedSubtree(
      key: ValueKey('settings-page-$id'),
      child: ExcludeFocus(
        excluding: !visible,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _pageWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: HudText.heading.copyWith(color: HudColors.of(context).strong),
                  ),
                  // The games page opens with a lead that belongs to the heading.
                  SizedBox(height: id == gamesPage ? 4 : 14),
                  _pageOf(id),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
