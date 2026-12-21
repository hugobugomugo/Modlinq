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
