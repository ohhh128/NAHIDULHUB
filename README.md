# NAHIDULHUB v5.0 - Documentation

## Run it
Paste your loader line in Delta and tap Execute:

    loadstring(game:HttpGet("https://raw.githubusercontent.com/ohhh128/NAHIDULHUB/main/NAHIDULHUB.lua"))()

To update: GitHub > NAHIDULHUB.lua > pencil icon > replace all text with NAHIDULHUB_v4.lua > Commit changes.
Tap the round NH button to open/close the menu (drag it to move it).

## Tabs
| Tab | What is inside |
|---|---|
| Main | Player/level/sea info, live status of every farm, target health bar, session Beli/Fragments, **Stop All Farming** |
| Level Farm | Auto Farm Level, Auto Quest, Farm Any Hostile, quest info, Material Farm (+ custom enemy names) |
| Boss Farm | Auto Boss, pick bosses, live Boss Tracker (alive / HP % / distance / position / respawn timer), Elite Hunter |
| Items | Auto Chest, Auto Fruit, drop notifications, Auto Stats, Auto Equip Weapon, Auto Haki |
| Combat | Weapon, height offset, **Farm Speed (1-10)**, Fast Attack, Auto Kill Player, Aim Lock, Safe-Zone Retreat |
| Settings | Auto Save, Save / Load / Reset, Theme, notifications, re-run after server hop, Unload |
| Misc | Sea events (boat, sail, Terrorshark, Leviathan), Teleport, ESP, Anti AFK, lag reducer |

Search box (left sidebar): type a feature name, tap a result, and the menu jumps to it.

## NPC protection (Level Farm and every other fight)
A target is attacked only if ALL of these are true:
1. It is inside the game's enemy folder (`Workspace.Enemies`).
2. It is not a player character.
3. Its exact name is not on the `NPC_BLOCK` list (merchants, dealers, quest givers).
4. It is not under `Workspace.NPCs`.
5. It has a Humanoid and root part and is alive.
6. It has no ProximityPrompt / ClickDetector (anything you can talk to is not hostile).
7. Its name matches the active quest enemy EXACTLY (no partial matching).

The check runs before moving, again after moving, and again inside every attack.
If it fails, combat stops, the tween is cancelled and the Main tab shows `blocked: <reason>`.

## Auto save
Every toggle, slider, dropdown, theme and selected boss is saved to `NAHIDULHUB/config.json`
(1 second after a change, on server hop, on leave and on unload) and restored on the next run.
A corrupt file is backed up to `config.bak`. "Re-run hub after server hop" re-executes the loader
automatically after teleporting (needs `queue_on_teleport` in your executor).

## Features that share the character
Level farm, bosses, elite, materials, chest, fruit, PvP and sea monsters all move your character.
A priority arbiter lets only one move at a time:
Fruit > Boss > Elite / Sea monsters > Level > Material / PvP > Chest.
Features with nothing to do release control so lower-priority ones keep working.

## Things you can edit (search for these names in the script)
- `QuestTable`  - level to quest/enemy list (Sea 1, 2, 3).
- `BossBySea`, `EliteNames` - boss names.
- `MaterialMobs` - which enemies drop which material.
- `NPC_BLOCK` - extra names that must never be attacked.
- `Locations`, `SAFE_ZONE_POSITION` - teleport spots and retreat spot.
- `LOGO_URL` / `LOGO_ASSET_ID` - your logo.
- Lines marked `VERIFY` - game-specific names/remotes that change between updates.

## Changes in v4.0
- Added: Level Farm tab with sea-aware quest table (Sea 1-3), quest re-check and abandon/restart on level-up.
- Added: NPC protection (see above), re-check before every attack, stop on invalid target.
- Added: Boss Farm (selectable bosses, auto-detect, HP tracking, location, respawn timer, kill/drop/reward notifications).
- Added: Elite Hunter, Material Farm, Auto Fruit, Auto Stats, Auto Equip Weapon, configurable Farm Speed.
- Added: Search, progress bars, stacked status notifications, Main/Level Farm/Boss Farm/Items/Combat/Settings/Misc tabs.
- Added: live Load/Reset (no re-execute needed), save on leave/teleport, config backup.
- Fixed: substring name matching (e.g. "Pirate" matched other enemies) - now exact.
- Fixed: Farm Nearest could hit anything in the enemy folder - now verified hostile only.
- Fixed: quest table stopped at level 119.
- Fixed: toast notifications overlapped; settings could be overwritten by a delayed save after Unload.
- Performance: noclip uses a cached part list (was GetDescendants every frame); enemy folder cached;
  one shared UI update loop that only runs while the menu is open; tab switching no longer re-themes every control.
- Stability: every loop is pcall-guarded with error back-off and auto-stop after 15 straight failures;
  one loop per feature (no duplicates); features keep working independently.

## Honest limits
This was written without being able to run it inside Blox Fruits. Quest names, boss names, drop tables
and remotes come from community data and change with updates. If a feature does nothing, open the
Delta console, read the `[NAHIDULHUB]` warning and check the matching `VERIFY` line.
Roblox can ban accounts for using scripts - test on an alt.
