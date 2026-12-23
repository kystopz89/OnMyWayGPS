-- The walk grid's data for OnMyWay GPS, in its own add-on so that it takes no memory while the
-- Collision Routes (Test) option is off. WalkGrid.lua (OnMyWayGPS) loads it (WG.Load) and picks
-- up this table: the data files fill ns.walkgrid.
local _, ns = ...
OpenMapNavKitGridData = ns
