# Essentials Companion

A second-screen companion for **Pokémon Essentials fan games** running in **JoiPlay** on Android dual-screen handhelds such as the **AYN Thor**. The game runs on the top screen; the companion lives on the bottom screen and updates live while you play.

Supported games:

| Game | Engine | Tabs |
|---|---|---|
| **Pokémon Fire Ash** 3.7 | Essentials v19.1 | everything below, plus a 16:9 widescreen mode for the game |
| **Pokémon Infinite Fusion** 6.x | Essentials v19 fork | Battle, Route, Map, Team, Bag, PC, Cheats, PokeEditor, Region guide, Badges, Dex, Nuzlocke, Shiny hunt (fusions shown with head + body) |
| **Pokémon Uranium** 1.4.x | Essentials v16/17 | Battle, Route, Map, Team, Bag, PC, Cheats, PokeEditor, Region guide, Badges, Dex, Nuzlocke, Shiny hunt (incl. the Nuclear type) |

**One app for all of them.** Each game gets a small in-game plugin. The plugin tells the app which game is running and what it supports; the app switches to that game's folder by itself and only shows the tabs that game has (the walkthrough and widescreen are Fire Ash only). Open the app outside a game and it shows the game you played last. You can still pin a folder by hand in ⚙ Settings.

> Fan project. Not affiliated with Nintendo, Game Freak, The Pokémon Company or the teams behind these games.
> **No game files are included** - you need your own copy of each game.

This project started as Fire Ash Companion; its history is included here.

## Features

**Companion app (bottom screen)**

| Tab | What it shows |
|---|---|
| Home | The start screen: your party (HP, status, held item; tap for details), a trainer card (badges, money, Pokédex, play time) and up to 8 shortcuts you pick yourself (Edit) – heal, repel, game speed, any tab, … Shows the Repel steps left while one is active. Other tabs are under **▦** (more). |
| ⚔ Battle | Appears automatically during battles: opponent types, weaknesses/resistances/immunities, and how effective each of your moves is (2×, 4×, ½×, no effect). Fire Ash adds two tabs: **Suggestions** (a coach line, damage per move as a % of the foe's HP with OHKO/2HKO labels and a BEST tag, who moves first, the foe's strongest move against you, catch chance per Poké Ball in wild battles) and **Info** (ability, held item, nature, stat stages, EV yield, IVs on request, weather/terrain/screens, the trainer's remaining team). Damage comes from the game's own damage calculation, read-only. |
| Route | Wild Pokémon on your current route per method (grass, surfing, rods, …) with levels and encounter rates, the table that is active *now* (day/night), and caught/seen markers. Inside buildings it shows the surrounding area. Unseen Pokémon are shown as silhouettes (spoiler toggle in settings). |
| Map | The region map with your position. Tap any square to see which Pokémon live there. |
| Team | Party with HP, status and held items. Tap a Pokémon for moves (type, power, accuracy, PP), ability, nature, stats and EXP. |
| Bag | All items per pocket. Tap one to use it, give it or teach it. In battle it opens on the items you can use right now. |
| Badges | Your badge case plus 8 badge slots per region, and the gym leaders / Elite Four from the walkthrough with their teams. |
| Guide · Region guide | Per region: what you can still do in the place you are standing (trainers with their teams, item balls, hidden items, gifts, legendaries/static encounters, move tutors – with an arrow and step count on the current map), then every other place in the region with what is still open, what you haven't found yet and how much opens later in the story. Read live from the game's own event pages and switches, so it is always right for *your* save. When story progress opens something new in a place you have already been (e.g. Mewtwo in Viridian, a new gift in Pallet Town), you get a **"go back there"** alert, a dot on the Guide tab and a link to the matching walkthrough chapter. |
| Guide · Missed important | TMs, key items, mega stones, rare items and gift / static Pokémon you can still get in places you have already been to, also the prizes of gym leaders. What the story has made impossible is listed separately. |
| Guide · Walkthrough | The walkthrough shipped with the game (`Helpful Notes`), jumps to your current location. Trainer teams, wild Pokémon and shops are rendered as cards with icons; items in the text get their icon and Pokémon show whether you caught them. Chapter progress ("mark done"), index per region, search, text size, and the other notes (routes, locations, evolutions, …). |
| Dex | The Pokédex: all Pokémon with caught/seen/not-seen and type filters, name/number search and counts. An entry shows types, category and Pokédex text, base stats, abilities with descriptions, the whole evolution family with how each step works, level-up / TM & tutor / egg moves and where to catch it (every map, method, levels and rate, with a link to the Map). Unseen Pokémon stay a silhouette unless spoilers are on. Tap a Pokémon anywhere in the app (Route, Map, Team, Battle, PC, guides) to open its entry; BACK returns to where you were. |
| Dex · Nuzlocke | Switch on *Nuzlocke mode* in Settings: per area (town map square) the first wild encounter counts, gifts count as the area's catch, a Pokémon that faints is dead for good. Shows whether the area you're in is FREE or USED, your living team, the graveyard and every area's result. Dupes clause and shiny clause can be switched on/off, and an area can be given back. Kept per save by the plugin (`nuzlocke.json`); the save file is never changed. |
| Dex · Shiny hunt | Pick a target and a method (wild encounters, counted in the game, or soft resets = save loads): count, your odds (Shiny Charm and Fire Ash's "number battled" boost included), chance to have found it by now with the 50/75/90/99% marks, a timer and phases. When a shiny appears you get a notification, the game is set back to 1× speed and it is logged. |
| Cheats | Money, heal party, raise party level, give any item, give all balls / medicine / berries / battle items (×1–×999), all TMs (TM01-TM135, Fire Ash doesn't use HMs and TRs) or the useful key items (Fire Ash), add any Pokémon, force the next wild Pokémon (and shiny), repel, walk through walls, game speed (1×–5×), 100% catch rate with any ball, Safari Zone included (Fire Ash). |
| Settings · 3D | Only when the game runs the 3D mod for Fire Ash: 3D on/off, camera angle, zoom, blur, shadows, reflections and day and night light. Changes show in the running game, "Back to normal" puts everything back. |
| ✎ PokeEditor | From the Team tab: species, nickname, level, nature, ability (incl. hidden), held item, gender, shiny, 4 moves (learnable or any), IVs, EVs and happiness. |

The header shows the location, badges, money, day/night, Pokédex progress and the measured FPS (+ fast-forward speed).

**In-game plugins**

For all games (`game/shared`):

* `DualScreenProgress.rb` – reads all maps once (a few per frame while you stand still, then cached in `DualScreen/progress_cache.dat`) and writes `progress_index.json` (what exists per map, which maps connect, the gym leaders and Elite Four with their teams) and `progress.json` (what is open now, what story progress just opened, visited maps) for the region guide.
* `DualScreenTrack.rb` – Pokédex data (`dex.json`, built a few species per frame once and cached), the shiny hunt counter (`hunt.json`: wild encounters per species, loads, shiny log, odds) and the Nuzlocke tracker (`nuzlocke.json`: encounters/gifts per area, deaths, per save). Its own memory is `DualScreen/track.dat`.
* `DualScreenBattle.rb` – the extra battle info: damage, turn order, catch chances, foe details. Fire Ash and Infinite Fusion; Uranium has its own in `game/uranium`.
* `DualScreenField.rb` – what the app can do on the overworld: PC anywhere, use / give / teach items, wild pin and alerts, level cap. Fire Ash and Infinite Fusion; Uranium has its own in `game/uranium`.
* `DualScreenRebattle.rb` - battle trainers again (*Cheats > Trainers*). Talk to a trainer you have beaten and the game asks "Battle again?". Gym leaders too, story battles and evil teams not. With *Trainers grow* on, their team comes up to your level, evolves and learns better moves; a first battle is never changed.
* `DualScreenItems.rb` - use items from the app. In battle the item or ball goes as soon as you can pick a command.

Fire Ash:

* `DualScreenExport.rb` – writes the game state to `DualScreen/*.json` inside the game folder.
* `DualScreenSpriteFix.rb` – after a battle on JoiPlay, the picture of people on the map, or your own on the bike, can come out empty (invisible). This checks for that and loads it again. Logs to `DualScreen/sprites_fixed.txt`.
* `DualScreenCheats.rb` – executes cheat / editor commands from the app (only while you walk on the overworld) and writes the data lists for the editor.
* `WideScreen.rb` – renders the overworld at 682×384 (16:9) instead of 512×384, so you *see more* instead of stretching. Menus switch to 4:3 behind a fade; battles stay exactly as designed in the centre with the sides filled by a blurred copy of the battle background. The Poké Mart buy/sell screens are shown centred at 4:3 with the map dimmed at the sides. On maps that pack several interiors side by side (separated by a black filler tile, e.g. the Poké Mart map), everything outside the room you are in is blacked out, so the wider view never shows the neighbouring room. Battle intros, the VS screen and the Fly animation fill the whole width too. Disable it by creating an empty file `DualScreen/no_widescreen` in the game folder.

Problems in a plugin are logged to `DualScreen/error.txt` / `widescreen_error.txt` and don't stop the game.

## How it works

```
Game (JoiPlay, top screen)                     Companion app (bottom screen)
  plugin loaded with the game scripts            WebView UI (app/assets/www)
     │ writes DualScreen/state.json  ───────────▶  polls the files ~2×/s
     │ writes static.json / editor.json             (served via a local
     │ reads   DualScreen/cmd.json   ◀───────────   https://app.local/ handler)
     │ refreshes DualScreen/alive.txt ──────────▶  which game is running?
```

`state.json` / `static.json` carry `game_id` (`fireash`, `infinitefusion`, `uranium`) and `features` (the tabs that work). No network, no root. The app needs "All files access" to read the game folders under `/storage/emulated/0/JoiPlay/`.

## Installation

### 1. Install the plugin into each game

| Game | Plugin | How |
|---|---|---|
| Fire Ash | `game/fireash/*.rb` | inject into `Data/Scripts.rxdata`, together with `game/shared/*.rb`, see below |
| Infinite Fusion | `game/infinitefusion/DualScreenCompanion.rb` | copy it and `game/shared/*.rb` to `Data/Scripts/998_ZZ_DualScreen/` - see [game/infinitefusion/INSTALL.md](game/infinitefusion/INSTALL.md) |
| Uranium | `game/uranium/*.rb` | `python tools/uranium_install.py "<Uranium folder>"` unpacks `Uranium.rgssad` and injects the plugin with the files it needs from `game/shared` - see [game/uranium/INSTALL.md](game/uranium/INSTALL.md) |

Fire Ash (Python 3 with `pip install rubymarshal`):

```bash
# back up first!
cp "Fire Ash/Data/Scripts.rxdata" "Fire Ash/Data/Scripts_backup.rxdata"

python tools/inject_script.py "Fire Ash/Data/Scripts.rxdata" "Fire Ash/Data/Scripts.rxdata" \
    DualScreenExport game/fireash/DualScreenExport.rb \
    DualScreenBattle game/shared/DualScreenBattle.rb \
    DualScreenCheats game/fireash/DualScreenCheats.rb \
    DualScreenField  game/shared/DualScreenField.rb \
    DualScreenProgress game/shared/DualScreenProgress.rb \
    DualScreenTrack  game/shared/DualScreenTrack.rb \
    WideScreen       game/fireash/WideScreen.rb \
    DualScreenRebattle game/shared/DualScreenRebattle.rb \
    DualScreenItems  game/shared/DualScreenItems.rb \
    DualScreenSpriteFix game/fireash/DualScreenSpriteFix.rb
```

The order matters. The tool inserts the scripts right before `Main` (re-running it replaces them) and verifies the result. To undo, restore your backup.

### 2. Install the app

Download `EssentialsCompanion.apk` from the [Releases](../../releases) page (or build it, see below) and install it. On first start, allow **All files access**.

On a dual-screen device the app moves itself to the second screen. If you used Fire Ash Companion before, uninstall it (or switch off its accessibility service) so you don't get two overlays.

### 3. Show it automatically on the second screen (recommended)

The app contains an accessibility service that only looks at *which app* is in front on the main screen (it never reads screen content). While a supported game is in front, the companion is shown on the second screen for that game; when you quit the game, press Home or switch apps, it disappears, and it comes back when you return.

It is shown as an overlay window rather than a normal app, so the **game keeps the controller focus** (no need to tap the top screen first, no focus border on the bottom screen). The running game is recognised by the heartbeat file its plugin refreshes every second, so JoiPlay games without the plugin are left alone.

Enable it under *Settings → Accessibility → Essentials Companion auto-start*, or via adb (keep any services you already have in that list):

```bash
adb shell settings put secure enabled_accessibility_services be.vanhulle.essentialscompanion/.GameWatcherService
```
## Building the APK

No Gradle needed - JDK 17, Python 3 (`py`) and an Android SDK with `build-tools;34.0.0` and `platforms;android-34`:

```powershell
./app/build.ps1 -Sdk C:\path\to\android-sdk -Jdk C:\path\to\jdk-17
```

A local signing key (`app/companion.keystore`, git-ignored) is generated on the first build.

## Development

* `tools/extract_scripts.py` – dump `Scripts.rxdata` / `PluginScripts.rxdata` to `.rb` files for reading.
* `tools/uranium_install.py` – unpacks `Uranium.rgssad` (RGSSAD v1) and injects the Uranium plugin.
* `tools/test_plugins.rb`, `tools/test_pc_evo.rb`, `tools/test_widescreen.rb`, `tools/test_progress.rb`, `tools/test_battle.rb`, `tools/test_field.rb`, `tools/test_track.rb` – stub tests for the Fire Ash and shared plugins outside the game. Run with JRuby or MRI (`java -jar jruby.jar tools/test_plugins.rb`).
* `tools/test_if_plugin.rb` – stub test for the Infinite Fusion plugin (exports, a fused Pokémon, battle, commands).
* `tools/test_rooms.rb` – the check which door leads to an item, for maps that hold several shops or houses.
* `tools/test_track_old.rb` – `DualScreenTrack.rb` against the old API. Uranium's files have to work on Ruby 1.8: JRuby 1.7 can do that (`java -jar jruby-complete-1.7.27.jar --1.8 tools/test_track_old.rb`).
* `tools/test_items.rb` - stub test for `DualScreenItems.rb`; add `uranium` to run it against the old API.
* `tools/test_spritefix.rb` - stub test for `DualScreenSpriteFix.rb`.
* Tested with Fire Ash 3.7, Infinite Fusion 6.9.3 and Uranium 1.4.1 in JoiPlay 1.22 (RPG Maker plugin) on an AYN Thor (Android 13).

## Notes

* Cheats and editor changes are applied when you are walking on the overworld (not in menus or battles). Only items work in battle. Save in-game to keep them.
* Infinite Fusion: game speed uses the game's own speed-up (max 3×). Seen/caught counts are per base species.
* Uranium: game speed goes up to 5×. Uranium's online features are not touched by the plugin.
* Adding another Essentials game: write a plugin that produces the same JSON with its own `game_id` and `features`; add its name to `GAMES` in `app/assets/www/index.html`.

## License

[MIT](LICENSE)
