# Tools

Not part of the add-on, and players don't need them. These are the scripts and hand-made lists that its data files were made with, for anyone who wants to check, change or rebuild them (GPL v3, see `../LICENSE`; the parts from Lodestar are MIT, see `../THIRD-PARTY/LICENSE-Lodestar.txt`).

Rebuilding needs Windows, a World of Warcraft: Forever install, and Python 3 with numpy, scipy, Pillow and lupa. Each script says at its top how to run it. Most write to an `out` folder; the result is then copied into the add-on's `Data` folder by hand.

| Add-on data | Made by |
| --- | --- |
| `Terrain0/1.lua` | `roads/gen_navgrid.py`, `roads/road-textures.txt` |
| `Floors0/1.lua` | `roads/gen_floors.py` |
| `Bridges.lua` | `roads/gen_bridges.py` |
| `RoadLinks.lua` | `roads/gen_road_links.py` |
| `Places.lua`, `Areas0/1.lua` | `roads/gen_places.py` |
| `Travel.lua` | `roads/gen_travel.py` |
| `NpcHeights.lua`, `NpcKinds.lua`, `NpcPeople.lua`, `ObjectHeights.lua`, `Instances.lua` | `npcs/` |
| `OnMyWayGPS_Grid/Data/WalkGrid0/1.lua` | `roads/walkgrid/gen_world.py`, then `build_world.py`; hand-traced lines in `trails.txt`, `bridges.txt`, `notroad.txt`; lifts in `elevators.txt`, `lifts_old.txt` |
| Pictures in `Media` | `ui/`, except the logos |

## What is not in here, and where to get it

- **`roads/tileset-listfile.csv` and `roads/wmo-listfile.csv`**: names of the game's files, cut down from the [community listfile](https://github.com/wowdev/wow-listfile). It states no license, so they are left out. `roads/make_listfiles.py` makes both from a download of it.
- **The cmangos database** (`ClassicDB_1_12_1_z2815.sql.gz`): from [cmangos classic-db](https://github.com/cmangos/classic-db), `Full_DB` folder.
- **The game's own files and tables**: read from your installed game, and from https://wago.tools.

## The rest

- `release/release.py` builds the zip that players download, and `release/curseforge.py` uploads it. `.github/workflows/release.yml` runs both when a version tag is pushed.
- `sim-tests/` runs the add-on's route code outside the game. Example, in that folder: `py h.py ghost.lua`. Some tests need files or settings named at their top.
- `lodestar/` holds the readers for the game's files, from Lodestar.
