<div align="center">

# Modlinq

**One mod manager for Zenless Zone Zero, Wuthering Waves, Neverness to Everness, Deadlock, Silver Palace and Arknights: Endfield.**
**Your imported originals are never touched.**

[![Discord](https://img.shields.io/badge/Discord-Join%20the%20server-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/6qhjDDkANC)
[![Download](https://img.shields.io/github/v/release/hugobugomugo/Modlinq?style=for-the-badge&label=Download&color=E8A33D)](https://github.com/hugobugomugo/Modlinq/releases/latest)

![Platform](https://img.shields.io/badge/platform-Linux%20%7C%20Windows-lightgrey)
![Flutter](https://img.shields.io/badge/Flutter-3.44.8-02569B?logo=flutter&logoColor=white)
[![License](https://img.shields.io/github/license/hugobugomugo/Modlinq)](LICENSE)
[![Downloads](https://img.shields.io/github/downloads/hugobugomugo/Modlinq/total)](https://github.com/hugobugomugo/Modlinq/releases)

</div>

> [!TIP]
> Modlinq updates itself. When a new release lands you get a prompt inside the app, it verifies the download against its sha256, swaps the install and restarts. No manual re-download.

## Supported games

| Game | Loader | Install detection |
|------|--------|-------------------|
| Zenless Zone Zero | 3DMigoto / XXMI | mods folder found automatically, or manual path |
| Wuthering Waves | 3DMigoto / XXMI | mods folder found automatically, or manual path |
| Arknights: Endfield | 3DMigoto / XXMI (EFMI) | mods folder found automatically, or manual path |
| Neverness to Everness | native | automatic (Steam, Wine and Proton prefixes) |
| Deadlock | native | automatic, or manual path |
| Silver Palace | Everlight, installed from its settings page | automatic, or manual path |

Silver Palace ignores pak mods since game patch 1.0.1.9 (December 2026) unless Everlight is in the game folder. Settings, Silver Palace installs, repairs and removes it. It is downloaded from [Aurora](https://github.com/Daturaxoxo/Aurora) and checked against a known sha256 first, and only offered for game versions it is known to work with. On Linux the game also needs the Steam launch option shown there.

> [!WARNING]
> Everlight injects code into Silver Palace. AntiCheatExpert can detect it and ban your account.

## What works where

| ✅ | 🧪 | ➖ |
|:---:|:---:|:---:|
| **Works**: used with the real game | **Not confirmed yet**: built, passes automated tests | **Not needed** or not there |

| | Zenless Zone Zero | Wuthering Waves | Arknights: Endfield | Neverness to Everness | Deadlock | Silver Palace |
|:---|:---:|:---:|:---:|:---:|:---:|:---:|
| Find the game | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |
| Install mods | 🧪 | 🧪 | ✅ | ✅ | 🧪 | ✅ |
| Switch mods on and off | ✅ | 🧪 | ✅ | ✅ | 🧪 | 🧪 <sup>1</sup> |
| Marketplace | 🧪 | 🧪 | ✅ | ✅ | 🧪 | 🧪 |
| Character icons | 🧪 | ➖ <sup>2</sup> | 🧪 | ✅ | 🧪 | 🧪 |
| Mod loader | ➖ <sup>3</sup> | ➖ <sup>3</sup> | ✅ <sup>4</sup> | ✅ | 🧪 | ✅ <sup>1</sup> |
| F10 reload | ✅ | ➖ | ➖ | ➖ | ➖ | ➖ |
| Profiles | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |
| Filters, bulk actions, conflict warnings | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |
| Update mods in place | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |
| Check and repair files | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |
| Add and remove the game | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 | 🧪 |

<sup>1</sup> needs Everlight, see above<br>
<sup>2</sup> no icons yet<br>
<sup>3</sup> brought by XXMI, not by Modlinq<br>
<sup>4</sup> with EFMI

> [!NOTE]
> The table is about Linux. On Windows everything builds, but nothing there is confirmed yet.

## One module per game

Modlinq is built from game modules. Each game brings two parts, and you only download the games you pick:

| Part | What it is | Where |
|:---|:---|:---|
| **Module** | tells the app the game's name, folders, GameBanana page and what it can do | `mod_manager_flutter/lib/games/` |
| **Pack** | a zip with character icons and loader files, fetched when you add the game | `mod_manager_flutter/packs/` |

Mod grid, marketplace, updates, profiles, tags and file check come from the app and work for every module.

**Want your game in Modlinq?** [Add an XXMI game, step by step](docs/adding-an-xxmi-game.md) walks through it with Genshin Impact as the example. Modules are compiled in, so a new game needs a build or a pull request. Dropping a file into a folder is not enough.

## Screenshots

![Mod grid with character filter](docs/screenshots/mods-grid.png)

Mods grouped by character, enabled and disabled with a click. The rail on the left switches games; each game keeps its own roster, paths and settings.

## Community

Questions, mod help, bug reports and release pings: [discord.gg/6qhjDDkANC](https://discord.gg/6qhjDDkANC)

## Features

- Enable and disable mods with a click: symlinks for 3DMigoto games, copies into the game folder for the others
- Profiles: save which mods are on and switch between sets, with a note when a mod of the set is gone
- Marketplace: search and install mods from GameBanana, and show only one character or only what was uploaded in the last days, months or years; downloads wait in a queue where each one can be removed or cancelled
- Updates in place for all six games: a badge on the cover installs the newer upload, and the mod keeps its name, cover, character and saved settings
- Search over mod and character names, filters for on, off, favorites, updates and no character
- Bulk actions: select with Ctrl or Shift, then enable, disable, assign or delete all of them at once
- Warning when two enabled mods may overwrite each other
- Check files: finds changed, missing and leftover files of Modlinq, of installed mods and in your mod library, and repairs them
- Mods are tagged with their character automatically: by their GameBanana category, else by their files and name
- `Misc` bucket for manual grouping and `Unknown` bucket for unmatched mods
- Import by drag and drop, path paste (Ctrl+V), file picker, or `.zip` / `.rar` / `.7z` archive
- Single mode (one mod per character) or multi mode (many)
- NTE: automatic install discovery, dedicated mod library and installer
- ZZZ: F10 auto-reload sent to the game on mod change
- Per-game settings, dark and light theme

## Install

Download the release build for your platform from [Releases](https://github.com/hugobugomugo/Modlinq/releases).

Pick your games on the first start, or in the Windows installer. Only the games you pick are downloaded, each as its own pack, and you can add or remove games later under Settings, Games. Removing a game takes back what Modlinq put into the game folder; your mods are kept unless you say otherwise.

No internet on that machine? Put the `modlinq-<version>-pack-<game>.zip` files and `SHA256SUMS.txt` from the same release into a folder named `packs` next to the Modlinq program. It installs from there and never goes online for them.

Linux runtime dependencies: `gtk3`, `glib2`, `libx11`.

Optional, for ZZZ F10 auto-reload:

- Wayland: `ydotool`, `wmctrl`, `xdotool`, user in the `input` group, `ydotool.service` enabled
- X11: `xdotool`, `wmctrl`

## Build from source

Requires Flutter 3.44.8.

```bash
git clone https://github.com/hugobugomugo/Modlinq.git
cd Modlinq/mod_manager_flutter
flutter pub get
flutter build linux --release      # or: flutter build windows --release
```

Linux binary: `build/linux/x64/release/bundle/modlinq`

Run the test suite and the analyzer before opening a pull request:

```bash
flutter analyze
flutter test
```

## Data locations

| Platform | Path |
|----------|------|
| Linux | `~/.local/share/modlinq/` |
| Windows | `%APPDATA%\modlinq\` |

Holds `config.json`, cached mod images, game packs and the mod libraries.

## Credits

Fork of [NotionMe/Mod-manager](https://github.com/NotionMe/Mod-manager).

## License

MIT
