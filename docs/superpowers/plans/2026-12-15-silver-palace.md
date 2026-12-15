# Silver Palace Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Silver Palace as a fifth game: roster with GameBanana icons, install detection, pak mods into `~mods`, marketplace, welcome and settings entries.

**Architecture:** A `GameModule` plus a `FileModManager` like NTE and Deadlock. The pak copy reuses `NteModInstaller` through a second constructor that takes target folders; name matching reuses Deadlock's alias rules, moved into a shared function. Per-game config is stored under keys suffixed with the game key, so later branches can reuse the accessors.

**Tech Stack:** Flutter 3.44.8 via `fvm`, Dart, `shared_preferences`, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-15-game-packs-design.md`, section 3 (Silver Palace). Icons ship as regular assets here and move into packs in the `game-packs` branch.

## Global Constraints

- Game key `sp`, short label `SP`, display name `Silver Palace`, GameBanana game id `24145`.
- Caps: `usesPakMods: true` only, same as Deadlock without its loader. `hasCharacters` means the 3DMigoto character grid (ZZZ, WW); pak games show characters through the file-mod adapter with it off.
- Install marker files, relative to the selected folder: `SilverPalace/Content/Paks/` (dir) and `SilverPalace/Binaries/Win64/SilverPalaceClient-Win64-Shipping.exe`.
- Mods go to `SilverPalace/Content/Paks/~mods/<mod name>/`.
- Refusal texts, verbatim: `DLL mods are not supported for Silver Palace: the game ships AntiCheatExpert` and `not a pak mod`.
- Every function with a block body validates its parameters and checks its result at runtime (`throw ArgumentError` / `StateError` or an error return), never `assert`. Loops are bounded, no recursion, functions under ~60 lines, every non-void return checked or discarded explicitly (`unawaited`, `_ =`). `fvm flutter analyze` reports zero issues.
- No middle-dot separators in any UI string.
- Commit messages: one lowercase line, no trailers.

## Review Focus

1. A mod folder that holds both a pak and a `winmm.dll` / `.asi` must be refused whole, not imported with the DLL stripped (test in Task 4).
2. Disabling a mod must never delete files in `~mods` that Modlinq did not put there, such as a mod the user dropped in by hand (test in Task 4).
3. A game update that wipes `~mods` must be repaired by `syncWithIntent` on the next load, not shown as "off" (test in Task 4).
4. A folder name like `halfling_outfit` must not be filed under Alf, `RedRose_v2` must be filed under Red Rose (test in Task 1).
5. Auto-detect must return not-found, not throw, when `HOME` is unset or a prefix folder is unreadable (test in Task 2).

---

### Task 1: Roster, icons, shared alias matching

**Files:**
- Create: `lib/utils/alias_detection.dart`
- Create: `lib/utils/silver_palace_characters.dart`
- Create: `assets/characters_sp/<id>.png` (20 files)
- Modify: `lib/utils/deadlock_characters.dart:130-184` (body moves to `alias_detection.dart`)
- Modify: `pubspec.yaml` assets list (add `assets/characters_sp/`)
- Test: `test/silver_palace_characters_test.dart`; existing `test/deadlock_characters_test.dart` must stay green

**Interfaces:**
- Produces: `String? detectByAliases(String modName, Map<String, List<String>> aliases)`; `const List<CharacterData> silverPalaceCharactersData`; `const List<String> silverPalaceCharacters`; `const Map<String, List<String>> silverPalaceCharacterAliases`; `String? detectSilverPalaceCharacter(String modName)`; `String getSilverPalaceCharacterDisplayName(String id)`.

Roster (id, display name): `alf` Alf, `argos` Argos, `bentham` Bentham, `captain_kaboom` Captain Kaboom, `cinderella` Cinderella, `cordelia` Cordelia, `cynthia_ii` Cynthia II, `feys` Feys, `firtho` Firtho, `gratia` Gratia, `grimm` Grimm, `gucia` Gucia, `hugin` Hugin, `lorin` Lorin, `morgane` Morgane, `munin` Munin, `red_rose` Red Rose, `skink` Skink, `susan` Susan, `tinsley` Tinsley. Aliases: each id's display name lowercased, plus `captain_kaboom: ['captainkaboom', 'captain kaboom', 'kaboom']`, `cynthia_ii: ['cynthia']`, `red_rose: ['redrose', 'red rose']`.

- [ ] **Step 1: Fetch icons into a fresh empty folder, check them, copy them in**

Source: `https://gamebanana.com/apiv11/Mod/Categories?_idCategoryRow=52707&_sSort=a_to_z&_bShowEmpty=true`, field `_sIconUrl` per subcategory, saved as `<id>.png` where `<id>` comes from the roster above by display name. Check every file with `file` (PNG or WebP image), then copy to `assets/characters_sp/`.

- [ ] **Step 2: Write the failing tests**

```dart
test('detects every roster member by display name', () {
  for (final c in silverPalaceCharactersData) {
    expect(detectSilverPalaceCharacter('${c.displayName} skin v2'), c.id);
  }
});
test('short alias needs a whole word', () {
  expect(detectSilverPalaceCharacter('half_alf_skin'), 'alf');      // "alf" is its own word here
  expect(detectSilverPalaceCharacter('halfling_outfit'), isNull);
});
test('glued names match', () {
  expect(detectSilverPalaceCharacter('RedRose_v2'), 'red_rose');
  expect(detectSilverPalaceCharacter('kaboom_hat'), 'captain_kaboom');
  expect(detectSilverPalaceCharacter('Munin_99_P'), 'munin');
});
test('display name falls back to id', () {
  expect(getSilverPalaceCharacterDisplayName('cynthia_ii'), 'Cynthia II');
  expect(getSilverPalaceCharacterDisplayName('nobody'), 'nobody');
});
```

- [ ] **Step 3: Run:** `fvm flutter test test/silver_palace_characters_test.dart` — Expected: FAIL, file does not exist.
- [ ] **Step 4: Move `_aliasPattern` and the loop of `detectDeadlockCharacter` into `detectByAliases`; `detectDeadlockCharacter` becomes a call to it with `deadlockCharacterAliases`. Write `silver_palace_characters.dart` the same way.**
- [ ] **Step 5: Run:** `fvm flutter test test/silver_palace_characters_test.dart test/deadlock_characters_test.dart` — Expected: PASS.
- [ ] **Step 6: Commit** `add silver palace roster and icons`

### Task 2: Detection and per-game config

**Files:**
- Create: `lib/games/silver_palace/silver_palace_detection.dart`
- Modify: `lib/services/nte_game_detection.dart` (`_winePrefixRoots` becomes public `winePrefixRoots`, callers updated)
- Modify: `lib/services/config_service.dart`
- Test: `test/silver_palace_detection_test.dart`, `test/config_service_isolation_test.dart` (add cases)

**Interfaces:**
- Produces: `class SilverPalaceInstall { bool valid; String path; String get pakModsPath; String get binariesPath; }` with `const SilverPalaceInstall.notFound()`; `SilverPalaceDetection.validate(String gamePath) -> SilverPalaceInstall`; `SilverPalaceDetection.candidatePaths({Iterable<String>? prefixes}) -> List<String>`; `SilverPalaceDetection.autoDetect({Iterable<String>? prefixes}) -> SilverPalaceInstall`; `SilverPalaceDetection.relativeInstallDir = 'Program Files/SilverPalaceLauncherGlobal/Silver Palace'`.
- Produces on `ConfigService`: `String? gamePathOf(String key)`, `Future<bool> setGamePathOf(String key, String path)`, `String? libraryPathOf(String key)`, `Future<bool> setLibraryPathOf(String key, String path)`, `List<String> enabledModsOf(String key)`, `Future<bool> setEnabledModsOf(String key, List<String> names)`, `Map<String, String> modCategoriesOf(String key)`, `Future<bool> setModCategoryOf(String key, String mod, String? category)`, `List<String> favoriteModsOf(String key)`, `Future<bool> setFavoriteModsOf(String key, List<String> names)`, `bool noticeShown(String id)`, `Future<bool> setNoticeShown(String id)`. Storage keys: `game_path_<key>`, `library_path_<key>`, `enabled_mods_<key>`, `mod_categories_<key>` (JSON object), `favorite_mods_<key>`, `notice_shown_<id>`. Every accessor rejects an empty key.

Candidates, in order: Windows `C:\Program Files\SilverPalaceLauncherGlobal\Silver Palace`; Linux, for each prefix (Steam Proton `compatdata/*/pfx`, each child of every `winePrefixRoots()` entry and that child's `pfx`, `~/.wine`): `<prefix>/drive_c/<relativeInstallDir>`.

- [ ] **Step 1: Write the failing tests** (temp dirs, no real prefixes)

```dart
test('valid only with Paks dir and shipping exe', ...);           // both -> valid; either missing -> !valid
test('candidatePaths probes the fixed path in each prefix', () {
  expect(SilverPalaceDetection.candidatePaths(prefixes: ['/x/pfx']),
      contains(p.join('/x/pfx', 'drive_c', 'Program Files', 'SilverPalaceLauncherGlobal', 'Silver Palace')));
});
test('autoDetect finds an install two folders below Program Files', ...);
test('autoDetect returns notFound for no prefixes and for an unreadable one', ...);
test('pakModsPath is SilverPalace/Content/Paks/~mods', ...);
test('per-game accessors keep games apart and reject an empty key', ...); // config test file
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_detection_test.dart test/config_service_isolation_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.** `candidatePaths` has a cap of 512 candidates; directory listings are wrapped like `_subdirectoriesOf`.
- [ ] **Step 4: Run** the same command — Expected: PASS; `fvm flutter test test/nte_game_detection_test.dart` still PASS.
- [ ] **Step 5: Commit** `add silver palace detection and per-game config keys`

### Task 3: Game type, module and screens

**Files:**
- Create: `lib/games/silver_palace/silver_palace_module.dart`
- Modify: `lib/models/game_type.dart` (enum `silverPalace`, key `sp`, `fromKey('sp')`)
- Modify: `lib/games/game_registry.dart`, `lib/utils/game_roster.dart`, `lib/services/nte_mods_adapter.dart` (`_detect` arm), `lib/screens/welcome_screen.dart` (controller, `_isConfigured`, `_buildGameTab`, save, detect button), `lib/screens/settings_screen.dart` (section with path, detect, hidden mods), `lib/services/diagnostics_report.dart` (path line)
- Test: `test/game_registry_test.dart`, `test/game_roster_test.dart`; `test/character_assets_test.dart` covers the icons through `GameType.values`

**Interfaces:**
- Consumes: Task 1 roster functions, Task 2 detection and `gamePathOf('sp')`.
- Produces: `GameType.silverPalace`; `SilverPalaceModule` with `isConfigured(config) == (config.gamePathOf('sp') ?? '').isNotEmpty`.

- [ ] **Step 1: Write the failing tests**

```dart
expect(GameTypeX.fromKey('sp'), GameType.silverPalace);
expect(GameType.silverPalace.key, 'sp');
expect(GameRegistry.byKey('sp')!.marketplaceGameId, 24145);
expect(GameRoster.of(GameType.silverPalace).idForLabel('Captain Kaboom'), 'captain_kaboom');
expect(GameRoster.of(GameType.silverPalace).assetFolder, 'assets/characters_sp');
```

- [ ] **Step 2: Run:** `fvm flutter test test/game_registry_test.dart test/game_roster_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.** Welcome tab label `Silver Palace folder`, hint `...\SilverPalaceLauncherGlobal\Silver Palace`. Settings section mirrors the Deadlock one without gameinfo tools.
- [ ] **Step 4: Run:** `fvm flutter analyze` (0 issues) and `fvm flutter test` — Expected: all PASS, including `character_assets_test` for `silverPalace`.
- [ ] **Step 5: Commit** `add silver palace as a game`

### Task 4: Mod manager

**Files:**
- Create: `lib/games/silver_palace/silver_palace_manager.dart`
- Modify: `lib/services/nte_mod_installer.dart` (paths become final fields; new `NteModInstaller.forPaths({required String pakTarget, required String asiTarget})`; default constructor unchanged for NTE)
- Modify: `lib/screens/mods_screen.dart:224-228`, `lib/services/marketplace_installer.dart:450`, `lib/services/uninstall_wiring.dart` (`_removeInjections` gains an `SP` `_attempt` that disables every enabled mod; path list gains `Silver Palace: <path>`)
- Test: `test/silver_palace_manager_test.dart`; `test/nte_mod_installer_test.dart` stays green

**Interfaces:**
- Consumes: Task 2 config accessors with key `sp`, `SilverPalaceInstall.pakModsPath`.
- Produces: `class SilverPalaceModManager implements FileModManager` with `static SilverPalaceModManager? fromConfig(ConfigService config)`, `static String resolveLibraryPath(ConfigService config)` (default `<appData>/silver_palace_mods`), `static const Set<String> payloadExtensions = {'pak'}`, `static const Set<String> refusedExtensions = {'dll', 'asi', 'exe'}`.

- [ ] **Step 1: Write the failing tests** (temp game tree from Task 2's markers, temp library)

```dart
test('enable copies pak, ucas and utoc into ~mods/<name>', ...);
test('disable removes ~mods/<name> and nothing else in ~mods', ...);   // hand-placed ~mods/Other_P.pak survives
test('import refuses a folder with a pak and winmm.dll', () async {
  final skipped = <String, String>{};
  final mods = await manager.import([dllModDir], skipped: skipped);
  expect(mods, isEmpty);
  expect(skipped.values.single, 'DLL mods are not supported for Silver Palace: the game ships AntiCheatExpert');
  expect(manager.listMods(), isEmpty);                                   // nothing left in the library
});
test('import refuses an ini-only folder with "not a pak mod"', ...);
test('syncWithIntent reinstalls an enabled mod after ~mods was wiped', ...);
test('rename keeps enabled state, category and favorite', ...);
test('delete removes library copy, installed copy and config entries', ...);
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_manager_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** with `NteModLibrary(resolveLibraryPath(config), payloadExtensions: payloadExtensions)` and `NteModInstaller.forPaths(pakTarget: install.pakModsPath, asiTarget: install.binariesPath)`. `import` checks each imported mod folder for `refusedExtensions` after the library import (covers archives and folders alike) and deletes refused mods from the library before returning. Enabled intent, categories and favorites live in the Task 2 accessors with key `sp`.
- [ ] **Step 4: Run:** `fvm flutter test test/silver_palace_manager_test.dart test/nte_mod_installer_test.dart test/uninstall_service_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** `add silver palace mod manager`

### Task 5: Anti-cheat notice

**Files:**
- Modify: `lib/screens/mods_screen.dart` (before the `adapter.toggle` call around line 595)
- Test: `test/silver_palace_notice_test.dart`

**Interfaces:**
- Consumes: `config.noticeShown('sp_anticheat')`, `config.setNoticeShown('sp_anticheat')`.
- Produces: `bool needsAntiCheatNotice(GameType game, bool enabling, ConfigService config)` in `silver_palace_module.dart`.

Dialog text, verbatim: title `Silver Palace ships AntiCheatExpert`; body `Pak mods are widely used for this game, but the anti-cheat can still flag them. Enabling mods is at your own risk.`; buttons `Cancel` and `Enable`. Shown once, only when enabling; `Cancel` aborts the toggle and does not mark it shown.

- [ ] **Step 1: Write the failing test**

```dart
expect(needsAntiCheatNotice(GameType.silverPalace, true, config), isTrue);
expect(needsAntiCheatNotice(GameType.silverPalace, false, config), isFalse);
expect(needsAntiCheatNotice(GameType.nte, true, config), isFalse);
await config.setNoticeShown('sp_anticheat');
expect(needsAntiCheatNotice(GameType.silverPalace, true, config), isFalse);
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_notice_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** the function and the dialog call in the toggle path.
- [ ] **Step 4: Run** the same test — Expected: PASS.
- [ ] **Step 5: Commit** `warn once about anti-cheat before enabling silver palace mods`

### Task 6: Whole-branch check and real run

- [ ] **Step 1:** `fvm flutter analyze` — Expected: `No issues found!`
- [ ] **Step 2:** `fvm flutter test` — Expected: all tests pass, count higher than before the branch.
- [ ] **Step 3:** Close Modlinq, then `fvm flutter build linux --release` — Expected: build succeeds (the desktop launcher runs this bundle).
- [ ] **Step 4:** Start the release bundle against the real install at `/mnt/games/Silver Palace/prefix/pfx/drive_c/Program Files/SilverPalaceLauncherGlobal/Silver Palace`: set the path, open Marketplace (24145 lists mods), filter by a character, open the Mods screen. Do not enable a mod on the real install without asking; anything not exercised stays "untested" for the README.
