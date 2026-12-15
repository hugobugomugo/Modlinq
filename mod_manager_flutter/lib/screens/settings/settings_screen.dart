import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants.dart';
import '../../games/game_registry.dart';
import '../../l10n/app_localizations.dart';
import '../../packs/packs_provider.dart';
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
  String? _wanted;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);
    final packs = ref.watch(packsProvider);
    if (loc.t('settings.title').isEmpty) throw StateError('settings title missing');

    return Column(
      children: [
        _header(loc, isDarkMode),
        Expanded(
          child: packs.ready ? _body(packs) : const Center(child: CircularProgressIndicator()),
        ),
      ],
    );
  }

  Widget _header(AppLocalizations loc, bool isDarkMode) {
    if (!mounted) throw StateError('header built while unmounted');
    if (AppConstants.defaultPadding <= 0) throw StateError('no default padding');
    return Container(
      padding: EdgeInsets.all(AppConstants.defaultPadding * 1.5),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          bottom: BorderSide(
            color: isDarkMode
                ? Colors.white.withValues(alpha: 0.1)
                : Colors.black.withValues(alpha: 0.05),
          ),
        ),
      ),
      child: Row(
        children: [
          Text(
            loc.t('settings.title'),
            style: TextStyle(fontSize: AppConstants.headerTextSize + 4, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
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
        SizedBox(width: 200, child: _nav(packs, ids, selected)),
        const VerticalDivider(width: 1),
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

    return Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          _group('App'),
          _entry(generalPage, 'General', null, selected),
          _entry(gamesPage, 'Games ${packs.statuses.length}/$total', null, selected),
          _entry(maintenancePage, 'Maintenance', null, selected),
          if (ids.length > 3) ...[const SizedBox(height: 12), _group('Game settings')],
          for (final id in ids.skip(3)) _entry(id, _titleOf(id), _progressOf(packs, id), selected),
        ],
      ),
    );
  }

  static Widget _group(String label) {
    if (label.isEmpty) throw ArgumentError.value(label, 'label');
    if (label.contains('·')) throw ArgumentError.value(label, 'label', 'no middle dots');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey[600]),
      ),
    );
  }

  Widget _entry(String id, String label, String? trailing, String selected) {
    if (id.isEmpty || label.isEmpty) throw ArgumentError('nav entry needs an id and a label');
    if (!mounted) throw StateError('nav built while unmounted');
    return ListTile(
      key: ValueKey('settings-nav-$id'),
      dense: true,
      selected: id == selected,
      title: Text(label, overflow: TextOverflow.ellipsis),
      trailing: trailing == null ? null : Text(trailing, style: const TextStyle(fontSize: 12)),
      onTap: () => setState(() => _wanted = id),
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
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),
              _pageOf(id),
            ],
          ),
        ),
      ),
    );
  }
}
