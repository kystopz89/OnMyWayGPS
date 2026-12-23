Walk grid built from the client's own collision: the data of Collision Routes (OnMyWayGPS_Grid).
The add-on's data is made by gen_world.py and then build_world.py, for whole continents; see the top of each.
Below: the first version for one area (gen_walkgrid.py, build_hpa.py), which gen_world.py still builds on.
Scope tested: Tirisfal Glades, Undercity, Silverpine (box north -1133..3837, west -1485..3450).

1. py gen_walkgrid.py --box N0,N1,W0,W1 --out <dir>
   Fine 2-yd height field (up to 8 floors per column) from ground, building models + doodads, props
   with collision, water; links between neighbouring floors (climb 2.4 ground / 1.9 models, a wall
   blocks when it rises more than JUMP 1.0 over the higher floor and starts under GAP 2.6);
   coarse 4-yd nodes = the floors of a 2x2 block that link inside the block. -> fine.npz, coarse.npz
   (whole scope: about 40 s). Env WG_JUMP changes JUMP.
2. py build_hpa.py <dir> --lifts lifts0.txt
   Keeps big pieces (2000+ nodes) and pieces where an NPC or quest object stands; lifts; orders each
   cell's nodes (ground first); 32x32-cell clusters, regions, entrances (one per 16 cells of a border
   stretch per pair of regions), walking costs between entrances (swim on / off); base64 per cluster
   -> WalkGrid0.lua (about 2.5 min; the add-on copy is OnMyWayGPS_Grid\Data).
   lifts0.txt = the Undercity / Silverpine lifts copied from the shipped Floors0 data (sim/lifts.lua).
3. WalkGrid.lua: the runtime (Lua 5.1): WG.Path(c, x1, y1, z1, x2, y2, z2, swimOff).
   Abstract A* over entrances, refine inside each cluster, straighten on the 2-yd columns.
4. Checks: sim/h.py (offline sim; env WGDATA=<dir> loads the walk grid too), sim/cases.lua (named
   routes, old vs new), sim/rand.lua (random routes), sim/memwg.lua (memory), cross.py (wall
   crossings and area changes of drawn routes against fine.npz), plot_routes.py, look.py.
