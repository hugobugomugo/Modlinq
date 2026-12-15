# Game packs Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every game's files (character icons, NTE loader, NTE bundled mods) leave the app bundle and become packs that are downloaded, verified, repaired and removed per game. The Windows installer, the first-run screen and the sidebar let the user pick games. Existing users migrate without losing anything.

**Architecture:** Packs are zips with a `manifest.json`, built by `tool/build_packs.dart` from `mod_manager_flutter/packs/<key>/` (moved there from `assets/` with `git mv`) and uploaded with each release. A `PackStore` owns `<appData>/packs/<key>/` (verify, swap, leftovers). A `PackInstaller` gets a zip from `packs/` next to the exe or from the release tagged `v<appVersion>`, checks its sha256, extracts into staging in an isolate, checks the manifest and swaps it in. `installed_games` in config is the user's intent. `GameRegistry.installed(config)` replaces "all modules minus hidden" everywhere a game list is shown. Removal per game goes through new `GameModule` members, which `UninstallWiring` also uses.

**Tech Stack:** Flutter 3.44.8 (`fvm flutter`), Dart isolates, `archive` 4, `crypto` 3, `http` 1 (`package:http/testing.dart` MockClient in tests), Riverpod 3, Inno Setup 6, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-15-game-packs-design.md`, section 1 (Game packs), plus Anti-goals and Constraints.

## Global Constraints

- Pack keys are `GameType.key`: `zzz`, `ww`, `nte`, `deadlock`, `sp`. Never renamed.
- Pack zip name: `modlinq-<version>-pack-<key>.zip`. Manifest file name inside: `manifest.json`, with fields `key`, `version`, `files` (each `path`, `bytes`, `sha256`). `path` is posix and pack-relative.
- Pack contents, in the repo at `mod_manager_flutter/packs/<key>/<folder>/`, exactly the layout inside the zip: `zzz`: `characters`; `ww`: `characters_ww` (empty, so not in git; the tool still builds an empty `ww` pack); `nte`: `characters_nte`, `nte_loader`, `nte_bundled`; `deadlock`: `characters_deadlock`; `sp`: `characters_sp`. Moved from `assets/` with `git mv` in Task 1; `pubspec.yaml` stops bundling them.
- Seamless upgrade, checked in Task 10:
  - An existing user who updates (in-app updater, installer or AUR) starts the new version with every installed NTE loader, enabled mod, library, path and setting intact.
  - Wanted packs download in the background. Until they land, character icons show placeholders and nothing else is blocked.
  - Offline, everything except icons and NTE loader/bundled-mod installs keeps working, and the downloads retry from the Games panel.
- Stays bundled: `assets/icon.png`, `assets/app_icon.ico`, `assets/l10n/`, `assets/mod_images/`.
- Pack folder: `<appData>/packs/<key>/`, i.e. `p.join(PathHelper.getAppDataPath(), 'packs', key)`. Staging: `<appData>/packs/.staging-<key>`. Aside during swap: `<appData>/packs/.old-<key>`. Download: `<appData>/packs/.download-<key>.zip`.
- Local source: `<installDir>/packs/modlinq-<version>-pack-<key>.zip` with `<installDir>/packs/SHA256SUMS.txt`. Remote source: `https://api.github.com/repos/hugobugomugo/Modlinq/releases/tags/v<version>`, sum from the release body first, `SHA256SUMS.txt` asset second. No sum → refuse. Never `UpdateService.findReleaseFor`.
- `<version>` is `appVersion` from `lib/core/app_version.dart`; CI stamps dev versions into that file before building, so the tool reads it from there.
- Config key `installed_games` (string list). `null` means "never decided". `game_hidden` is read once by migration and then removed.
- Installer choice file: `{app}\selected-games.txt`, one key per line.
- Hashing, downloading, extracting and pack verification run in `Isolate.run`. Never on the UI isolate.
- A pack is used only after its zip sha256 and every manifest entry are verified.
- Every new function: bounded loops, two or more runtime checks (throw or error return, no `assert`), every return value used or discarded with `final _ =`, at most ~60 lines, `fvm flutter analyze` clean.
- Commits: one line, subject only, no trailers.

## Review Focus

1. Offline first start after the update: migration cannot download. The wanted games must still be listed (pack state `missing`, Repair offered), the mods screens must work, and nothing game-side is touched. Test in Task 7.
2. Download dies or checksum mismatches while updating an existing pack: the old pack must stay intact and usable, and staging and download must be gone. Test in Task 3.
3. The user removes the selected game, or removes every game: the selection moves to another installed game, or the main area shows the Games panel. No crash and no empty rail with a dead screen. Test in Task 6 (`fallbackGame`).
4. "Keep my mods" unticked and the library path is `/`, `$HOME`, the app data folder, the install folder, or a parent of any of them: never delete it. Test in Task 6.
5. Game running under Wine with `argv[0]` = `Z:\games\SP\SilverPalaceClient-Win64-Shipping.exe`, or as a Linux path: removal is refused. `/proc` entries that vanish mid-scan do not throw. Test in Task 5.

---

### Task 1: Pack manifest and build tool

**Files:**
- Create: `mod_manager_flutter/lib/packs/pack_contents.dart`, `mod_manager_flutter/lib/packs/pack_manifest.dart`, `mod_manager_flutter/tool/build_packs.dart`
- Modify: `mod_manager_flutter/pubspec.yaml` (drop `assets/characters*/`, `assets/nte_loader/`, `assets/nte_bundled/...`, `assets/integrity.json`)
- Test: `mod_manager_flutter/test/pack_manifest_test.dart`, `mod_manager_flutter/test/build_packs_test.dart`

**Interfaces:**
- Produces (pure `dart:io` + `crypto`, no Flutter imports, so the tool can import them):
  - `const List<String> packKeys = ['zzz', 'ww', 'nte', 'deadlock', 'sp']` (a test asserts it equals `GameType.values.map((g) => g.key)`)
  - `String packZipName(String version, String key)`
  - `const String packManifestName = 'manifest.json'`
  - `class PackFile { final String path; final int bytes; final String sha256; }`
  - `class PackManifest { final String key; final String version; final List<PackFile> files; String encode(); static PackManifest decode(String json); }`. `decode` throws `FormatException` on anything malformed.
  - `PackManifest buildManifestSync(String dir, String key, String version)`: walks `dir`, skips `manifest.json`, sorts by path, throws `StateError` above 10000 files
  - `String? checkDirSync(String dir, PackManifest manifest)`: null when every listed file matches in bytes and sha256 and nothing unlisted exists besides `manifest.json`, else the first problem as text (`missing <path>`, `changed <path>`, `unexpected <path>`)
  - tool: `List<File> buildPacks({required String packsRoot, required String outDir, required String version})` zips `<packsRoot>/<key>/` for every `packKeys` entry (a missing folder gives an empty pack) and writes every zip plus `SHA256SUMS.txt` (`<sha256>  <zip name>` per line) into `outDir`. `main` reads `appVersion` from `lib/core/app_version.dart` with `RegExp(r"appVersion = '([^']+)'")` and takes `--out <dir>` (default `build/packs`).

- [ ] **Step 0: Move the sources.**
  - `git mv assets/characters packs/zzz/characters`
  - `git mv assets/characters_nte assets/nte_loader assets/nte_bundled packs/nte/`
  - `git mv assets/characters_deadlock packs/deadlock/`
  - `git mv assets/characters_sp packs/sp/`
  - Commit `move game files into packs folder` together with the pubspec change from Step 3, so no commit bundles files that are gone.
- [ ] **Step 1: Write failing tests.** `pack_manifest_test.dart`: build → encode → decode round trip keeps every field. `checkDirSync` returns null for an untouched dir, `missing nte_loader/loader.asi` after a delete, `changed ...` after one byte flipped, `unexpected extra.txt` for an added file. `decode('{"key":1}')` throws `FormatException`. `build_packs_test.dart`: fixture `packs/zzz/characters/a.png` + `packs/nte/nte_loader/loader.asi`. `buildPacks(..., version: '9.9.9')` writes 5 zips named `modlinq-9.9.9-pack-<key>.zip`, including an empty `ww`. The `nte` zip holds `manifest.json` with key `nte` and version `9.9.9`. Every line of `SHA256SUMS.txt` matches the zip's real sha256.
- [ ] **Step 2: Run** `fvm flutter test test/pack_manifest_test.dart test/build_packs_test.dart`. Expected: FAIL, missing files.
- [ ] **Step 3: Implement.** Zip with `ZipFileEncoder` from `package:archive/archive_io.dart`, entries at pack-relative posix paths. Remove the pack folders, `integrity.json` and the `nte_bundled` lines from `pubspec.yaml`.
- [ ] **Step 4: Run** the same tests and `fvm dart run tool/build_packs.dart --out /tmp/packs-check`. Expected: PASS, 5 zips + `SHA256SUMS.txt`.
- [ ] **Step 5: Commit** `add game pack manifest and build tool`

### Task 2: Pack store

**Files:**
- Create: `mod_manager_flutter/lib/packs/pack_store.dart`
- Test: `mod_manager_flutter/test/pack_store_test.dart`

**Interfaces:**
- Consumes: Task 1 `PackManifest`, `checkDirSync`.
- Produces:
  - `enum PackState { ok, outdated, missing, damaged }`. `outdated` = files intact, manifest version ≠ app version (still usable). `missing` = no folder. `damaged` = folder present, manifest unreadable, key wrong or `checkDirSync` non-null.
  - `class PackStatus { final PackState state; final String? detail; bool get usable => state == PackState.ok || state == PackState.outdated; }`
  - `class PackStore { PackStore(String root); static String defaultRoot(); String dirOf(String key); Future<PackStatus> verify(String key, String appVersion); static PackStatus verifyDirSync(String dir, String key, String version); Future<void> swapIn(String key, String stagingDir); Future<List<String>> removeLeftovers(Set<String> installed); Future<bool> delete(String key); }`
  - `verify` runs `verifyDirSync` in `Isolate.run`. `dirOf` throws `ArgumentError` for a key not in `packFolders`.
  - `swapIn`: delete a stale `.old-<key>`, rename current → `.old-<key>`, rename staging → `<key>`, delete `.old-<key>`. If the second rename fails, rename `.old-<key>` back and rethrow.
  - `removeLeftovers` deletes every child of root that is not in `installed`, plus all `.staging-*`, `.old-*` and `.download-*` entries, at most 64 entries. Returns what it deleted.

- [ ] **Step 1: Write failing tests:** `verify` on a fresh pack → `ok`; with manifest version `1.0.0` against `2.0.0` → `outdated` and `usable` true; no folder → `missing`; one byte flipped → `damaged` with detail `changed ...`; manifest key `zzz` in folder `nte` → `damaged`. `swapIn` replaces content and leaves no `.old-nte`. `removeLeftovers({'nte'})` deletes `zzz/`, `.staging-sp/` and `.download-ww.zip`, keeps `nte/`. `dirOf('minecraft')` throws `ArgumentError`.
- [ ] **Step 2: Run** `fvm flutter test test/pack_store_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** as above. `defaultRoot()` = `p.join(PathHelper.getAppDataPath(), 'packs')`.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `add pack store`

### Task 3: Pack sources and installer

**Files:**
- Create: `mod_manager_flutter/lib/packs/pack_source.dart`, `mod_manager_flutter/lib/packs/pack_installer.dart`
- Test: `mod_manager_flutter/test/pack_source_test.dart`, `mod_manager_flutter/test/pack_installer_test.dart`

**Interfaces:**
- Consumes: Task 1 `packZipName`, tool `buildPacks` (tests build real zips with it), Task 2 `PackStore`, `UpdateService.parseChecksums`, `downloadFile` (`lib/services/file_download.dart`), `ArchiveService.extractZipSync`, `ArchiveService.removeLinks`.
- Produces:
  - `class PackSource { final String? localZip; final String? url; final String fileName; final String expectedSha256; }`, exactly one of `localZip`/`url` set
  - `static PackSource? PackSource.local(String installDir, String key, String version)`: null when the zip is absent. Throws `StateError('no sha256 for <zip>')` when the zip is there but `SHA256SUMS.txt` lacks it.
  - `static Future<PackSource> PackSource.remote(http.Client client, String key, String version)`: GETs the tag URL with headers `Accept: application/vnd.github+json`, `User-Agent: modlinq-packs`. Non-200 → `HttpException('no release v<version>: <status>')`. Asset missing → `StateError('release v<version> has no pack for <key>')`. Sum from body via `parseChecksums`, else from the `SHA256SUMS.txt` asset, else `StateError('no sha256 for <zip>')`.
  - `class PackInstaller { PackInstaller({required PackStore store, required String installDir, required String appVersion, http.Client? client}); Future<PackStatus> install(String key, {SendPort? progress}); }`
- Algorithm for `install`, in this order:
  1. Source is `local` or else `remote`.
  2. Remote: `downloadFile` + sha256 in one `Isolate.run` into `.download-<key>.zip`, sending whole percents to `progress`. Local: sha256 of the zip in `Isolate.run`.
  3. Sum mismatch: delete the download, throw `StateError('checksum mismatch for <zip>')`.
  4. In one `Isolate.run`: delete `.staging-<key>` if present, `extractZipSync`, then `verifyDirSync(staging, key, appVersion)`. Run `removeLinks(staging)` before the verify.
  5. State not `ok`: delete staging, throw `StateError('pack <key> failed verification: <detail>')`.
  6. `swapIn`, delete the download, return `PackStatus(ok)`.
  7. Every failure path deletes staging and the download. The installed pack is never touched before step 6.

- [ ] **Step 1: Write failing tests.**
  - `pack_source_test.dart`, all with `MockClient`:
    - `remote` picks the asset URL and the sum from the body.
    - Body without sums: falls back to the `SHA256SUMS.txt` asset.
    - 404: `HttpException`.
    - No pack asset: `StateError`.
    - `local`: present zip + sums → `localZip` set; zip without its line → `StateError`.
  - `pack_installer_test.dart`, local source built with `buildPacks` into `<tmp>/install/packs`:
    - Installs `sp` → `ok`, files under `<root>/sp/characters_sp/`.
    - A wrong line in `SHA256SUMS.txt` throws, and a previously installed `sp` still verifies `ok` with no `.staging-sp` / `.download-sp.zip` left (Review Focus 2).
    - A zip built with version `0.0.1` against app `9.9.9` is refused.
- [ ] **Step 2: Run** `fvm flutter test test/pack_source_test.dart test/pack_installer_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** as above.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `add pack installer`

### Task 4: Packs replace bundled game files

**Files:**
- Modify: `lib/utils/game_roster.dart` (`assetFolder` becomes pack-relative, e.g. `characters_nte`; `iconPathFor` returns `p.join(PackStore.defaultRoot(), <key>, assetFolder, '<id>.png')`), `lib/screens/components/character_cards_list_widget.dart:409` and `lib/screens/mods_screen.dart:1649` (`Image.asset` → `Image.file(File(path))`, same `errorBuilder` placeholders), `lib/services/nte_loader_installer.dart:67-69` (keys `nte_loader/loader.asi`, `nte_loader/subloader.dll`, `nte_loader/loader.dll`), `lib/services/nte_bundled_mods.dart:65,69` and `lib/services/nte_loader_service.dart:141-144` (drop the `assets/` prefix), `lib/services/nte_loader_service.dart:51` (default source `DirectoryFileSource(PackStore.defaultRoot()/nte)`), `lib/services/bundled_files.dart` (delete `BundledAssetCache`, drop the `rootBundle` import), `lib/screens/settings_screen.dart` ("Check & repair installation" runs `PackStore.verify` for every `packFolders` key whose folder exists and reinstalls `damaged` ones with `PackInstaller.install`, one at a time, reporting per key), `lib/services/diagnostics_report.dart` (`bundle` section lists `key state detail` for every `packFolders` key)
- Delete: `assets/integrity.json`, `tool/gen_integrity.dart`, `lib/services/integrity_service.dart`, `lib/services/integrity_repair.dart`, `test/integrity_manifest_test.dart`, `test/integrity_repair_test.dart`, `test/integrity_service_test.dart`. Integrity of the loader is now the pack manifest. Branch 4 adds the other scopes.
- Test: update `test/game_roster_test.dart`, `test/nte_mods_adapter_test.dart` (icon paths end with `packs/<key>/characters_<x>/<id>.png`), `test/character_assets_test.dart` (reads `packs/<key>/<assetFolder>/<id>.png` sources), `test/nte_loader_installer_test.dart`, `test/nte_loader_auto_install_test.dart`, `test/nte_bundled_mods_test.dart` (fixtures without the `assets/` prefix), `test/diagnostics_report_test.dart`

**Interfaces:**
- Consumes: Task 2 `PackStore.defaultRoot()`, `PackStore.verify`; Task 3 `PackInstaller.install`.
- Produces: `GameRoster.packKey` (the `GameType.key`), `String GameRoster.iconPathFor(String id)` as an absolute path.

- [ ] **Step 1: Update the listed tests to the new paths.** Add to `game_roster_test.dart`: `expect(GameRoster.of(GameType.silverPalace).iconPathFor('red_rose'), endsWith(p.join('packs', 'sp', 'characters_sp', 'red_rose.png')))`.
- [ ] **Step 2: Run** `fvm flutter test`. Expected: FAIL in those files only.
- [ ] **Step 3: Implement** the modifications and deletions above.
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test`. Expected: no issues, all pass.
- [ ] **Step 5: Commit** `load game files from packs`

### Task 5: Running-game check on Linux

**Files:**
- Modify: `lib/services/game_process_watch.dart`
- Test: `test/game_process_watch_test.dart`

**Interfaces:**
- Produces: `GameProcessWatch({..., String procRoot = '/proc'})`. On Linux `isRunning(exe)` reads `<procRoot>/<digits>/cmdline`, at most 65536 entries. It takes argv[0] up to the first `\0`, splits it on both `/` and `\`, and compares the last part to `exe` ignoring case. Unreadable or vanished entries are skipped. Windows keeps `tasklist`. Other platforms: false.

- [ ] **Step 1: Write failing tests** with a fake proc root (`<tmp>/123/cmdline`):
  - `Z:\games\SP\SilverPalaceClient-Win64-Shipping.exe\0-foo\0` → true.
  - `/home/u/Deadlock/game/bin/win64/deadlock.exe\0` → true for `deadlock.exe`.
  - `bash\0-c\0pgrep deadlock.exe\0` → false.
  - A non-numeric entry `self/` is ignored.
  - A `cmdline` that is a directory is skipped without throwing.
- [ ] **Step 2: Run** `fvm flutter test test/game_process_watch_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** `supported` defaults to `Platform.isWindows || Platform.isLinux`. Tests pass `supported: true`.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `detect running games on linux`

### Task 6: Installed games and removal

**Files:**
- Modify: `lib/services/config_service.dart` (`List<String>? get installedGames`, `Future<bool> setInstalledGames(List<String>)`, `Future<bool> removeKeys(List<String>)`. Keep `hiddenGames` read-only for migration, delete `setHiddenGames`.), `lib/games/game_registry.dart` (`static List<GameModule> installed(ConfigService config)` in registry order; `static GameType? fallbackGame(ConfigService config, GameType removed)`), `lib/games/game_module.dart` and every module (new members below), `lib/services/uninstall_wiring.dart` (`_removeInjections` loops over `GameRegistry.modules` calling `removeGameChanges` through `_attempt`)
- Create: `lib/packs/game_removal.dart`
- Test: `test/installed_games_test.dart`, `test/game_removal_test.dart`; `test/uninstall_service_test.dart` stays green

**Interfaces:**
- Produces on `GameModule`:
  - `List<String> get processNames`
  - `List<String> get settingsKeys` (always deleted)
  - `List<String> get libraryKeys` (deleted only when mods are not kept)
  - `String? libraryPath(ConfigService config)`
  - `Future<void> removeGameChanges(ConfigService config)` (the code moves out of `UninstallWiring._removeInjections`; ZZZ/WW reuse `_removeLinks`)
- Values:

| key | processNames | settingsKeys | libraryKeys | libraryPath |
|---|---|---|---|---|
| zzz | `ZenlessZoneZero.exe` | `save_mods_path`, `active_mods`, `hidden_mods_zzz` | `mods_path`, `mod_character_tags`, `favorite_mods`, `marketplace_installed_zzz` | `mods_path` |
| ww | `Client-Win64-Shipping.exe` | `save_mods_path_ww`, `active_mods_ww`, `hidden_mods_ww` | `mods_path_ww`, `mod_character_tags_ww`, `favorite_mods_ww`, `marketplace_installed_ww` | `mods_path_ww` |
| nte | `NTEGlobalGame.exe`, `NTEGame.exe`, `NTETWGame.exe` | `game_path_nte`, `enabled_mods_nte`, `hidden_mods_nte`, `anticensor_nte`, `hide_uid_nte` | `library_path_nte`, `mod_categories_nte`, `favorite_mods_nte`, `marketplace_installed_nte` | `NteModManager.resolveLibraryPath` |
| deadlock | `deadlock.exe` | `game_path_deadlock`, `hidden_mods_deadlock` | `library_path_deadlock`, `mod_categories_deadlock`, `slots_deadlock`, `favorite_mods_deadlock`, `marketplace_installed_deadlock` | `DeadlockModManager.resolveLibraryPath` |
| sp | `SilverPalaceClient-Win64-Shipping.exe` | `game_path_sp`, `enabled_mods_sp`, `hidden_mods_sp`, `notice_shown_sp_anticheat` | `library_path_sp`, `mod_categories_sp`, `favorite_mods_sp`, `marketplace_installed_sp` | `SilverPalaceModManager.resolveLibraryPath` |

  `mod_persist_states` is shared by ZZZ and WW and is never removed.
- `class RemovalReport { final List<String> done; final Map<String, String> failed; final bool refusedRunning; }`
- `class GameRemoval { GameRemoval({required ConfigService config, required PackStore store, GameProcessWatch? processes, required List<String> protectedPaths}); Future<RemovalReport> remove(GameModule module, {required bool keepMods}); static bool isSafeToDelete(String path, List<String> protectedPaths); }`
- Order inside `remove`:
  1. Any `processNames` running → `refusedRunning: true`, nothing else happens.
  2. `removeGameChanges`.
  3. When `!keepMods`: delete the library folder if `isSafeToDelete`, else report it as failed `refused: <path>`.
  4. `removeKeys(settingsKeys + (keepMods ? [] : libraryKeys))`.
  5. Drop the key from `game_order`, `game_favorites`, `game_categories`.
  6. If `current_game` is this game, move it to `fallbackGame`.
  7. `store.delete(key)`.
  8. Drop the key from `installed_games`.
  Steps 2 to 8 each go through the `_attempt` pattern, so a failing step does not stop the next.
- `isSafeToDelete` is false for an empty path, a filesystem root, `$HOME`, any entry in `protectedPaths` (app data folder, install folder), or any path that contains one of them.

- [ ] **Step 1: Write failing tests.**
  - `installed_games_test.dart`:
    - `installed` follows `installed_games` in registry order, and is empty for `null`.
    - `fallbackGame` returns the first other installed game, or null when none is left (Review Focus 3).
  - `game_removal_test.dart` (temp config, temp pack root, fake process watch):
    - A running game is refused and changes nothing.
    - SP removal with `keepMods: true` deletes `game_path_sp` and `enabled_mods_sp`, keeps `library_path_sp`, `favorite_mods_sp` and the library folder, and deletes `packs/sp/`.
    - With `keepMods: false` the library folder goes too.
    - `isSafeToDelete` is false for `/`, `$HOME`, the app data root and its parent (Review Focus 4).
    - A library path equal to `$HOME` with `keepMods: false` ends up in `failed`, and the remaining steps still run.
- [ ] **Step 2: Run** `fvm flutter test test/installed_games_test.dart test/game_removal_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** those tests plus `test/uninstall_service_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `add installed games and game removal`

### Task 7: Startup, migration and background installs

**Files:**
- Create: `lib/packs/pack_startup.dart`, `lib/packs/packs_provider.dart`, `lib/packs/selected_games_file.dart`
- Modify: `lib/main.dart` (`_checkFirstRun`: after `ApiService.initialize`, `unawaited(ref.read(packsProvider.notifier).start())`)
- Test: `test/pack_startup_test.dart`, `test/selected_games_file_test.dart`

**Interfaces:**
- Consumes: Tasks 2, 3, 6.
- Produces:
  - `List<String> wantedGames(ConfigService config)`. Migration rule: a game is wanted if `module.isConfigured(config)`, or its enabled-mods key (`active_mods`, `active_mods_ww`, `enabled_mods_nte`, `slots_deadlock`, `enabled_mods_sp`) is non-empty, or it is `current_game`. It must also not be in `hiddenGames`.
  - `class StartupResult { final bool migrated; final Map<String, PackStatus> statuses; final List<String> toInstall; }`, carried into `PacksState.migrated`
  - `class PackStartup { PackStartup({required ConfigService config, required PackStore store, required String appDataPath, required String installDir, required String appVersion}); Future<StartupResult> run(); }`
  - `run`, in this order:
    1. Migration when `installedGames == null && !config.isFirstRun`: set `installed_games` to `wantedGames`, `removeKeys(['game_hidden'])`, and every wanted key goes into `toInstall`.
    2. Delete `<appData>/bundled/`.
    3. Best-effort delete of old bundled game files under `<installDir>/data/flutter_assets/assets/`: `characters`, `characters_ww`, `characters_nte`, `characters_deadlock`, `characters_sp`, `nte_loader`, `nte_bundled`, `integrity.json`. Failures are logged, never thrown, because Program Files needs elevation and `setup.iss` covers that case. This runs because the swap script that installs this version is the old one and deletes nothing.
    4. `store.removeLeftovers(installed)`.
    5. `verify` every installed key. `outdated` goes into `toInstall`; `missing`/`damaged` only into `statuses`.
    6. Migration never writes into a game folder, never touches `enabled_mods_*`, `active_mods*`, library or path keys. It only adds `installed_games` and removes `game_hidden`.
  - `List<String>? SelectedGamesFile.read(String installDir)`: null when absent. Keeps known keys only, at most 16 lines, trimmed and lowercased.
  - `packsProvider` is a Riverpod `Notifier<PacksState>`. `PacksState` holds `Map<String, PackStatus> statuses` and `Map<String, PackJob> jobs`. `PackJob` has `progress` (0..1), `error` (String?) and `running`. It also holds `bool migrated`. Methods: `Future<void> start()` (runs `PackStartup`, then installs `toInstall` one at a time), `Future<void> install(String key)` (never throws; failure goes into `jobs[key].error`), `Future<void> refresh()`.

- [ ] **Step 1: Write failing tests.**
  - `pack_startup_test.dart`:
    - Existing config with `game_path_nte` and `game_path_sp` set, `zzz` hidden, current game `deadlock` → `installed_games` = `[nte, deadlock, sp]` and `game_hidden` is gone.
    - Same config with no pack source reachable → `statuses` shows `missing` for all three and `run` does not throw (Review Focus 1).
    - First run (`first_run` true) → no migration.
    - A folder `packs/zzz` with `zzz` not installed is deleted and not in `toInstall`, so a removed game does not come back.
    - `<appData>/bundled/` is deleted.
    - An outdated installed pack lands in `toInstall`.
  - `selected_games_file_test.dart`: `"nte\r\nSP\nminecraft\n"` → `[nte, sp]`, and a missing file gives null.
- [ ] **Step 2: Run** `fvm flutter test test/pack_startup_test.dart test/selected_games_file_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `migrate to packs on startup`

### Task 8: Games UI

**Files:**
- Create: `lib/screens/components/games_panel.dart`, `lib/screens/components/remove_game_dialog.dart`
- Modify:
  - `lib/screens/components/game_rail_sidebar.dart`: list `GameRegistry.installed`; `+` opens `GamesPanel` in a dialog; the "Hide" menu entry becomes `Remove…`, which opens `RemoveGameDialog`; `_hidden` and the hidden-games dialog are deleted.
  - `lib/screens/settings_screen.dart`: new collapsible section `Games` holding `GamesPanel`, first in the list.
  - `lib/screens/welcome_screen.dart`: steps become language, `Games`, directories (tabs only for picked games), complete. `_totalSteps = 4`. The Games step pre-ticks from `SelectedGamesFile.read`, else nothing. Next is disabled until one game is ticked. Finishing writes `installed_games` and calls `install` for each.
  - The main content area (the widget that switches on the selected game): when `installed` is empty, show `GamesPanel`. When `packsProvider` first reports `migrated`, show one SnackBar: `Downloading game files for <display names, comma separated>`.
  - NTE loader actions in `settings_screen.dart` and the loader auto-install in `NteModManager._ensureLoader` callers: when `statuses['nte']` is not `usable`, the buttons are disabled and show `NTE game files are damaged. Repair them under Games.` Mods still enable; only loader and bundled-mod installs wait.
- Test: `test/games_panel_test.dart` (widget), `test/welcome_setup_test.dart` (update)

**Interfaces:**
- Consumes: Task 6 `GameRemoval`, `GameRegistry.installed`/`fallbackGame`; Task 7 `packsProvider`.
- Copy, verbatim:
  - Panel row states: `Installed`, `Update pending`, `Not downloaded`, `Damaged` (+ detail), `Downloading <n>%`, `Failed: <error>`.
  - Buttons: `Add`, `Retry`, `Repair`, `Remove…`.
  - Dialog title: `Remove <displayName>`.
  - Checkbox: `Keep my mods for later (<n> mods, <size>)`, ticked by default. Size uses the existing size formatter.
  - Unticked warning line: `Deletes <library path>`.
  - Buttons: `Cancel`, `Remove`.
  - Refusal snackbar: `Close <displayName> first`.
  - Size and mod count are computed in `Isolate.run`.
- No dot separators anywhere in this copy.

- [ ] **Step 1: Write failing widget tests:**
  - A panel with states `{nte: ok, sp: damaged, zzz: not installed}` shows `Installed`, `Damaged`, `Repair`, `Add`.
  - Tapping `Add` on zzz calls `install('zzz')` on a fake notifier.
  - The welcome Games step disables Next with nothing ticked.
  - The directories step shows only the ticked games' tabs.
- [ ] **Step 2: Run** `fvm flutter test test/games_panel_test.dart test/welcome_setup_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test`. Expected: clean, all pass.
- [ ] **Step 5: Commit** `add games panel, removal dialog and welcome games step`

### Task 9: Release, installer, updater, packaging

**Files:**
- Modify:
  - `.github/workflows/release.yml`, linux job: after `flutter pub get`, `dart run tool/build_packs.dart --out "$GITHUB_WORKSPACE"` in `mod_manager_flutter`. The upload path adds `modlinq-*-pack-*.zip`. The `publish` job needs no change (its `*.zip` glob covers the packs).
  - `windows_installer/setup.iss`:
    - `[InstallDelete]` with `Type: filesandordirs` for `{app}\data\flutter_assets\assets\characters`, `characters_ww`, `characters_nte`, `characters_deadlock`, `characters_sp`, `nte_loader`, `nte_bundled`, and `Type: files` for `{app}\data\flutter_assets\assets\integrity.json`.
    - A `[Code]` `CreateInputOptionPage` titled `Games`, one checkbox per game (`Zenless Zone Zero`, `Wuthering Waves`, `Neverness to Everness`, `Deadlock`, `Silver Palace`), all unticked.
    - At `ssPostInstall`, write the ticked keys to `{app}\selected-games.txt`, one per line, but only when at least one is ticked.
    - `ShouldSkipPage` skips the Games page when `{app}\modlinq.exe` already exists. That is an upgrade: the app's own migration decides, and the updater's silent installer run never shows wizard pages.
  - `lib/services/update_service.dart` `buildSwapScript`: Windows `rmdir /S /Q "<install>\data\flutter_assets"` before `xcopy`; POSIX `rm -rf "<install>/data/flutter_assets"` before `cp -a`.
  - `PKGBUILD` `build()`: `dart run tool/build_packs.dart --out build/packs` after the flutter build. `package()`: `install -dm755 "$pkgdir/opt/modlinq/packs"` and copy `build/packs/*` there.
- Test: `test/update_service_test.dart` checks that each script deletes `flutter_assets` before it copies, by index order in the script text.

- [ ] **Step 1: Write the failing swap-script test.**
- [ ] **Step 2: Run** `fvm flutter test test/update_service_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** all four files.
- [ ] **Step 4: Run** the test (PASS), and `actionlint .github/workflows/release.yml` if installed, else a YAML parse with `python3 -c 'import yaml,sys;yaml.safe_load(open(sys.argv[1]))' .github/workflows/release.yml`. `setup.iss` cannot be compiled here; read it back once.
- [ ] **Step 5: Commit** `ship game packs with releases and installer`

### Task 10: Whole-branch check and real run

- [ ] **Step 1:** `fvm flutter analyze` → `No issues found!`; `fvm flutter test` → all pass.
- [ ] **Step 2:** `fvm flutter build linux --release`, then `fvm dart run tool/build_packs.dart --out build/linux/x64/release/bundle/packs`. This is the dev workflow: a local build installs packs from `packs/` next to the exe.
- [ ] **Step 2b, upgrade dry run without the real profile:**
  1. Copy the user's `shared_preferences.json` into a temp profile.
  2. Run `PackStartup` against it in a test (`test/pack_upgrade_test.dart`, fixture built from a sanitized copy of the key list in the current `shared_preferences.json`: paths faked into tmp).
  3. Assert every pre-existing key and value is unchanged, except `game_hidden` removed and `installed_games` added.
- [ ] **Step 3:** Back up `~/.local/share/de.hugobugomugo.modlinq/shared_preferences.json` and `~/.local/share/modlinq/` first. Then start the worktree bundle against the real config. Expected:
  - Migration lists the games the user actually has.
  - Packs land in `~/.local/share/modlinq/packs/`.
  - Character icons show.
  - The NTE loader status in the game folder is unchanged.
  - Adding and removing Silver Palace with "Keep my mods" ticked works.
  - Do not remove a game the user uses without asking.
- [ ] **Step 4:** Restore anything the run changed that the user did not ask for, and report which of the above were exercised.
