local TR, FL = ns.Terrain, ns.Floors
TR.swim = 25
if os.getenv('LINKS') ~= 'off' then loadf(os.getenv('FDATA') .. '/RoadLinks.lua') end
for c, g in pairs(ns.terrain) do if TR.SetRoadLinks and ns.roadLinks then TR.SetRoadLinks(g, ns.roadLinks[c]) end TR.SetBridges(g, FL.BridgeCells(c)) if TR.UseBridgeData then TR.UseBridgeData(g, c) end
  if TR.SetCuts and FL.GroundCuts then TR.SetCuts(g, FL.GroundCuts(c)) end
  if TR.SetParts and FL.GroundParts then TR.SetParts(g, FL.GroundParts(c)) end
  if TR.SetWallTest and FL.WallCells and os.getenv('WALLTEST') ~= 'off' then local cc = c TR.SetWallTest(g, FL.WallCells(cc), function(ax, ay, bx, by) return FL.SegmentBlocked(cc, ax, ay, bx, by) end) end end
function Route(c, x1, y1, x2, y2, pa, pb)
  local function terrain(a, b) return TR.Path(ns.terrain, a, b, 150000) end
  return FL.Path({ c = c, x = x1, y = y1 }, { c = c, x = x2, y = y2 }, pa, pb, terrain)
end
function Len(p) local s = 0 for i = 2, #p do s = s + math.sqrt((p[i].x-p[i-1].x)^2 + (p[i].y-p[i-1].y)^2) end return s end
function Show(p)
  if not p then print("  NO PATH") return end
  local w = TR.Wet(ns.terrain, p)
  print(string.format("  %d pts, %.0f yd, wet steps %d", #p, Len(p), w))
  for i, q in ipairs(p) do io.write(string.format("  (%.0f,%.0f%s)", q.x, q.y, q.fl and "f" or "")) if i % 6 == 0 then io.write("\n") end end
  print()
end
-- ascii map of the ground grid round (x, y): radius in cells. ~ deep water, B water bridged,
-- = road, . land, # nothing links, * path, F a floor area cell with a walkable non-iso floor
function Map(c, x, y, rad, p)
  local g = ns.terrain[c]
  local r0, c0 = TR.Cell(x, y)
  local onp = {}
  if p then
    for i = 2, #p do
      local a, b = p[i-1], p[i]
      local n = math.max(1, math.floor(math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) / 4))
      for s = 0, n do local r, cc = TR.Cell(a.x + (b.x-a.x)*s/n, a.y + (b.y-a.y)*s/n) onp[r*TR.W+cc] = true end
    end
  end
  local br = FL.BridgeCells(c) or {}
  print(string.format("map round %.0f,%.0f: rows north->south, cols west(left)->east", x, y))
  for r = r0 - rad, r0 + rad do
    local line = {}
    for cc = c0 + rad, c0 - rad, -1 do
      -- (col grows to the west... west is +y, col = (TOPO-y)/CEL grows east. left = west = smaller col)
    end
    for cc = c0 - rad, c0 + rad do
      local conn, wet, road = TR.Info(g, r, cc)
      local ch = conn == 0 and "#" or (road and "=" or ".")
      local _, _, _, canal = TR.Info(g, r, cc)
      local sp = TR.spanSet and TR.spanSet[g] and TR.spanSet[g][r*TR.W+cc]
      if canal then ch = "c" elseif br[r*TR.W+cc] then ch = "B" elseif wet then ch = "~" end
      if sp then ch = "S" end
      if onp[r*TR.W+cc] then ch = "*" end
      if r == r0 and cc == c0 then ch = "@" end
      line[#line+1] = ch
    end
    print(table.concat(line))
  end
end
-- area view at `step` cells (2 yd each) per char, box (x0..x1 north, y0..y1 west): w deep liquid, ~ shallow,
-- f dry floor, F dry floor + free ground, . nothing kept, * path
function AreaView(c, x0, y0, x1, y1, step, p)
  step = step or 4
  local onp = {}
  local yd = step * 2
  if p then
    for i = 2, #p do
      local a, b = p[i-1], p[i]
      local n = math.max(1, math.floor(math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) / 2))
      for s = 0, n do onp[math.floor((a.x + (b.x-a.x)*s/n)/yd) .. "/" .. math.floor((a.y + (b.y-a.y)*s/n)/yd)] = true end
    end
  end
  for x = x0, x1, -yd do
    local line = {}
    for y = y0, y1, -yd do
      local ch = "."
      local deep, shallow, dry, free = false, false, false, false
      for dx = 0, step - 1 do for dy = 0, step - 1 do
        local a, r, col = FL.At(c, x - dx * 2, y - dy * 2)
        local e = a and FL.Cells(a)[r * a.wd + col]
        if e then
          if e.free then free = true end
          for j = 1, #e do
            if not e.iso[j] then
              if e.wet[j] >= 1.5 then deep = true elseif e.wet[j] > 0 then shallow = true else dry = true end
            end
          end
        end
      end end
      if deep then ch = "w" elseif shallow then ch = "~" elseif dry then ch = free and "F" or "f" end
      if onp[math.floor(x/yd) .. "/" .. math.floor(y/yd)] then ch = "*" end
      line[#line+1] = ch
    end
    print(table.concat(line))
  end
end

-- (batch 36) wall crossings of a path against the loaded 2-yard ground walls
local WOUT = { [-1*3+0]=1, [1*3+0]=2, [0*3-1]=4, [0*3+1]=8 }
local function has(m, b) m = (m or 0) % 16 return m % (b * 2) >= b end
local opp = { [1]=2, [2]=1, [4]=8, [8]=4 }
function Crossings(c, p, skip)
  local n, walked, total = 0, 0, 0
  for i = 2, #p do total = total + math.sqrt((p[i].x-p[i-1].x)^2 + (p[i].y-p[i-1].y)^2) end
  local where
  for i = 2, #p do
    local a, b = p[i-1], p[i]
    local L = math.sqrt((b.x-a.x)^2 + (b.y-a.y)^2)
    if not (a.fl or b.fl or b.g2) then
      local steps = math.max(1, math.floor(L / 0.7))
      local pa, pr, pc
      for s = 0, steps do
        local x, y = a.x + (b.x-a.x)*s/steps, a.y + (b.y-a.y)*s/steps
        local d = walked + L*s/steps
        local ar, r, col = FL.At(c, x, y)
        if ar and ar.gw and d > skip and d < total - skip then
          FL.Cells(ar)
          local gw = ar.gwall or {}
          if pa == ar and (r ~= pr or col ~= pc) then
            local dr, dc = r - pr, col - pc
            local blocked = false
            local k0, k1 = pr * ar.wd + pc, r * ar.wd + col
            if (gw[k1] or 0) >= 16 and not ar.cells[k1] then blocked = true end
            for _, st in ipairs({ { dr, 0 }, { 0, dc } }) do
              local bit = WOUT[st[1]*3 + st[2]]
              if bit and (has(gw[k0], bit) or has(gw[k1], opp[bit])) then blocked = true end
            end
            if blocked then n = n + 1 where = where or string.format("%.0f,%.0f", x, y) end
          end
          pa, pr, pc = ar, r, col
        else
          pa = nil
        end
      end
    end
    walked = walked + L
  end
  return n, where
end
