# Silver Palace: Everlight loader

## Why

Since game patch 1.0.1.9 (December 2026), Silver Palace no longer loads pak mods from
`Content/Paks/~mods`. Every working mod loader since then injects code into the game:
Aurora's Everlight, Silverium, and Silver Palace Bureau (which uses Everlight). On
2026-12-21 the user's install went from 1.0.1.8 to 1.0.1.16 and his mods stopped loading.

He wants his Silver Palace mods back through Modlinq. He knows the game ships
AntiCheatExpert and accepted the ban risk for himself. Modlinq has refused injected code
for Silver Palace until now; this design lifts that for exactly one loader, behind an
explicit opt-in.

## Goals

- Install, check, repair and remove Everlight from the Silver Palace settings page, in the
  same way the NTE page handles the NTE loader.
- Enabled Silver Palace mods land where Everlight mounts them.
- Show whether Everlight actually loaded on the last game start.
- Never run a byte Modlinq has not verified against a pinned hash.

## Non-goals

- Starting the game from Modlinq. the user keeps starting Silver Palace from Steam, where it
  is a non-Steam shortcut running DW-Proton 11.0-19.
- Editing Steam's `shortcuts.vdf` or launch options.
- Silverium, `.asi` or `.lua` mods, or Everlight's third-party module support. Native code
  in mods stays refused, exactly as today.
- Following Aurora's latest commit automatically.

## Anti-goals

- The loader is installed without the user having read the ban-risk warning.
- Unverified binaries end up in the game folder: a wrong hash, a partial download, or the
  wrong commit.
- The loader stays half-installed after a failure, so the game starts with a wrapper DLL
  and no Everlight behind it.
- "Remove game changes" leaves loader files or mod copies behind.

## Constraints

- **Aurora license** ("AURORA APPLICATION LICENSE" v1.2): non-commercial use only, and
  copies may only be redistributed unmodified, with the license. Modlinq therefore does
  not ship Everlight. It downloads the files at runtime from the Aurora repository, from
  a pinned commit:
  `https://raw.githubusercontent.com/Daturaxoxo/Aurora/<commit>/Bin/sp/<file>`.
  The settings section credits Aurora and links to it.
- **Files Bureau deploys** (reference implementation, MIT, `MurasakiYou/silver-palace-bureau`,
  `app/src/main/mod-session.js` and `native-mods.js`). The folder is relative to the
  directory holding `SilverPalaceClient-Win64-Shipping.exe` (`SilverPalace/Binaries/Win64`):
  - `Everlight/Everlight.asi`
  - `Everlight/Configuration/Everlight.cfg`, written by the tool:
    `[security] root_loading = true, lua_scripting = false, third_party_modules = false`
  - `Everlight/Configuration/Everlight.sig`, downloaded, then `Folder = <mod folder>` set
    in it
  - the wrapper `dbghelp.dll`, placed both in `Win64` and in the game root (the
    `Silver Palace` folder)
  - mods go in `SilverPalace/Content/Paks/<Folder>/`
  - after a game exit, Bureau also deletes `Win64/CHKSUM`. The builder must find out why
    before copying that.
- **Pins:** one Aurora commit, a sha256 for each downloaded file, and the sha256 values of
  the game exe that commit supports. All of these are constants in the code. Bureau's pin
  (`bbd64e42…`) covers game 1.0.1.11 only. Aurora v2.4.0 (2026-12-20) says it "Updated
  engine CREFs for the latest Silver Palace version". The builder has to find the commit
  that matches 1.0.1.16 and hash its files.
- **Proton:** a wrapper DLL in the game folder may need
  `WINEDLLOVERRIDES="dbghelp=n,b" %command%` in the Steam launch options. The NTE loader's
  `version.dll` works on the user's machine without an override; whether `dbghelp` does is
  unknown. Modlinq cannot set launch options, so it shows that exact line with a copy
  button.
- **Code rules:** everything follows the house rules in `~/.claude/CLAUDE.md`, and every
  download follows the existing pack downloader's rules (abort, size cap, verify before
  rename).

## Approaches considered

1. **Installed for good, like the NTE loader. Chosen by the user.** The settings section has
   Install, Repair and Remove. Mods always go to the Everlight folder, and the user starts the
   game from Steam as before. The cost: a launcher update can delete the loader, which
   Modlinq then reports as "missing, repair".
2. **Per session, like Bureau.** A Play button puts the loader and mods in place, starts
   `steam://rungameid/…`, waits for the game to exit, and cleans up. The game folder is
   stock between sessions. Rejected: mods would only work when started through Modlinq,
   it needs process watching, and a Modlinq crash leaves files behind.
3. **Hand off to the Aurora app.** No code in Modlinq at all. Rejected: the user wants it
   inside Modlinq.

## Design

### Loader (new: `lib/games/silver_palace/everlight_installer.dart`)

- **Status** per item: wrapper in root, wrapper in Win64, `.asi`, `.cfg`, `.sig`, each
  either present or missing. On top of that:
  - the exe hash: known or unknown;
  - `Everlight.log`: when it was last written.
- **Install:**
  1. The user confirms the ban-risk dialog.
  2. Download every file into a temp folder next to the game, with the existing
     abort and size cap.
  3. Check each sha256 against its pin.
  4. Write the `.cfg` and set `Folder` in the `.sig`.
  5. Move the files into place. If any step fails, remove whatever was placed, so the
     loader is all or nothing.
- **Remove:** deletes exactly the files above plus the empty `Everlight` folders. It
  touches nothing else in `Win64`.
- **Repair:** install again over whatever is present.
- **Unknown game exe hash:**
  - Install is refused with "Silver Palace <version> is newer than the loader Modlinq
    knows. Update Modlinq." The version is read from `Saved/Version/Version.txt`.
  - An existing install shows a red warning and a Remove button.
  - This is my call, the safety-first one. Everlight on a game build it was not made for
    is the likeliest way to get detected.

### Mod folder

- `SilverPalaceInstall.pakModsPath` becomes `Content/Paks/ModlinqMods`; that is also the
  `Folder` value written into the `.sig`.
- **One-time migration:** on first load after the update, move Modlinq's copies from
  `~mods/<category>/<mod>` to `ModlinqMods/<category>/<mod>`, then remove the empty
  folders. A file the user put in `~mods` that Modlinq does not track stays where it is.
  The migration runs only when every move can succeed, otherwise it logs and leaves
  `~mods` as it is.
- `removeGameChanges` removes the loader, `ModlinqMods`, and any Modlinq copies still in
  `~mods`.

### Settings section (new: `everlight_section.dart` on the SP settings page)

- **Status line:** `Not installed`, `Installed`, `Installed, missing files`, or
  `Game version not supported`.
- **Buttons:** Install, Repair, Remove.
- **Launch option** to copy: `WINEDLLOVERRIDES="dbghelp=n,b" %command%`, with one line on
  where it goes in Steam.
- **Last load:** "Everlight last loaded: <time>" from the `Everlight.log` modification
  time, or "Never loaded yet". If it was never loaded, point to the launch option.
- **Credit line:** "Everlight by Daturaxoxo (Aurora), used under the Aurora Application
  License", with a link.

### Notices

- **Loader notice** (`loaderNoticeText`, new in `d6c9b0a`): update the text. Pak mods need
  Everlight since 1.0.1.9; Modlinq can install it from Settings → Silver Palace, at the
  user's own ban risk.
- **Install confirmation:** separate from the pak anti-cheat notice, and it asks again on
  every install: "Everlight injects code into Silver Palace. AntiCheatExpert can detect
  it and ban your account."

## Calls made after the builder check (my calls, check them)

- **Network:** the builder may read the Aurora repository on GitHub, read-only, to find
  the pin and hash its files.
- **No commit fits 1.0.1.16:** build everything anyway, with an empty pin map. Install
  is then refused everywhere. The branch is not merged into `test` until a pin for
  the user's game build exists. No skeleton gets released.
- **Pins are a map:** game exe sha256 → { Aurora commit, sha256 for each file }. A hotfix
  that changes the exe needs a new entry in a Modlinq update. Until then install is
  refused and an existing install shows the red warning.
- **Download:** the existing `file_download.dart` (abort, stall timeout) plus a small
  wrapper: size cap per file (8 MB), write to a temp file, check sha256, then rename. No
  file goes into the game folder before every file has passed its check.
- **Migration:** marked done with a config key `sp_mods_folder_migrated`. It is skipped
  while the game is running (the existing process check), and nothing is moved unless
  every move was checked to be possible first.
- **Last load:** show only the `Everlight.log` time. The "older than last game start"
  hint is dropped, because Modlinq does not know when the game started.
- **Reuse:** if the NTE installer has a place-and-roll-back pattern, extract it into a
  small shared helper rather than copying it.

## Left to the builder

- Find the Aurora commit that supports 1.0.1.16, its file hashes, and the exe hash of
  1.0.1.16 from the user's install:
  `/mnt/games/Silver Palace/prefix/pfx/drive_c/Program Files/SilverPalaceLauncherGlobal/Silver Palace/SilverPalace/Binaries/Win64/SilverPalaceClient-Win64-Shipping.exe`.
- Check whether Everlight needs anything besides the files above, such as
  `Bin/sp/Plugins/ipc.asi`, `EverlightEngineLib-x64.asi`, or a connection to the Aurora
  app. If it does, stop and come back.
- Find out what `CHKSUM` is and whether Modlinq has to touch it.
- In-game check: done by the user, never by the builder. The builder never starts Silver
  Palace.

## Builder findings

Research on 2026-12-21, read-only. Aurora at `3dbffc4f8ff607b517f7c6571aceff3d9b2a672a`
(newest `Bin/sp` commit), Bureau at `ee41e1a9f19372fbed9f09f012293aa6bff012a0`.

- **Local build** (`Saved/Version/Version.txt`: `1.0.1.16`, no newline):
  - `SilverPalaceClient-Win64-Shipping.exe`:
    `a100d60c3fd46452060778bcb6931c290382a3a83080717ee4e717eebcda0b45`
  - `SilverPalaceClient-Win64-ShippingBase.dll`:
    `e653a4c3847d6e999549267ececaa9cdae10d0c7c74245ca7f029b8c2fa3b0f1`
  - The exe hash is the same value Bureau pins as `// 1.0.1.11`
    (`SEED_TRUSTED_EXE_SHA256` in `mod-session.js`). The exe alone cannot tell 1.0.1.11
    from 1.0.1.16, which is why a pin also carries the base DLL hash.
- **Commit: no commit proven.** `everlightPins` is `{}`.
  - Neither hash nor the string `1.0.1.16` appears in any text file of the eight `Bin/sp`
    commits (`3dbffc4`, `fb7195b`, `73f0813`, `bbd64e4`, `2723a4b`, `d024652`, `37ecb97`,
    `3a8c795`).
  - No release (latest `v2.4.0`) or commit message names 1.0.1.16.
  - Bureau's pin (`bbd64e4…`) names 1.0.1.11, not 1.0.1.16, though with the user's exe hash.
  - The three pinned files are byte-identical at `bbd64e4`, `73f0813`, `fb7195b` and
    `3dbffc4` (same git blob ids). Aurora's "updated engine CREFs" in `fb7195b` changed
    only files Modlinq does not download (`EverlightEngineLib-x64.asi` new, `Plugins/ipc.asi`).
- **File hashes** (the same at all four commits above, and equal to Bureau's pin):
  - `Bin/sp/Wrappers/dbghelp.dll`: `e89d0b88b085df15967a4ba4fb8c870b9b200901b3c9e697eb1d486e2cbae333`
  - `Bin/sp/Everlight.asi`: `334263494b4794cc7af6dbc7fc93df325dc75361e9925a21d9bb71b949ba2f1d`
  - `Bin/sp/Configurations/Everlight.sig`: `3463785fb9ee0fc5c4901686613e33fd5c49deee9fd978691bfe6180b548d73a`
  - The repo paths are the ones in the plan.
- **Dependencies: none beyond the three files and the written `.cfg`.**
  - Aurora's own SP definition (`crates/shared/src/classes/games/sp.rs`) marks
    `Everlight.asi` and `Everlight.cfg` required, `EverlightEngineLib-x64.asi` and
    `Plugins/ipc.asi` optional.
  - `strings`/`strings -el` on `Everlight.asi` and `dbghelp.dll`: no `\\.\pipe\`, `ipc`,
    `127.0.0.1`, `http`, `localhost` or `Addons`. `Plugins` and `Modules` are folders
    Everlight loads extra `.asi` from, skipped while `third_party_modules = false`.
    `EverlightEngineLib-x64.asi` is loaded as an optional plugin after the renderer starts.
  - Bureau runs with exactly wrapper, `.asi`, `.cfg` and `.sig`.
- **`.sig` edit rule:** plain-text INI, LF line endings, no newline at the end of the file,
  not signed. Aurora's app writes the same bytes from `production/engine/SP/everlight.sig`.
  Line 3 of the `[Everlight]` section is `Folder = AuroraMods`; it is the only `Folder`
  line. Replace that line's value and keep every other byte, like Bureau's `bureauSig()`.
  With `ModlinqMods` the result hashes to
  `2060dd8f0a19f2db131c09c28c885723219e359ac4b6a80737fb153ec505afcf`. `Debug  = true` is
  already set upstream (Bureau forces it). All three targets patch only
  `SilverPalaceClient-Win64-Shipping.exe` by byte pattern.
- **Subfolders: allowed.** Bureau copies mods flat, so it does not answer this. Aurora,
  with the same Everlight and `Folder = AuroraMods`, files every SP mod as
  `AuroraMods/<mod>/…` or `AuroraMods/AU GRP - <group>/<mod>/…` and ignores loose files in
  `AuroraMods/` (`scan_mods` in `crates/main/src/classes/pages/modmanager.rs`). Everlight
  has no Aurora group naming in it. Modlinq's `ModlinqMods/<category>/<mod>/` is the same
  depth. Not run in game; the user's in-game check confirms it.
- **Log path: `Win64/Everlight.log`.** Disassembly of both `Everlight.asi` and the wrapper:
  the log is `parent(GetModuleFileNameW(NULL))/Everlight.log`, the folder of the host exe.
  Bureau looks in `Win64/Everlight/Everlight.log` first, then `Win64/Everlight.log`; only
  the second matches the binaries. If the root `SilverPalaceClient.exe` loads the root
  wrapper, a `root/Everlight.log` may appear too.
- **`CHKSUM`:** a marker from NTE's `Bin/nte/Plugins/chksum.asi` ("chksum -- game build
  guard", writes `CHKSUM` on a ResVersion mismatch). Aurora's CHKSUM watcher is shared by
  both games. The SP payload has no `chksum.asi`, and neither `Everlight.asi` nor the SP
  wrapper contains `CHKSUM`. Bureau removes it while the game runs and shows a
  checksum-mismatch notice; its exit-time delete existed only in 1.2.0 (`f23e660`) and
  was dropped in `ce53d50`. Nothing requires removing it between game starts, and the user's
  `Win64` has none. **Decision:** Modlinq never touches `CHKSUM`, because Everlight does not
  create it, so it stays off Remove's list.
- **No stop condition holds.**

- **Pin added by the user (2026-12-21):** the user chose to pin `bbd64e4` for exe `a100d60c…` despite the missing 1.0.1.16 proof. Bureau labels that exe 1.0.1.11. Nobody upstream pins the base DLL. The in-game check is his.
