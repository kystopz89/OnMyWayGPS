-- syntax of the changed files, and the walk grid module under a strict global table
for _, f in ipairs({ "WalkGrid.lua", "Navigation.lua", "Core.lua", "Options.lua", "MapClicks.lua", "SearchCard.lua", "QuestMenu.lua" }) do
  local fh = io.open(ADDONDIR .. "/" .. f) local src = fh:read("*a") fh:close()
  local ok, err = loadstring(src, f)
  print(f, ok and "syntax ok" or err)
end
local f = assert(loadfile(ADDONDIR .. "/WalkGrid.lua"))
local env = setmetatable({}, { __index = _G, __newindex = function(t, k) error("new global: " .. tostring(k), 2) end })
setfenv(f, env)
local ns2 = { walkgrid = ns.walkgrid, db = { walkGrid = true, allowSwim = true }, Floors = ns.Floors, Travel = { On = function() return true end }, Print = print }
f("x", ns2)
local WG = ns2.WalkGrid
local p = WG.Search({ c = 0, x = 2250, y = 280 }, { c = 0, x = 1567, y = 266 }, nil, nil, function() return false end)
print("search points", #p, p[1].x, p[#p].x)
local co = coroutine.create(function() return WG.Search({ c = 0, x = 2250, y = 280 }, { c = 0, x = 883, y = 617 }, nil, nil, function() return true end) end)
local n = 0
while true do local ok, res = coroutine.resume(co) n = n + 1 if coroutine.status(co) == "dead" then print("coroutine done after", n, "resumes, points", res and #res) break end end
print("reachable yard", WG.Reachable(0, 1729, 69, nil), "unreachable no map", WG.Unreachable({ x = 1, y = 1 }))
WG.Command("") WG.Command("off")
print("strict run ok")
