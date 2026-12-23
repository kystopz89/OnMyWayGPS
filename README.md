<img src=".github/logo.png" alt="OnMyWay GPS logo" width="128" align="right">

# OnMyWay GPS

Turn-by-turn walking routes, search and trip planning for the world map on **WoW Forever** (Classic, interface 16001). It needs no other add-ons.

## What it does

- **Routes that follow the ground.** The line on the world map and the minimap goes around mountains, cliffs and lakes, keeps to roads and hand-checked trails in 28 zones, crosses bridges, and an arrow on screen points along it. Collision Routes (on by default) use the game's own collision, so lines don't cross walls.
- **Cities and buildings with levels.** Undercity's rings and canals, upstairs rooms, crypts and cellars are walked floor by floor, and the people you talk to are routed to the level they really stand on.
- **Double-click to route.** Double-click a spot on the world map or the minimap for Route here or Add stop. Double-click a stop's marker to take it off.
- **Search.** Quests, people, vendors, trainers, flight masters, inns, banks and places, nearest first. Open it from the world map or straight from the minimap button.
- **Trip planning.** A Trip window lists your stops: drag to reorder, or set Order to Auto to have them sorted. Undo brings back a removed stop. It can stay on screen while you play.
- **Travel.** Flight paths, boats, zeppelins, the Deeprun Tram, teleports and the Hearthstone are used when they're faster. Pick what's allowed in Travel types. On a zeppelin or boat the compass tells you when to get on and off, and learns departure times from your rides.
- **Dungeons and your own places.** Search finds dungeon and raid entrances (and learns the new WoW: Forever ones as you walk in), and places you save yourself, shown as markers on the maps.
- **Quests.** Right-click a quest in the world map's quest list (or Alt-click one in a tracker) to route to it, add it to the trip, or tour all your quests. Kill and gather quests route to the middle of where the targets are.
- **Corpse runs.** When you release, the arrow takes you back to your body and your trip carries on once you're alive.

OnMyWay GPS never moves your character. It only draws the way.

## Requirements

- None. It uses the game's own world map and quest data.
- Works with OpenMap (routes draw on its map) when it's installed.
- Searching for people, services and quests needs the free Questie addon (CurseForge). Everything else works without it.

## Install

1. Download the latest `OnMyWayGPS` zip from [CurseForge](https://www.curseforge.com/projects/1827482) or the [Releases page](https://github.com/kystopz89/OnMyWayGPS/releases). Don't use the green Code button: that is the source, not the add-on.
2. Delete any old `OnMyWayGPS`, `OnMyWayGPS_Grid`, `OpenMapNavKit` and `OpenMapNavKit_Grid` folders in `World of Warcraft\_forever_\Interface\AddOns`.
3. Unzip so that `Interface\AddOns\OnMyWayGPS` and `Interface\AddOns\OnMyWayGPS_Grid` hold the add-on's files.
4. Quit the game completely and start it again. A `/reload` is not enough when an update adds files.

At login, chat shows "v1.0.0 ready". Type `/omw` to open the map and the search, or `/omw options` for the options. Options > How to Use lists the clicks, and `/omw help` the commands.

## Help with a route that looks wrong

`/omw report` opens a report to copy. `/omw floor`, `/omw arrow` and `/omw travel why` print what the add-on thinks about where you are, where the arrow aims and why it picked a flight or a walk. Include the output of `/omw report` when you report a problem on the add-on's [CurseForge page](https://www.curseforge.com/projects/1827482).

## What changed

See [CHANGELOG.md](OnMyWayGPS/CHANGELOG.md), newest first.

## Source

- `OnMyWayGPS` is the add-on, and `OnMyWayGPS_Grid` holds the data for Collision Routes. They are the same files as in the zip.
- `Tools` holds the scripts and hand-traced lines the data was made with: [Tools/README.md](Tools/README.md).

## License and credits

- OnMyWay GPS is free software under the **GNU General Public License v3** (see [LICENSE](LICENSE)). Copyright (C) 2026 KStopz.
- Everything it includes from others, file by file: [CREDITS.md](OnMyWayGPS/CREDITS.md). In short:
- The heights of the people you talk to and of quest objects, and the dungeon and raid entrances (`Data\Instances.lua`), come from the [cmangos classic-db](https://github.com/cmangos/classic-db) world database (GPL v3, see `LICENSE-classic-db.md` in the add-on folder). Instance names come from the game client's own tables.
- The walking path code, terrain data and travel data started from [Lodestar](https://github.com/danielcosta42/lodestar) by Daniel Costa (MIT license, see `LICENSE-Lodestar.txt` in the add-on folder).

World of Warcraft is a trademark of Blizzard Entertainment. OnMyWay GPS is a fan-made add-on and is not affiliated with Blizzard.
