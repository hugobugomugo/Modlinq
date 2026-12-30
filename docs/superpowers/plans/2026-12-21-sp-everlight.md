# Silver Palace Everlight Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Modlinq installs, checks, repairs and removes Aurora's Everlight loader for Silver Palace from the SP settings page, pinned to one verified Aurora commit per game build, and files SP mods into `Content/Paks/ModlinqMods` where Everlight mounts them.

**Architecture:** A pin map (game exe sha256 → Aurora commit + file hashes) is the only source of truth for what may be downloaded. `downloadVerified` wraps the existing `downloadFile` with a size cap, a sha256 check and a rename. `EverlightInstaller` reads status, downloads every file into a temp folder inside the game root, checks every hash, then places all files with rollback. The SP mod folder moves from `~mods` to `ModlinqMods` with a one-time migration in `syncWithIntent`. A new `EverlightSection` on the SP settings page drives it.

**Tech Stack:** Flutter 3.44.8 via `fvm`, Dart isolates (`Isolate.run`), `crypto` 3, `dart:io` `HttpServer` on loopback in tests, Riverpod 3, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-21-sp-everlight-design.md`, the whole file, including "Calls made after the builder check" and "Left to the builder".

## Global Constraints

- Never start Silver Palace, its launcher, or `steam://rungameid/…`. The in-game check belongs to the user.
- Never write into `/mnt/games`. Task 1 only reads from it: the sha256 of two game binaries and `Version.txt`. Tests use temp dirs only. App code writes into a game folder only inside tests, against a temp game fixture.
- Never touch the real Modlinq profiles `~/.local/share/modlinq` and `~/.local/share/de.hugobugomugo.modlinq`, or the channel profiles under `~/.local/share/modlinq-profiles/`.
- GUI checks run only inside `gamescope --backend headless -W 1600 -H 1000 -- <bundle>`, with `HOME` and `XDG_DATA_HOME` set to fresh temp dirs. Use no ydotool and never open a window on the real desktop.
- Every download made for research goes into a fresh empty dir from `mktemp -d`. Never execute it, never copy it into a game folder, and keep any scripts in a different dir.
- Commit messages: one lowercase line, subject only, no body, no trailers (no `Co-Authored-By`).
- Code rules from `~/.claude/CLAUDE.md` "Code rules" apply to every line:
  - no recursion;
  - every loop has a fixed bound;
  - nothing grows without a bound;
  - functions stay under ~60 lines;
  - each function has two or more runtime checks (`throw ArgumentError`/`StateError` or an error return), never `assert`;
  - data lives at the smallest scope;
  - every non-void result is used or discarded explicitly (`final _ =`, `unawaited`);
  - no function values except where a Flutter/Dart API needs a callback;
  - `fvm flutter analyze` reports zero issues.

  These rules are never named or mentioned in code, comments, identifiers or commit messages.
- UI copy is verbatim where this plan gives it, and never uses middle-dot separators.
- The only runtime download URL is `https://raw.githubusercontent.com/Daturaxoxo/Aurora/<40-hex commit>/<repo path>`. Never a branch or tag name.
- Size cap per downloaded file: `8 * 1024 * 1024` bytes. No file reaches the game folder until every file has passed its sha256 check.
- Loader layout. `root` is the `Silver Palace` folder (the configured game path). `Win64` is `root/SilverPalace/Binaries/Win64`.
  - `root/dbghelp.dll` and `Win64/dbghelp.dll`, both from the wrapper.
  - `Win64/Everlight/Everlight.asi`.
  - `Win64/Everlight/Configuration/Everlight.cfg`, written by Modlinq.
  - `Win64/Everlight/Configuration/Everlight.sig`, downloaded, then its `Folder` set to `ModlinqMods`.
- Mod folder: `root/SilverPalace/Content/Paks/ModlinqMods/[<category>/]<mod>/`. Config key `sp_mods_folder_migrated` (bool).
- Launch option, verbatim: `WINEDLLOVERRIDES="dbghelp=n,b" %command%`.
- Pins are only ever added, never edited or removed. Remove and the foreign-wrapper check rely on knowing every wrapper hash Modlinq has ever placed.
- My call, safety-first: a pin also holds the sha256 of `SilverPalaceClient-Win64-ShippingBase.dll`. A build counts as supported only when both binaries match, so a hotfix that changes only the DLL also turns install off.
- Writes go straight to disk, with no elevated helper. `SilverPalaceModManager` writes the same way today.
- The NTE installer has no place-and-roll-back code (`copyIfChanged` writes in place), so there is nothing to extract. The rollback lives in `everlight_installer.dart`.
- No cancel button for the Everlight download: it is three files under 8 MB each, and `downloadFile`'s stall timeout already ends a dead connection.
- Every test that can reach a process check injects `GameProcessWatch(list: …, supported: true)` with a fixed answer. No test scans the real `/proc`, where Silver Palace may be running.

## Review Focus

1. **A `dbghelp.dll` Modlinq did not place** already sits in `root` or `Win64`, for example left by Silverium, the Aurora app or Bureau. Install must refuse and keep the file; Remove must leave it and name it. Test in Task 5.
2. **The game updates after install,** so the exe hash is unknown. Status reads `Game version not supported` in red and Remove still works. Install is refused before any request reaches the server. Test in Task 4 and Task 5.
3. **Placing fails halfway,** for example a locked file or a directory where a file must go. The previous files come back, and no wrapper is left without Everlight behind it. Test in Task 5.
4. **Migration meets a hand-placed pak.** A `~mods/<category>/` folder also holds a pak the user put there by hand. Modlinq's copies move, the hand file stays, and `~mods/<category>` stays because it is not empty. Test in Task 3.
5. **Install or Remove while the game runs** is refused with `Close Silver Palace first.`, and nothing on disk changes. Test in Task 5.

---

### Task 1: Pin research and pin map

**Files:**
- Create: `mod_manager_flutter/lib/games/silver_palace/everlight_pins.dart`
- Create: `mod_manager_flutter/test/everlight_pins_test.dart`
- Modify: `docs/superpowers/specs/2026-12-21-sp-everlight-design.md` (append `## Builder findings`)

**Interfaces:**
- Produces, in `everlight_pins.dart` (pure Dart, no Flutter import):
  - `class EverlightPin { final String gameVersion; final String commit; final String baseDllSha256; final Map<String, String> sha256ByRepoPath; const EverlightPin({...}); }`
  - `const String everlightRepoBase = 'https://raw.githubusercontent.com/Daturaxoxo/Aurora';`
  - `const String everlightWrapperPath = 'Bin/sp/Wrappers/dbghelp.dll';`, `const String everlightAsiPath = 'Bin/sp/Everlight.asi';`, `const String everlightSigPath = 'Bin/sp/Configurations/Everlight.sig';` (the paths the repo had on 2026-12-21; confirm them at the pinned commit)
  - `const List<String> everlightRepoPaths = [everlightWrapperPath, everlightAsiPath, everlightSigPath];`
  - `const Map<String, EverlightPin> everlightPins` keyed by the game exe sha256 (lowercase hex). It may be `{}`.
  - `const String everlightCfg`: the exact bytes Bureau writes into `Everlight.cfg`.
  - `const String everlightLogRelative`: where `Everlight.log` lives, relative to `Win64`, posix separators.
  - `const int everlightMaxFileBytes = 8 * 1024 * 1024;`
  - `String everlightUrl(String base, String commit, String repoPath)`: throws `ArgumentError` unless `commit` is 40 lowercase hex and `repoPath` is in `everlightRepoPaths`. `base` must equal `everlightRepoBase` or start with `http://127.0.0.1:`, which is for loopback tests only.
  - `Set<String> knownWrapperHashes(Map<String, EverlightPin> pins)`: the union of every pin's wrapper hash.

- [ ] **Step 1: Read the local build (read-only).**

  Run `sha256sum` on `/mnt/games/Silver Palace/prefix/pfx/drive_c/Program Files/SilverPalaceLauncherGlobal/Silver Palace/SilverPalace/Binaries/Win64/SilverPalaceClient-Win64-Shipping.exe` and on `SilverPalaceClient-Win64-ShippingBase.dll` in the same folder. Read `…/Silver Palace/SilverPalace/Saved/Version/Version.txt`, which held `1.0.1.16` with no newline on 2026-12-21.

  Also check whether `Win64/CHKSUM` exists. It did not on 2026-12-21. Write nothing there.

- [ ] **Step 2: Read Bureau (MIT, `MurasakiYou/silver-palace-bureau`).**

  Fetch `app/src/main/mod-session.js` and `app/src/main/native-mods.js` read-only with `gh api … --jq .content | base64 -d`. Record:
  - the exact files it deploys and from which repo paths;
  - the exact `Everlight.cfg` bytes;
  - how it sets `Folder` in the `.sig`: which line, separator and line endings;
  - whether mods may sit in subfolders of `<Folder>`;
  - where `Everlight.log` is written;
  - which binary hash its pin keys on;
  - why it deletes `Win64/CHKSUM` after the game exits.
- [ ] **Step 3: Find the commit for 1.0.1.16.**

  Gather candidates:
  - `gh api 'repos/Daturaxoxo/Aurora/commits?path=Bin/sp&per_page=30'`;
  - `gh api repos/Daturaxoxo/Aurora/releases` (v2.4.0 is from 2026-12-20);
  - the tree of each candidate: `gh api repos/Daturaxoxo/Aurora/git/trees/<sha>?recursive=1`, then grep its text files for the exe sha256 or `1.0.1.16`.

  A commit fits only on one of this proof:
  - the exe sha256 or the string `1.0.1.16` appears in that commit's tree;
  - a release or commit message names 1.0.1.16;
  - Bureau's current pin names 1.0.1.16 with the user's exe hash.

  How close the dates are proves nothing. When no commit is proven, `everlightPins` stays `{}`; that is not a stop.
- [ ] **Step 4: Hash the files of the proven commit.** When no commit is proven, use the newest `Bin/sp` commit for the dependency check only, and pin nothing.

  ```bash
  d=$(mktemp -d)
  curl -fsSL --max-filesize 8388608 -o "$d/<name>" "<url>"
  ```

  Repeat for each of the three `everlightRepoPaths`, then run `sha256sum "$d"/*`. Never run them. `strings`/`strings -el` on `Everlight.asi` is allowed: look for `\\.\pipe\`, `ipc`, `EverlightEngineLib`, `Plugins`, `Addons`, `127.0.0.1` and `http`.
- [ ] **Step 5: Stop conditions.** If any of these hold, append the findings to the spec as in Step 10, commit them as `add everlight builder findings`, and stop and report without starting Task 2:
  - Everlight needs `Bin/sp/Plugins/ipc.asi`, `EverlightEngineLib-x64.asi`, any `Addons/` file, a running Aurora app, a pipe or a local API to load paks.
  - Everlight mounts only paks that sit directly in `<Folder>/`, not in subfolders. Modlinq files mods as `<Folder>/<category>/<mod>/`.
  - The `.sig` is a signed blob that breaks when `Folder` is edited.
  - `CHKSUM` must be removed between game starts. The persistent install the user chose cannot do that.
  - `CHKSUM` stays unexplained after Steps 1 and 2.
- [ ] **Step 6: Write the failing test** `test/everlight_pins_test.dart`

```dart
final hex64 = RegExp(r'^[0-9a-f]{64}$');
test('every pin is well-formed', () {
  for (final entry in everlightPins.entries) {
    expect(entry.key, matches(hex64));
    expect(entry.value.commit, matches(RegExp(r'^[0-9a-f]{40}$')));
    expect(entry.value.baseDllSha256, matches(hex64));
    expect(entry.value.sha256ByRepoPath.keys.toSet(), everlightRepoPaths.toSet());
    expect(entry.value.sha256ByRepoPath.values, everyElement(matches(hex64)));
  }
});
test('urls name the commit, never a branch', () {
  final c = 'a' * 40;
  expect(everlightUrl(everlightRepoBase, c, everlightAsiPath),
      'https://raw.githubusercontent.com/Daturaxoxo/Aurora/$c/Bin/sp/Everlight.asi');
  expect(() => everlightUrl(everlightRepoBase, 'main', everlightAsiPath), throwsArgumentError);
  expect(() => everlightUrl('https://evil.example', c, everlightAsiPath), throwsArgumentError);
  expect(() => everlightUrl(everlightRepoBase, c, 'Bin/sp/Plugins/ipc.asi'), throwsArgumentError);
});
test('cfg keeps lua and third-party modules off', () {
  expect(everlightCfg, contains('root_loading = true'));
  expect(everlightCfg, contains('lua_scripting = false'));
  expect(everlightCfg, contains('third_party_modules = false'));
});
```

- [ ] **Step 7: Run:** `fvm flutter test test/everlight_pins_test.dart`. Expected: FAIL, the file does not exist.
- [ ] **Step 8: Write `everlight_pins.dart`** with the values from Steps 1–4. Each pin gets a one-line comment naming its source proof.
- [ ] **Step 9: Run** the same test. Expected: PASS.
- [ ] **Step 10: Append `## Builder findings` to the spec.** Cover:
  - both hashes of the local build and its version;
  - the commit and its proof, or "no commit proven";
  - the file hashes;
  - dependencies found or ruled out;
  - the `.sig` edit rule;
  - the subfolder answer;
  - the log path;
  - what `CHKSUM` is and the decision. Modlinq touches it only when Everlight creates it; then it joins Remove's list in Task 5.
- [ ] **Step 11: Commit** `add everlight pin for silver palace 1.0.1.16`. If the map is empty, use `add empty everlight pin map` instead.

### Task 2: Size cap and verified download

**Files:**
- Modify: `mod_manager_flutter/lib/services/file_download.dart` (`downloadFile`, `_download`)
- Create: `mod_manager_flutter/lib/services/verified_download.dart`
- Test: `mod_manager_flutter/test/file_download_test.dart` (add a case), `mod_manager_flutter/test/verified_download_test.dart`

**Interfaces:**
- Produces:
  - `downloadFile(…, {int? maxBytes})`. A known size above `maxBytes`, from `contentLength` or the `Content-Range` total, throws `HttpException` before anything is written. Received bytes going past `maxBytes` throw `StateError` from `count`, which is an `Error`, so `_fill` does not retry it.
  - `Future<void> downloadVerified({required String url, required String target, required String sha256, required int maxBytes})`. Pure `dart:io` + `crypto`, so it is safe inside `Isolate.run`.
    1. Writes `<target>.part`.
    2. Streams the sha256.
    3. On a match, renames to `target`.
    4. Every failure deletes `.part` and throws `StateError`: `checksum mismatch: <basename>`, `<basename> is larger than <maxBytes> bytes`, or the download error's text.
    5. Throws `ArgumentError` unless `url` is `https://` or `http://127.0.0.1:`, `sha256` is 64 lowercase hex, `0 < maxBytes`, `target` does not exist yet, and its parent exists.

- [ ] **Step 1: Write the failing tests.** Each test starts its own `HttpServer.bind(InternetAddress.loopbackIPv4, 0)`. It answers 200 with or without `contentLength`, or 404.

```dart
test('matching hash lands at target, no .part left', ...);
test('wrong hash leaves neither target nor .part', ...);         // throwsA(isStateError) with 'checksum mismatch'
test('body over the cap is refused, nothing left', ...);          // 2048 bytes, maxBytes 1024, with content length
test('chunked body over the cap is cut off, nothing left', ...);  // no content length
test('404 leaves nothing', ...);
test('remote http and branch-less junk are refused', () {
  expect(() => downloadVerified(url: 'http://example.com/x', target: t, sha256: h, maxBytes: 1), throwsArgumentError);
  expect(() => downloadVerified(url: u, target: t, sha256: 'abc', maxBytes: 1), throwsArgumentError);
});
// file_download_test.dart
test('maxBytes stops a ranged download whose total is too big', ...); // reuse _Server.start(4096), maxBytes 1024
```

- [ ] **Step 2: Run:** `fvm flutter test test/verified_download_test.dart test/file_download_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** `downloadFile` passes `maxBytes` into `_download`; `null` keeps today's behaviour for the marketplace and packs.
- [ ] **Step 4: Run** the same command. Expected: PASS, and every existing `file_download_test` case still passes.
- [ ] **Step 5: Commit** `add verified download with size cap`

### Task 3: ModlinqMods folder and one-time migration

**Files:**
- Modify: `mod_manager_flutter/lib/games/silver_palace/silver_palace_detection.dart`
- Modify: `mod_manager_flutter/lib/games/silver_palace/silver_palace_manager.dart` (`syncWithIntent` calls the migration first)
- Modify: `mod_manager_flutter/lib/services/config_service.dart`
- Modify: `mod_manager_flutter/lib/services/diagnostics_report.dart:224-225`: the label `~mods:` becomes `mods dir:`, plus a line `migrated: <bool>`
- Test: `mod_manager_flutter/test/silver_palace_detection_test.dart:54-60`, `mod_manager_flutter/test/silver_palace_manager_test.dart` (`modsDir()` becomes `ModlinqMods`, plus new cases)

**Interfaces:**
- Produces on `SilverPalaceInstall`:
  - `static const String modFolderName = 'ModlinqMods'`;
  - `pakModsPath` → `…/Content/Paks/ModlinqMods`;
  - `legacyPakModsPath` → `…/Content/Paks/~mods`;
  - `versionFile` → `…/SilverPalace/Saved/Version/Version.txt`;
  - `exePath`;
  - `baseDllPath`.
- Produces on `SilverPalaceDetection`: `static const String baseDll = 'SilverPalaceClient-Win64-ShippingBase.dll'`.
- Produces on `ConfigService`: `bool get spModsFolderMigrated` and `Future<bool> setSpModsFolderMigrated()`, key `sp_mods_folder_migrated`, errors logged like `setNoticeShown`.
- Produces on `SilverPalaceModManager`:
  - `Future<bool> migrateModsFolder()`: true when the migration is done, now or earlier.
  - `List<String> removeLegacyCopies(Iterable<NteMod> mods)`: removes each mod's own files from `~mods` with an `NteModInstaller.forPaths(pakTarget: legacyPakModsPath, …)`, then deletes the category folders it left empty and `~mods` itself if it is empty. Returns the names it could not clean.

`migrateModsFolder` works in this order:
1. If the flag is already set, return true.
2. If `processes.isRunning(SilverPalaceDetection.shippingExe)`, log and return false.
3. The move set is the library mods, with their config category, whose copy in `~mods` is complete (`legacy.isEnabled(mod)`).
4. Pre-check every target file in `ModlinqMods`: nothing that is a directory may sit where a file must go, and the source file must exist in the library. If any check fails, log and return false with nothing touched.
5. Copy each mod with `installer.enable(mod)`. On the first throw, `installer.disable` every mod copied in this run, log, and return false. `~mods` is untouched.
6. Run `removeLegacyCopies(moveSet)`. If it reports failures, log and return false without setting the flag; the next load retries, and the retry is idempotent.
7. Set the flag and return true.

Copying from the library gives the same end state as a move and reuses the installer's own-files-only removal.

- [ ] **Step 1: Write the failing tests** (temp fixture as in the existing manager test)

```dart
test('mods go into Content/Paks/ModlinqMods', ...);  // detection test, replaces the ~mods case
test('migration moves an enabled copy to ModlinqMods/<category>', () async {
  await importOne('Skin', ['b_P.pak']);
  await manager.setCategory('Skin', 'alf');
  expect(await config.setEnabledModsOf('sp', ['Skin']), isTrue);
  File(p.join(legacyDir(), 'alf', 'Skin', 'b_P.pak'))..parent.createSync(recursive: true)..writeAsStringSync('b_P.pak');
  final hand = File(p.join(legacyDir(), 'alf', 'mine_P.pak'))..writeAsStringSync('hand');

  final _ = await manager.syncWithIntent();

  expect(File(p.join(modsDir(), 'alf', 'Skin', 'b_P.pak')).existsSync(), isTrue);
  expect(Directory(p.join(legacyDir(), 'alf', 'Skin')).existsSync(), isFalse);
  expect(hand.existsSync(), isTrue);
  expect(config.spModsFolderMigrated, isTrue);
});
test('empty ~mods category folders and ~mods itself are removed', ...);
test('migration runs once', ...);                          // second ~mods copy after the flag stays where it is
test('a running game postpones migration', ...);           // GameProcessWatch(list: …, supported: true) reports the exe
test('a blocked target leaves ~mods untouched', ...);      // a directory at ModlinqMods/alf/Skin/b_P.pak; flag false, legacy file kept
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_manager_test.dart test/silver_palace_detection_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** `fromConfig` gains `{GameProcessWatch? processes}` and passes it to the constructor. The test `setUp` passes a watch that reports nothing running, because every `syncWithIntent` now checks the process first.
- [ ] **Step 4: Run:** `fvm flutter test test/silver_palace_manager_test.dart test/silver_palace_detection_test.dart test/diagnostics_report_test.dart test/config_service_isolation_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `move silver palace mods to ModlinqMods`

### Task 4: Everlight status

**Files:**
- Create: `mod_manager_flutter/lib/games/silver_palace/everlight_installer.dart`
- Test: `mod_manager_flutter/test/everlight_installer_test.dart`

**Interfaces:**
- Consumes: Task 1 `EverlightPin`, `everlightPins`, `everlightLogRelative`; Task 3 `SilverPalaceInstall.exePath/baseDllPath/versionFile`.
- Produces:
  - `enum EverlightState { notInstalled, installed, missingFiles, unsupported }`
  - `class EverlightStatus { final EverlightPin? pin; final String gameVersion; final Map<String, bool> present; final DateTime? lastLoad; bool get anyPresent; EverlightState get state; }`. The rules: `pin == null` gives `unsupported`. Otherwise no file present gives `notInstalled`, all present gives `installed`, and anything else gives `missingFiles`.
  - `class EverlightInstaller` with constructor `EverlightInstaller({required SilverPalaceInstall install, Map<String, EverlightPin> pins = everlightPins, String repoBase = everlightRepoBase, GameProcessWatch? processes})`. It throws `ArgumentError` unless `install.valid`.
    - Getters: `rootWrapper`, `win64Wrapper`, `asi`, `cfg`, `sig`, `log`.
    - `List<String> get targets`, in this order: `[rootWrapper, win64Wrapper, asi, cfg, sig]`.
    - `Future<EverlightStatus> status()`
  - `String everlightUnsupportedMessage(String version)` returns `'Silver Palace $version is newer than the loader Modlinq knows. Update Modlinq.'`.

How `status()` works:
- It hashes the exe and the base DLL with one `Isolate.run`; a missing or unreadable file hashes to `null`.
- `pin` is `pins[exeSha]`, and only when that pin's `baseDllSha256` equals the base DLL hash.
- `gameVersion` is the first line of `Version.txt`, trimmed and at most 32 characters. When it is unreadable or empty, it is `(unknown version)`.
- `lastLoad` is the `log` file's `lastModifiedSync()`, or `null`.

- [ ] **Step 1: Write the failing tests.**

  The fixture is a temp game tree with:
  - exe bytes `exe`;
  - base DLL bytes `base`;
  - `Version.txt` = `1.0.1.16`;
  - `pins = {sha('exe'): EverlightPin(gameVersion: '1.0.1.16', commit: 'a' * 40, baseDllSha256: sha('base'), sha256ByRepoPath: {…})}`.

```dart
test('fresh folder is notInstalled', ...);
test('all five targets is installed, one missing is missingFiles', ...);
test('unknown exe hash is unsupported', () async {
  final s = await EverlightInstaller(install: install, pins: const {}).status();
  expect(s.state, EverlightState.unsupported);
  expect(everlightUnsupportedMessage(s.gameVersion),
      'Silver Palace 1.0.1.16 is newer than the loader Modlinq knows. Update Modlinq.');
});
test('known exe with a changed base dll is unsupported', ...);
test('unreadable Version.txt reads as (unknown version)', ...);
test('lastLoad is the log mtime, null without a log', ...);
test('targets match the spec layout', () {
  expect(installer.targets, [
    p.join(root, 'dbghelp.dll'),
    p.join(win64, 'dbghelp.dll'),
    p.join(win64, 'Everlight', 'Everlight.asi'),
    p.join(win64, 'Everlight', 'Configuration', 'Everlight.cfg'),
    p.join(win64, 'Everlight', 'Configuration', 'Everlight.sig'),
  ]);
});
```

- [ ] **Step 2: Run:** `fvm flutter test test/everlight_installer_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the status half of `everlight_installer.dart`.
- [ ] **Step 4: Run** the same test. Expected: PASS.
- [ ] **Step 5: Commit** `add everlight status for silver palace`

### Task 5: Everlight install, repair and remove

**Files:**
- Modify: `mod_manager_flutter/lib/games/silver_palace/everlight_installer.dart`
- Test: `mod_manager_flutter/test/everlight_installer_test.dart`

**Interfaces:**
- Consumes: Task 2 `downloadVerified`; Task 1 `everlightUrl`, `everlightCfg`, `knownWrapperHashes`, `everlightMaxFileBytes`; Task 3 `SilverPalaceInstall.modFolderName`.
- Produces on `EverlightInstaller`:
  - `class EverlightRefusal implements Exception { final String message; }`, whose `toString()` returns `message`.
  - `Future<EverlightStatus> install()`. Repair is the same call.
  - `Future<List<String>> remove()`: returns the wrapper paths it left in place because they are not Modlinq's.
  - `static String withSigFolder(String sig, String folder)`: follows the rule recorded in Task 1. By default it replaces the value of the first line matching `^\s*Folder\s*=`, or appends `Folder = <folder>` when there is none, and keeps the line endings.
- Refusal texts, verbatim:
  - `everlightUnsupportedMessage(version)`;
  - `Close Silver Palace first.`;
  - `<path> is not a dbghelp.dll Modlinq installed. Move it away, then try again.`

`install()` works in this order:
1. `status()`. If `pin == null`, refuse with the unsupported message.
2. If the game is running, refuse.
3. Each wrapper target that exists must hash to a value in `knownWrapperHashes(pins)`; otherwise refuse with the foreign-wrapper text.
4. `temp = Directory(root).createTempSync('.modlinq-everlight-')`, so the files share a filesystem with every target.
5. In one `Isolate.run`, call `downloadVerified` for each of the three repo paths into `temp`.
6. Write `everlightCfg`. Write `withSigFolder(sig, 'ModlinqMods')`. Copy the wrapper once more for the second target.
7. Place the files. For each `(staged, target)`: if `target` exists, rename it into `temp/backup/<index>`; create missing parent folders and remember them; rename `staged` to `target`. On any throw, undo in reverse: delete the placed targets, rename the backups back, delete the created folders that are empty again; then rethrow.
8. In `finally`, delete `temp` recursively.
9. Return `status()`.

`remove()` refuses while the game runs. It deletes each wrapper only when its hash is known, and returns the unknown ones. It deletes `asi`, `cfg`, `sig`, `log`, plus `CHKSUM` if Task 1 put it on the list, and then `Everlight/Configuration` and `Everlight` when they are empty. Nothing else in `Win64` is touched.

- [ ] **Step 1: Write the failing tests.**

  The server is a loopback `HttpServer` serving `/<commit>/<repo path>` with fixed bytes and counting its requests. `repoBase` is `http://127.0.0.1:<port>`. `processes` is a `GameProcessWatch(list: …, supported: true)` that reports running only in the running test.

```dart
test('install places five files, cfg written, sig folder set, temp gone', () async {
  final s = await installer.install();
  expect(s.state, EverlightState.installed);
  expect(File(installer.cfg).readAsStringSync(), everlightCfg);
  expect(File(installer.sig).readAsStringSync(), contains('Folder = ModlinqMods'));
  expect(Directory(root).listSync().where((e) => p.basename(e.path).startsWith('.modlinq-everlight-')), isEmpty);
});
test('repair over a complete install keeps it complete', ...);
test('checksum mismatch leaves the game folder untouched', ...);   // asi pin wrong: no target exists, no temp dir
test('unknown exe is refused before any request', ...);            // EverlightRefusal message as above, server.count == 0
test('foreign dbghelp.dll is refused and kept', ...);               // root/dbghelp.dll bytes 'other'
test('a failure while placing restores the previous install', ...); // prior install, then a directory at sig target: old asi bytes back, no wrapper without asi
test('running game refuses install and remove, nothing changes', ...);
test('remove deletes loader files, log and empty Everlight folders only', ...); // Win64/other.dll stays
test('remove keeps a foreign wrapper and reports it', ...);
test('remove works on an unsupported build', ...);                 // install, then a new installer whose pin map has the same pin under another exe hash: state unsupported, remove clears all five
test('withSigFolder replaces Folder and keeps the rest', ...);      // sample from Task 1's sig
```

- [ ] **Step 2: Run:** `fvm flutter test test/everlight_installer_test.dart`. Expected: the new cases FAIL.
- [ ] **Step 3: Implement.** The placement and its undo live in one private helper of at most ~60 lines, with every loop bounded by `targets.length`.
- [ ] **Step 4: Run:** `fvm flutter test test/everlight_installer_test.dart test/verified_download_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `add everlight install and remove for silver palace`

### Task 6: Remove game changes

**Files:**
- Modify: `mod_manager_flutter/lib/games/silver_palace/silver_palace_module.dart` (`removeGameChanges`, `settingsKeys` gains `sp_mods_folder_migrated`)
- Test: `mod_manager_flutter/test/silver_palace_cleanup_test.dart`

**Interfaces:**
- Consumes: Task 5 `EverlightInstaller.remove()`; Task 3 `removeLegacyCopies`, `SilverPalaceInstall.pakModsPath`.
- Produces: `const SilverPalaceModule({this.processes})` with `final GameProcessWatch? processes`. It passes `processes ?? GameProcessWatch()` to `fromConfig` and to `EverlightInstaller`; the uninstall path has no process check of its own, so the installer's check stays.
- Produces: `removeGameChanges(config)` in four steps:
  1. When the saved folder is not a valid install, return without doing anything, as today.
  2. `EverlightInstaller(install: …).remove()`.
  3. Delete `ModlinqMods` recursively.
  4. `manager.removeLegacyCopies(manager.listMods())`.

  It throws `StateError('still installed: …')` naming whatever failed. Foreign wrappers that were left are not a failure.

- [ ] **Step 1: Write the failing test.**

  The fixture has:
  - the five loader files placed by hand, with both wrappers holding the bytes `fake`, which match no real pin;
  - a mod in `ModlinqMods/alf/Skin`;
  - a Modlinq copy plus a hand pak in `~mods/alf`;
  - `Win64/other.dll`.

  The module is `SilverPalaceModule(processes: notRunning)`.

```dart
test('removes loader, ModlinqMods and own ~mods copies, keeps the rest', () async {
  await module.removeGameChanges(config);
  expect(File(p.join(root, 'dbghelp.dll')).existsSync(), isTrue);   // not Modlinq's, kept, no throw
  expect(Directory(p.join(paks, 'ModlinqMods')).existsSync(), isFalse);
  expect(File(p.join(win64, 'Everlight', 'Everlight.asi')).existsSync(), isFalse);
  expect(File(p.join(paks, '~mods', 'alf', 'Skin', 'b_P.pak')).existsSync(), isFalse);
  expect(File(p.join(paks, '~mods', 'alf', 'mine_P.pak')).existsSync(), isTrue);
  expect(File(p.join(win64, 'other.dll')).existsSync(), isTrue);
});
test('a running game makes removeGameChanges throw and keeps every file', ...);
test('settingsKeys include the migration flag', () {
  expect(const SilverPalaceModule().settingsKeys, contains('sp_mods_folder_migrated'));
});
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_cleanup_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run:** `fvm flutter test test/silver_palace_cleanup_test.dart test/game_removal_test.dart test/uninstall_service_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `remove everlight and ModlinqMods with silver palace game changes`

### Task 7: Loader notice text

**Files:**
- Modify: `mod_manager_flutter/lib/games/silver_palace/silver_palace_module.dart` (`loaderNoticeText`, `loaderNoticeId`, `settingsKeys`)
- Test: `mod_manager_flutter/test/silver_palace_notice_test.dart`

**Interfaces:**
- Produces:
  - `loaderNoticeId = 'sp_loader_everlight'`. My call: the old id `sp_loader_1019` already shipped to `test`, so readers of the old text get the new one once.
  - `settingsKeys` keeps `'notice_shown_sp_loader_1019'` so the old flag is still cleaned up.
  - `loaderNoticeText`, verbatim:

```
Since game patch 1.0.1.9 (December 2026), Silver Palace no longer loads pak mods from ~mods. Mods only load through a loader that injects code into the game, such as Everlight (Aurora).

Modlinq can install Everlight for you under Settings → Silver Palace. AntiCheatExpert can detect injected code, so using it puts your account at risk of a ban. That risk is yours.
```

- [ ] **Step 1: Extend the failing test.**

```dart
test('loader notice points to the everlight install', () {
  expect(loaderNoticeText, contains('1.0.1.9'));
  expect(loaderNoticeText, contains('Settings → Silver Palace'));
  expect(loaderNoticeText, contains('AntiCheatExpert'));
  expect(loaderNoticeText, isNot(contains('·')));
  expect(loaderNoticeId, isNot('sp_loader_1019'));
  expect(const SilverPalaceModule().settingsKeys,
      containsAll(['notice_shown_sp_loader_1019', 'notice_shown_$loaderNoticeId']));
});
```

- [ ] **Step 2: Run:** `fvm flutter test test/silver_palace_notice_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** The dialog in `mods_screen.dart:1510-1535` stays as it is and reads the constants.
- [ ] **Step 4: Run** the same test. Expected: PASS.
- [ ] **Step 5: Commit** `point silver palace loader notice to everlight`

### Task 8: Everlight settings section

**Files:**
- Create: `mod_manager_flutter/lib/games/silver_palace/everlight_section.dart`
- Modify: `mod_manager_flutter/lib/games/silver_palace/silver_palace_settings_page.dart`: the section sits between Save and Hidden mods, with `key: ValueKey('everlight-${savedGamePath}')` so it rebuilds when the saved folder changes, like `NteLoaderSection`
- Test: `mod_manager_flutter/test/everlight_section_test.dart`; `test/game_settings_pages_test.dart` must stay green

**Interfaces:**
- Consumes: Task 4 and Task 5 `EverlightInstaller`, `EverlightStatus`, `EverlightState`, `EverlightRefusal`, `everlightUnsupportedMessage`.
- Produces: `class EverlightSection extends ConsumerStatefulWidget { const EverlightSection({super.key, this.pins = everlightPins}); }`. `pins` exists only for tests.

UI copy, verbatim:
- **Title:** `Everlight loader`.
- **While `status()` runs:** `Checking…`.
- **No valid game folder:** `Set a valid game folder to manage Everlight.`, using `SettingNote`.
- **Status line:**
  - `Not installed` in grey;
  - `Installed` in green;
  - `Installed, missing files` in orange;
  - `Game version not supported` in red.
- **Under `unsupported`:**
  - with `anyPresent`, in red: `Everlight is installed for another game version. Remove it before you start the game.`
  - otherwise: `everlightUnsupportedMessage(version)`.
- **Buttons:**
  - `Install` when nothing is present;
  - `Repair` when something is present;
  - `Remove` when something is present.

  Install and Repair are disabled while `unsupported` or busy.
- **Install and Repair** first show this dialog on every click, with no remembered flag:
  - title `Install Everlight?`;
  - body `Everlight injects code into Silver Palace. AntiCheatExpert can detect it and ban your account.`;
  - buttons `Cancel` and `Install`.

  Cancel does nothing. An `EverlightRefusal` shows its message in a snackbar. Other errors go to `AppLog.error` plus a snackbar.
- **After Remove** returns wrapper paths: snackbar `Left in place, not installed by Modlinq: <paths joined by ", ">`.
- **Linux only:**
  - `SelectableText('WINEDLLOVERRIDES="dbghelp=n,b" %command%')`;
  - an `IconButton` with tooltip `Copy launch option`, which calls `Clipboard.setData` and shows the snackbar `Copied`;
  - the note `If Everlight never loads, paste this into the game's launch options in Steam (Properties, General, Launch options).`
- **Last load:**
  - `Everlight last loaded: <yyyy-MM-dd HH:mm>` in local time, formatted by hand with two-digit padding;
  - or `Never loaded yet. Start the game once; if this stays, set the launch option above.`
- **Credit:** `Everlight by Daturaxoxo (Aurora), used under the Aurora Application License`, plus a `TextButton` labelled `github.com/Daturaxoxo/Aurora`. It opens `https://github.com/Daturaxoxo/Aurora` through `PlatformServiceFactory.getInstance().openUrlInBrowser`.

- [ ] **Step 1: Write the failing widget tests.** Settle with `tester.runAsync` the way `game_settings_pages_test.dart`'s `settle()` does.

```dart
testWidgets('unknown build shows unsupported, install disabled, credit and launch option', ...);
  // fixture exe, pins: const {} → 'Game version not supported', Install button onPressed == null,
  // credit text, 'WINEDLLOVERRIDES="dbghelp=n,b" %command%', 'Never loaded yet.' prefix
testWidgets('known build offers Install and asks every time', ...);
  // pins with fixture hashes → 'Not installed'; tap Install → dialog body text; Cancel → no dialog,
  // no temp dir in root; tap Install again → dialog shows again
testWidgets('no valid game folder shows the note', ...);
```

- [ ] **Step 2: Run:** `fvm flutter test test/everlight_section_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** The state shape follows `NteLoaderSection`: `_loaded`, `_busy`, `_status`, `_refresh`, `_run`.
- [ ] **Step 4: Run:** `fvm flutter test test/everlight_section_test.dart test/game_settings_pages_test.dart test/settings_pages_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** `add everlight section to silver palace settings`

### Task 9: Merge readiness

- [ ] **Step 1:** `fvm flutter analyze`. Expected: `No issues found!`
- [ ] **Step 2:** `fvm flutter test`. Expected: every test passes, and the count is higher than on `7a5aba7`.
- [ ] **Step 3: Headless GUI check.**
  1. Run `fvm flutter build linux --release` in the worktree.
  2. Make temp dirs: `H`, `X` and a fixture game folder `G` with the Task 4 tree (fake exe, so the build is unknown).
  3. Run `HOME=$H XDG_DATA_HOME=$X gamescope --backend headless -W 1600 -H 1000 -- build/linux/x64/release/bundle/modlinq`.
  4. Drive it with `xdotool` on gamescope's nested `DISPLAY` and capture it with `import -window root` on that display.
  5. Set the SP folder to `G` and open the Silver Palace settings.
  6. Expected: `Game version not supported`, the credit line, the launch option, and no middle dots anywhere.

  Never press Install there.
- [ ] **Step 4:** Deploy to dev: `~/.local/bin/modlinq-channel dev <worktree>`. This builds and rsyncs only; do not start it.
- [ ] **Step 5: Report merge readiness.**

  Merging into `test` waits until Task 1 has produced a real pin for 1.0.1.16: `everlightPins` must contain the user's exe sha256 with a matching base DLL hash. With an empty map the branch is complete but not merge-ready, and the report says so.

  Report which of these hold:
  - analyze clean;
  - test count;
  - pin present or absent;
  - Task 1's `CHKSUM` decision;
  - what stays untested: the in-game load, and whether `dbghelp=n,b` is needed on Proton. Both are for the user.
