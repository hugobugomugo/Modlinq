#!/usr/bin/env python3
"""Fetches the ZZZ agent portraits into assets/characters/.

The portraits the app draws are the game's own agent-select avatars, which
Enka serves as PNG alongside its ZZZ data dump. Prydwen and the wikis crop
them differently, so taking them from one place is what keeps the roster
looking like one set.

Run from mod_manager_flutter/:

    python3 scripts/fetch_zzz_icons.py

Only writes portraits that are missing, so a run after a patch picks up the
new agents and leaves everything else alone. Pass --force to refetch all of
them.

Enka names agents by their internal code name, which is not always the name
they ship under - Roxy is "Pryce", Phoenix is "Pheony". Anything the script
cannot match it prints at the end; add that id to ALIASES and run again.
"""

import argparse
import json
import re
import sys
import urllib.request
from pathlib import Path

AVATARS_URL = (
    "https://raw.githubusercontent.com/EnkaNetwork/API-docs/master/store/zzz/avatars.json"
)
ENKA = "https://enka.network"
OUT_DIR = Path("assets/characters")
ROSTER_FILE = Path("lib/utils/zzz_characters.dart")
# Enka answers 403 to urllib's default agent, same as the Deadlock API.
USER_AGENT = "modlinq-icon-fetch"

# Roster ids whose Enka code name is something else entirely.
ALIASES = {
    "phoenix": "pheony",
    "roxy": "pryce",
    "starlightbilly": "spbilly",
}


def squash(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", value.lower())


def roster_ids() -> list[str]:
    """The ids listed in zzzCharactersData, in roster order."""
    source = ROSTER_FILE.read_text(encoding="utf-8")
    block = source.split("zzzCharactersData = [", 1)[1].split("];", 1)[0]
    return re.findall(r"CharacterData\(id: '([^']+)'", block)


def get(url: str) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def portraits() -> dict[str, str]:
    """Agent-select portrait urls, by squashed Enka code name."""
    avatars = json.loads(get(AVATARS_URL))
    found = {}

    for avatar in avatars.values():
        name = avatar.get("Name", "")
        image = avatar.get("Image", "")
        if not name or not image:
            continue

        # "Avatar_Female_Size02_Claret" -> "claret", and the portrait sits
        # next to the card art under the same number.
        code = squash(name.rsplit("_", 1)[-1])
        found[code] = ENKA + image.replace("IconRole", "IconRoleSelect")

    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="refetch every portrait")
    args = parser.parse_args()

    if not ROSTER_FILE.exists():
        print(f"run me from mod_manager_flutter/ ({ROSTER_FILE} not found)")
        return 1

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    available = portraits()
    unmatched = []

    for character in roster_ids():
        target = OUT_DIR / f"{character}.png"
        if target.exists() and not args.force:
            continue

        url = available.get(squash(ALIASES.get(character, character)))
        if url is None:
            unmatched.append(character)
            continue

        target.write_bytes(get(url))
        print(f"{character}: {url}")

    if unmatched:
        print(f"\nno portrait found for: {', '.join(unmatched)}")
        print("add the Enka code name to ALIASES and run again")
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
