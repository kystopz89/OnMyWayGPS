"""Offline sim: loads NavKit's terrain + floors data and code into Lua 5.1 (lupa) with WoW stubs.
Usage: py h.py script.lua [more.lua]
env ADDON = add-on code dir (default the WIP copy), FDATA = data dir for Terrain/Bridges/RoadLinks
(default WIP Data), FLOORS = dir of Floors<c>.lua (default FDATA), MAPS=0 or 0,1"""
import os, sys, time
import lupa.lua51 as L
WIP = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "OnMyWayGPS")
ADDON = os.environ.get("ADDON", WIP)
FDATA = os.environ.get("FDATA", os.path.join(WIP, "Data"))
os.environ["FDATA"] = FDATA
FLOORS = os.environ.get("FLOORS", FDATA)
MAPS = [int(x) for x in os.environ.get("MAPS", "0").split(",")]
lua = L.LuaRuntime(unpack_returned_tuples=True)
lua.execute(r'''
ns = { db = { floors = true }, terrain = {} }
_G.ns = ns
function CreateFrame() local f = {}; setmetatable(f, { __index = function() return function() end end }); return f end
function debugprofilestop() return os.clock() * 1000 end
function GetTime() return os.clock() end
strlower, strtrim = string.lower, function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
IsIndoors = function() return false end
C_Map = { GetMapInfo = function(m) local P = { [1458] = { parentMapID = 1415, mapType = 3 }, [1420] = { parentMapID = 1415, mapType = 3 }, [1415] = { parentMapID = 947, mapType = 2 } } return P[m] end }
Enum = { UIMapType = { Continent = 2, Zone = 3, Dungeon = 4, Micro = 5 } }
function ns.FmtDist(d) return math.floor(d) .. ' yd' end
function loadf(path, ...)
  local f = assert(loadfile(path))
  return f("OnMyWayGPS", ns, ...)
end
''')


def load(path):
    t = time.time()
    lua.globals().loadf(path)
    print("loaded %s (%.1fs)" % (os.path.basename(path), time.time() - t))


for m in MAPS:
    load(os.path.join(FDATA, "Terrain%d.lua" % m))
    load(os.path.join(FLOORS, "Floors%d.lua" % m))
br = os.environ.get("BRIDGES", os.path.join(FDATA, "Bridges.lua"))
if br != "none" and os.path.exists(br):
    load(br)
for f in ("NavTerrain.lua", "Progress.lua", "Aboard.lua", "RideMark.lua", "Floors.lua"):
    if f == "RideMark.lua" and not os.path.exists(os.path.join(ADDON, f)): continue
    if not os.path.exists(os.path.join(ADDON, f)): continue
    load(os.path.join(ADDON, f))
if os.path.exists(os.path.join(ADDON, "WalkGrid.lua")):
    load(os.path.join(ADDON, "WalkGrid.lua"))
    lua.globals().GRIDDIR = os.environ.get("GRIDDIR", WIP.replace("\\", "/") + "_Grid/")
    lua.execute("""C_AddOns={LoadAddOn=function(n) if n~='OnMyWayGPS_Grid' then return false,'MISSING' end
      local t={} for _,f in ipairs{'Init.lua','Data/WalkGrid0.lua','Data/WalkGrid1.lua'} do assert(loadfile(GRIDDIR..f))(n,t) end return true end}""")
here = os.path.dirname(os.path.abspath(__file__))
lua.globals().ADDONDIR = ADDON.replace("\\", "/")
lua.globals().loadf(os.path.join(here, "common.lua"))
for s in sys.argv[1:]:
    lua.globals().loadf(s)
