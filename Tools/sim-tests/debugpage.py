"""The hidden Debug page: Options and the welcome window over stub widgets. py debugpage.py"""
import os, re, lupa.lua51 as L
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "dock.py"), encoding="utf-8").read()
stubs = "bit = { band = function() return 0 end }\n" + re.search(r"lua\.execute\(r'''(.*?)\nfor _, f in ipairs\(\{ \"Core\.lua\"", src, re.S).group(1)
stubs = stubs.replace("GetRegions = function() end", "GetRegions = function(f) return unpack(f.regs or {}) end")
stubs = stubs.replace('CreateFontString = function(f) return new("FontString", nil, f) end',
                      'CreateFontString = function(f) local r = new("FontString", nil, f) f.regs = f.regs or {} table.insert(f.regs, r) return r end')
A = os.path.join(here, "..", "..", "OnMyWayGPS").replace("\\", "/") + "/"
stubs = stubs.replace("GetStringWidth = function() return 40 end,", "GetStringWidth = function() return 40 end, GetStringHeight = function() return 40 end,")
stubs = stubs.replace("C_Timer = {", "C_Timer = { NewTicker = function() return { Cancel = function() end } end, ")
lua = L.LuaRuntime()
lua.globals().A = A
lua.execute(stubs + r'''
setmetatable(_G, { __index = function(_, k) if type(k) == "string" and k:find("^GameFont") then return { font = k } end end })
said = {}
print_ = print
print = function(...) local t = {} for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end said[#said + 1] = table.concat(t, " ") end
debugprofilestop = function() return os.clock() * 1000 end
for f in io.lines(A .. "OnMyWayGPS.toc") do
  f = f:gsub("%s+$", "")
  if f:find("%.lua$") and not f:find("^Data\\") then
    local ok, err = pcall(assert(loadfile(A .. f)), "OnMyWayGPS", ns)
    if not ok then print_("load", f, err) end
  end
end
ns.db = { walkGrid = false }
ns.InitOptions()
local function tab(name) for _, f in ipairs(frames) do if f.parent == OpenMapNavKitOptions and f.text and type(f.text) == "table" and f.text.text == name and f.kind == "Button" then return f end end end
local t = assert(tab("Debug"), "the tab is there")
OpenMapNavKitOptions:Show()
assert(not t.shown, "hidden by default")
local function found(q) local n = 0 for _, e in ipairs(ns.FindOptions(q)) do if e.name == "Debug" then n = n + 1 end end ns.FindOptions("") return n end
assert(found("debug") == 0 and found("walls") == 0 and found("blocked ground") == 0, "Search Options doesn't find it")
-- /omw answers as for a command that isn't there
local function omw(s) said = {} SlashCmdList.OPENMAPNAVKIT(s) return table.concat(said, "\n") end
for _, c in ipairs({ "floor", "gate", "stairs", "why", "arrow", "fall", "grid", "ride", "probe" }) do assert(omw(c):find("Unknown command"), c) end
assert(not omw("help"):lower():find("debug") and not omw("help"):find("floor") and omw("help"):find("/omw report"))
-- the public texts
local function texts(f, out) for _, r in ipairs(f.regs or {}) do out[#out + 1] = r.text or "" end for _, c in ipairs(f.kids or {}) do texts(c, out) end return out end
for _, p in ipairs(OpenMapNavKitOptions.kids) do
  local all = table.concat(texts(p, {}), "\n")
  if not all:find("Debug Commands") and p ~= t then
    assert(not all:lower():find("debug"), all)
    for _, w in ipairs({ "floor", "gate", "stairs", "why", "arrow", "fall", "grid", "ride", "probe" }) do assert(not all:find("/omw " .. w), w .. " is mentioned") end
  end
end
-- the logo in the corner, six clicks
local mark
for _, f in ipairs(frames) do if f.parent == OpenMapNavKitOptions and f.kind == "Button" and f.w == 14 and f.h == 14 then mark = f end end
now = 0
GetTime = function() return now end
local function six() for i = 1, 6 do now = now + (i % 2 == 0 and 0.2 or 0.6) mark.scripts.OnClick(mark) end now = now + 10 end
six()
assert(ns.db.debug and t.shown and mark.w == 14, "on, the tab shows, and the logo is the small one again")
assert(found("debug") > 0 and found("walls") > 0)
six()
assert(not ns.db.debug and not t.shown, "off")
six()
assert(not omw("gate"):find("Unknown command"), omw("gate"))
-- its own off button
local off
for _, f in ipairs(frames) do if f.kind == "Button" and f.navTip and f.navTip[1] == "Turn Off Debug Mode" then off = f end end
assert(off, "the button is there")
off.scripts.OnClick(off)
assert(not ns.db.debug and not t.shown)
print_("OK")
''')
