# Marked For Death (Forever)

Source code for Marked For Death, a raid addon for World of Warcraft: Forever.

Raid crowd control and kill order the same every night: raid icons belong to seats, and mob
rules name a job. It also covers a raid check (buffs, consumables, gear), death recaps,
loot tables, rolls, loot council and loot history, and turns on the combat log in raids.

Download it from CurseForge. The download is one addon: ICKit, the shared library it is
built on, is packed inside it.

## Folders

- `MarkedForDeath/`: the addon.
- `ICKit/`: the shared library. The release copies its libraries into
  `MarkedForDeath/Libs/ICKit`, so players install only Marked For Death. A separate ICKit,
  if installed, loads first and the packed copy steps aside.
- `build/`: builds the release zip (`python3 build/package.py`) and uploads it to CurseForge.
  A `v<version>` tag runs `.github/workflows/release.yml`, which does both and attaches the
  zip to a GitHub release. `CHANGELOG.md` holds each release's notes.

Type `/mfd` in game for the commands and `/mfd selftest` to check the install.

## Licence

All rights reserved. See [LICENSE](LICENSE).
