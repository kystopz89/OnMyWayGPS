local WG = ns.WalkGrid
for _, t in ipairs({ { 1, -1250, 80, 130, "Thunder Bluff bank" }, { 1, -2340, -370, nil, "Bloodhoof" }, { 1, -8486, -4205, -120, "Caverns of Time inside" }, { 1, 1920, -4120, nil, "Orgrimmar" } }) do
  print(t[5], WG.Reachable(t[1], t[2], t[3], t[4]))
end
