# Settings rework Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The 2815-line `settings_screen.dart` becomes one settings screen with a left column and a page area: General, Games, Maintenance, and one page per installed game built by its `GameModule`. The Games page gains pack size, a health bar that also shows download progress, Install and Cancel. Every setting, config key, action and validation that exists today keeps working.

**Architecture:** Packs first: `scanDirSync` counts matching files so `PackStatus` carries size and health, and a `PackCancel` handle stops an install at four checkpoints and inside its download isolate. Then shared settings widgets (`PathPickerField`, `HiddenModsList`, rows) read config through a new `configServiceProvider`, so widget tests run on a temp profile. Each game's section moves to `games/<game>/<game>_settings_page.dart`, reached through `GameModule.buildSettingsPage()`, first inside the old screen, then inside the new shell. The shell keeps every page mounted in an `IndexedStack`, so unsaved edits survive page switches the way they survived scrolling today.

**Tech Stack:** Flutter 3.44.8 (`fvm flutter`), Riverpod 3, Dart isolates, `flutter_test` with `SharedPreferences.setMockInitialValues` and `ConfigService(prefs, configDirectory: tmp)`.

**Spec:** `docs/superpowers/specs/2026-12-15-game-packs-design.md`, section 4 (Settings), plus Intent, Anti-goals, Constraints and "Order and branches". Branch 4 `integrity-check` and branch 5 `hud-look` are out of scope: Maintenance gets the same pack check and repair that settings runs today, renamed "Check files", and nothing is restyled.

## Global Constraints

- Every function: no recursion, every loop bounded, at most ~60 lines, at least two runtime checks (throw or error return, never `assert`), every non-void return value used or explicitly discarded (`final _ =` / `unawaited`), no function values passed around except framework callbacks (widget callbacks, Riverpod, Isolate.run are fine).
- `fvm flutter analyze` → `No issues found!`
- UI copy never uses middle-dot "·" separators; use a plain gap instead.
- I/O-heavy work (sizes, hashing) runs in Isolate.run.
- Commits are one line, lowercase, with no trailers.
- After each task, deploy with `~/.local/bin/modlinq-channel dev /home/higa/project/Mod-manager-settings`, so the user's "Modlinq (Dev)" launcher shows the work.
- Final task: whole-branch `fvm flutter analyze` + `fvm flutter test`. A real run uses the dev channel only. The dev channel already has an isolated profile at ~/.local/share/modlinq-profiles/dev; never use the real profile.
- Close "Modlinq (Dev)" before every deploy; the release build can crash a running copy.
- Config keys do not change. Paths: `mods_path`, `save_mods_path`, `mods_path_ww`, `save_mods_path_ww`, `game_path_nte`, `library_path_nte`, `game_path_deadlock`, `library_path_deadlock`, `game_path_sp`. Switches: `persist_mod_settings`, `test_channel`, `anticensor_nte`, `hide_uid_nte`, `hidden_mods_<key>`. Written through the same `ConfigService` setters as today, every `Future<bool>` checked. New, and the only new keys: `persist_mod_settings_zzz` and `persist_mod_settings_ww` (the `<name>_<gameKey>` scheme with `persist_mod_settings` as name), read as on when absent.
- Settings widgets get config only from `configServiceProvider`, never `ApiService.getConfigService()` directly. `ApiService` builds a `ConfigService` on the real profile, and a widget test going through it would overwrite the developer's paths.
- Control keys, used by the "no setting lost" test: `ValueKey('setting-<id>')` on each control's root, `ValueKey('setting-path-<config key>')` on each `PathPickerField`, `ValueKey('settings-nav-<page id>')` on nav entries, `ValueKey('settings-page-<page id>')` on page roots. Page ids: `general`, `games`, `maintenance`, and `GameType.key`.
- The installed-games filter from 1bef4a3 stays: game pages come from `ref.watch(packsProvider).statuses.keys`, nothing else.
- Settings copy that is not listed in a task moves verbatim, `loc.t(...)` keys included.

## Review Focus

1. A setting dropped in the move: a path field, switch, button or tool that existed in the old screen is gone, or saves to a different key. Every control from the old screen must be on exactly one page, and every path must save to its old key. Tests in Task 5 (save keys) and Task 6 (inventory walk).
2. Unsaved edit, then page switch: the user types a ZZZ path, opens General, comes back. Today one Save covered the whole screen, so the edit must still be there. Test in Task 6.
3. The game whose page is open gets removed (Games page or rail): the page area moves to Games, the nav entry goes, no exception. Test in Task 6.
4. Cancel at any point of an install, including after the download finished and right before the swap: the old pack stays intact and usable, and no `.staging-<key>`, `.download-<key>.zip` or `.old-<key>` is left. Test in Task 2.
5. Auto-tag pressed on the page of a game that is not selected: `ApiService.autoTagAllMods` works on the selected game, so it would tag the wrong game's mods. The button must be disabled there, with a note. Test in Task 5.
6. Persist across skin swaps: the General switch must win. With it off, no game persists, whatever its own toggle says; with it on, a game toggle off turns off only that game. Absent keys behave as today. Tests in Task 4 (semantics), Task 5 (rows) and Task 6 (General off reaches an open game page).

## Answered questions

- Size on a not-installed game row: blank. No network call to learn it.
- Auto-tag on the page of a game that is not selected: disabled, with the note from Task 5.
- "Persist settings across skin swaps":
  - It stays a global switch, on General, and ZZZ and WW each also get their own toggle on their page.
  - Effective value for a game = global switch on AND that game's toggle on.
  - Per-game keys `persist_mod_settings_zzz` and `persist_mod_settings_ww` read as on when absent, so existing users keep today's behaviour.
  - With the global switch off, both game toggles show disabled, with the note `Turned off in General`.
  - The 3DMigoto persist logic (`ModManagerService` activate and deactivate) reads the effective value for the game it works on.

---

### Task 1: Pack size and health

**Files:**
- Modify: `mod_manager_flutter/lib/packs/pack_manifest.dart`, `mod_manager_flutter/lib/packs/pack_store.dart`, `mod_manager_flutter/lib/packs/pack_installer.dart`
- Test: `mod_manager_flutter/test/pack_manifest_test.dart`, `mod_manager_flutter/test/pack_store_test.dart`, `mod_manager_flutter/test/pack_installer_test.dart`

**Interfaces:**
- Produces:
  - `class PackCounts { final int listed; final int matching; final int unexpected; final int bytes; const PackCounts({required this.listed, required this.matching, required this.unexpected, required this.bytes}); }`. `bytes` is the sum of the manifest's `bytes`, i.e. the pack's size.
  - `({PackCounts counts, String? problem}) scanDirSync(String dir, PackManifest manifest)`: checks every listed file instead of stopping at the first problem. `problem` is the first problem, with today's order and wording. Bounded by `maxPackFiles` and `_listBounded`. `checkDirSync` becomes `scanDirSync(dir, manifest).problem`, so its tests stay as they are.
  - `PackStatus(this.state, [this.detail, this.counts])` with `final PackCounts? counts`, `int? get bytes => counts?.bytes`, and `double get health`:
    - `counts == null`, or `listed + unexpected == 0`: `usable ? 1.0 : 0.0`
    - otherwise `matching / (listed + unexpected)`. An extra file therefore keeps a pack below full.
  - `PackStore.verifyDirSync` attaches `counts` to `ok`, `outdated` and scan-`damaged` results.
  - `PackInstaller.install` returns the status it verified in staging (with counts) instead of `const PackStatus(PackState.ok)`.

- [ ] **Step 1: Write failing tests.**
  - `pack_manifest_test.dart`, `scanDirSync counts every file, not only the first problem`: a 3-file pack, one byte flipped in one file, `extra.txt` added. `counts.listed == 3`, `matching == 2`, `unexpected == 1`, `bytes ==` the sum of the three sizes, `problem == checkDirSync(dir, manifest)`, `problem` starts with `changed `.
  - `pack_store_test.dart`:
    - `a fresh pack reports its size and full health`: `status.bytes ==` the sum of the file sizes, `health == 1.0`.
    - `a deleted file lowers health`: 4 files, one deleted: `damaged`, `health == 0.75`.
    - `an extra file alone keeps health below full`: 2 files + `extra.txt`: `damaged`, `health` `closeTo(2 / 3, 1e-9)`.
    - `a missing pack has no size and no health`: `bytes == null`, `health == 0.0`.
  - `pack_installer_test.dart`: add `expect(status.bytes, 4)` to `installs a pack from the folder next to the app` (`'rose'` is 4 bytes).
- [ ] **Step 2: Run** `fvm flutter test test/pack_manifest_test.dart test/pack_store_test.dart test/pack_installer_test.dart`. Expected: FAIL, `scanDirSync` and `PackStatus.health` undefined.
- [ ] **Step 3: Implement** as above. Counting happens inside the existing `verify` isolate, so nothing new runs on the UI isolate.
- [ ] **Step 4: Run** the same tests. Expected: PASS.
- [ ] **Step 5: Commit** `add pack size and health`, then deploy.

### Task 2: Cancel a pack install

**Files:**
- Modify: `mod_manager_flutter/lib/packs/pack_installer.dart`, `mod_manager_flutter/lib/packs/packs_provider.dart`
- Test: `mod_manager_flutter/test/pack_installer_test.dart`, `mod_manager_flutter/test/packs_provider_test.dart`

**Interfaces:**
- Consumes: Task 1 `PackStatus` with counts.
- Produces, in `pack_installer.dart`:
  - `class PackCancel { bool get isCancelled; void cancel(); void bindIsolate(SendPort control); void unbindIsolate(); }`. Main isolate only, not `final`, because tests override `isCancelled`. `cancel()` sends `true` to a bound control port. `bindIsolate` sends `true` at once when the install is already cancelled.
  - `class PackCancelled implements Exception { final String key; const PackCancelled(this.key); }`, `toString()` → `pack <key> cancelled`.
  - `class DownloadAbort { DownloadAbort(SendPort toMain); bool get requested; void throwIfRequested(); void close(); }`. Used inside the download isolate: it opens a `ReceivePort`, sends that port's `SendPort` to `toMain`, and sets `requested` when `true` arrives. `throwIfRequested` throws `StateError('cancelled')`. That is an `Error`, so the `on Exception` reconnect in `file_download.dart` `_fill` does not swallow it.
  - `Future<PackStatus> install(String key, {SendPort? progress, PackCancel? cancel})`:
    - It throws `PackCancelled(key)` at four checks, each reading `isCancelled` once: after the source is known, after the hash or download (also when the download threw because of the cancel), after unpack, and right before `swapIn`. Once `swapIn` has started, a cancel no longer applies.
    - The download isolate reports to a `ReceivePort` the installer owns. A `SendPort` message goes to `cancel.bindIsolate`, a `double` is forwarded to `progress`. The isolate's progress callback calls `abort.throwIfRequested()` before it sends.
    - `finally` also calls `unbindIsolate()` and closes that port. The existing cleanup of staging and the download stays.
- Produces, in `PacksNotifier`:
  - `@protected Future<PackStatus> fetchPack(String key, SendPort progress, PackCancel cancel)`. The test override in `packs_provider_test.dart` takes the new parameter.
  - `Future<void> cancel(String key)`. With no running job for `key` it logs and returns. It never throws.
  - `_fetch` keeps one `PackCancel` per running key and drops it in `finally`. `_addInstalled` returns `Future<bool>`, true when it added the key.
  - On `PackCancelled`, no error is stored. Instead:
    1. If this job added the key, write `installed_games` without it again (check the bool, log on false).
    2. If the game is no longer installed, `_forget(key)`.
    3. Otherwise set `statuses[key]` to `_verifyQuietly(key)` and drop `jobs[key]`.

- [ ] **Step 1: Write failing tests.**
  - `pack_installer_test.dart`:
    - `a cancel at any step keeps the installed pack and leaves nothing behind`. For `n` in `1..4`, each with its own store root `appdata-$n`:
      1. `build('9.9.9')` and install.
      2. `build('9.9.9', icon: 'thorn')`.
      3. Install with `_CancelAt(n)`, a `PackCancel` whose `isCancelled` turns true from its n-th read.
      4. Expect `throwsA(isA<PackCancelled>())`.
      5. Expect `red_rose.png` still reads `rose`, `verify` is `ok`, and `.staging-sp`, `.download-sp.zip` and `.old-sp` do not exist (Review Focus 4).
    - `cancel reaches a running download isolate`:
      1. A `ReceivePort` in the test binds the incoming `SendPort` to a `PackCancel` and calls `cancel()`.
      2. `Isolate.run` makes a `DownloadAbort(toMain)` and loops at most 10000 times, each time awaiting `Future<void>.delayed(const Duration(milliseconds: 1))` and then calling `throwIfRequested()`.
      3. Expect `throwsA(isA<StateError>())`.
  - `packs_provider_test.dart`. `fetchPack` in `_ScriptedPacks` waits on an optional `Completer<void> gate`, then throws `PackCancelled(key)` when `cancel.isCancelled`.
    - `cancelling a first install drops the game again`:
      1. `final run = packs.install('sp')`.
      2. Wait (at most 100 `Future<void>.delayed(Duration.zero)`) until `jobs['sp']?.running`.
      3. `await packs.cancel('sp')`, complete the gate, `await run`.
      4. Expect `installed_games == ['zzz', 'nte', 'deadlock']`, `statuses` and `jobs` have no `sp`, and `store.dirOf('sp')` does not exist.
    - `cancelling a repair keeps the game`: same with `nte`. `installed_games` still has `nte`, `statuses` has `nte`, and `jobs` has no `nte`.
    - `cancel without a running download changes nothing`: `cancel('zzz')` completes, and the state is identical.
- [ ] **Step 2: Run** `fvm flutter test test/pack_installer_test.dart test/packs_provider_test.dart`. Expected: FAIL, `PackCancel` undefined.
- [ ] **Step 3: Implement** as above.
- [ ] **Step 4: Run** the same tests plus `test/pack_startup_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `add pack install cancel`, then deploy.

### Task 3: Games panel: size, health bar, Install, Cancel

**Files:**
- Create: `mod_manager_flutter/lib/screens/components/pack_health_bar.dart`
- Modify: `mod_manager_flutter/lib/screens/components/games_panel.dart`
- Test: `mod_manager_flutter/test/games_panel_test.dart`

**Interfaces:**
- Consumes: Task 1 `PackStatus.bytes`, `health`, `PackCounts`; Task 2 `PacksNotifier.cancel`.
- Produces:
  - `class PackHealthBar extends StatelessWidget`:
    - `const PackHealthBar({super.key, required double value, required String label, int segments = 10})`.
    - `static int filledFor(double value, int segments)` returns `(value * segments).floor()`. It throws `ArgumentError` for a value outside `0..1` or segments outside `1..20`, so the bar is full only when every file matches.
    - Wrapped in `Semantics(label: label, value: '<round(value * 100)>%')`.
    - Segments are 8×10 px with a 2 px gap: filled `colorScheme.primary`, empty `colorScheme.outlineVariant`. No animation.
  - `GamesPanel` layout:
    - Games come in two groups. First the installed games (a status present, or a job running), in registry order. Then a `Not installed` label, shown only when a game is left, and the remaining games.
    - Row: `shortLabel`, then `displayName` over the existing state line. Then the size (`formatBytes(status.bytes)` when known, else nothing), the bar and the actions.
    - The bar is `value: job.progress, label: 'Download'` while a job runs, and `value: status.health, label: 'Pack health'` when installed. No bar when not installed.
  - Actions:
    - Running job: only `Cancel`, which calls `notifier.cancel(key)`.
    - Not installed: `Install`, which replaces `Add` and calls the same `install(key)`.
    - Installed: `Retry` after a failure or `Repair` when not usable, then `Remove…`.

- [ ] **Step 1: Write failing tests.** `_FakePacks` gains `final List<String> cancels` and a `cancel` override.
  - Rename `Add asks the notifier…` to `Install asks the notifier to install that game`. Every `'Add'` becomes `'Install'`.
  - `installed games come first, the rest under Not installed`: statuses `{nte, sp}`. The `dy` of `game-row-sp` < `Not installed` < `game-row-zzz`.
  - `a running download shows Cancel and its progress`: job `nte` running at 0.42. `inRow('nte', 'Cancel')` is found and `inRow('nte', 'Remove…')` is not. The row's `PackHealthBar.value == 0.42`. Tapping Cancel gives `fake.cancels == ['nte']`.
  - `a first install in progress is listed with the installed games`: no statuses, job `deadlock` running. `game-row-deadlock` is above `Not installed`.
  - `size and health come from the pack status`:
    - `nte` `PackStatus(PackState.ok, null, PackCounts(listed: 4, matching: 4, unexpected: 0, bytes: 37 << 20))`: `inRow('nte', formatBytes(37 << 20))` is found, bar value `1.0`.
    - `sp` damaged with `matching: 3, listed: 4`: bar value `0.75`.
  - `filledFor`: `(1.0, 10) → 10`, `(0.99, 10) → 9`, `(0.42, 10) → 4`, `(0, 10) → 0`. `(1.2, 10)` and `(0.5, 0)` throw `ArgumentError`.
  - The existing `find.textContaining('·')` → `findsNothing` stays.
- [ ] **Step 2: Run** `fvm flutter test test/games_panel_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** The panel must still fit the rail's 520 px dialog: the name column is `Expanded` with ellipsis.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `show pack size, health and cancel in games panel`, then deploy.

### Task 4: Shared settings widgets

**Files:**
- Create: `mod_manager_flutter/lib/screens/settings/settings_widgets.dart`, `mod_manager_flutter/lib/screens/settings/path_picker_field.dart`, `mod_manager_flutter/lib/screens/settings/hidden_mods_list.dart`
- Modify: `mod_manager_flutter/lib/services/config_service.dart`, `mod_manager_flutter/lib/services/mod_manager_service.dart`, `mod_manager_flutter/lib/games/zzz_module.dart`, `mod_manager_flutter/lib/games/wuwa_module.dart`, `mod_manager_flutter/lib/utils/state_providers.dart`; `mod_manager_flutter/lib/screens/settings_screen.dart`, which uses the new widgets and deletes `_buildPathField`, `_buildHiddenMods`, `_loadHiddenMods`, `_unhideMod`, `_hiddenModsByGame`, `_buildSectionTitle`, `_settingNote`, `_buildSettingRow`, `_featureCard`, `_featureHeader`, `_featureDescription`, `_buildRequirement`
- Test: `mod_manager_flutter/test/settings_widgets_test.dart`, `mod_manager_flutter/test/per_game_config_test.dart`

**Interfaces:**
- Produces:
  - `final configServiceProvider = FutureProvider<ConfigService>((ref) => ApiService.getConfigService());`
  - `ConfigService`:
    - `bool persistModSettingsOf(String gameKey)`: the game's own toggle, key `_perGame('persist_mod_settings', gameKey)`, `true` when absent.
    - `Future<bool> setPersistModSettingsOf(String gameKey, bool value)`.
    - `bool effectivePersistModSettings(String gameKey)`: `persistModSettings && persistModSettingsOf(gameKey)`.
  - `ModManagerService` activate and deactivate read `effectivePersistModSettings(_configService.currentGame)` where they read `persistModSettings` today. `currentGame` is what picks `modsPath` and `saveModsPath` there, so the flag follows the same game.
  - `settingsKeys` of ZZZ and WW gain `persist_mod_settings_zzz` / `persist_mod_settings_ww`, so removing a game leaves no config behind.
  - `persistModSettingsProvider`: an `AsyncNotifierProvider<PersistModSettingsNotifier, bool>` that loads `persistModSettings` through `configServiceProvider`. `Future<bool> set(bool value)` writes `setPersistModSettings` and updates the state only when that returned true. The General switch and both game toggles watch it, so a change on General reaches a mounted game page.
  - `settings_widgets.dart`, each with the same look as the private builder it replaces, and dark mode from `isDarkModeProvider`:
    - `SettingsSectionTitle(String title)`
    - `SettingNote(String text)`
    - `SettingRow({required String label, required Widget trailing})`
    - `FeatureCard({required List<Widget> children})`
    - `FeatureHeader({required IconData icon, required List<Color> gradient, required String title})`
    - `FeatureDescription(String text)`
    - `RequirementRow({required String icon, required String text, required Color color})`
    - `SettingsSaveButton({super.key, required VoidCallback? onPressed, required String label})`
  - `PathPickerField({super.key, required String label, required String hint, required TextEditingController controller, required VoidCallback onBrowse, required String browseLabel})`.
  - `HiddenModsList({super.key, required GameModule game})`:
    - Loads `config.hiddenMods(game.key)` through `configServiceProvider`.
    - A chip tap or its delete icon calls `config.setModHidden(game.key, name, false)` and reloads. When that returns false, a snackbar says `Could not show <name> again`.
    - Copy, verbatim from today:
      - Empty: `Nothing is hidden for <displayName>. Right-click a mod card and pick Hide to take it out of the grid without deleting it.`
      - Under the chips: `Click to show it again. A mod you also uninstalled comes back disabled - the copy in your library was never touched.`

- [ ] **Step 1: Write failing tests.**
  - `per_game_config_test.dart`, Review Focus 6:
    - `absent persist keys keep today's behaviour`: nothing set. `effectivePersistModSettings('zzz')` and `('ww')` are true, and so is `persistModSettingsOf` for both.
    - `the global persist switch off disables both games`: `setPersistModSettings(false)`, game toggles untouched. Both effective values false, both game toggles still true.
    - `a game persist toggle off disables only that game`: `setPersistModSettingsOf('ww', false)`. `effectivePersistModSettings('ww')` false, `('zzz')` true, `persistModSettings` true, and the stored key is `persist_mod_settings_ww`.
    - `removing zzz or ww clears its persist toggle`: `ZzzModule().settingsKeys` contains `persist_mod_settings_zzz`, `WuwaModule().settingsKeys` contains `persist_mod_settings_ww`.
  - `settings_widgets_test.dart`, with `ProviderScope(overrides: [configServiceProvider.overrideWith((ref) async => config)])` and `config = ConfigService(prefs, configDirectory: tmp.path)`:
  - `hidden mods list shows one game and brings a mod back`: `sp` hides `Alpha` and `Beta`, `nte` hides `Gamma`. `Alpha` and `Beta` are found, `Gamma` is not. Tapping `Alpha` gives `config.hiddenMods('sp') == ['Beta']`, and `Alpha` is gone.
  - `hidden mods list says when nothing is hidden`: the exact empty copy for `Silver Palace`.
  - `path picker shows its value and calls Browse`: the controller text is shown, and tapping `browseLabel` runs `onBrowse` once.
- [ ] **Step 2: Run** `fvm flutter test test/settings_widgets_test.dart test/per_game_config_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** and switch the old screen to these widgets. The old screen's behaviour does not change.
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test test/settings_widgets_test.dart test/per_game_config_test.dart test/games_panel_test.dart test/game_removal_test.dart`. Expected: clean, PASS.
- [ ] **Step 5: Commit** `add shared settings widgets`, then deploy.

### Task 5: Game pages move into the game modules

**Files:**
- Create:
  - `mod_manager_flutter/lib/screens/settings/auto_tag_section.dart`
  - `mod_manager_flutter/lib/games/zzz/zzz_settings_page.dart`, `mod_manager_flutter/lib/games/zzz/zzz_f10_section.dart`
  - `mod_manager_flutter/lib/games/wuwa/wuwa_settings_page.dart`
  - `mod_manager_flutter/lib/games/nte/nte_settings_page.dart`, `mod_manager_flutter/lib/games/nte/nte_loader_section.dart`
  - `mod_manager_flutter/lib/games/deadlock/deadlock_settings_page.dart`
  - `mod_manager_flutter/lib/games/silver_palace/silver_palace_settings_page.dart`
- Modify:
  - `mod_manager_flutter/lib/games/game_module.dart` and the five modules.
  - `mod_manager_flutter/lib/screens/settings/settings_widgets.dart`
  - `mod_manager_flutter/lib/screens/settings_screen.dart`:
    - Each game section's children become `[module.buildSettingsPage()]`.
    - Delete the nine path controllers, every `pick…` and `detect…` method, `saveConfig`, the Save button, the symlink info, the persist row, auto-tag, F10, the NTE loader code and the Deadlock tools.
    - `_exclusionPaths` reads `config.nteGamePath`.
- Test: `mod_manager_flutter/test/game_settings_pages_test.dart`

**Interfaces:**
- Consumes: Task 4 widgets and `configServiceProvider`.
- Produces:
  - `GameModule`: `Widget buildSettingsPage();`, importing `package:flutter/widgets.dart`. Each module returns its `const …SettingsPage()`.
  - A page is a `Column(mainAxisSize: MainAxisSize.min)`: the caller scrolls and shows the title. It loads config in `initState`, shows a `CircularProgressIndicator` until loaded, and owns its controllers.
  - `AutoTagSection({super.key, required GameModule game})`:
    - Today's card, example, run button, progress dialog and summary, moved.
    - The roster is `GameRoster.of(game.type)`.
    - The button is enabled only when `ref.watch(selectedGameProvider) == game.type`. Otherwise it is disabled, with the note `Select <displayName> in the sidebar to tag its mods.`
    - A local busy flag replaces the old screen-wide `isLoading`.
  - `settings_widgets.dart` gains:
    - `PersistModSettingsRow()`: the global switch and note text from today, for General (placed in Task 6). It writes through `persistModSettingsProvider.notifier.set`, and a false result leaves the switch as it was and shows `settings.errors.generic`.
    - `GamePersistModSettingsRow({required GameModule game})`: the same label, for the ZZZ and WW pages. It writes `setPersistModSettingsOf(game.key, …)`, a false result reverts and shows `settings.errors.generic`. While `persistModSettingsProvider` is false the switch is disabled and the note `Turned off in General` is shown under it.
    - `SymlinkInfo()`: the `settings.info.symlinks` box.
  - `ZzzF10Section()`: today's F10 card, status switch (`autoF10ReloadProvider`), Install dependencies, Show instructions and the instructions dialog.
  - `NteLoaderSection()`:
    - Today's loader status, Anticensor and Hide UID switches, Install / Reinstall, Remove loader, Clean game folder with its dialog, and `.asi` names. The `packsProvider` gate and `nteFilesDamagedMessage` come along.
    - Without a valid game folder it shows `Set a valid game folder to manage the mod loader.`
    - `_friendlyError` moves here verbatim.
    - The NTE page places it as `KeyedSubtree(key: const ValueKey('setting-nte_loader'), child: NteLoaderSection(key: ValueKey(savedGamePath)))`, so a saved new folder rebuilds the section and the inventory key stays fixed.
- Page contents, in order. Labels, hints, snackbars and validators are today's.

| Page | Contents | Save writes |
|---|---|---|
| ZZZ | path `mods_path` (`settings.paths.mods`), path `save_mods_path` (`settings.paths.save_mods`), save, `symlink_info`, `persist_mod_settings_zzz`, `auto_tag`, `settings.sections.auto_f10` title + `auto_f10` (status), `f10_install_dependencies`, `f10_instructions`, `Hidden mods` title + `hidden_mods` | `setZzzPaths` |
| WW | path `mods_path_ww`, path `save_mods_path_ww`, save, `symlink_info`, `persist_mod_settings_ww`, `auto_tag`, `hidden_mods` | `setWwPaths` |
| NTE | path `game_path_nte` (Browse validates with `NteGameDetection`, snackbar `nte.setup.invalid_folder`), path `library_path_nte` (shows `NteModManager.resolveLibraryPath`), save, `auto_tag`, `nte_loader`, `hidden_mods` | `setNteGamePath`, `setNteLibraryPath` |
| Deadlock | path `game_path_deadlock` (`Deadlock folder`, `DeadlockDetection`), path `library_path_deadlock` (`Mod library`, shows `DeadlockModManager.resolveLibraryPath`), save, `deadlock_detect`, `deadlock_repair_gameinfo` + note, `hidden_mods` | `setDeadlockGamePath`, `setDeadlockLibraryPath` |
| SP | path `game_path_sp` (`Silver Palace folder`, `SilverPalaceDetection`), `sp_detect`, save, `hidden_mods` | `setGamePathOf('sp', …)` |

  Save: any setter returning false throws `StateError('could not save <label>')`, shown with `settings.errors.generic` in red. Success shows `settings.save_success`, floating, width 200, as today.

- [ ] **Step 1: Write the failing test.** `game_settings_pages_test.dart` is one `testWidgets`, like `welcome_setup_test.dart`, because the l10n delegate loads `en.json` through `rootBundle`. It uses the l10n delegates, a `configServiceProvider` override on a temp config, and a 1400×1000 surface.
  - The test holds its own map from game key to path keys, taken from the "Save writes" table: `zzz: [mods_path, save_mods_path]`, `ww: [mods_path_ww, save_mods_path_ww]`, `nte: [game_path_nte, library_path_nte]`, `deadlock: [game_path_deadlock, library_path_deadlock]`, `sp: [game_path_sp]`.
  - For each module in `GameRegistry.modules`:
    1. Pump `module.buildSettingsPage()` inside a `SingleChildScrollView`.
    2. For each of its path keys, create `<tmp>/<key>` and enter it into `setting-path-<key>`'s `TextField`.
    3. Tap `setting-save`.
    4. `expect(config.debugSnapshot()[key], '<tmp>/<key>')` for all nine path keys (Review Focus 1).
  - With `selectedGameProvider` at `GameType.zzz`, the ZZZ page's auto-tag button is enabled. The WW page's is disabled, and `Select Wuthering Waves in the sidebar to tag its mods.` is shown (Review Focus 5).
  - Tapping `persist_mod_settings_zzz`'s switch on the ZZZ page gives `config.persistModSettingsOf('zzz') == false`, while `persistModSettings` and `persistModSettingsOf('ww')` stay true (Review Focus 6).
  - With `persist_mod_settings` false in the config before pumping, the WW page's `persist_mod_settings_ww` switch is disabled and `Turned off in General` is shown.
  - `find.textContaining('·')` → `findsNothing` on every page.
- [ ] **Step 2: Run** `fvm flutter test test/game_settings_pages_test.dart`. Expected: FAIL, `buildSettingsPage` undefined.
- [ ] **Step 3: Implement** the pages, the module overrides and the old-screen cut.
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test`. Expected: clean, all pass.
- [ ] **Step 5: Commit** `move game settings into game modules`, then deploy. Open Settings in "Modlinq (Dev)": each installed game's section shows its page.

### Task 6: Settings shell with General, Games and Maintenance

**Files:**
- Create:
  - `mod_manager_flutter/lib/screens/settings/settings_screen.dart` (shell)
  - `mod_manager_flutter/lib/screens/settings/settings_pages.dart`
  - `mod_manager_flutter/lib/screens/settings/general_page.dart`, `games_page.dart`, `maintenance_page.dart`
  - `mod_manager_flutter/lib/screens/settings/defender_exclusions_button.dart`, `uninstall_card.dart`
- Delete: `mod_manager_flutter/lib/screens/settings_screen.dart`
- Modify: `mod_manager_flutter/lib/main.dart:15`, so the import becomes `screens/settings/settings_screen.dart`
- Test: `mod_manager_flutter/test/settings_pages_test.dart`, `mod_manager_flutter/test/settings_screen_test.dart`

**Interfaces:**
- Consumes: Tasks 3 to 5.
- Produces, in `settings_pages.dart` (pure, no widgets):
  - `const String generalPage = 'general', gamesPage = 'games', maintenancePage = 'maintenance';`
  - `List<String> settingsPageIds(PacksState packs)`: the three app pages, then every key of `packs.statuses` in registry order. It throws `StateError` for a key `GameRegistry.byKey` does not know (the 1bef4a3 checks).
  - `String initialSettingsPage(PacksState packs, GameType selected)`: `selected.key` when installed, else `gamesPage`.
  - `String visibleSettingsPage(String wanted, List<String> ids)`: `wanted` when in `ids`, else `gamesPage`.
- `SettingsScreen` (shell, same class name, so `main.dart` keeps `const SettingsScreen(key: ValueKey('settings'))`):
  - Header: `settings.title`, as today. A spinner shows until `packs.ready`.
  - Left column, 200 px. Group `App` holds `General`, `Games <installed>/<total>` and `Maintenance`. Group `Game settings` holds one entry per installed game, titled `displayName`, with a trailing `<n>%` while its job runs.
  - Page area: an `IndexedStack` with one child per id. Each child is `KeyedSubtree(key: ValueKey('settings-page-<id>'))` holding a padded `SingleChildScrollView` that has the page title, then the page. Non-selected children are wrapped in `ExcludeFocus(excluding: true)`. Game pages come from `GameRegistry.byKey(id)!.buildSettingsPage()`, with a `StateError` when the lookup is null.
  - The selected id passes through `visibleSettingsPage` on every build.
- Pages and their control ids:
  - `GeneralSettingsPage`:
    - `language`: selector and change flow as today.
    - `dark_mode`: `isDarkModeProvider`.
    - `persist_mod_settings`: `PersistModSettingsRow()`, the global switch.
    - `test_channel`: switch + note, `setTestChannel` checked.
    - `update_check`: the version row with Check for updates / Install, reading `config.testChannel`.
  - `GamesSettingsPage`:
    - Lead: `Each game is a pack downloaded from the Modlinq release you are on. Removing one deletes its pack and the files Modlinq put into the game folder, and asks whether to keep its mod library. Your game install is not touched.`
    - `games_panel`: `GamesPanel`.
  - `MaintenanceSettingsPage`:
    - `check_files`: label `Check files`, today's `_checkAndRepairInstall` / `_checkAndRepairPack`, then `unawaited(ref.read(packsProvider.notifier).refresh())`.
    - `Diagnostics` title with today's log file box, plus `copy_log`, `open_log_folder`, `export_report` and `write_test_entry`.
    - `defender`: `DefenderExclusionsButton`, built only when `DefenderExclusions().supported`. Paths use `config.nteGamePath`.
    - `Uninstall` title + `uninstall`: `UninstallCard`, today's text, step dialogs, confirmation and `exit(0)`.
- Copy changes:
  - Defender add snackbar: `Added <n> exclusion(s). Run "Check files" next.`
  - The NTE loader's friendly error: `A file Modlinq ships is missing, which almost always means antivirus removed it. Use "Check files" under Maintenance.`
- The settings screen no longer uses `flutter_staggered_animations` or the animated loading badge. The dependency stays, because `main.dart` and `character_cards_list_widget.dart` still use it.

- [ ] **Step 1: Write failing tests.**
  - `settings_pages_test.dart`, plain `test`s:
    - statuses `{nte, sp}` → `[general, games, maintenance, nte, sp]`.
    - statuses `{sp, zzz}` → `zzz` before `sp`.
    - statuses `{minecraft}` → `StateError`.
    - `initialSettingsPage` → `nte` with `nte` selected and installed, `games` with `zzz` selected and not installed.
    - `visibleSettingsPage('sp', [general, games, maintenance, nte]) == 'games'`.
  - `settings_screen_test.dart`, one `testWidgets` with l10n, a temp config with all nine paths set to temp dirs, and a fake `packsProvider` with `ready: true` and all five games `ok`:
    1. **Inventory** (Review Focus 1). The test holds the list itself, so a dropped control fails it. For each entry, tap `settings-nav-<page>`, pump, and expect each `setting-<id>` once inside `settings-page-<page>`:
       - `general`: `language`, `dark_mode`, `persist_mod_settings`, `test_channel`, `update_check`
       - `games`: `games_panel`
       - `maintenance`: `check_files`, `copy_log`, `open_log_folder`, `export_report`, `write_test_entry`, `uninstall`; `defender` found only when `Platform.isWindows`
       - `zzz`: `path-mods_path`, `path-save_mods_path`, `save`, `symlink_info`, `persist_mod_settings_zzz`, `auto_tag`, `auto_f10`, `f10_install_dependencies`, `f10_instructions`, `hidden_mods`
       - `ww`: `path-mods_path_ww`, `path-save_mods_path_ww`, `save`, `symlink_info`, `persist_mod_settings_ww`, `auto_tag`, `hidden_mods`
       - `nte`: `path-game_path_nte`, `path-library_path_nte`, `save`, `auto_tag`, `nte_loader`, `hidden_mods`
       - `deadlock`: `path-game_path_deadlock`, `path-library_path_deadlock`, `save`, `deadlock_detect`, `deadlock_repair_gameinfo`, `hidden_mods`
       - `sp`: `path-game_path_sp`, `sp_detect`, `save`, `hidden_mods`
    2. **Unsaved edit survives a page switch** (Review Focus 2): type `/edited` into ZZZ's `path-mods_path`, open `general`, open `zzz`. The field still reads `/edited`, and `config.zzzModsPath` is unchanged.
    3. **Removal while open** (Review Focus 3): open `sp`, then set the fake state without `sp`. `settings-page-games` is shown, there is no `settings-nav-sp`, and `tester.takeException()` is null.
    4. **Test channel**: tapping the `test_channel` switch gives `config.testChannel == true`.
    5. **Persist, General wins** (Review Focus 6): tap General's `persist_mod_settings` switch, open `zzz`. `config.persistModSettings == false`, the `persist_mod_settings_zzz` switch is disabled and `Turned off in General` is shown.
    6. `find.textContaining('·')` → `findsNothing`.
- [ ] **Step 2: Run** `fvm flutter test test/settings_pages_test.dart test/settings_screen_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the shell and pages, delete the old file, and fix the `main.dart` import.
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test`. Expected: `No issues found!`, all pass.
- [ ] **Step 5: Commit** `split settings into shell and pages`, then deploy.

### Task 7: Whole-branch check and dev-channel run

- [ ] **Step 1:** `fvm flutter analyze` → `No issues found!`; `fvm flutter test` → all pass.
- [ ] **Step 2:** Close "Modlinq (Dev)", run `~/.local/bin/modlinq-channel dev /home/higa/project/Mod-manager-settings`, then start the launcher (`env XDG_DATA_HOME=/home/higa/.local/share/modlinq-profiles/dev /home/higa/.local/opt/modlinq-dev/modlinq`). Never start it against the real profile.
- [ ] **Step 3, walk:**
  1. Every nav entry opens its page, and the game entries match the installed games.
  2. Games shows sizes and full bars.
  3. Install a game that is not installed, and press Cancel if the row shows it in time: the row is back under `Not installed`. Then `ls -a ~/.local/share/modlinq-profiles/dev/modlinq/packs` shows no `.staging-*`, `.download-*` or `.old-*`. The deploy puts packs next to the bundle, so the install is local and may finish before Cancel can be pressed. Report whether Cancel was exercised or is covered by tests only.
  4. Install it to the end, then remove it with "Keep my mods" ticked.
  5. Check files reports each pack.
  6. A typed path survives a switch to General and back. Save writes it, and reopening Settings shows it.
- [ ] **Step 4:** Report which of these were exercised and anything that misbehaved. Restore anything in the dev profile that the run changed and the user did not ask for.
