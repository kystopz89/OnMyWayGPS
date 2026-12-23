-- the real PickLevel at spots, popup text or what happened
loadf('eventlib.lua') loadf('maps.lua') local FL=ns.Floors local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.db.allowSwim=true
loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
WorldMapFrame.IsShown=function() return true end GetCursorPosition=function() return 500,500 end IsShiftKeyDown=function() return false end hooksecurefunc=function() end UISpecialFrames={} tinsert=table.insert
UIParent.GetWidth=function() return 1900 end UIParent.GetEffectiveScale=function() return 1 end
ns.Coords=function(x,y) return string.format('%.1f, %.1f',x*100,y*100) end ns.PointName=function() return 'pt' end ns.PlaceName=function() return 'place' end
local made={} local CF=CreateFrame CreateFrame=function(t,n,...) local f=CF(t,n,...) if n then _G[n]=f end rawset(f,'GetFontString',function() return {SetWidth=function() end,GetStringWidth=function() return 50 end} end) return f end
loadf(ADDONDIR..'/Destination.lua') loadf(ADDONDIR..'/MapClicks.lua')
function TRY(tag,m,x,y) local lp=OpenMapNavKitLevelPick if lp then lp.shown=false end local went
 local n,w=XY(m[2] or m[1],x,y) local id=m[1] local cx,cy=ns.Nav.MapPos and select(1,ns.Nav.MapPos(id,BOX[m[2] or m[1]].c,n,w)) , ns.Nav.MapPos and select(2,ns.Nav.MapPos(id,BOX[m[2] or m[1]].c,n,w))
 local spot={point=true,mapID=id,x=cx,y=cy,name='pt'} spot=ns.Dest.Deeper(spot,true)
 local ok,e=pcall(ns.PickLevel,spot,function(s) went=s end) lp=OpenMapNavKitLevelPick
 local s if not ok then s='ERROR '..tostring(e) elseif went then s='straight on, below='..tostring(went.below) elseif lp and lp.shown then local o={} for i,b in ipairs(lp.btns) do if b.shown and b.text~='Cancel' then o[#o+1]=b.text:gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','') end end s='POPUP '..table.concat(o,' || ') else s='NOTHING' end
 print(tag,id,string.format('%.1f,%.1f',x,y),s) return s end
