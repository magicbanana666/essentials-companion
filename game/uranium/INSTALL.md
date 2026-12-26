# Dual Screen Companion for Pokémon Uranium 1.4.x

`DualScreenCompanion.rb` is the Uranium port of the Fire Ash plugins
(`game/fireash/DualScreenExport.rb` + `game/fireash/DualScreenCheats.rb`) in one file.
`DualScreenBattle.rb` and `DualScreenField.rb` are Uranium's own versions of the ones in
`game/shared`; Progress, Track, Rebattle and Items come from `game/shared`. The installer puts
them all in one script section, in the right order. Together they write the same files into `DualScreen/` in the game folder (`state.json`, `static.json`,
`editor.json`, `pc.json`, `perf.json`, `alive.txt`, `boot.txt`, `cmd_result.json`)
and reads `DualScreen/cmd.json`. `state.json` and `static.json` also hold
`"game_id": "uranium"`, `"game": "Pokémon Uranium"` and `"features"` (`editor.json` only `game_id`).

## Why the archive has to go

Uranium ships all of `Data/` (scripts, maps, dexdata, encounters...) only inside
`Uranium.rgssad`. The game folder has no loose `Data/` at all, so JoiPlay reads
everything from the archive.

mkxp mounts `<exe name>.rgssad` *before* the game folder (`sharedstate.cpp`:
`fileSystem.addPath(archPath)` and then `fileSystem.addPath(".")`, both appended with
`PHYSFS_mount(path, 0, 1)`), so a file inside the archive **shadows** a loose file
with the same path. If you only drop a patched `Data/Scripts.rxdata` next to the
archive, the game still loads the original scripts from the archive.

So the installer:

1. unpacks the archive into loose files,
2. patches the loose `Data/Scripts.rxdata`,
3. **moves `Uranium.rgssad` out of the game root** to `_companion_backup/<time>/Uranium.rgssad.bak`.

The archive holds only `Data/` (328 files), and all of it is unpacked, so the game
does not need the archive any more. JoiPlay's RGSS player is a closed mkxp fork.
I checked the archive order in upstream mkxp, not in JoiPlay itself. Removing the
archive makes the result the same either way.

## Install (on a PC)

Requirements: Python 3 with `rubymarshal` (`pip install rubymarshal`).

1. Copy the Uranium game folder from the device to the PC (or work on a copy you
   already have). It must contain `Uranium.rgssad` and `Uranium.ini`.
2. Run from the repo root:

   ```
   python tools/uranium_install.py "D:/Games/Pokemon Uranium"
   ```

   Options:
   - `--extracted DIR` uses an already extracted archive folder (the one that contains
     `Data/`) and does not decrypt the archive again.
   - `--dry-run` only shows where the section would go.
   - `--plugin FILE` uses another plugin file.

   The script prints `verified: 262 scripts, 'DualScreenCompanion' before Main, 328 archive files on disk, no archive in root`.
3. Copy the folder back to the device so that it replaces the old one. These items
   must end up on the device:
   - the new `Data/` folder (all 328 files),
   - **no** `Uranium.rgssad` in the game root (delete it on the device if it is still there).

   `_companion_backup/` can stay on the PC.
4. Start Uranium in JoiPlay once. `DualScreen/boot.txt` and then `DualScreen/alive.txt`
   should appear in the game folder. After you load a save and walk a few steps,
   `state.json`, `static.json` and `editor.json` appear too.

### Updating the plugin later

Run the same command again. The archive is already gone, so the script replaces the
`DualScreenCompanion` section in the loose `Data/Scripts.rxdata` (a backup is made
first). Then copy only `Data/Scripts.rxdata` to the device.

### Uninstall

Put `_companion_backup/<first time>/Uranium.rgssad.bak` back as `Uranium.rgssad` and
delete the loose `Data/` folder. You can also keep `Data/` and put back
`_companion_backup/<time>/Data/Scripts.original.rxdata` as `Data/Scripts.rxdata`.

## Features

`route`, `map`, `team`, `bag`, `battle`, `battleinfo`, `pc`, `cheats`, `field`, `editor`,
`progress`, `dex`, `nuzlocke`, `hunt`, `badges`. There is no walkthrough or widescreen mode for
Uranium. Its own Nuzlocke mode is separate from the app's tracker.

| Command (`op`)   | Uranium |
|------------------|---------|
| `money`, `heal`, `rare_candy_all`, `item` (also negative qty), `repel`, `noclip` | yes |
| `pkmn_add`, `pkmn_edit` (species, level, nature, ability, item, shiny, happiness, name, gender, IV, EV, moves, heal) | yes |
| `next_encounter` (species + shiny) | yes |
| `sort_boxes` | yes, but only on the overworld, not while a PC box is open |
| `speed` | yes, 1x to 5x. Not on the title or online screens. |
| `use_evo_item` | yes |

Commands only run from `Scene_Map#update` (the overworld), not in battles, menus or
online screens. The exception is `battle_use` (items and balls, from `game/shared/DualScreenItems.rb`). Turn walk-through-walls off before saving.

## Notes for the app

- Uranium's town map pictures are **512×384** (32×24 squares of 16 px). Fire Ash uses
  480×320 (30×20). `static.json` has `cols`/`rows` (32/24) at the top level, and
  each region has `w`, `h`, `cols` and `rows`. The map view currently hardcodes
  `cols = 480 / square` and `rows = 320 / square`, so it has to read those fields.
  Without that change, the squares and the player head are drawn in the wrong place.
- Type ids are the PBTypes constant names, including `NUCLEAR` (and `QMARKS`).
- Species, item, move, nature and ability ids are the constant names, for example
  `ORCHYNX`, `RARECANDY` or `ADAMANT`. Editor species ids have no form suffix: only
  base species are listed.
- Encounter type keys are `Land`, `LandMorning`, `LandDay`, `LandNight`, `Cave`,
  `Water`, `RockSmash`, `OldRod`, `GoodRod`, `SuperRod`, `HeadbuttLow`,
  `HeadbuttHigh` and `BugContest`.
