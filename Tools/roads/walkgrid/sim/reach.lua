local WG = ns.WalkGrid
ns.db.walkGrid = true
for _, t in ipairs({ { 0, 1729, 69, nil, "Ruins east yard (the author's spot)" }, { 0, 1729, 69, 61.7, "same, ground height" }, { 0, 1790, 250, nil, "Ruins courtyard" },
  { 0, 1567, 266, -43, "Undercity flight master" }, { 0, 883, 617, nil, "Fenris Isle" }, { 0, 1442.86, 392.13, -84.9, "Zinge (Undercity)" },
  { 0, -8857.7, 625.5, nil, "Stormwind trade" }, { 0, 1500, 300, nil, "Ruins south yard" } }) do
  print(t[5], WG.Reachable(t[1], t[2], t[3], t[4]))
end
