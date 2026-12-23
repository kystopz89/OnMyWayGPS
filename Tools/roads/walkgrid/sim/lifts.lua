local out = {}
for _, a in ipairs(ns.floors[0]) do
  local L = a.lifts
  if L then
    for i = 1, #L - 5, 6 do
      local xb, yb = a.n - (L[i] + 0.5) * 2, a.w - (L[i + 1] + 0.5) * 2
      local xt, yt = a.n - (L[i + 3] + 0.5) * 2, a.w - (L[i + 4] + 0.5) * 2
      if xb > -1200 and xb < 3900 and yb > -1500 and yb < 3500 then
        out[#out + 1] = string.format("%.1f %.1f %.1f %.1f %.1f %s", xb, yb, L[i + 2], xt, yt, L[i + 5] and string.format("%.1f", L[i + 5]) or "nil")
      end
    end
  end
end
local f = io.open(os.getenv("OUT"), "w") f:write(table.concat(out, "\n") .. "\n") f:close()
print(#out .. " lifts")
