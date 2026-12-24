# OnMyWay GPS: License and Credits

OnMyWay GPS and its data add-on, OnMyWay GPS: Collision Routes, are free software under the GNU General Public License, version 3. The full text is in `LICENSE`. They come with no warranty.

Copyright (C) 2026 KStopz

## What it includes from others

### cmangos classic-db (GPL v3)

- Source: https://github.com/cmangos/classic-db (file `ClassicDB_1_12_1_z2815.sql.gz`). License: `LICENSE-classic-db.md`.
- `Data\NpcHeights.lua`: where people stand and how high.
- `Data\NpcPeople.lua`: the people Search knows: names, titles, services and places.
- `Data\NpcKinds.lua`: which people are which kind of trainer or vendor.
- `Data\ObjectHeights.lua`: where quest objects are and how high.
- `Data\Instances.lua`: dungeon and raid entrances.
- `Data\Floors0.lua`, `Data\Floors1.lua` and the Collision Routes data (`WalkGrid0.lua`, `WalkGrid1.lua`): checked against those heights. The Collision Routes data also takes the places of the lifts from it.
- Changed for this add-on: positions and kinds were picked out of the database and stored as Lua tables (2026).

### Lodestar (MIT)

- Source: https://github.com/danielcosta42/lodestar. Copyright (c) 2026 Daniel Costa (danielcosta42). License: `LICENSE-Lodestar.txt`.
- `NavTerrain.lua`: the walking path code started from Lodestar's `Terrain.lua`.
- `Data\Terrain0.lua`, `Data\Terrain1.lua` and `Data\Travel.lua`: made with tools that started from Lodestar's.

## Made for this add-on

- The other code, and the roads and trails traced by hand.
- Data read from the World of Warcraft: Forever game files with the add-on's own tools: ground, floors, bridges, place names, flight paths, boats and zeppelins. Some of the game's tables were read through https://wago.tools.

World of Warcraft and its content are trademarks and copyrights of Blizzard Entertainment. OnMyWay GPS is a free, fan-made add-on and is not affiliated with or endorsed by Blizzard.
