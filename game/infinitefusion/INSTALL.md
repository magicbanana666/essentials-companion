# Dual Screen Companion – Pokémon Infinite Fusion

Plugin: `DualScreenCompanion.rb` (export + cheats/editor in one file), plus the files in `game/shared`.
Kanto and Hoenn use the same files.
Tested against the Infinite Fusion 6.x source layout (Essentials v19 fork, plain `.rb` scripts).

## How Infinite Fusion loads scripts

`Data/Scripts.rxdata` is only a small loader (`load_scripts_from_folder("Data/Scripts")`). It:

1. evaluates the `.rb` **files** directly in `Data/Scripts/` (sorted by name) first, then
2. walks the **subfolders** in sorted (byte/ASCII) order, recursively: files of a folder first, then its subfolders.

`999_Main/999_Main.rb` starts the game loop as soon as it is evaluated, so anything sorted after
`999_Main` never loads. The game's classes (battle, PC, encounters, fusion helpers in
`052_InfiniteFusion`, transfer box in `053_PIF_Hoenn`, ...) are all in folders before it.

So the plugin must live in **its own folder** whose name sorts after `998_Experimental` and before
`999_Main`. Do **not** put it loose in `Data/Scripts/` (it would load before the game's classes).

## Install

1. In the game folder, create the folder:

   ```
   Data/Scripts/998_ZZ_DualScreen/
   ```

   (`998_ZZ_...` sorts after `998_Experimental` because `Z` > `E`, and before `999_Main`.)

2. Copy `game/infinitefusion/DualScreenCompanion.rb` and all files in `game/shared` into it:

   ```
   Data/Scripts/998_ZZ_DualScreen/DualScreenBattle.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenCompanion.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenField.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenItems.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenProgress.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenRebattle.rb
   Data/Scripts/998_ZZ_DualScreen/DualScreenTrack.rb
   ```

   Keep the names: the game loads them in this order. Leave a shared file out and the app hides
   what belongs to it.

3. Start the game (JoiPlay or PC). No changes to `Scripts.rxdata` are needed.
   On start the plugin creates `DualScreen/` in the game folder and writes `DualScreen/boot.txt`;
   `alive.txt` follows within a few seconds. Load a save and walk a step: `state.json`,
   `static.json` and `editor.json` appear.

4. Point the companion app at this game folder (it reads `DualScreen/*.json` as for Fire Ash).

Errors are never shown in-game; the first 20 are appended to `DualScreen/error.txt`.

## Files it writes (all inside `DualScreen/`)

| File | When |
|---|---|
| `boot.txt` | at script load (the game is starting) |
| `alive.txt` | every 2 s on every screen (not while walking) |
| `static.json` | after a save is loaded, and again when the encounter mode (normal / remix / randomized), the save or postgame state changes |
| `state.json` | when the game state changes, while standing still; also every battle turn |
| `editor.json` | once per session |
| `pc.json` | while the PC box screen is open (`{"open":false}` on close) |
| `perf.json` | every 2 s while standing still |
| `progress_index.json`, `progress.json` | region guide: once after all maps are read, then when something opens or closes |
| `dex.json` | once, then cached |
| `hunt.json`, `nuzlocke.json` | after wild battles, catches, gifts and deaths |
| `field.json` | settings of the field tools, wild alerts |
| `progress_cache.dat`, `track.dat` | the plugins' own cache and memory |
| `cmd_result.json` | after commands from `cmd.json` ran |
| `error.txt` | only on errors |

On start it deletes the previous session's `state.json`, `cmd.json`, `cmd_result.json`, `perf.json`
and `pc.json`.

## Update the game

An Infinite Fusion update may replace `Data/Scripts/`. Check afterwards that
the files in `Data/Scripts/998_ZZ_DualScreen/` are still there and copy them in again if not.

## Uninstall / undo

1. Delete the folder `Data/Scripts/998_ZZ_DualScreen/`.
2. Optionally delete `DualScreen/` from the game folder.

Nothing else in the game is changed. The plugin does not write to save files by itself; only cheats
you send from the app change the loaded game, and they are kept only if you save in-game. One
exception: the "Game speed" cheat above 1x switches the in-game option *Speed-up type* to *Toggle*
(that option is saved with the game options); set it back in the Options menu if you prefer *Hold*.
