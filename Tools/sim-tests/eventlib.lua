-- e2elib with every frame kept (ALLF), so a sim can send game events to the add-on's frames
local src=io.open('e2elib.lua'):read('*a')
local n src,n=src:gsub('CreateFrame=function%(%) return stub%(%) end','ALLF={} CreateFrame=function() local f=stub() ALLF[#ALLF+1]=f return f end',1) assert(n==1)
assert(loadstring(src,'e2elib'))(...)
function FIRE(e,...) for _,f in ipairs(ALLF) do local h=f.scripts and f.scripts.OnEvent if h then pcall(h,f,e,...) end end end
