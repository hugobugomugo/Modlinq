import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:modlinq/packs/packs_provider.dart';
import 'package:modlinq/screens/settings/settings_screen.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Fixed pack state the test can swap, with no real pack work behind it.
class _FakePacks extends PacksNotifier {
  final PacksState initial;

  _FakePacks(this.initial);

  @override
  PacksState build() => initial;

  void replace(PacksState next) => state = next;

  @override
  Future<void> refresh() async {}
}

/// Every control each page must hold, so a dropped one fails here.
final Map<String, List<String>> _inventory = {
  'general': ['language', 'dark_mode', 'persist_mod_settings', 'test_channel', 'update_check'],
  'games': ['games_panel'],
  'maintenance': [
    'check_files',
    'reinstall_broken',
    'copy_log',
    'open_log_folder',
    'export_report',
    'write_test_entry',
    'uninstall',
    if (Platform.isWindows) 'defender',
  ],
  'zzz': [
    'path-mods_path',
    'path-save_mods_path',
    'detect',
    'save',
    'symlink_info',
    'persist_mod_settings_zzz',
    'auto_tag',
    'auto_f10',
    'f10_install_dependencies',
    'f10_instructions',
    'hidden_mods',
  ],
  'ww': [
    'path-mods_path_ww',
    'path-save_mods_path_ww',
    'detect',
    'save',
    'symlink_info',
    'persist_mod_settings_ww',
    'auto_tag',
    'hidden_mods',
  ],
  'nte': [
    'path-library_path_nte',
    'path-game_path_nte',
    'detect',
    'save',
    'auto_tag',
    'nte_loader',
    'hidden_mods',
  ],
  'deadlock': [
    'path-library_path_deadlock',
    'path-game_path_deadlock',
    'detect',
    'save',
    'deadlock_repair_gameinfo',
    'hidden_mods',
  ],
  'sp': ['path-library_path_sp', 'path-game_path_sp', 'detect', 'save', 'hidden_mods'],
};

const List<String> _pathKeys = [
  'mods_path',
  'save_mods_path',
  'mods_path_ww',
  'save_mods_path_ww',
  'game_path_nte',
  'library_path_nte',
  'game_path_deadlock',
  'library_path_deadlock',
  'game_path_sp',
  'library_path_sp',
];

PacksState _installed(List<String> keys) => PacksState(
  ready: true,
  statuses: {for (final key in keys) key: const PackStatus(PackState.ok)},
);

/// One test on purpose, like welcome_setup_test: the l10n delegate loads
/// assets/l10n/en.json off rootBundle, which is real i/o.
void main() {
  testWidgets('settings shell keeps every control, edit and page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final tmp = Directory.systemTemp.createTempSync('settings_screen_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({
      for (final key in _pathKeys) key: (Directory(p.join(tmp.path, key))..createSync()).path,
    });
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);
    expect(await tester.runAsync(() => config.setModHidden('zzz', 'Ellen Joe', true)), isTrue);
    final packs = _FakePacks(_installed(['zzz', 'ww', 'nte', 'deadlock', 'sp']));

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configServiceProvider.overrideWith((ref) async => config),
          packsProvider.overrideWith(() => packs),
        ],
        child: const MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: [Locale('en')],
          home: Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await settle();

    Future<void> open(String page) async {
      await tester.tap(find.byKey(ValueKey('settings-nav-$page')));
      await settle();
    }

    Finder onPage(String page, String id) => find.descendant(
      of: find.byKey(ValueKey('settings-page-$page')),
      matching: find.byKey(ValueKey('setting-$id')),
    );

    // 1. Every control on exactly one page.
    for (final entry in _inventory.entries) {
      await open(entry.key);
      for (final id in entry.value) {
        expect(onPage(entry.key, id), findsOneWidget, reason: '${entry.key}: $id');
      }
      expect(find.textContaining('·'), findsNothing, reason: entry.key);
    }
    if (!Platform.isWindows) expect(onPage('maintenance', 'defender'), findsNothing);

    // 2. An unsaved edit survives a page switch.
    await open('zzz');
    final field = find.descendant(
      of: onPage('zzz', 'path-mods_path'),
      matching: find.byType(TextField),
    );
    await tester.enterText(field, '/edited');
    await open('general');
    await open('zzz');
    expect(tester.widget<TextField>(field).controller!.text, '/edited');
    expect(config.zzzModsPath, p.join(tmp.path, 'mods_path'));

    // 4. The test channel switch saves.
    await open('general');
    final channel = find.descendant(
      of: onPage('general', 'test_channel'),
      matching: find.byType(HudSwitch),
    );
    await tester.ensureVisible(channel);
    await tester.tap(channel);
    await settle();
    expect(config.testChannel, isTrue);

    // 5. General's persist switch turns the game toggles off.
    final persist = find.descendant(
      of: onPage('general', 'persist_mod_settings'),
      matching: find.byType(HudSwitch),
    );
    await tester.ensureVisible(persist);
    await tester.tap(persist);
    await settle();
    expect(config.persistModSettings, isFalse);
    await open('zzz');
    final gameToggle = find.descendant(
      of: onPage('zzz', 'persist_mod_settings_zzz'),
      matching: find.byType(HudSwitch),
    );
    expect(tester.widget<HudSwitch>(gameToggle).onChanged, isNull);
    expect(
      find.descendant(
        of: onPage('zzz', 'persist_mod_settings_zzz'),
        matching: find.text('Turned off in General'),
      ),
      findsOneWidget,
    );

    // 6. Language shows the saved one and offers exactly the supported ones.
    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)));
    await open('general');
    final language = tester.widget<DropdownButton<String>>(
      find.descendant(
        of: onPage('general', 'language'),
        matching: find.byType(DropdownButton<String>),
      ),
    );
    expect(language.value, config.language);
    expect([for (final item in language.items!) item.value], ConfigService.supportedLanguages);

    // 7. Dark mode flips the app theme and is saved.
    final darkBefore = container.read(isDarkModeProvider);
    final dark = find.descendant(of: onPage('general', 'dark_mode'), matching: find.byType(HudSwitch));
    await tester.ensureVisible(dark);
    await tester.tap(dark);
    await settle();
    expect(container.read(isDarkModeProvider), !darkBefore);
    expect(config.isDarkTheme, !darkBefore, reason: 'kept for the next start');

    // 8. Auto-F10 turns the reload on.
    await open('zzz');
    expect(container.read(autoF10ReloadProvider), isFalse);
    final f10 = find.descendant(of: onPage('zzz', 'auto_f10'), matching: find.byType(HudSwitch));
    await tester.ensureVisible(f10);
    await tester.tap(f10);
    await settle();
    expect(container.read(autoF10ReloadProvider), isTrue);

    // 9. Unhiding a mod drops it from the game's hidden list.
    expect(config.hiddenMods('zzz'), ['Ellen Joe']);
    final chip = find.descendant(
      of: onPage('zzz', 'hidden_mods'),
      matching: find.text('Ellen Joe'),
    );
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await settle();
    expect(config.hiddenMods('zzz'), isEmpty);
    expect(chip, findsNothing);

    // 3. The open game's page goes away with its game.
    await open('sp');
    packs.replace(_installed(['zzz', 'ww', 'nte', 'deadlock']));
    await settle();
    expect(find.byKey(const ValueKey('settings-page-games')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-nav-sp')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
