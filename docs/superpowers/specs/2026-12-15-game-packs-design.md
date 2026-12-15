# Game packs, Silver Palace, one settings menu, HUD look — design

Date: 2026-12-15
Status: draft, waiting for approval
Base: `test` at 155f8c4

## Intent

1. A user picks which games Modlinq manages. A game they do not use leaves
   nothing behind: no character icons, no NTE loader DLLs that antivirus
   flags, no settings page, no sidebar entry, no config.
2. Silver Palace is supported like the other games: marketplace, character
   grid with icons, install detection.
3. Settings become one menu. Today `settings_screen.dart` (2814 lines) hardcodes
   one collapsible section per game; adding a game means editing it.
4. The UI stops reading as AI-generated. The direction comes from 8bitcn
   (pixel borders, HUD bars), not from memory and not from the effect-heavy
   libraries.
5. Practical mod handling: search by mod name, presets, filters, update badges,
   bulk select, conflict warnings.
6. A file integrity check that covers the app install, installed mods and the
   mod library.
7. The README says honestly what has been verified and what is built but
   untested.

## Goals

- Games are packs, downloaded on demand, removable completely.
- Windows installer and first-run screen both let the user pick games.
- Silver Palace pak mods install, enable, disable and come from the marketplace.
- One settings screen; each installed game contributes its own page.
- One look (direction B, "HUD"), dark and light.
- Search, presets, filter row, update badges, bulk select, conflict warning.
- Integrity check over three scopes, each with a repair action.
- README feature matrix: verified vs built-untested.

## Non-goals

- Removing a game's Dart code from the binary. Flutter release builds are one
  AOT binary; code cannot be unloaded. A game without its pack is inert: not
  listed, not reachable, no files.
- Packs versioned separately from the app.
- DLL / `.asi` / `.exe` mods for Silver Palace.
- A theme switcher between several looks. One look; the light variant exists
  only because the app already has a light/dark toggle.
- Sharing presets between users (mod-interchange on its own branch covers
  sharing for Deadlock).

## Anti-goals

Any of these makes the work a failure even if it runs:

- Anything on the two "looks vibecoded / AI slop" lists: gradients, glows,
  purple, pills above headings, sparkle icons, orbs, dot grids, colored left
  stripes, bento grids, cards around everything, eyebrows over every heading,
  middle dots between words ("12 mods · 3 on"), hover animations, numbered
  sections, pulsing dots, dithering, Inter / Geist / Space Grotesk.
- A removed game coming back after an app update or an integrity repair.
- Removal touching the game install beyond the files Modlinq put there.
- Hashing, downloading or extracting on the UI isolate. A covered Modlinq
  window throttles its main isolate to about one event-loop turn per second,
  so streamed I/O must run in `Isolate.run`.
- A pack installed without a verified sha256.

## Constraints

- Flutter 3.44.8, Linux and Windows.
- Persisted game keys (`GameType.key`: `zzz`, `ww`, `nte`, `deadlock`) never
  change. Silver Palace gets `sp`.
- Release workflow (`.github/workflows/release.yml`) runs on `v*` tags and on
  the `test` branch, uploads `*.zip`, `*.exe` and `SHA256SUMS.txt`, and the sums
  are also printed in the release body. The updater already reads both.
- Hardening conventions from the `hardening` branch apply to all new code:
  bounded loops, runtime checks instead of `assert`, checked return values,
  functions under ~60 lines, zero analyzer warnings.
- Existing users already have every game's assets inside the app bundle. The
  first start of the new version must not lose an installed NTE loader,
  enabled mods or libraries.

## Approaches

### Where packs come from (picked: A)

- **A, packs on Modlinq's own release, locked to the app version (picked).**
  CI zips each game's folder as `modlinq-<version>-pack-<key>.zip`; the
  existing `sha256sum *.zip` step covers them. The app installs packs from the
  release that matches its own version. Pattern taken from XXMI Launcher, which
  installs per-game importer packages from GitHub releases and keeps a manifest
  with per-file hashes per package. One repo, one release flow, no pack/app
  compatibility matrix, reuses the updater's download and checksum code.
- **B, separate packs repo with an index** (TwintailLauncher's
  `game-manifests` repo with `repository.json`). Lets icons ship without an app
  release, but needs a second release flow and pack/app compatibility tracking,
  and rosters are Dart code, so a new character still needs an app release.
  Dropped.
- **C, per-file fetch from raw.githubusercontent at the app's tag.** No atomic
  install, dozens of requests per game, GitHub rate limits. Dropped.

### How far removal goes (picked: download on demand)

- Bundled-and-removable and hide-plus-purge were offered. The user picked
  download on demand: the base install carries no game assets at all.

### Look (picked: B, HUD)

- A "Graphite" (Kokonut-derived neutral), B "HUD" (8bitcn-derived), C (A plus
  HUD details) were mocked on the real mods screen. B picked. Shipping all
  three as themes was rejected: A and C differ only in details, and every extra
  theme multiplies visual QA on every screen (twice again with light mode).
- Magic UI, Aceternity UI and React Bits were read and deliberately not used:
  most entries on both anti-goal lists come from them (Dot Pattern, Bento
  Grid, Sparkles, Shimmer Button, Aurora, Orb, Dither, Border Beam). Kokonut
  contributes only its dense tabular-number rows; its 16–24 px radii are not
  used.

Mockups: `.superpowers/brainstorm/3096747-1797307757/content/hud-screens.html`
(git-ignored, in this worktree).

## Design

### 1. Game packs

**Contents.** Moved out of `pubspec.yaml` assets into `packs/<key>/`:

| Pack | Contents | Size today |
|------|----------|-----------:|
| `zzz` | `characters/` (64 portraits) | 6.5 MB |
| `ww` | `characters_ww/` (empty today; pack still exists so WW is installable and removable) | 0 |
| `nte` | `characters_nte/`, `nte_loader/`, `nte_bundled/` | 37 MB |
| `deadlock` | `characters_deadlock/` | 0.8 MB |
| `sp` | `characters_sp/` (20 icons) | ~1 MB |

Stays in the app: `icon.png`, `app_icon.ico`, `l10n/`, `mod_images/`, fonts.

**Build.** A script under `tool/` writes `manifest.json` into each pack
(`key`, `version` = app version, `files`: `path`, `bytes`, `sha256`) and zips
it. `release.yml` runs it once (packs are platform-independent) and uploads
the zips next to the app zips. Sums land in `SHA256SUMS.txt` through the
existing glob.

**Location.** `<appData>/packs/<key>/` (`~/.local/share/modlinq/packs`,
`%APPDATA%\modlinq\packs`). Outside the install folder, so the updater's swap
never touches it and a Program Files install needs no elevation for packs.

**Install** (one service, every step in an isolate where it does I/O):

1. Source: a zip in `packs/` next to the executable (with its
   `SHA256SUMS.txt` beside it), else the GitHub release whose tag is exactly
   `v<running version>`, fetched with `releases/tags/<tag>`. Not
   `UpdateService.findReleaseFor`: that one strips `-dev.N`, prefers a stable
   release with the same base version, and only sees the 20 newest releases,
   so a dev build would get the wrong packs and an older build none. The local
   folder serves PKGBUILD, offline portable bundles and dev builds.
2. Expected sum from `SHA256SUMS.txt` (release body first, asset fallback, as
   the updater does). No sum → refuse.
3. Download with the existing `file_download`, verify the zip's sha256.
4. Extract into `<appData>/packs/.staging-<key>/` with the archive rules
   already in `archive_service` (no symlinks, no paths escaping the target).
5. Verify `manifest.json`: key matches, version matches the app, every file's
   bytes and sha256 match, no extra files.
6. Swap: rename the old folder aside, rename staging into place, delete the
   old one. Any failure deletes staging and leaves the old pack untouched.
7. Config `installed_games` (list of keys) is the user's intent. A key in the
   list whose folder is missing or bad shows as damaged with Repair. A folder
   whose key is not in the list is a leftover and gets deleted at start.

**App updates.** After the updater restarts into a new version, every
installed pack whose manifest version differs is re-fetched. Until the new
pack is verified the old one keeps working, with an "outdated" note on the
Games page. Offline: old pack stays in use.

**Leftovers from older versions.** The updater's swap copies over the old
install and deletes nothing (`xcopy /E /Y`, `cp -a`), and `setup.iss` has no
`[InstallDelete]`, so after this update the old
`data/flutter_assets/assets/characters*/`, `nte_loader/`, `nte_bundled/` and
`integrity.json` would stay on disk, NTE DLLs included. Fixes: the swap
script deletes `data/flutter_assets/` before copying the new one in (staging
always holds a complete one); `setup.iss` gets `[InstallDelete]` for those
folders; the app deletes `<appData>/bundled/` (where `BundledAssetCache`
extracted the loader) on first start, since packs replace it.

**Code side.** `GameRegistry.modules` keeps every module. New
`GameRegistry.installed(config)` returns the modules in `installed_games`;
the sidebar, marketplace, settings and welcome flow read that. A missing or
damaged pack does not hide its game: icons fall back to the existing
placeholder, features that need pack files (NTE loader install and bundled
mods) are disabled with "Repair pack", everything else keeps working. Only
"not installed" hides a game. (Builder-check call: hiding the whole mods
screen because Defender ate one DLL, or because migration ran offline, would
be worse than the problem it signals.)
Everything that loads bundled files goes through `BundledFileSource`; the NTE
loader and bundled mods switch from `BundledAssetCache` to
`DirectoryFileSource(<pack folder>)`. Character icons switch from
`Image.asset` to `Image.file` on the pack folder, with the existing
placeholder on a missing file.

**Removal** (Settings → Games → Remove), each step reported, a failed step
does not stop the next (the `_attempt` pattern in `uninstall_wiring`):

1. Refuse while the game is running (`game_process_watch`). That service
   only works on Windows today (`isRunning` is always false elsewhere); it
   gains a Linux check that reads `/proc/<pid>/cmdline` and matches the
   game's exe name as the basename of argv[0] (Wine and Proton keep the
   Windows exe there). Bounded by the number of pids, no `pgrep -f`, which
   also matches the checking shell.
2. Undo game-side changes. The per-game parts of
   `UninstallWiring._removeInjections` move into the game modules: NTE loader
   uninstall and mod removal, Deadlock addons removal and `gameinfo.gi`
   restore, ZZZ/WW symlink removal, Silver Palace removal of Modlinq's paks
   from `~mods`. Modlinq-wide uninstall then calls every module.
3. Mods: a checkbox "Keep my mods for later (N mods, X GB)", ticked by
   default. Ticked keeps the library and everything that describes it:
   library path, character tags, favorites, slots, presets, marketplace
   records, `library-hashes/<key>.json`. Adding the game back later restores
   the mods as they were. Unticked deletes all of that too. Deleting user data
   stays an explicit choice. (Builder-check call.)
4. Always deleted: game folder path, enabled state, hidden mods, the game's
   settings switches, everything Modlinq wrote into the game folder (step 2).
5. Delete the pack folder, drop the key from `installed_games`.

**Picking games.**

- Windows installer: a wizard page with one checkbox per game. It only writes
  the choice to `{app}\selected-games.txt`; it downloads nothing. The app reads
  that file on first start, stores the choice in config, and ignores the file
  afterwards (it cannot delete it from Program Files without elevation).
- First-run welcome screen (all platforms): a "Games" step after language,
  pre-filled from the installer file when present. Packs download with
  progress; a failed download is retryable on the Games page and blocks
  nothing else.
- Sidebar: "Add game" at the end of the game list opens the Games page.

**Migration of existing users.** On first start of this version with an
existing config and no `installed_games`: a game counts as wanted if any of
its paths is set, it has enabled mods, or it is the current game, and it is
not in `game_hidden`. Wanted packs download immediately with a notice. Nothing
game-side is touched; the NTE loader in the game folder stays.
`game_hidden` is dropped: hiding is replaced by removing.

### 2. Integrity check

Settings → Maintenance → "Check files" runs all three scopes in an isolate with
progress and cancel, then lists findings grouped by scope, each with its
repair action. Pack health (section 1) is part of scope A.

**A. Modlinq's own install.** CI publishes `modlinq-<version>-<platform>-files.json`
(path, bytes, sha256 for every file of the Flutter build output, before
`build_portable.ps1` adds `README.txt` and `Run_As_Admin.bat`) as a release
asset. `release.yml` changes so the list is uploaded and summed: the
`sha256sum` line and the `files:` list both gain `*.json`. The trust root is
then the same `SHA256SUMS.txt` the updater uses. The check downloads the list,
reports listed files that are missing or changed, and ignores unlisted files
(portable extras, `unins000.*`, runtime files), except anything left under
`data/flutter_assets/assets/` from an older version, which it reports and
deletes on repair. It then checks every pack against its manifest.
Repair for the app: reinstall the same version through the updater's
existing find → download → verify → stage → apply path. Repair for a pack:
re-fetch it. Offline: packs are still checked (their manifest is local); the
app check reports "needs network". The old `assets/integrity.json`,
`integrity_service` and `integrity_repair` (NTE-only) are replaced by this.

**B. Installed mods.** Each game module reports problems for its enabled and
disabled mods:

- ZZZ / WW: enabled mod's symlink missing, dangling, or pointing somewhere
  else; disabled mod still linked.
- Pak games: an enabled mod's files missing from the game folder or differing
  from the library copy (size always, sha256 in the manual check); a disabled
  mod's files still present.

Repair: the existing `syncWithIntent` for pak games, relinking for ZZZ / WW.
A cheap size-only pass also runs when the mods screen loads; game updates that
wipe `~mods` are the common case it catches.

**C. Mod library.** At import, Modlinq hashes the mod's files and stores
`path → bytes, sha256` per mod in `<appData>/library-hashes/<key>.json`, not
inside the mod folder (ZZZ/WW folders are linked into the game). Rename and
delete keep it in step. Modlinq writes into library mods itself: with
`persist_mod_settings` on (the default) `mod_manager_service` rewrites ZZZ/WW
`.ini` files. Every such write re-hashes the file it wrote, so only changes
Modlinq did not make show up. The check re-hashes and lists changed and missing
files. Existing libraries have no hashes; the first check records a baseline
and says so ("baseline recorded for N mods, nothing to compare yet"). Repair:
marketplace mods are re-downloaded through the in-place update (pak games
today, ZZZ / WW once `mod-tools` adds it; until then ZZZ / WW get accept or
delete); local mods can only be accepted as they are (re-hash) or deleted.

### 3. Silver Palace

- `GameType.silverPalace`, key `sp`, label `SP`, name "Silver Palace",
  GameBanana game 24145. Caps: characters, pak mods, no loader, no F10.
- Roster from the 20 GameBanana Skins subcategories (category 52707): Alf,
  Argos, Bentham, Captain Kaboom, Cinderella, Cordelia, Cynthia II, Feys,
  Firtho, Gratia, Grimm, Gucia, Hugin, Lorin, Morgane, Munin, Red Rose, Skink,
  Susan, Tinsley. Ids are lower snake case. Icons: each subcategory's
  `_sIconUrl` from `apiv11/Mod/Categories?_idCategoryRow=52707`, downloaded
  once and committed under `packs/sp/characters_sp/`. Aliases cover the
  obvious folder-name spellings ("kaboom", "redrose", "cynthia").
- Detection: Windows `C:\Program Files\SilverPalaceLauncherGlobal\Silver Palace`;
  Linux reuses NTE's list of Wine / Proton prefix roots but probes the fixed
  path `drive_c/Program Files/SilverPalaceLauncherGlobal/Silver Palace` in
  each prefix directly; NTE's scan only goes one folder below
  `Program Files`, and this install is two deep. Valid when
  `SilverPalace/Content/Paks/` and
  `SilverPalace/Binaries/Win64/SilverPalaceClient-Win64-Shipping.exe` exist.
  Manual picker otherwise. The maintainer's own install
  (`/mnt/games/Silver Palace/prefix/pfx/`) is outside every scanned root, so
  it goes through the picker; that is expected, not a bug.
- Mods: `*_P.pak` with matching `.ucas` / `.utoc` (plain `.pak` too), copied
  into `SilverPalace/Content/Paks/~mods/` (created on first enable), which two
  mod authors on GameBanana name as the install path. Same library and
  manager shape as Deadlock (`FileModManager`); disable removes only files
  Modlinq copied. Single mode honoured like the other pak games.
- Refused at import, with the reason shown: archives with `.dll`, `.asi` or
  `.exe` ("DLL mods are not supported for Silver Palace: the game ships
  AntiCheatExpert"), and archives with no pak ("not a pak mod"). Of the 10 mods
  on GameBanana today, 5 are pak mods.
- A one-time notice on the first enable: the game ships AntiCheatExpert,
  mods are at the user's own risk.

### 4. Settings

One screen, a left column and a page:

- **General**: language, theme (dark / light), update channel and check.
- **Games**: the pack list from the mockup: size, health bar (full = every
  file matches; during download it shows progress), Install / Remove / Repair /
  Cancel, and "Not installed" games below.
- **Maintenance**: Check files, diagnostics export and copy, log folder,
  Defender exclusions (Windows only), uninstall Modlinq.
- **One page per installed game**, built by the game module
  (`GameModule.buildSettingsPage`). Paths, auto-tag, hidden mods, plus the
  game's own tools: F10 for ZZZ, loader and bundled mods for NTE, gameinfo
  repair for Deadlock.

`settings_screen.dart` splits into `screens/settings/` (shell, general, games,
maintenance) and each game's page moves to `games/<game>/`. Shared rows (path
picker, hidden mods list) become small shared widgets.

### 5. Look (HUD)

Tokens in one `ThemeExtension`, dark values taken from the mockup:

| Token | Dark |
|-------|------|
| background | `#0f0f0d` |
| sidebar | `#0b0b09` |
| surface / raised | `#171612` / `#1d1c17` |
| border | `#3b3930` |
| text / muted | `#e9e3d1` / `#8a8574` (5.2:1 on background) |
| accent / accent edge | `#e8a33d` / `#8c5f1d` |
| warning | `#d9603b` |

- `dim` `#6f6b5e` from the mockup is 3.6:1 and must not carry text; raise it
  to at least 4.5:1 or use muted.
- Light variant: same structure, paper background, dark ink, accent darkened
  until text on it and it on paper both reach 4.5:1.
- Shape: one `ShapeBorder` that draws a 2 px outline with stepped corners.
  Radius zero everywhere.
- Fonts, bundled with their OFL licenses: Silkscreen for headings, short game
  codes, counters and state labels (never body text, never below 9 px); IBM
  Plex Sans for body; IBM Plex Mono for paths, ids and numbers.
- Buttons carry text labels. Primary = accent fill. Pressed = content shifts
  down 2 px, instantly. No transitions on hover; hover changes color only.
- Active-mod counter is a segmented bar (8bitcn XP bar). Pack health uses the
  same segments.
- Removed: gradient backgrounds and colored button shadows in `main.dart`,
  sky-blue `#0EA5E9` primary, purple Refresh button, glow effects.
- Keyboard: visible focus = accent pixel outline; every control reachable by
  Tab; Ctrl+F focuses search; Esc clears selection.

### 6. Mods screen

As in the mockup:

- **Search**: one field matching mod name, character display name and
  category, ignoring case, spaces and punctuation.
- **Filter row**: All / On / Off / Favorites / Updates / Unassigned, one at a
  time, combined with search and the selected character; counts follow the
  current search and character.
- **Presets** per game, stored in config as name → list of mod names. Save =
  current enabled set. Apply = disable what is not in the set, enable what is,
  through the normal enable path (symlink or copy), then F10 reload where the
  game has it. Mods that no longer exist are listed and skipped. In single
  mode, a preset with two mods for one character is refused with the names.
  Rename and delete in the dropdown.
- **Update badges**: marketplace installs already record GameBanana ids, and
  `MarketplaceInstaller.newerFiles` already finds files uploaded after the
  install. Checked when the mods screen opens, at most once per hour per game.
  Clicking the badge runs the in-place update. That exists only for pak games
  today (`findUpdates` is "pak games only", `replaceInLibrary` takes a
  `FileModManager`). New: in-place update for ZZZ / WW marketplace mods. The
  new archive is staged, the library folder's contents are swapped (same
  folder name, so the symlink into the game stays valid), and the keybind
  values from the old `.ini` files are written into the new ones with the
  existing ini parser. Library repair (integrity scope C) uses the same path.
  Adds about one day to `mod-tools`.
- **Bulk select**: tick box on each tile, Ctrl/Shift click; bar with Enable,
  Disable, Assign character, Delete (confirmation with count), Clear.
- **Conflict warning**: multi mode with two or more enabled mods on one
  character; pak games with two enabled mods using the same `_NN_P` priority
  number. Name and folder based only; the text says "may overwrite each
  other".

### 7. README

- Supported-games table gains Silver Palace and Deadlock (Deadlock is missing
  today).
- A matrix, rows = features (detection, install, enable/disable, marketplace,
  character icons, F10 reload, loader, presets, integrity check, pack
  install/remove), columns = games. Cells say "verified" (with platform),
  "untested", or "n/a" in words. New work starts as "untested"; only the
  maintainer marks something verified.
- Install section describes picking games and the offline `packs/` folder.

## Order and branches

One branch and worktree per part, each off `test` after the previous one
merged:

| # | Branch | Depends on | Estimate |
|---|--------|------------|----------|
| 1 | `silver-palace` | — | 1 day |
| 2 | `game-packs` (packs, removal, installer page, welcome step, migration) | 1 | 2–3 days |
| 3 | `settings-rework` | 2 | 1–1.5 days |
| 4 | `integrity-check` | 2 | 1.5 days |
| 5 | `hud-look` | 3 | 2 days |
| 6 | `mod-tools` (search, filters, presets, badges incl. ZZZ/WW in-place update, bulk, conflicts) | 5 | 3 days |
| 7 | README matrix | all | 0.5 day |

Silver Palace ships its icons as regular assets in step 1 and moves into its
pack in step 2 with the others.

## Left to the builder

- Exact widget structure, file names inside `screens/settings/`, test layout.
- The light palette values, within the contrast rule above.
- How the dev workflow puts packs next to a debug build (script or symlink).
- Alias lists for the Silver Palace roster beyond the obvious ones.
- Which runtime-written files to skip in the app-install check, found by
  looking at a fresh install after first start.
