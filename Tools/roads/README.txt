Tools\roads: offline road-data tools for OpenMap NavKit (not shipped in the addon).

probe_textures.py  Step 1 probe: lists the ground texture layers of one map tile and saves its
                   minimap image, to see whether road textures can be told apart.
                   Uses ..\lodestar\casc.py (Lodestar, MIT, see THIRD-PARTY\LICENSE-Lodestar.txt).
tileset-listfile.csv  FileDataID -> file name for the client's ground textures (tileset/*.blp),
                   cut down from the community listfile (github.com/wowdev/wow-listfile).
                   Names only, used for reading the output; nothing from it goes into the addon.

Run:  py probe_textures.py            (needs Python 3; no extra packages)
Output: probe_out\probe_output.txt and probe_out\*.png

gen_navgrid.py     Step 2: builds the addon's walk grid (Terrain0.lua, Terrain1.lua) with a road bit
                   per cell, a gentler slope rule and roads that climb slopes. Writes to out\ only:
                   out\Terrain*.lua, out\check_*.png (minimap with blocked cells red, roads gold;
                   old rule left, new right) and out\gen_navgrid_output.txt. Copy the Terrain files
                   into the addon's Data folder only after checking them.
                   Based on ..\lodestar\gen_terrain.py (MIT).
road-textures.txt  Which ground textures count as road (edit to add or remove).
Run-NavGrid.bat    Double-click to run gen_navgrid.py.

gen_bridges.py     Bridges and canals for the walking grid: out\Bridges.lua (copy into the addon's
                   Data folder after checking). From the building models (WMO) and the props with a
                   collision mesh (M2: stone and rope bridges, fallen trees...), finds walkable decks
                   over deep liquid or a drop of 8+ yards, and where they land on ground the walking
                   grid knows. Writes spans (links between ground cells along a deck, road when roads
                   meet both ends) that the grid has no about-as-good way for, and canal cells (city
                   canal water, Stormwind). Reads the addon's Data\Terrain*.lua and Floors*.lua.
                   py gen_bridges.py                         both continents (about 20-30 minutes)
                   py gen_bridges.py --map 0 --only N W      one spot: text + out\bridges_*_only_*.png
