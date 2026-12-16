# Integrity check Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Settings → Maintenance → "Check files" checks three scopes in isolates with progress and cancel: Modlinq's own install (against a per-release file list) plus its game packs, the mods installed into each game, and each game's mod library (against sha256 records written at import). It lists findings by scope with their repair actions. The mods screen runs a size-only pass for pak games on load.

**Architecture:** CI publishes `modlinq-<version>-<platform>-files.json`, built by `tool/build_file_list.dart`. A local build carries it in `<installDir>/packs/` instead. Every check stage is a static function run in `Isolate.run` on plain inputs read from config on the main isolate (`ModCheckInput`). Each stage talks to the main isolate over one port: first the `DownloadAbort` control port (cancel reuses `PackCancel`/`DownloadAbort` from branch 3), then `ScanProgress`. Library records live in `<appData>/library-hashes/<key>.json`, owned by `LibraryHashStore`, which serializes writes per game key in call order. The library code (`NteModLibrary`, `ModManagerService`) keeps it in step on import, rename, delete, replace and on Modlinq's own `.ini` rewrites. `IntegrityRepairer` runs repairs on the main isolate through the existing managers. The app itself is repaired with the updater's dialog in a reinstall mode.

**Tech Stack:** Flutter 3.44.8 (`fvm flutter`), Dart isolates, `crypto` 3 (sha256), `http` 1 (`MockClient` in tests), Riverpod 3, GitHub Actions, Inno Setup 6.

**Spec:** `docs/superpowers/specs/2026-12-15-game-packs-design.md`, section 2 (Integrity check), plus Intent, Goals, Non-goals, Anti-goals, Constraints, "Order and branches" and "Left to the builder".

## Global Constraints

- Every function: no recursion, every loop bounded, at most ~60 lines, at least two runtime checks (throw or error return, never `assert`), every non-void return value used or explicitly discarded (`final _ =` / `unawaited`), no function values passed around except framework callbacks (widget callbacks, Riverpod, Isolate.run are fine).
- `fvm flutter analyze` → `No issues found!`
- UI copy never uses middle-dot "·" separators; use a plain gap.
- I/O-heavy work runs in Isolate.run.
- Commits are one line, lowercase, no trailers.
- After each task, deploy with `~/.local/bin/modlinq-channel dev ~/project/Mod-manager-integrity`.
- Real runs only in headless gamescope, with `XDG_DATA_HOME=~/.local/share/modlinq-profiles/dev`. Never on the user's desktop, never with ydotool, never against the real profile. Game folders are shared with the real install, so the run must not write into them: use `a before and after listing` before and after.
- Final task: whole-branch `fvm flutter analyze` + `fvm flutter test`, then a dev-channel headless run.

Spec-derived, same weight:

- File list name `modlinq-<version>-<platform>-files.json`, platform `linux-x64` or `windows-x64`. Fields `version`, `platform`, `files` (`path`, `bytes`, `sha256`). `path` is posix, relative to the folder holding the executable. It lists the Flutter build output only: top-level `packs/` is skipped, and so are `README.txt`, `Run_As_Admin.bat` and `uninstall.ps1`, which are never in the build output.
- Where the list comes from: when `<installDir>/packs/` exists (PKGBUILD, dev deploy, offline bundle), only `<installDir>/packs/<list name>` is used and the release is never asked. That stops a local build from being compared with CI bytes. Otherwise the asset on the release tagged exactly `v<appVersion>`, with its sum from the release body, else from its `SHA256SUMS.txt` asset. No sum → not checked. A local list never offers "Reinstall Modlinq".
- Unlisted files in the install are ignored, except files under `data/flutter_assets/assets/`, which are reported as left over.
- Records `<appData>/library-hashes/<key>.json`: `{"version":1,"key":"nte","root":"<library root>","mods":{"<name>":{"files":[{"path","bytes","sha256"}],"source":{"modId":1,"file":"x.zip","md5":"…"}}}}`. `source` is optional. Writes go to `<key>.json.tmp`, then a rename.
- Tracked library files: pak and Deadlock layouts use the files `NteModLibrary.payloadFilesIn` keeps (helpers such as previews, `mod.json` and `icon.png` are skipped). The links layout (ZZZ/WW) uses every file except `desktop.ini`, `thumbs.db` and `.ds_store`, compared ignoring case.
- Last check: `<logs>/integrity-last-check.txt`, i.e. `p.join(AppLog.directoryPath, 'integrity-last-check.txt')`, at most 2000 finding lines.
- Bounds: 5000 mods per library, 20000 files per mod, 200000 files per library, 10000 app files, 10000 entries under `data/flutter_assets/assets/`, 2000 entries in Deadlock `addons`, 2000 findings per stage (then one "stopped listing" finding), 1000 queued store operations per key.
- Time budget. Measured: sha256 from package:crypto, AOT, warm cache, runs at 190 MB/s on one isolate. Estimates:
  - Scope C on a 15 GB NTE and a 15 GB Deadlock library: about 160 s.
  - Scope B: it compares game copies to library copies byte by byte, so it is bound by disk speed, not by hashing.
  - Scope A: about 80 MB, under 1 s.
  - Target: a full check finishes in under 5 min on NVMe. The size-only pass on the mods screen takes under 1 s per 1000 mods.
  - The final task measures the full check. Over 6 min is reported, not fixed.
- Hashing reads with `File.openRead()` and checks the abort flag per chunk. Walks yield (`await Future<void>.delayed(Duration.zero)`) between mods. A cancel therefore lands within one 64 KB chunk or one mod.
- Repair rules:
  - Check never repairs by itself.
  - A scope's `Repair` button runs only safe actions: put missing files or links back, record what is already there as on, re-fetch a pack.
  - Anything that deletes or overwrites asks first, per finding.
  - A file changed outside Modlinq, in the library or in a game copy, is reported and never part of `Repair`.
- Isolate entry points are static or top-level and take plain values. `ConfigService` is read on the main isolate only.
- Tests never touch the real app data. Stores and roots are injected, and `LibraryHashStore.standard()` appears only in production wiring.
- Close any running "Modlinq (Dev)" before a deploy.

## Review Focus

1. The library folder moved or was changed in settings: every old record points at mods that are not there. Expected: one "Library folder changed, baseline recorded again for N mods" note, no flood of "mod folder is gone". Test in Task 6.
2. ZZZ and WW share one XXMI `Mods` folder (the dev profile has `save_mods_path` = `save_mods_path_ww`). Expected: the WW check says nothing about ZZZ's links, and the other way round. Test in Task 5.
3. Modlinq rewrites a ZZZ/WW `.ini` itself (persist on/off) right before a check. Expected: no "changed" finding. Test in Task 4.
4. A local build (dev channel, PKGBUILD) has `packs/` next to the binary and no file list, or a local one. Expected: no comparison against the release's CI-built bytes, and no "Reinstall Modlinq". Test in Task 3.
5. An enabled pak mod has one file missing from the game folder and another hand-edited there. Expected: one `gameFilesDiffer` finding that asks before copying. The scope `Repair` leaves the edited file alone. Tests in Task 5 and Task 8.

## Builder calls

- B compares game copy and library copy byte by byte (chunked) instead of hashing both. The answer is the same and it costs about a tenth of the time. Size is always compared first.
- For pak games, "disabled but present" can only be a partial copy: a full copy counts as enabled and `syncWithIntent` adopts it. A full copy outside intent is offered "record as on" (safe). A partial copy is offered "Remove partial copy" (asks). For ZZZ/WW, a link to the library outside `active_mods` is likewise recorded as on, never unlinked, because the mods screen already shows it as on.
- Deadlock `pakNN_*` files that no slot owns are reported only. Other tools put files there.
- "Download again" (scope C, pak games, marketplace mods) picks the archive recorded at install (`source.file`), else the single clean archive. Otherwise it says to reinstall from the marketplace.
- ZZZ/WW "Delete mod…" works only while that game is selected, because `ModManagerService` is bound to the selected game. Otherwise the button is disabled with a note, the same pattern as branch 3's auto-tag.
- App repair reuses `UpdateDialog` in a reinstall mode. `UpdateService` download and checksum move into `Isolate.run`, since the repair goes through them.
- `setup.iss` deletes all of `{app}\data\flutter_assets` before installing, so a reinstall through the installer also removes leftovers.
- Runtime-written files: the deployed test bundle equals the build tree plus `CHANNEL_COMMIT` and `packs/`. Nothing found so far writes under `data/flutter_assets/assets/` or changes a listed file. Task 1 Step 0 confirms this with a headless first start.
- No per-game settings entry: the spec puts the check under Maintenance and the size-only pass on the mods screen.

---

### Task 1: App file list and release wiring

**Files:**
- Create: `mod_manager_flutter/lib/integrity/app_file_list.dart`, `mod_manager_flutter/tool/build_file_list.dart`
- Modify: `.github/workflows/release.yml`, `PKGBUILD`, `windows_installer/setup.iss`
- Test: `mod_manager_flutter/test/app_file_list_test.dart`, `mod_manager_flutter/test/build_file_list_test.dart`

**Interfaces:**
- Produces (pure `dart:io`, `crypto`, `path`, no Flutter imports, reuses `PackFile` and `isSafePackPath` from `pack_manifest.dart`):
  - `const int maxAppFiles = 10000;`
  - `String appPlatform({bool? windows})` → `windows-x64` / `linux-x64`
  - `String appFileListName(String version, String platform)`. It throws `ArgumentError` for an empty version, a version containing `/` or `\`, or another platform.
  - `class AppFileList { final String version; final String platform; final List<PackFile> files; String encode(); static AppFileList decode(String json); }`. `decode` throws `FormatException` on a bad platform, an unsafe or duplicate path, a bad sha, or more than `maxAppFiles` entries.
  - `AppFileList buildFileListSync(String bundleDir, String version, String platform)`:
    - Walks at most `maxAppFiles * 2` entries.
    - Skips top-level `packs/` and top-level `modlinq-*-files.json`.
    - Throws `StateError` on a link.
    - Sorted by path.
  - tool: `File writeFileList({required String bundleDir, required String outDir, required String version, String? platform})`. `main` takes `--bundle <dir> --out <dir> [--platform <p>]` and reads the version from `lib/core/app_version.dart` like `build_packs.dart`.

- [ ] **Step 0: Settle runtime-written files.** Make sure no Modlinq is running, then:
  1. `cp -a ~/.local/opt/modlinq-test <scratch>/fresh`, then `(cd <scratch>/fresh && find . -type f -exec sha256sum {} + | sort) > before.txt`, then `snap.sh > snap-before.txt`.
  2. `XDG_DATA_HOME=<scratch>/xdg timeout 40 gamescope --backend headless -W 1600 -H 1000 -- <scratch>/fresh/modlinq`.
  3. Same `find` into `after.txt`, then `snap.sh > snap-after.txt`. Diff both pairs.
  4. Expected: no difference. A file that shows up is added to `appRuntimeFiles` (Task 3, skipped by the leftover rule) and named in the task report.
- [ ] **Step 1: Write failing tests.**
  - `app_file_list_test.dart`:
    - Encode → decode round trip.
    - `decode` throws `FormatException` for platform `mac-arm`, path `../x`, a duplicate path and sha `xyz`.
    - `appFileListName('2.1.10', 'linux-x64') == 'modlinq-2.1.10-linux-x64-files.json'`.
    - `appFileListName('', …)` throws `ArgumentError`.
  - `build_file_list_test.dart`:
    - Fixture bundle with `modlinq`, `lib/libapp.so`, `data/flutter_assets/assets/icon.png` and `packs/modlinq-9.9.9-pack-sp.zip`.
    - `writeFileList(..., version: '9.9.9', platform: 'linux-x64')` writes `modlinq-9.9.9-linux-x64-files.json`.
    - It decodes to the 3 paths without `packs/`, each sha matching the bytes.
- [ ] **Step 2: Run** `fvm flutter test test/app_file_list_test.dart test/build_file_list_test.dart`. Expected: FAIL, missing files.
- [ ] **Step 3: Implement**, plus:
  - `release.yml`:
    - linux: after `flutter build linux --release`, `dart run tool/build_file_list.dart --bundle build/linux/x64/release/bundle --out "$GITHUB_WORKSPACE"`. The upload path gains `modlinq-*-files.json`.
    - windows: before package, a `shell: bash` step `cmp assets/icon.png mod_manager_flutter/assets/icon.png`, because portable and installer overwrite the bundled icon with the root one. After package, `dart run tool/build_file_list.dart --bundle build/windows/x64/runner/Release --out ../windows_installer/output` in `mod_manager_flutter`. The upload gains `windows_installer/output/modlinq-*-files.json`.
    - publish: `sha256sum *.zip *.exe *.json > SHA256SUMS.txt`, and `files:` gains `dist/*.json`.
  - `PKGBUILD` `build()`: after `build_packs.dart`, `"$dart_bin" run tool/build_file_list.dart --bundle build/linux/x64/release/bundle --out build/packs`.
  - `setup.iss`: the eight `[InstallDelete]` lines become one, `Type: filesandordirs; Name: "{app}\data\flutter_assets"`, with a comment that the installer always brings a complete one.
- [ ] **Step 4: Run** the tests (PASS), `python3 -c 'import yaml,sys;yaml.safe_load(open(sys.argv[1]))' .github/workflows/release.yml` (no error), and `fvm dart run tool/build_file_list.dart --bundle build/linux/x64/release/bundle --out <scratch>/fl` (one json).
- [ ] **Step 5: Commit** `add app file list and ship it with releases`, then deploy.

### Task 2: Findings and file helpers

**Files:**
- Create: `mod_manager_flutter/lib/integrity/integrity_finding.dart`, `mod_manager_flutter/lib/integrity/file_scan.dart`
- Test: `mod_manager_flutter/test/integrity_finding_test.dart`, `mod_manager_flutter/test/file_scan_test.dart`

**Interfaces:**
- Produces in `integrity_finding.dart`:
  - `enum IntegrityScope { app, mods, library }`, with titles `App and game files`, `Installed mods`, `Mod library`.
  - `enum FindingKind { appMissing, appChanged, appLeftover, appNotChecked, packMissing, packDamaged, packOutdated, gameNotSet, modsFolderMissing, linkMissing, linkDangling, linkElsewhere, notALink, linkedNotRecorded, gameFilesMissing, gameFilesDiffer, copiedNotRecorded, partialCopy, foreignAddon, slotWithoutMod, libraryModChanged, libraryModGone, libraryBaseline, libraryRebaselined, libraryTooLarge, findingsCapped }`, with `bool get isProblem`. It is false for `appNotChecked`, `packOutdated`, `gameNotSet`, `libraryBaseline`, `libraryRebaselined` and `findingsCapped`.
  - `class IntegrityFinding { final IntegrityScope scope; final FindingKind kind; final String? gameKey; final String subject; final String? detail; final int count; final int changed; final int missing; final int added; final bool marketplace; String get id; String get text; }`:
    - `subject` is the mod name or the app path.
    - `id` = `scope|kind|gameKey|subject`.
  - `enum FindingAction { repairPack, reinstallApp, relink, recordOn, reinstallMod, copyFromLibrary, removePartial, accept, downloadAgain, deleteMod, forget }`, with `String get label`, `bool get safe` and `bool get asks`.
  - `List<FindingAction> actionsFor(IntegrityFinding f, {required bool appRepairable})`
- `text`, verbatim (`<n>` = `count`, `<d>` = `detail`):

| kind | text | actions |
|---|---|---|
| appMissing | `<subject> is missing` | reinstallApp (asks) when appRepairable |
| appChanged | `<subject> was changed` | same |
| appLeftover | `<subject> is left over from an older version` | same |
| appNotChecked | `App files not checked: <d>` | – |
| packMissing | `Game files are missing` | repairPack (safe) |
| packDamaged | `Game files are damaged: <d>` | repairPack (safe) |
| packOutdated | `Game files are outdated (<d>), an update is pending` | – |
| gameNotSet | `Mods not checked: set the folders on this game's settings page` | – |
| modsFolderMissing | `Mods folder <d> is missing` | relink (safe) |
| linkMissing | `<subject>: link in the game folder is missing` | relink (safe) |
| linkDangling | `<subject>: link points to <d>, which is gone` | relink (safe) |
| linkElsewhere | `<subject>: link points to <d> instead of the library` | relink (asks) |
| notALink | `<subject>: a real folder sits where its link belongs` | – |
| linkedNotRecorded | `<subject>: linked in the game folder but not recorded as on` | recordOn (safe) |
| gameFilesMissing | `<subject>: <n> of its files are missing from the game folder` | reinstallMod (safe) |
| gameFilesDiffer | `<subject>: <d> in the game folder differs from the library` + ` and <n-1> more` when n > 1 | copyFromLibrary (asks) |
| copiedNotRecorded | `<subject>: in the game folder but not recorded as on` | recordOn (safe) |
| partialCopy | `<subject>: <n> files of a partial copy are left in the game folder` | removePartial (asks) |
| foreignAddon | `<subject> in addons belongs to no Modlinq mod` | – |
| slotWithoutMod | `<subject>: holds load-order slot <n> but is not in the library` | – |
| libraryModChanged | `<subject>: <changed> changed, <missing> missing, <added> added` (zero parts left out), then `: <d>` (up to 3 paths, comma separated) | accept, downloadAgain (pak and `marketplace` only), deleteMod; all ask except accept |
| libraryModGone | `<subject>: mod folder is gone` | forget |
| libraryBaseline | `Baseline recorded for <n> mods, nothing to compare yet` | – |
| libraryRebaselined | `<d>, baseline recorded again for <n> mods` | – |
| libraryTooLarge | `Stopped after <n> files, the rest of the library was not checked` | – |
| findingsCapped | `Stopped listing after <n> problems` | – |

  Labels: `Download again` (repairPack and downloadAgain), `Reinstall Modlinq`, `Relink`, `Record as on`, `Put files back`, `Copy from library`, `Remove partial copy`, `Accept as is`, `Delete mod…`, `Forget`.
- Produces in `file_scan.dart`:
  - `enum ModLayout { links, pakCopies, deadlockSlots }`
  - The bound constants from Global Constraints: `maxModsPerLibrary`, `maxFilesPerMod`, `maxFilesPerLibrary`, `maxLeftoverEntries`, `maxAddonsEntries`, `maxFindingsPerStage`.
  - `class ScanProgress { final int done; final int total; }`
  - `class ProgressMeter { ProgressMeter(SendPort? toMain, int total); void add(int bytes); }`: at most one message per whole percent.
  - `({List<String> names, bool truncated}) listModDirsBounded(String libraryRoot, ModLayout layout)`. Links skip names starting with `.` or `__` (as `scanMods` does). Sorted.
  - `({List<String> files, bool truncated}) trackedFilesIn(String modDir, ModLayout layout, {int maxFiles = maxFilesPerMod})`: posix relative, sorted, links not followed.
  - `({List<String> files, bool truncated}) listFilesBounded(String dir, int maxEntries)`
  - `Future<String> sha256OfFile(String path, {DownloadAbort? abort, ProgressMeter? meter})`
  - `Future<bool> sameContent(String a, String b, {DownloadAbort? abort, ProgressMeter? meter})`: false at once on a size difference, else a 64 KB chunked compare.

- [ ] **Step 1: Write failing tests.**
  - `integrity_finding_test.dart`:
    - `every kind has its exact text`: one sample per row of the table, `expect(f.text, '<expected>')`.
    - `no text uses a middle dot`: for every kind, `isNot(contains('·'))`.
    - `actionsFor`:
      - `gameFilesMissing` → `[reinstallMod]` and `safe`.
      - `gameFilesDiffer` → `[copyFromLibrary]` and `asks`.
      - `libraryModChanged` for `zzz` with `marketplace: true` → `[accept, deleteMod]`.
      - The same for `sp` → `[accept, downloadAgain, deleteMod]`.
      - `appChanged` with `appRepairable: false` → `[]`.
  - `file_scan_test.dart`:
    - `trackedFilesIn` pakCopies keeps `a.pak`, `sub/b.utoc` and skips `preview.png`, `mod.json`.
    - links keeps `mod.ini`, `preview.png` and skips `desktop.ini`, `Thumbs.db`.
    - `maxFiles: 3` on 5 files → 3 files, `truncated`.
    - `listModDirsBounded` links skips `.git` and `__x`.
    - `sha256OfFile` equals `sha256.convert(bytes)`.
    - An abort requested before the call throws `StateError('cancelled')`: bind a `DownloadAbort` to a `ReceivePort`, send `true` to the control port it posts, then await one `Duration.zero`.
    - `sameContent`: true for equal files, false for one byte flipped at offset 100000, false for different sizes.
    - `ProgressMeter`: 1000 × `add(1)` with total 1000 sends at most 101 messages.
- [ ] **Step 2: Run** `fvm flutter test test/integrity_finding_test.dart test/file_scan_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** as above.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `add integrity findings and file scan helpers`, then deploy.

### Task 3: App files and packs (scope A)

**Files:**
- Create: `mod_manager_flutter/lib/integrity/app_files_check.dart`
- Modify: `mod_manager_flutter/lib/packs/pack_source.dart`
- Test: `mod_manager_flutter/test/app_files_check_test.dart`. `test/pack_source_test.dart` stays green.

**Interfaces:**
- Consumes: Task 1 `AppFileList`, `appFileListName`; Task 2 everything.
- Produces:
  - `static Future<({String url, String sha256})?> PackSource.releaseAsset(http.Client client, String assetName, String version)`:
    - null when the release lacks the asset.
    - `HttpException` on non-200.
    - `StateError('no sha256 for <name>')` without a sum.
    - `remote` delegates to it and keeps its own messages.
  - `const Set<String> appRuntimeFiles = {}` (filled only if Task 1 Step 0 found something).
  - `Future<({AppFileList? list, bool fromRelease, String? notChecked})> loadAppFileList({required String installDir, required String version, required String platform, required http.Client client})`:
    1. `<installDir>/packs/` exists: read `<installDir>/packs/<name>` and decode it in `Isolate.run`. Absent → `this build ships no file list`.
    2. Else `releaseAsset`. null → `release v<version> has no file list`. `SocketException`, `TimeoutException` or `http.ClientException` → `needs network`. Other errors → `'$e'`.
    3. GET the list with the client (a few KB of text, like `SHA256SUMS.txt` today), then sha256 + decode in one `Isolate.run`. Mismatch → `the file list failed its sha256`.
    4. Version or platform mismatch → `the file list is for <version> <platform>`.
  - `Future<List<IntegrityFinding>> checkAppFiles(String installDir, AppFileList list, {SendPort? toMain})`: the isolate body.
    - Per listed file: missing → `appMissing`; size or sha256 differs → `appChanged`.
    - Then walk `data/flutter_assets/assets/` (at most `maxLeftoverEntries`): any file not listed and not in `appRuntimeFiles` → `appLeftover`.
    - Progress in bytes.
  - `List<IntegrityFinding> packFindings(Map<String, PackStatus> statuses)`: `damaged` → `packDamaged(detail)`, `missing` → `packMissing`, `outdated` → `packOutdated(detail)`.

- [ ] **Step 1: Write failing tests** (`app_files_check_test.dart`, temp install folder, list built with `buildFileListSync`):
  - `a local build without a list is not checked and never asks the release` (Review Focus 4): `packs/` exists. `notChecked == 'this build ships no file list'`, and a `MockClient` that records calls saw none.
  - `an untouched install has no findings`.
  - `a flipped byte, a deleted file and an old asset are named`:
    - `lib/libapp.so was changed`
    - `modlinq is missing`
    - `data/flutter_assets/assets/characters_nte/x.png is left over from an older version`
  - `files the installer or the portable zip add are ignored`: `README.txt`, `unins000.exe`, `selected-games.txt` at top level → no finding.
  - Remote, all with `MockClient`:
    - List asset and sum in the body → `fromRelease` true.
    - A wrong sum → `the file list failed its sha256`.
    - Release without the asset → `release v9.9.9 has no file list`.
    - `throw http.ClientException('x')` → `needs network`.
  - `packFindings` on `{nte: damaged 'changed nte_loader/loader.asi', sp: missing, zzz: outdated 'pack 2.1.9', ww: ok}` → exactly three findings with the table's texts.
- [ ] **Step 2: Run** `fvm flutter test test/app_files_check_test.dart test/pack_source_test.dart`. Expected: FAIL in the new file.
- [ ] **Step 3: Implement** as above.
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `check app files against the release file list`, then deploy.

### Task 4: Library hash records

**Files:**
- Create: `mod_manager_flutter/lib/integrity/library_hashes.dart`
- Modify:
  - `lib/services/nte_mod_library.dart`
  - `lib/services/nte_mod_manager.dart`, `lib/games/deadlock/deadlock_manager.dart`, `lib/games/silver_palace/silver_palace_manager.dart` (`fromConfig(config, {LibraryHashes? hashes})` passes it to `NteModLibrary`)
  - `lib/services/mod_manager_service.dart`, `lib/services/api_service.dart`
  - `lib/services/marketplace_installer.dart`, `lib/utils/state_providers.dart`
  - `lib/screens/mods_screen.dart` (`_nteAdapter` passes `LibraryHashStore.standard().forGame(...)`)
  - `lib/packs/game_removal.dart`, `lib/screens/components/remove_game_dialog.dart`
- Test: `mod_manager_flutter/test/library_hashes_test.dart`, `mod_manager_flutter/test/library_hash_hooks_test.dart`

**Interfaces:**
- Produces:
  - `class ModSource { final int modId; final String fileName; final String? md5; }`
  - `class ModRecord { final List<PackFile> files; final ModSource? source; }`
  - `class LibraryRecords { final String key; final String? root; final Map<String, ModRecord> mods; String encode(); static LibraryRecords decode(String json); static LibraryRecords readSync(String path, String key); }`:
    - `decode` throws `FormatException` on a mod name containing `/` or `\`, an unsafe path or a bad sha.
    - `readSync` returns empty records when the file is absent.
  - `class LibraryHashStore`:
    - `LibraryHashStore(String root)`, `static String defaultRoot()` (`<appData>/library-hashes`), `static LibraryHashStore standard()` (one instance per run), `String fileOf(String gameKey)` (`ArgumentError` for a key not in `packKeys`), `LibraryHashes forGame(String gameKey, ModLayout layout)`.
    - `Future<bool> recordMod(String gameKey, ModLayout layout, String modDir)`
    - `Future<bool> rehashFile(String gameKey, ModLayout layout, String modDir, String relativePath)`
    - `Future<bool> renameMod(String gameKey, String oldName, String newName)`
    - `Future<bool> replaceMod(String gameKey, String name, String replacement)`
    - `Future<bool> forgetMod(String gameKey, String modName)`
    - `Future<bool> setSource(String gameKey, String modName, ModSource source)`
    - `Future<bool> mergeBaselines(String gameKey, String libraryRoot, Map<String, ModRecord> baselines, {required bool replaceAll})`
    - `Future<bool> deleteGame(String gameKey)`
    - `Future<int> modCount(String gameKey)`
    - `Future<void> idle(String gameKey)`
  - Rules:
    - Operations for one key run one at a time, in call order: a FIFO of `Completer`s, at most 1000 waiting, no closures queued.
    - Each runs its file work (read, hash, write tmp, rename) in `Isolate.run`.
    - `true` = written or nothing to do. `false` = failed and logged. Bad arguments throw.
    - `recordMod` with a root other than the stored one drops every other entry first.
    - `rehashFile` on a mod without a record does nothing and returns true.
  - `class LibraryHashes { Future<bool> recordMod(String modDir); Future<bool> rehashFile(String modDir, String relativePath); Future<bool> renameMod(String oldName, String newName); Future<bool> replaceMod(String name, String replacement); Future<bool> forgetMod(String modName); }`
- Hooks, each `unawaited(...)`, so an import is not held up by hashing:
  - `NteModLibrary({…, LibraryHashes? hashes})`: `importDirectory` and `importArchive` → `recordMod`, `renameMod`, `deleteMod` → `forgetMod`, `replaceMod`.
  - `ModManagerService(config, container, {LibraryHashStore? hashes})`, key `currentGame`, layout `links`:
    - `importMods` → `recordMod` per imported folder.
    - `renameMod`, `deleteMod` → `forgetMod`.
    - After each `.ini` `writeAsString` in `_restoreModPersistState` and `_resetModPersistDefaults` → `rehashFile`.
  - `ApiService` passes `LibraryHashStore.standard()`.
  - `MarketplaceInstaller({…, LibraryHashStore? hashes})`: after `setMarketplaceInstalled`, `await hashes.setSource(gameKey, installedName, ModSource(modId: job.mod.id, fileName: job.file.name, md5: job.file.md5))`, logging on false. `state_providers` passes `standard()`.
  - `GameRemoval({…, LibraryHashStore? hashes})`: with `keepMods: false`, the `library` step also runs `deleteGame(key)`.

- [ ] **Step 1: Write failing tests.**
  - `library_hashes_test.dart`:
    - Encode/decode round trip, and the three `FormatException` cases.
    - `recordMod` pakCopies records `a.pak`, not `preview.png`.
    - `operations run in call order`: `unawaited(recordMod(fresh))`, `unawaited(replaceMod(name, fresh))`, `await idle`. The entry under `name` has fresh's files and no `fresh` entry remains.
    - `renameMod` moves the entry, `forgetMod` drops it, `deleteGame` removes the file.
    - A record under another root is dropped by the next `recordMod`.
    - `rehashFile` updates one sha, and is a no-op without a record.
  - `library_hash_hooks_test.dart`:
    - `NteModLibrary` with hashes: import, rename, delete and replace keep the record in step (after `idle`).
    - Review Focus 3: `ModManagerService` on a temp config with persist off. Activate, then deactivate a mod whose `.ini` has `persist` lines. After `idle`, the record's sha256 for that `.ini` equals the file's new sha256.
    - `GameRemoval` with `keepMods: false` deletes `library-hashes/sp.json`. With `true` it is kept.
- [ ] **Step 2: Run** `fvm flutter test test/library_hashes_test.dart test/library_hash_hooks_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the store and the hooks.
- [ ] **Step 4: Run** those tests plus `test/game_removal_test.dart test/mod_manager_import_test.dart test/nte_mod_library_edit_test.dart test/silver_palace_manager_test.dart test/deadlock_manager_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `record library hashes on import, rename and delete`, then deploy.

### Task 5: Installed mods (scope B)

**Files:**
- Create: `mod_manager_flutter/lib/integrity/mod_check_input.dart`, `mod_manager_flutter/lib/integrity/installed_mods_check.dart`
- Modify:
  - `lib/games/game_module.dart` and the five modules.
  - `lib/services/nte_mod_installer.dart` and `lib/games/deadlock/deadlock_installer.dart`.
  - `lib/services/config_service.dart`: `List<String> activeModsOf(String gameKey)` and `Future<bool> setActiveModsOf(String gameKey, List<String> mods)`. `zzz` maps to `active_mods`, `ww` to `active_mods_ww`, any other key throws `ArgumentError`.
- Test: `mod_manager_flutter/test/installed_mods_check_test.dart`, `mod_manager_flutter/test/mod_check_input_test.dart`

**Interfaces:**
- Produces:
  - `class ModCheckInput { final String gameKey; final ModLayout layout; final String libraryRoot; final String gameTarget; final String? gameRoot; final String? asiTarget; final Set<String> enabled; final Map<String, String> categories; final Map<String, int> slots; final Set<String> marketplaceMods; }`. The constructor throws `ArgumentError` for empty paths, or for pakCopies without `gameRoot`/`asiTarget`.
  - `GameModule`: `ModCheckInput? modCheckInput(ConfigService config)`. null when the game's folders are not set:

| key | layout | libraryRoot | gameTarget | gameRoot / asiTarget | enabled | categories / slots |
|---|---|---|---|---|---|---|
| zzz | links | `zzzModsPath` | `zzzSaveModsPath` | – | `activeModsOf('zzz')` | – |
| ww | links | `wwModsPath` | `wwSaveModsPath` | – | `activeModsOf('ww')` | – |
| nte | pakCopies | `NteModManager.resolveLibraryPath` | `NteModInstaller(gamePath).pakTarget` | gamePath / `.asiTarget` | `enabledModsOf('nte')` | `nteModCategories` |
| deadlock | deadlockSlots | `DeadlockModManager.resolveLibraryPath` | `.addonsDir` | – | `deadlockSlots.keys` | `deadlockSlots` |
| sp | pakCopies | `SilverPalaceModManager.resolveLibraryPath` | `install.pakModsPath` (null unless `validate().valid`) | `install.path` / `install.binariesPath` | `enabledModsOf('sp')` | `modCategoriesOf('sp')` |

  `marketplaceMods` = the non-null values of `marketplaceInstalls(key)`.
  - `Map<String, String> NteModInstaller.gameCopiesOf(NteMod mod)`: game path → library path, under the installed pak folder if one is found (category included), else `_pakDirFor`, plus asi files.
  - `Map<String, String> DeadlockModInstaller.gameCopiesOf(String modName, String modDir)`: empty without a slot.
  - `List<String> DeadlockModInstaller.foreignFiles()`: `pakNN_*` with no slot, and `modlinq-swap_*`. At most `maxAddonsEntries`.
  - `Future<List<IntegrityFinding>> checkInstalledMods(ModCheckInput input, {required bool deep, SendPort? toMain})`: the isolate body.
    - links, per library mod:
      - No link and enabled → `linkMissing`.
      - A link to the library folder but not enabled → `linkedNotRecorded`.
      - A link to a missing target → `linkDangling(target)`.
      - A link elsewhere → `linkElsewhere(target)`.
      - A real folder → `notALink`.
      - A missing `gameTarget` with any enabled mod → one `modsFolderMissing` instead of per-mod findings.
      - Only names of library mods are looked at.
    - pakCopies, per installable mod (`trackedFilesIn` + category):
      - Present copies with a size difference, or with `!sameContent` when `deep`, count as differing.
      - Enabled with missing copies and no differing one → `gameFilesMissing(count missing)`.
      - Enabled with any differing copy → `gameFilesDiffer(count = differing + missing, detail = first differing relative path)`.
      - Not enabled and all present → `copiedNotRecorded`.
      - Not enabled and some present → `partialCopy(count present)`.
    - deadlockSlots:
      - Per slot: library folder missing → `slotWithoutMod(count = slot)`, else the same present/missing/differing rules.
      - Then every `foreignFiles()` entry → `foreignAddon`.

- [ ] **Step 1: Write failing tests** (`installed_mods_check_test.dart`, temp dirs, real symlinks, `deep: true` unless said):
  - links: each of the five link cases above gives its kind with its `detail`, and a missing `Mods` folder gives one `modsFolderMissing`.
  - `zzz and ww sharing one Mods folder see only their own mods` (Review Focus 2): ZZZ library `{A}`, WW library `{W}`, both linked into one folder. The ZZZ input with `enabled {A}` and the WW input with `enabled {W}` each give no findings.
  - pakCopies:
    - Enabled mod, 1 of 3 copies missing, others equal → `gameFilesMissing` with count 1.
    - Enabled mod, one copy with another size and one missing → exactly one `gameFilesDiffer` with count 2 (Review Focus 5).
    - Same size, other content: a finding with `deep: true`, none with `deep: false`.
    - Not enabled and full → `copiedNotRecorded`. Not enabled and 1 of 2 → `partialCopy` with count 1.
    - Installed under `~mods/<category>/<mod>` is found.
  - deadlockSlots: slot 3 missing `pak03_dir.vpk` → `gameFilesMissing`; `pak07_dir.vpk` with no slot 7 → `foreignAddon`; a slot for a mod not in the library → `slotWithoutMod`.
  - `mod_check_input_test.dart`: ZZZ gives null with a blank save path; SP gives null for an invalid folder; NTE carries `enabled_mods_nte` and its categories; `activeModsOf('nte')` throws.
- [ ] **Step 2: Run** `fvm flutter test test/installed_mods_check_test.dart test/mod_check_input_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again, plus `test/nte_mod_installer_test.dart test/deadlock_installer_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `check installed mods against the library`, then deploy.

### Task 6: Mod library (scope C)

**Files:**
- Create: `mod_manager_flutter/lib/integrity/library_check.dart`
- Test: `mod_manager_flutter/test/library_check_test.dart`

**Interfaces:**
- Consumes: Task 2 helpers, Task 4 `LibraryRecords`, Task 5 `ModCheckInput`.
- Produces:
  - `class LibraryCheckResult { final List<IntegrityFinding> findings; final Map<String, ModRecord> baselines; final bool rebaseline; final bool truncated; }`
  - `Future<LibraryCheckResult> checkLibrary(ModCheckInput input, String recordFile, {SendPort? toMain, int maxFiles = maxFilesPerLibrary})`: the isolate body. Algorithm:
    1. Read the records. An unreadable file → rebaseline with detail `Hash records were unreadable`. A stored root ≠ `libraryRoot` → rebaseline with detail `Library folder changed`.
    2. List the mods and their tracked files with sizes. This is the progress total.
    3. A mod without a record (or empty files, or rebaseline) → hash it into `baselines`, keeping its `source`. Otherwise hash and compare → one `libraryModChanged` with counts and up to 3 paths, `marketplace` from `input.marketplaceMods`.
    4. A record whose folder is gone → `libraryModGone`, skipped when listing was truncated or on rebaseline.
    5. Summary: `libraryBaseline(n)` or `libraryRebaselined(detail, n)`, then `libraryTooLarge(maxFiles)` when truncated.
  - The file is never written here. The runner merges `baselines` (Task 7).

- [ ] **Step 1: Write failing tests:**
  - No record file, 3 mods → only `Baseline recorded for 3 mods, nothing to compare yet`, and 3 baselines.
  - Merged with `mergeBaselines`, untouched → no findings.
  - One byte changed in `a.pak`, `b.utoc` deleted, `c.pak` added → `M: 1 changed, 1 missing, 1 added: a.pak, b.utoc, c.pak`.
  - `preview.png` added to a pak mod → no finding.
  - Review Focus 1: records stored with root `/old/lib` → `Library folder changed, baseline recorded again for 2 mods`, `rebaseline` true, no `libraryModGone`.
  - A mod folder deleted → `M: mod folder is gone`.
  - Garbage in the record file → `Hash records were unreadable, baseline recorded again for 2 mods`.
  - `maxFiles: 3` on 5 files → `Stopped after 3 files, the rest of the library was not checked`, no `libraryModGone`.
  - A mod in `marketplaceMods` → `marketplace` true.
- [ ] **Step 2: Run** `fvm flutter test test/library_check_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `check mod library against recorded hashes`, then deploy.

### Task 7: Check runner, provider, cancel, diagnostics

**Files:**
- Create: `mod_manager_flutter/lib/integrity/integrity_check.dart`, `mod_manager_flutter/lib/integrity/integrity_provider.dart`
- Modify: `mod_manager_flutter/lib/services/diagnostics_report.dart`
- Test: `mod_manager_flutter/test/integrity_check_test.dart`, `mod_manager_flutter/test/integrity_provider_test.dart`, `mod_manager_flutter/test/diagnostics_report_test.dart`

**Interfaces:**
- Consumes: Tasks 2 to 6, `PackCancel`, `DownloadAbort`, `PackStore.verify`.
- Produces:
  - `class IntegrityStage { final String label; final double progress; }`. Labels: `Checking app files`, `Checking installed mods of <displayName>`, `Checking the mod library of <displayName>`.
  - `class IntegrityReport { final List<IntegrityFinding> findings; final DateTime finishedAt; final Duration took; final bool cancelled; final String? cancelledDuring; final bool appRepairable; final String? appRepairNote; bool get clean; String toText(); }`:
    - `appRepairNote` is `Reinstall Modlinq with your package manager to repair it.` (managed) or `This is a local build: rebuild it to repair it.` (local list).
    - `toText()` gives one header line `checked <iso> in <s> s` + `, cancelled during <label>`, then `<scope> <kind> <gameKey> <subject> <detail>` per finding, at most 2000.
  - `class IntegrityCheck { IntegrityCheck({required ConfigService config, required List<GameModule> games, required PackStore packs, required LibraryHashStore hashes, required String installDir, required String appVersion, required InstallKind installKind, required http.Client client}); Future<IntegrityReport> run({required PackCancel cancel, SendPort? progress}); }`:
    - Stages in order: app (list + `checkAppFiles` + `packFindings` from `packs.verify` per installed game); per game B with `deep: true`; per game C (`await hashes.idle(key)` first, then `mergeBaselines` after).
    - A game with a null input gets one `gameNotSet` and no B/C.
    - Each stage owns a `ReceivePort`: a `SendPort` goes to `cancel.bindIsolate`, a `ScanProgress` is forwarded as an `IntegrityStage`.
    - Cancel is checked between stages. An isolate `StateError` while `cancel.isCancelled` ends the run as cancelled. Baselines of an unfinished C stage are never merged.
    - Each stage is capped at `maxFindingsPerStage` + `findingsCapped`.
  - `String lastCheckPath()`, `Future<bool> writeLastCheck(IntegrityReport report, String path)`.
  - `class IntegrityState { final bool running; final IntegrityStage? stage; final IntegrityReport? report; final String? error; final Set<String> repairing; final Set<String> repaired; final Map<String, String> repairErrors; }`
  - `IntegrityNotifier extends Notifier<IntegrityState>`:
    - `Future<void> start()`: ignored while running, never throws, writes the last-check file.
    - `void cancel()`: a no-op without a run.
    - `@protected Future<IntegrityCheck> openCheck()`
    - `final integrityProvider = NotifierProvider<IntegrityNotifier, IntegrityState>(IntegrityNotifier.new);`
  - `DiagnosticsReport({…, String? lastCheckFile, LibraryHashStore? hashes})`. A new section `integrity` after `bundle`: the last-check file (at most 2000 lines) or `last check: none`, then `library hashes: <key> <n> mods` per pack key.

- [ ] **Step 1: Write failing tests.**
  - `integrity_check_test.dart`: temp install with a local list, temp pack store with `sp` damaged, real `ZzzModule`/`SilverPalaceModule` on temp config paths.
    - `a full run reports all three scopes in order`: findings ordered app → mods → library, and the stage labels seen include `Checking app files` and `Checking the mod library of Silver Palace`.
    - `a cancel between stages keeps what was found and writes no baseline`: `_CancelAt(n)` turns `isCancelled` true from its n-th read. `cancelled` is true, `cancelledDuring` is set, and `library-hashes/sp.json` does not exist.
    - `a cancel reaches a hashing isolate`: a library with one 64 MB file. The progress listener calls `cancel.cancel()` at the first `ScanProgress`. The run ends cancelled within 5 s with no baseline file.
    - `a game without folders is noted, not checked`: `gameNotSet` for zzz.
  - `integrity_provider_test.dart`: `start` goes running → report; a second `start` while running does nothing; `cancel` without a run changes nothing; a failing `openCheck` lands in `error`.
  - `diagnostics_report_test.dart`: `last check: none` without the file; the file's lines appear when present; `library hashes: sp 2 mods`.
- [ ] **Step 2: Run** `fvm flutter test test/integrity_check_test.dart test/integrity_provider_test.dart test/diagnostics_report_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `run integrity check with progress and cancel`, then deploy.

### Task 8: Mod and library repairs

**Files:**
- Create: `mod_manager_flutter/lib/integrity/integrity_repair.dart`
- Modify:
  - `lib/services/nte_mods_adapter.dart` (`FileModManager`)
  - `lib/services/nte_mod_manager.dart`, `lib/games/silver_palace/silver_palace_manager.dart`, `lib/games/deadlock/deadlock_manager.dart`
  - `lib/integrity/integrity_provider.dart`
- Test: `mod_manager_flutter/test/integrity_repair_test.dart`

**Interfaces:**
- Produces:
  - `FileModManager`:
    - `Future<NteApplyResult> reinstall(String modName)`: copies again over the mod's own game copies. NTE/SP via `installer.enable`, with SP's `refusalOf` applied. Deadlock via `installer.enable(name, dir)`, keeping the slot.
    - `Future<NteApplyResult> removeFromGame(String modName)`: NTE/SP `installer.disable`. Deadlock returns the error `Not supported for Deadlock`.
  - `class IntegrityRepairer { IntegrityRepairer({required ConfigService config, required LibraryHashStore hashes, required PlatformService platform, required GameBananaClient client, required MarketplaceQueue queue}); Future<String?> run(IntegrityFinding f, FindingAction a, {required GameType selected}); }`. null = done, else the error text:
    - `relink`: create `gameTarget`, then `platform.createModLink(<libraryRoot>/<mod>, <gameTarget>/<mod>)`. For `modsFolderMissing`, every enabled mod. False → `Could not create the link`.
    - `recordOn`: links → `setActiveModsOf`. NTE/SP → `setEnabledModsOf`. False → `Could not save the change`.
    - `reinstallMod`, `copyFromLibrary` → `reinstall`. `removePartial` → `removeFromGame`. Locked → `The game has the mod open, close it and try again`.
    - `accept` → `hashes.recordMod`. `forget` → `hashes.forgetMod`.
    - `deleteMod`:
      - Pak → the manager's `delete`.
      - Links → `ModManagerService.deleteMod` when `selected` is that game, else `Select <displayName> in the sidebar to delete its mods.`
    - `downloadAgain`:
      1. Look up the id in `marketplaceInstalls(key)` by name.
      2. `client.files(id)`.
      3. Pick the archive named `source.fileName`, else the single archive.
      4. Several → `Several files on GameBanana, reinstall it from the marketplace`. Flagged → `GameBanana flagged this file, reinstall it from the marketplace`.
      5. Enqueue `replaces: name`.
  - `IntegrityNotifier`:
    - `Future<String?> repair(IntegrityFinding f, FindingAction a)`: `repairPack` → `packsProvider.notifier.install(key)`; `reinstallApp` is left to the UI.
    - `Future<int> repairScope(IntegrityScope scope)`: runs the first action of every finding where that action is `safe`, one at a time, and returns how many succeeded.
    - Success goes to `repaired`, failure to `repairErrors[id]`.

- [ ] **Step 1: Write failing tests** (temp config and dirs, real symlinks, fake `GameBananaClient` over `MockClient`, real `MarketplaceQueue` with a worker that records jobs):
  - `relink` for `linkMissing` → link to the library folder.
  - `recordOn` for zzz `linkedNotRecorded` → `active_mods` has it. For sp `copiedNotRecorded` → `enabled_mods_sp` has it.
  - `reinstallMod` for sp `gameFilesMissing` → every copy present and `sameContent`.
  - `removePartial` deletes the mod's copied file and keeps `~mods/<mod>/mine.txt`.
  - Review Focus 5: `repairScope(IntegrityScope.mods)` over `[gameFilesMissing(A), gameFilesDiffer(B)]` → returns 1, and B's edited game copy is unchanged.
  - After `accept`, `checkLibrary` has no finding for that mod.
  - `deleteMod` for zzz while sp is selected → the select message, and the folder is still there.
  - `downloadAgain` with `source.fileName == 'x.zip'` and files `[y.zip, x.zip]` → one job `replaces: 'M'`. Two files and no source → the "several files" text.
  - Deadlock `removeFromGame` → `Not supported for Deadlock`.
- [ ] **Step 2: Run** `fvm flutter test test/integrity_repair_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again, plus the three manager tests. Expected: PASS.
- [ ] **Step 5: Commit** `repair installed mods and library from check findings`, then deploy.

### Task 9: Reinstall Modlinq

**Files:**
- Modify: `mod_manager_flutter/lib/services/update_service.dart`, `mod_manager_flutter/lib/screens/components/update_dialog.dart`
- Test: `mod_manager_flutter/test/update_service_test.dart`, `mod_manager_flutter/test/update_dialog_reinstall_test.dart`

**Interfaces:**
- Produces:
  - `Future<UpdateInfo?> UpdateService.releaseForVersion(String version)`: GET `releases/tags/v<version>`. 404 → null. Else `_toUpdateInfo(json, version, requireNewer: false)`.
  - `_download` runs `downloadFile` in `Isolate.run`, with progress over a `ReceivePort`. The callback keeps `(received, total)`, with `total` 1000 and `received` = fraction × 1000. `verifyChecksum` hashes in `Isolate.run`.
  - `UpdateDialog({…, bool reinstall = false})` and `UpdateDialog.show(context, result, {service, bool reinstall = false})`. In reinstall mode:
    - Title `Reinstall Modlinq <version>`.
    - Body `Downloads version <version> again, checks its sha256 and restarts Modlinq. Settings, game files and mods stay as they are.`
    - Buttons `Cancel`, `Reinstall`.
    - A missing sum fails with `no sha256 for <asset>`.
  - The panel (Task 10) opens it from `Reinstall Modlinq`:
    - `releaseForVersion(appVersion)` null → snackbar `Release v<version> is not on GitHub`.
    - Installed kind without an installer asset → `Release v<version> ships no Windows installer`.

- [ ] **Step 1: Write failing tests:**
  - `releaseForVersion` with `MockClient`: 200 → info with that version, 404 → null.
  - A loopback `HttpServer` download via `downloadAsset` writes the bytes, and `verifyChecksum` is true for their sha.
  - The dialog test (fake service: `fetchExpectedChecksum` returns null): reinstall mode shows the title and body; tapping `Reinstall` shows `no sha256 for modlinq-9.9.9-linux-x64.zip`.
- [ ] **Step 2: Run** `fvm flutter test test/update_service_test.dart test/update_dialog_reinstall_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** again. Expected: PASS.
- [ ] **Step 5: Commit** `reinstall the running version from the release`, then deploy.

### Task 10: Check files UI and mods screen pass

**Files:**
- Create: `mod_manager_flutter/lib/screens/settings/integrity_panel.dart`
- Modify:
  - `lib/screens/settings/maintenance_page.dart`: `Check files` → `integrityProvider.notifier.start()`, then `IntegrityPanel` below it. Delete `_checkFiles` and `_checkAndRepairInstall`.
  - `lib/packs/packs_provider.dart`: delete `checkFiles`, `_checkAndRepair` and their two tests in `test/packs_provider_test.dart`.
  - `lib/screens/mods_screen.dart`: after `syncWithIntent` in `_loadNteMods`, `unawaited(_sizePass())`.
  - `lib/integrity/integrity_provider.dart`: `Future<int> quickCheck(GameModule module)`.
- Test: `mod_manager_flutter/test/integrity_panel_test.dart`, `mod_manager_flutter/test/settings_screen_test.dart` (stays green)

**Interfaces:**
- Produces:
  - `IntegrityPanel` (`ConsumerWidget`):
    - Running: `<stage label>  <n>%`, `PackHealthBar(value: progress, label: 'Check')` and `Cancel`.
    - After a run:
      - A first line: `Checked in <s> s` or `Cancelled during <label lowercased>. Results so far:`.
      - Per scope: title, then `No problems found` when it has no `isProblem` finding.
      - Rows: `shortLabel` (or `APP`), the text, one button per action.
      - Buttons that ask open a dialog first. A repaired row shows `Repaired`, a failed one the error in red.
      - A scope `Repair` button appears only when a safe action exists.
      - At most 100 rows per scope, then `And <n> more. The full list is in the diagnostics report.`
      - `appRepairNote` under the app scope.
    - Dialogs: title, body, `Cancel`, verb:
      - `Copy <mod> from the library?` / `The game copy differs from your library. It is replaced with the library copy.` / `Copy`
      - `Remove the partial copy of <mod>?` / `Deletes <n> files of <mod> from the game folder. The library copy stays.` / `Remove`
      - `Relink <mod>?` / `The link points to <target>. It is pointed at the library copy instead. Nothing in <target> is deleted.` / `Relink`
      - `Download <mod> again?` / `Your changed files are replaced with a fresh download from GameBanana.` / `Download`
      - `Delete <mod>?` / `Deletes the mod from your library and from the game folder. This cannot be undone.` / `Delete`
    - ZZZ/WW `Delete mod…` is disabled while another game is selected, with the note `Select <displayName> in the sidebar to delete its mods.`
  - `quickCheck(module)`: pak layouts only, once per game key per run. Runs `checkInstalledMods(deep: false)` in `Isolate.run` and returns the count of `gameFilesDiffer` + `partialCopy`. The mods screen shows `<n> installed mods differ from your library. Run Check files under Settings, Maintenance.` when n > 0.

- [ ] **Step 1: Write failing widget tests** (`integrity_panel_test.dart`, fake notifier state):
  - The three scope titles show in order, and an empty scope shows `No problems found`.
  - Running shows `Checking app files  42%` and `Cancel`, and the tap reaches `cancel`.
  - `Repair` on the mods scope calls `repairScope(IntegrityScope.mods)`.
  - `Copy from library` opens its dialog, and `Cancel` calls nothing.
  - 120 findings show 100 rows and `And 20 more. The full list is in the diagnostics report.`
  - `find.textContaining('·')` → `findsNothing`.
- [ ] **Step 2: Run** `fvm flutter test test/integrity_panel_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** and delete the old check code.
- [ ] **Step 4: Run** `fvm flutter analyze` and `fvm flutter test`. Expected: `No issues found!`, all pass.
- [ ] **Step 5: Commit** `show check files results with repairs`, then deploy.

### Task 11: Whole-branch check and dev-channel run

- [ ] **Step 1:** `fvm flutter analyze` → `No issues found!`. `fvm flutter test` → all pass.
- [ ] **Step 2:** Close any "Modlinq (Dev)", then deploy. Then `cd mod_manager_flutter && fvm dart run tool/build_file_list.dart --bundle ~/.local/opt/modlinq-dev --out ~/.local/opt/modlinq-dev/packs`, so the local-list path is exercised.
- [ ] **Step 3: Before.** Write each output to a file in the scratchpad:
  - `snap.sh`
  - `find ~/.local/share/modlinq/nte_mods ~/.local/share/modlinq/deadlock_mods ~/.local/share/xxmi_mods -printf '%P %s %T@\n' | sort | md5sum`
- [ ] **Step 4: Run.** `XDG_DATA_HOME=~/.local/share/modlinq-profiles/dev gamescope --backend headless -W 1600 -H 1000 -- ~/.local/opt/modlinq-dev/modlinq`, driven with xdotool on gamescope's own X display:
  1. Open Settings, then Maintenance, then press Check files. Note the time to the result.
  2. Run it once more and press Cancel during the library stage.
  3. Screenshot both. Press no repair except a pack `Download again`, which only writes the dev profile.
- [ ] **Step 5: After.** Repeat Step 3 and diff. Any difference → stop and report it. Report:
  - The full-check time against the 5 min target.
  - Each scope's findings.
  - Whether cancel landed.
  - That `library-hashes/*.json` appeared only under the dev profile.
