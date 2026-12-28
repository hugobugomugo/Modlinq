import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Which path keys each game page saves, from the plan's "Save writes" table.
const Map<String, List<String>> _pathKeys = {
  'zzz': ['mods_path', 'save_mods_path'],
  'ww': ['mods_path_ww', 'save_mods_path_ww'],
  'endfield': ['mods_path_endfield', 'save_mods_path_endfield'],
  'nte': ['library_path_nte', 'game_path_nte'],
  'deadlock': ['library_path_deadlock', 'game_path_deadlock'],
  'sp': ['library_path_sp', 'game_path_sp'],
};

/// Kept as a single test on purpose, like welcome_setup_test: the l10n
/// delegate loads assets/l10n/en.json off rootBundle, which is real i/o.
void main() {
  testWidgets('every game page saves its paths and keeps its switches', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('game_settings_pages_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);

    // Lets real file writes (config.json) finish between frames.
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    Future<void> pumpPage(Widget page, int scope) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: ProviderScope(
            key: ValueKey(scope),
            overrides: [configServiceProvider.overrideWith((ref) async => config)],
            child: Scaffold(body: SingleChildScrollView(child: page)),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await settle();
    }

    Finder inSetting(String id, Finder matching) =>
        find.descendant(of: find.byKey(ValueKey('setting-$id')), matching: matching);
    final anyButton = find.byWidgetPredicate((w) => w is ButtonStyleButton);
    final anySwitch = find.byType(HudSwitch);

    var scope = 0;
    for (final module in GameRegistry.modules) {
      await pumpPage(module.buildSettingsPage(), scope++);
      final keys = _pathKeys[module.key]!;

      // Same two fields on every page: Mods folder first, Game folder second.
      final modsLabel = find.text('Mods folder');
      final gameLabel = find.text('Game folder');
      expect(modsLabel, findsOneWidget, reason: module.key);
      expect(gameLabel, findsOneWidget, reason: module.key);
      expect(
        tester.getTopLeft(modsLabel).dy,
        lessThan(tester.getTopLeft(gameLabel).dy),
        reason: module.key,
      );
      for (var i = 0; i < keys.length; i++) {
        final label = i == 0 ? modsLabel : gameLabel;
        expect(inSetting('path-${keys[i]}', label), findsOneWidget, reason: keys[i]);
      }
      expect(find.byKey(const ValueKey('setting-detect')), findsOneWidget, reason: module.key);
      for (final key in keys) {
        final dir = Directory(p.join(tmp.path, key))..createSync();
        final field = inSetting('path-$key', find.byType(TextField));
        await tester.ensureVisible(field);
        await tester.enterText(field, dir.path);
      }
      await tester.ensureVisible(find.byKey(const ValueKey('setting-save')));
      await tester.tap(find.byKey(const ValueKey('setting-save')));
      await settle();

      expect(find.textContaining('·'), findsNothing, reason: module.key);
      for (final key in keys) {
        expect(config.debugSnapshot()[key], p.join(tmp.path, key), reason: key);
      }
    }

    // Auto-tag works on the selected game only, which is zzz by default.
    await pumpPage(GameRegistry.byKey('zzz')!.buildSettingsPage(), scope++);
    expect(tester.widget<ButtonStyleButton>(inSetting('auto_tag', anyButton)).onPressed, isNotNull);

    final persist = inSetting('persist_mod_settings_zzz', anySwitch);
    await tester.ensureVisible(persist);
    await tester.tap(persist);
    await settle();
    expect(config.persistModSettingsOf('zzz'), isFalse);
    expect(config.persistModSettings, isTrue);
    expect(config.persistModSettingsOf('ww'), isTrue);

    await pumpPage(GameRegistry.byKey('ww')!.buildSettingsPage(), scope++);
    expect(tester.widget<ButtonStyleButton>(inSetting('auto_tag', anyButton)).onPressed, isNull);
    expect(find.text('Select Wuthering Waves in the sidebar to tag its mods.'), findsOneWidget);

    // With the General switch off, the game toggle cannot be used.
    expect(await tester.runAsync(() => config.setPersistModSettings(false)), isTrue);
    await pumpPage(GameRegistry.byKey('ww')!.buildSettingsPage(), scope++);
    expect(
      tester.widget<HudSwitch>(inSetting('persist_mod_settings_ww', anySwitch)).onChanged,
      isNull,
    );
    expect(find.text('Turned off in General'), findsOneWidget);
  });
}
