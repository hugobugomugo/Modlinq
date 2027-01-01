import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/screens/components/mod_tile.dart';
import 'package:modlinq/screens/mods_screen.dart';
import 'package:modlinq/services/api_service.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/gamebanana_client.dart';
import 'package:modlinq/services/marketplace_queue.dart';
import 'package:modlinq/services/mod_manager_service.dart';
import 'package:modlinq/services/mod_updates.dart';
import 'package:modlinq/utils/mod_updates_provider.dart';
import 'package:modlinq/utils/path_helper.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'hud_screen.dart';

/// Stands in for GameBanana: answers with [answer] and counts the questions.
class FakeUpdateCheck extends ModUpdateCheck {
  ModUpdateAnswer answer = const ModUpdateAnswer(
    files: {},
    reached: true,
    problems: [],
  );
  int asked = 0;

  @override
  Future<ModUpdateAnswer> run(List<InstalledMod> mods) async {
    asked++;
    return answer;
  }
}

/// Writes down the reloads instead of pressing F10 on this desktop.
class ReloadLog extends ModManagerService {
  /// The mods the game would have loaded, one entry per reload.
  final List<Set<String>> reloads = [];
  final Set<String> Function() _linked;

  ReloadLog(super.config, super.container, this._linked);

  @override
  Future<bool> reloadGameIfWanted() async {
    reloads.add(_linked());
    return false; // No key was pressed.
  }
}

/// The mods screen on a throwaway profile. The services and files are real,
/// only GameBanana and what the queue installs are made up.
class ModsScreenRig {
  final WidgetTester tester;
  final Directory tmp;
  final ConfigService config;
  final FakeUpdateCheck updates = FakeUpdateCheck();
  late final ProviderContainer container;
  late final ReloadLog manager = ReloadLog(config, container, () => linked);

  /// What the queue does with a job. Nothing is installed unless a test says
  /// how.
  MarketplaceWorker worker = (_, _) async => throw StateError('no worker');
  late final MarketplaceQueue queue = MarketplaceQueue(
    worker: (job, onProgress) => worker(job, onProgress),
  );

  ModsScreenRig._(this.tester, this.tmp, this.config);

  String libraryOf(GameType game) => p.join(tmp.path, 'library', game.key);

  /// Where ZZZ finds the mods that are on.
  String get links => p.join(tmp.path, 'zzmi', 'Mods');

  /// Where Deadlock finds the mods that are on.
  String get addons =>
      p.join(tmp.path, 'Deadlock', 'game', 'citadel', 'addons');

  static Future<ModsScreenRig> create(WidgetTester tester) async {
    final tmp = Directory.systemTemp.createTempSync('mods_screen_');
    PathHelper.useAppDataPath(p.join(tmp.path, 'data'));
    SharedPreferences.setMockInitialValues({});
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);
    final rig = ModsScreenRig._(tester, tmp, config);
    rig.container = ProviderContainer(
      overrides: [
        configServiceProvider.overrideWith((ref) async => config),
        modManagerServiceProvider.overrideWith((ref) async => rig.manager),
        marketplaceQueueProvider.overrideWithValue(rig.queue),
        modUpdateCheckProvider.overrideWithValue(rig.updates),
      ],
    );
    ApiService.useServices(config, rig.manager, rig.container);
    addTearDown(() {
      rig.container.dispose();
      rig.queue.dispose();
      PathHelper.resetCache();
      tmp.deleteSync(recursive: true);
    });
    await tester.runAsync(rig._setUpGames);
    return rig;
  }

  Future<void> _setUpGames() async {
    for (final game in const [GameType.zzz, GameType.deadlock]) {
      Directory(libraryOf(game)).createSync(recursive: true);
    }
    final deadlock = p.join(tmp.path, 'Deadlock');
    File(p.join(deadlock, 'game', 'citadel', 'gameinfo.gi'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(
        '"GameInfo"\n{\n\tFileSystem\n\t{\n\t\tSearchPaths\n\t\t{\n'
        '\t\t\tGame\t\t\t\tcitadel\n\t\t}\n\t}\n}\n',
      );
    final done = [
      await config.setXxmiPaths('zzz', libraryOf(GameType.zzz), links),
      await config.setDeadlockGamePath(deadlock),
      await config.setDeadlockLibraryPath(libraryOf(GameType.deadlock)),
      await config.setCurrentGame('zzz'),
    ];
    if (done.contains(false)) throw StateError('settings not saved: $done');
  }

  /// Puts a mod into the library of [game], under [character] if given.
  Future<void> addMod(
    String name, {
    GameType game = GameType.zzz,
    String? character,
    bool on = false,
  }) async {
    final file = game.usesPakMods ? '${name}_dir.vpk' : 'mod.ini';
    File(p.join(libraryOf(game), name, file))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('; $name');
    await tester.runAsync(() async {
      if (character != null) {
        final saved = await config.setModGroups(game.key, [name], character);
        if (!saved) throw StateError('$name has no character');
      }
      if (on) final _ = await manager.activateMod(name);
    });
  }

  /// Makes [name] a mod from the marketplace with [files] newer uploads.
  Future<void> addUpdate(String name, int id, {int files = 1}) async {
    final saved = await tester.runAsync(
      () => config.setMarketplaceInstalled('zzz', id, true, name: name),
    );
    if (saved != true) throw StateError('$name is not from the marketplace');
    updates.answer = ModUpdateAnswer(
      reached: true,
      problems: const [],
      files: {
        ...updates.answer.files,
        id: [
          for (var i = 0; i < files; i++)
            GameBananaFile(
              name: 'variant$i.zip',
              size: 1,
              downloadUrl: 'https://example.invalid/$i',
              addedAt: DateTime.now().add(Duration(days: files - i)),
            ),
        ],
      },
    );
  }

  /// The mods that are on in ZZZ, by what is in its folder.
  Set<String> get linked => {
    if (Directory(links).existsSync())
      for (final entry in Directory(links).listSync(followLinks: false))
        p.basename(entry.path),
  };

  /// The mods in the library of [game].
  Set<String> inLibrary([GameType game = GameType.zzz]) => {
    for (final entry in Directory(libraryOf(game)).listSync())
      if (!p.basename(entry.path).startsWith('.')) p.basename(entry.path),
  };

  /// Opens the screen, or opens it again like a return from another tab.
  Future<void> open({
    Size size = const Size(1400, 900),
    Brightness brightness = Brightness.dark,
  }) async {
    await pumpHud(
      tester,
      const SizedBox(),
      size: size,
      container: container,
      brightness: brightness,
    );
    await pumpHud(
      tester,
      const ModsScreen(),
      size: size,
      container: container,
      brightness: brightness,
    );
    await settle();
  }

  /// What the user does in the sidebar.
  Future<void> switchTo(GameType game) async {
    container.read(selectedGameProvider.notifier).setValue(game);
    await settle();
  }

  Future<void> _tick() async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  /// Lets files and isolates finish: goes on while something is busy or
  /// still changes on screen.
  Future<void> settle() async {
    var before = '';
    var quiet = 0;
    for (var i = 0; i < 300; i++) {
      await _tick();
      final now = [
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          text.data ?? text.textSpan?.toPlainText(),
      ].join('\n');
      final busy = find.byType(LinearProgressIndicator).evaluate().isNotEmpty;
      quiet = !busy && now == before ? quiet + 1 : 0;
      if (quiet == 10) return;
      before = now;
    }
  }

  /// Waits until the tiles are the ones of [names].
  Future<void> shows(Iterable<String> names) async {
    final wanted = names.toSet();
    for (var i = 0; i < 300 && !setEquals(shown.toSet(), wanted); i++) {
      await _tick();
    }
    expect(shown.toSet(), wanted);
  }

  /// Waits until [text] is somewhere on the screen.
  Future<void> sees(String text) async {
    final finder = find.textContaining(text);
    for (var i = 0; i < 300 && finder.evaluate().isEmpty; i++) {
      await _tick();
    }
    expect(finder, findsWidgets);
  }

  Finder tile(String name) => find.byKey(ValueKey(name));

  /// Names on the tiles, in the order they are drawn.
  List<String> get shown => [
    for (final tile in tester.widgetList<ModTile>(find.byType(ModTile)))
      tile.mod.id,
  ];

  Future<void> tap(Finder finder) async {
    await tester.tap(finder);
    await settle();
  }

  Future<void> tapText(String text) => tap(find.text(text));

  /// Clicks on [finder] while [key] is held down.
  Future<void> tapWith(LogicalKeyboardKey key, Finder finder) async {
    await tester.sendKeyDownEvent(key);
    await tester.tap(finder);
    await tester.sendKeyUpEvent(key);
    await settle();
  }

  Future<void> press(
    LogicalKeyboardKey key, {
    LogicalKeyboardKey? holding,
  }) async {
    if (holding != null) await tester.sendKeyDownEvent(holding);
    await tester.sendKeyEvent(key);
    if (holding != null) await tester.sendKeyUpEvent(holding);
    await settle();
  }

  /// Lets every message at the bottom of the window go away.
  Future<void> closeMessages() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
  }
}
