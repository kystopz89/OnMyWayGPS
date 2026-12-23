-- road-vs-wall places that really cut a road: the road nodes round the spot (8 yd) that a 60-step
-- walk (240 yd) from one of them can't reach. A missed group is noise when it's a pocket (a walk
-- from it reaches fewer than POCKET nodes: ground sealed inside a building or under a cart) or when
-- it's an unreachable piece. What's left is checked with a real route between the two sides: a
-- detour under 3x the straight line and 150 yd extra is noise (fence, cart, town wall with a way round).
local WG = ns.WalkGrid
local C = tonumber(os.getenv("CONT") or "0")
local D = WG._Debug(C)
local POCKET = 150
local function walk(u0, lim, cap)
  local seen, q, qi = { [u0] = 0 }, { u0 }, 1
  while qi <= #q and #q < (cap or 1e9) do
    local u = q[qi]; qi = qi + 1
    if seen[u] < lim then
      local n = D.nbrs(u, D.NV, D.NL)
      for i = 1, n do local v = D.NV[i] if seen[v] == nil and D.NL[i] > 0 then seen[v] = seen[u] + 1; q[#q + 1] = v end end
    end
  end
  return seen, #q
end
local out = {}
local nplaces, nsplit, npocket, nround, nout = 0, 0, 0, 0, 0
for line in io.lines(os.getenv("RW")) do
  local x, y, k = line:match("^(-?%d+) (-?%d+) (%d+)")
  if x then
    x, y, k = tonumber(x), tonumber(y), tonumber(k)
    nplaces = nplaces + 1
    local roads, list = {}, {}
    for dx = -8, 8, 4 do for dy = -8, 8, 4 do
      for _, u in ipairs(WG.CellNodes(C, x + dx, y + dy)) do
        if WG.IsRoad(C, u) and not roads[u] then roads[u] = true; list[#list + 1] = u end
      end
    end end
    if #list > 1 then
      table.sort(list)
      -- the biggest side first: the walk from a node that isn't in a pocket
      local first, seen
      for _, u in ipairs(list) do
        local s, n = walk(u, 60, POCKET + 1)
        if n > POCKET then first = u; seen = walk(u, 60); break end
      end
      if first then
        local other
        for _, u in ipairs(list) do
          if seen[u] == nil then
            local _, n = walk(u, 60, POCKET + 1)
            if n > POCKET then other = u; break end
          end
        end
        if other then
          nsplit = nsplit + 1
          local ax, ay = WG.NodeXY(C, first)
          local bx, by = WG.NodeXY(C, other)
          local p = WG.Reachable(C, ax, ay) ~= false and WG.Path(C, ax, ay, nil, bx, by, nil, { noRoads = true })
          local L = p and Len(p) or nil
          local st = math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
          if WG.Reachable(C, ax, ay) == false then
            nout = nout + 1
          elseif L and L < 3 * st + 150 then
            nround = nround + 1
          else
            out[#out + 1] = string.format("%d %d %d  %.0f,%.0f -> %.0f,%.0f  %s", x, y, k, ax, ay, bx, by, L and string.format("way round %.0f yd (straight %.0f)", L, st) or "no way round")
          end
        else
          npocket = npocket + 1
        end
      end
    end
  end
end
print(string.format("%d places: %d split by a wall (%d with a short way round, %d where nobody can go); %d joined or only pockets; %d real",
  nplaces, nsplit, nround, nout, npocket, #out))
local f = io.open(os.getenv("OUTF"), "w") f:write(table.concat(out, "\n") .. "\n") f:close()
