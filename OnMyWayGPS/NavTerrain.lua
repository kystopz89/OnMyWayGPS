--=============================================================================
-- NavTerrain.lua: walking pathfinding over the game's terrain.
-- Adapted from Lodestar (https://github.com/danielcosta42/lodestar, Terrain.lua),
-- Copyright (c) 2026 Daniel Costa, MIT licence: see LICENSE-Lodestar.txt.
-- (Original comments are in Portuguese. World x = north, y = west, in yards.)
--=============================================================================
--=============================================================================
-- Terrain — o caminho a pé pelo terreno do cliente (Terrain0/1.lua, de tools/gen_terrain.py).
-- Grade de 16,7 jd por continente; por célula, a ligação com os 8 vizinhos e se é água funda.
-- A* só na perna a pé, decodificando só os quadrantes por onde a busca passa. Puro.
--
--   ns.Terrain.Path(dados, de, para, maxExpansoes, cederACada) -> { {c,x,y}, ... } ou nil
--   dados = ns.terrain ({ [continente] = { [linha*64+coluna] = RLE } })
--=============================================================================
local ADDON, ns = ...
local TR = {}
ns.Terrain = TR

local TILE = 1600 / 3
local CEL = TILE / 32
local TOPO = 32 * TILE
local W = 64 * 32                      -- células por lado do continente
TR.swim = 25                       -- swimming cost per cell (Lodestar had 2.5); NavKit raises it so routes stay on land
TR.road = 0.4                      -- NavKit: cost of a step between two road cells (one end on road: halfway)
TR.hscale = 0.6                    -- NavKit: A* estimate scale; below 1 so cheap roads are worth a detour, kept
                                   -- above TR.road so the search stays fast (the path is near-best, not perfect)
local SQ2 = math.sqrt(2)
local DIRS = { { -1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 }, { 1, 0 }, { 1, -1 }, { 0, -1 }, { -1, -1 } }
local floor = math.floor

function TR.Cell(x, y) return floor((TOPO - x) / CEL), floor((TOPO - y) / CEL) end
function TR.CellCenter(c, r, col) return { c = c, x = TOPO - (r + 0.5) * CEL, y = TOPO - (col + 0.5) * CEL } end

-- RLE (contagem, valor) -> bytes
function TR.Decode(s)
	local out = {}
	for i = 1, #s - 1, 2 do out[#out + 1] = string.rep(string.char(s:byte(i + 1)), s:byte(i)) end
	return table.concat(out)
end

local cache = setmetatable({}, { __mode = "k" })    -- [grade] = { [quadrante] = bytes | false }
-- NavKit: ground-grid cells with a walkable floor in them (bridges, from Floors.lua): water there
-- is crossed on the bridge, so it counts as land. [grade] = set of r*W+c, or false.
local bridges = setmetatable({}, { __mode = "k" })
function TR.SetBridges(grid, set) if grid then bridges[grid] = set or false end end
-- NavKit: bridges and canals (Data\Bridges.lua, from Tools\roads\gen_bridges.py). A span links a
-- ground cell to another along a bridge deck (over a chasm, a river or a canal), so the walk goes
-- over the bridge whatever is under it: [grade] = { [r*W+c] = { { to = r*W+c, len = cells, road = bool }, ... } }.
-- Canal cells are a city's canal water (Stormwind), not in the ground: swum at CANAL whatever the
-- Swimming switch says (a canal is never the way). [grade] = set of r*W+c.
local spans = setmetatable({}, { __mode = "k" })
local canals = setmetatable({}, { __mode = "k" })
local CANAL = 25
TR.spanSet = spans
-- Reads ns.bridgeSpans[c] / ns.canalCells[c] for continent c's grid (once per grid).
function TR.UseBridgeData(grid, c)
	if not grid or spans[grid] ~= nil then return end
	local list, set = {}, {}
	local s = ns.bridgeSpans and ns.bridgeSpans[c]
	if s then
		local function u32(i) local a, b, d, e = s:byte(i, i + 3) return a + b * 256 + d * 65536 + e * 16777216 end
		for i = 1, #s - 10, 11 do
			local a, b = u32(i), u32(i + 4)
			local lo, hi, fl = s:byte(i + 8, i + 10)
			local len = (lo + hi * 256) / 10 / CEL
			local road = fl % 2 == 1
			list[a] = list[a] or {}
			list[b] = list[b] or {}
			table.insert(list[a], { to = b, len = len, road = road })
			table.insert(list[b], { to = a, len = len, road = road })
		end
	end
	local cs = ns.canalCells and ns.canalCells[c]
	if cs then
		for i = 1, #cs - 3, 4 do
			local a, b, d, e = cs:byte(i, i + 3)
			set[a + b * 256 + d * 65536 + e * 16777216] = true
		end
	end
	spans[grid] = next(list) and list or false
	canals[grid] = next(set) and set or false
end
-- NavKit (batch 28): links walls cut (Floors.lua FL.GroundCuts, from gen_floors' 2-yard walk round
-- buildings and ruins; a gate or a door keeps its link): [grade] = { [r*W+c] = mask, bit d-1 = DIRS[d] }.
local cuts = setmetatable({}, { __mode = "k" })
function TR.SetCuts(grid, set) if grid then cuts[grid] = set or false end end
local function withoutCuts(grid, r, c, conn)
	local C = cuts[grid]
	local m = C and C[r * W + c]
	if not m then return conn end
	for d = 1, 8 do
		local b = 2 ^ (d - 1)
		if m % (b * 2) >= b and conn % (b * 2) >= b then conn = conn - b end
	end
	return conn
end
TR.W = W
local roadLinks = {}
local function info(grid, r, c)
	if r < 0 or c < 0 or r >= W or c >= W then return 0, false end
	local t = floor(r / 32) * 64 + floor(c / 32)
	local cg = cache[grid]
	if not cg then cg = {}; cache[grid] = cg end
	local d = cg[t]
	if d == nil then
		d = grid[t] and TR.Decode(grid[t]) or false
		cg[t] = d
	end
	if not d then return 0, false, false end
	local i = (r % 32) * 32 + c % 32
	local bit = 2 ^ (i % 8)
	local wb = d:byte(1025 + floor(i / 8))
	local rb = d:byte(1153 + floor(i / 8))            -- NavKit: road bits (newer data only)
	local wet = floor(wb / bit) % 2 == 1
	if wet then
		local b = bridges[grid]
		if b and b[r * W + c] then wet = false end
	end
	-- NavKit: a city canal (4th value: swum at CANAL, not at the Swimming switch's cost)
	local cn = canals[grid]
	local canal = cn and cn[r * W + c] or false
	if canal then wet = true end
	local road = rb ~= nil and floor(rb / bit) % 2 == 1
	if not road then
		local rx = roadLinks[grid]
		if rx and rx[r * W + c] then road = true end
	end
	return withoutCuts(grid, r, c, d:byte(i + 1)), wet, road, canal
end
TR.Info = info

-- NavKit (batch 30): road links (Data/RoadLinks.lua, Tools/roads/gen_road_links.py). A road at a
-- slight angle is stored as a dashed line of road cells; the plain cells in its gaps count as road.
function TR.SetRoadLinks(grid, list)
	if not grid or roadLinks[grid] then return end
	local set = {}
	for i = 1, list and #list or 0 do set[list[i]] = true end
	roadLinks[grid] = set
end

-- Fila de prioridade: heap 4-ário num vetor só, com o par (prioridade, chave) lado a lado.
local function novaFila()
	local v, n = {}, 0
	local q = {}
	function q.poe(f, k)
		n = n + 1
		local i = n
		while i > 1 do
			local pai = math.floor((i - 2) / 4) + 1
			if v[2 * pai - 1] <= f then break end
			v[2 * i - 1], v[2 * i] = v[2 * pai - 1], v[2 * pai]
			i = pai
		end
		v[2 * i - 1], v[2 * i] = f, k
	end
	function q.tira()
		local topo = v[2]
		local f, k = v[2 * n - 1], v[2 * n]
		v[2 * n - 1], v[2 * n] = nil, nil
		n = n - 1
		if n == 0 then return topo end
		local i = 1
		while true do
			local filho, ff = nil, f
			local c0 = 4 * (i - 1) + 2
			for c = c0, math.min(c0 + 3, n) do
				if v[2 * c - 1] < ff then filho, ff = c, v[2 * c - 1] end
			end
			if not filho then break end
			v[2 * i - 1], v[2 * i] = v[2 * filho - 1], v[2 * filho]
			i = filho
		end
		v[2 * i - 1], v[2 * i] = f, k
		return topo
	end
	function q.vazia() return n == 0 end
	return q
end
TR.NewQueue = novaFila

-- célula passável mais perto de (r, c), até 2 células (o ponto pode cair num prédio, numa ponte)
local function ajusta(grid, r, c)
	if info(grid, r, c) ~= 0 then return r, c end
	local br, bc, bd
	for dr = -2, 2 do
		for dc = -2, 2 do
			local d = dr * dr + dc * dc
			if (not bd or d < bd) and info(grid, r + dr, c + dc) ~= 0 then br, bc, bd = r + dr, c + dc, d end
		end
	end
	return br, bc
end

local PASSO = {}                       -- (dr, dc) -> índice em DIRS
for d, rc in ipairs(DIRS) do PASSO[(rc[1] + 1) * 3 + rc[2] + 2] = d end

-- A reta de centro a centro, de (r0,c0) a (r1,c1), célula a célula (na quina exata, em
-- diagonal): nil se algum passo não liga; senão quantas células de água cruza.
local function reta(grid, r0, c0, r1, c1)
	local ar, ac = math.abs(r1 - r0), math.abs(c1 - c0)
	local sr, sc = r1 > r0 and 1 or -1, c1 > c0 and 1 or -1
	local tr = ar > 0 and 0.5 / ar or math.huge          -- "tempo" até a próxima borda de linha/coluna
	local tc = ac > 0 and 0.5 / ac or math.huge
	local r, c, agua, fora = r0, c0, 0, 0
	while r ~= r1 or c ~= c1 do
		local mr, mc = 0, 0
		if math.abs(tr - tc) < 1e-9 then
			mr, mc, tr, tc = sr, sc, tr + 1 / ar, tc + 1 / ac
		elseif tr < tc then
			mr, tr = sr, tr + 1 / ar
		else
			mc, tc = sc, tc + 1 / ac
		end
		local d = PASSO[(mr + 1) * 3 + mc + 2]
		if info(grid, r, c) % 2 ^ d < 2 ^ (d - 1) then return nil end
		local cn = canals[grid]                        -- NavKit: no slipping between two canal cells
		if cn and mr ~= 0 and mc ~= 0 and cn[(r + mr) * W + c] and cn[r * W + c + mc] then return nil end
		r, c = r + mr, c + mc
		local _, w, estrada = info(grid, r, c)
		if w then agua = agua + 1 end
		if not estrada then fora = fora + 1 end        -- NavKit: cells off the road
	end
	return agua, fora
end

local LONGE, VERTICES = 40, 10           -- até onde o fio tenta alcançar: células (~670 jd), vértices

-- (NavKit: bridge spans are left out here on purpose: the map data has many small closed patches
-- that a span joins to somewhere far off, and the old jump out of them is the better way there.)
-- Ilha: região fechada pequena da grade — vila, morro de prédio, cais —, que no jogo se liga
-- ao resto por rampa, ponte ou porta, construções que o terreno não tem. Quase metade dos
-- mestres de voo cai numa. O caminho sai dela (ou chega nela) saltando em reta o pedaço que
-- falta, até SALTO células.
local ILHA, SALTO, PARADO = 3000, 20, 3000   -- células; células; expansões sem chegar mais perto

-- as células ligadas a (r, c) e se a região acaba antes de `ILHA` (é ilha)
local function regiao(grid, r, c)
	local k0 = r * W + c
	local set, q, i = { [k0] = true }, { k0 }, 1
	while q[i] do
		if #q >= ILHA then return set, false end
		local k = q[i]
		i = i + 1
		local kr, kc = floor(k / W), k % W
		local conn = info(grid, kr, kc)
		for d = 1, 8 do
			local nr, nc = kr + DIRS[d][1], kc + DIRS[d][2]
			local nk = nr * W + nc
			if conn % 2 ^ d >= 2 ^ (d - 1) and nr >= 0 and nc >= 0 and nr < W and nc < W and not set[nk] then
				set[nk] = true
				q[#q + 1] = nk
			end
		end
	end
	return set, true
end

-- a célula passável fora de `set` mais perto de (r, c), até SALTO
local function saida(grid, r, c, set)
	local br, bc, bd
	for raio = 1, SALTO do
		for dr = -raio, raio do
			for dc = -raio, raio do
				local d = dr * dr + dc * dc
				if math.max(math.abs(dr), math.abs(dc)) == raio and (not bd or d < bd)
					and not set[(r + dr) * W + c + dc] and info(grid, r + dr, c + dc) ~= 0 then
					br, bc, bd = r + dr, c + dc, d
				end
			end
		end
		if bd and bd <= raio * raio then return br, bc end   -- os anéis seguintes ficam mais longe
	end
	return br, bc
end

-- saindo da ilha de (r, c): a célula livre mais perto que não seja outra ilha (vilas em
-- platôs vizinhos), ou a da região do destino `goal`
local function sai(grid, r, c, set, goal)
	for _ = 1, 6 do
		local er, ec = saida(grid, r, c, set)
		if not er then return nil end
		local s2, ilha = regiao(grid, er, ec)
		if not ilha or s2[goal] then return er, ec end
		for k in pairs(s2) do set[k] = true end
	end
end

-- Caminho de `de` a `para` ({c,x,y}, mesmo continente). nil se não há (fora da grade, sem
-- passagem entre regiões grandes ou busca grande demais): quem chama volta à reta. Ponta
-- numa ilha salta em reta até a borda dela. `ceder`, numa corrotina: a cada tantas
-- expansões (número) ou quando a função disser (orçamento de tempo), cede a vez — não trava
-- o quadro.
local function PathOnce(dados, de, para, maxExp, ceder, swim)
	swim = swim or TR.swim
	if not (de and para and de.c == para.c and dados) then return nil end
	local grid = dados[de.c]
	if not grid then return nil end
	local sr0, sc0 = TR.Cell(de.x, de.y)
	local gr0, gc0 = TR.Cell(para.x, para.y)
	local sr, sc = ajusta(grid, sr0, sc0)
	local gr, gc = ajusta(grid, gr0, gc0)
	sr, sc, gr, gc = sr or sr0, sc or sc0, gr or gr0, gc or gc0   -- bloqueada de tudo: ilha vazia
	-- ilhas: o jogador sai da dele pela célula livre mais perto; para a do destino, a busca
	-- fica com a célula que mais chegou perto
	local doIni, ilhaIni = regiao(grid, sr, sc)
	local ilhaFim = false
	if not doIni[gr * W + gc] then
		if ilhaIni then
			sr, sc = sai(grid, sr, sc, doIni, gr * W + gc)
			if not sr then return nil end
		end
		ilhaFim = select(2, regiao(grid, gr, gc))
	end
	local start, goal = sr * W + sc, gr * W + gc
	local function h(r, c)
		local dr, dc = math.abs(r - gr), math.abs(c - gc)
		return CEL * (math.max(dr, dc) + (SQ2 - 1) * math.min(dr, dc)) * TR.hscale
	end
	local fila = novaFila()
	local g, came, fechado = { [start] = 0 }, {}, {}
	fila.poe(h(sr, sc), start)
	local exp, achou = 0, start == goal
	local perto, pertoH, parado = start, h(sr, sc), 0
	local porFuncao = type(ceder) == "function"
	local spanOf = spans[grid] or nil
	local canalOf = canals[grid] or nil
	while not achou and not fila.vazia() do
		local k = fila.tira()
		if k == goal then
			achou = true
		elseif not fechado[k] then
			fechado[k] = true
			exp = exp + 1
			if exp > maxExp then break end
			local r, c = floor(k / W), k % W
			if ilhaFim then                              -- já na borda da ilha e sem avançar: chega
				local hk = h(r, c)
				if hk < pertoH then
					perto, pertoH, parado = k, hk, 0
				else
					parado = parado + 1
					if parado > PARADO and pertoH <= SALTO * CEL then break end
				end
			end
			if ceder and coroutine.running() then
				if porFuncao then
					if exp % 256 == 0 and ceder() then coroutine.yield() end
				elseif exp % ceder == 0 then
					coroutine.yield()
				end
			end
			local conn, _, naEstrada = info(grid, r, c)
			for d = 1, 8 do
				local nr, nc = r + DIRS[d][1], c + DIRS[d][2]
				-- (NavKit: a diagonal step between two canal cells would slip through the canal's corner)
				if conn % 2 ^ d >= 2 ^ (d - 1) and nr >= 0 and nc >= 0 and nr < W and nc < W
					and not (canalOf and d % 2 == 0 and canalOf[nr * W + c] and canalOf[r * W + nc]) then
					local nk = nr * W + nc
					if not fechado[nk] then
						local _, agua, estrada, canal = info(grid, nr, nc)
						local custo = agua and (canal and CANAL or swim) or 1
						if agua then
						elseif estrada and naEstrada then custo = TR.road
						elseif estrada or naEstrada then custo = (1 + TR.road) / 2 end
						local ng = g[k] + (d % 2 == 0 and CEL * SQ2 or CEL) * custo
						if not g[nk] or ng < g[nk] then
							g[nk], came[nk] = ng, k
							fila.poe(ng + h(nr, nc), nk)
						end
					end
				end
			end
			-- NavKit: over a bridge to the far end (the deck's walk; a road bridge costs as road)
			local sp = spanOf and spanOf[k]
			for j = 1, sp and #sp or 0 do
				local s = sp[j]
				local nk = s.to
				if not fechado[nk] then
					local ng = g[k] + CEL * s.len * (s.road and TR.road or 1)
					if not g[nk] or ng < g[nk] then
						g[nk], came[nk] = ng, k
						fila.poe(ng + h(floor(nk / W), nk % W), nk)
					end
				end
			end
		end
	end
	local fim = goal
	if not achou then
		if not (ilhaFim and pertoH <= SALTO * CEL) then return nil end
		fim = perto
	end
	local inv, k = {}, fim
	while k do
		inv[#inv + 1] = k
		k = came[k]
	end
	local nado = 0                               -- NavKit: cells swum (not city canals)
	local cel, molh, fora = {}, { [0] = 0 }, { [0] = 0 }   -- do início ao fim; água acumulada; NavKit: off-road cells
	for i = #inv, 1, -1 do
		local n = #cel + 1
		cel[n] = inv[i]
		local _, w, estrada, cn = info(grid, floor(inv[i] / W), inv[i] % W)
		molh[n] = molh[n - 1] + (w and 1 or 0)
		if w and not cn then nado = nado + 1 end
		fora[n] = fora[n - 1] + (estrada and 0 or 1)
	end
	-- puxa o fio: de cada vértice (posições em `cel`), reta até o mais adiante (até `alcance`)
	-- que se alcança sem passo travado nem mais água que o caminho por ali
	local function puxa(idx, alcance)
		local out, i = { idx[1] }, 1
		while i < #idx do
			local a = cel[idx[i]]
			local melhor = i + 1
			for j = math.min(#idx, i + alcance), i + 2, -1 do
				local b = cel[idx[j]]
				local w, f = reta(grid, floor(a / W), a % W, floor(b / W), b % W)
				-- (NavKit: nor more off-road cells, so the line keeps to a road the path follows)
				if w and w <= molh[idx[j]] - molh[idx[i]] and f <= fora[idx[j]] - fora[idx[i]] + 1 then melhor = j; break end
			end
			out[#out + 1] = idx[melhor]
			i = melhor
			if porFuncao and coroutine.running() and ceder() then coroutine.yield() end
		end
		return out
	end
	-- célula a célula some a escadinha das 8 direções; depois, entre os vértices, o L que o A*
	-- devolve em campo aberto (empate de custo), longo demais para a primeira janela
	local todos = {}
	for n = 1, #cel do todos[n] = n end
	local v = puxa(puxa(todos, LONGE), VERTICES)
	-- NavKit: steps taken over a bridge (cells not side by side): the stretch of the line that holds
	-- one is on the deck (TR.Wet leaves it out: the water under a bridge isn't swum)
	local hop = {}
	for n = 2, #cel do
		local dr, dc = floor(cel[n] / W) - floor(cel[n - 1] / W), cel[n] % W - cel[n - 1] % W
		if dr > 1 or dr < -1 or dc > 1 or dc < -1 then hop[n] = true end
	end
	-- o primeiro ponto é o jogador, o último o destino; ponta ajustada (prédio, parede) passa
	-- antes pelo centro da célula livre, para não cortar o que a bloqueou
	local pts = { { c = de.c, x = de.x, y = de.y } }
	local r, c = TR.Cell(de.x, de.y)
	if r ~= sr or c ~= sc then pts[2] = TR.CellCenter(de.c, sr, sc) end
	-- NavKit (batch 35): the start was in a small closed pocket (walls, a ledge) and the search jumped
	-- out of it in a straight line: that stretch is a guess too, drawn dotted like the end's
	if pts[2] and (pts[2].x - de.x) ^ 2 + (pts[2].y - de.y) ^ 2 > 25 * 25 then pts[1].gapAfter = true end
	for n = 2, #v - 1 do
		local p = TR.CellCenter(de.c, floor(cel[v[n]] / W), cel[v[n]] % W)
		for m = v[n - 1] + 1, v[n] do if hop[m] then p.span = true break end end
		pts[#pts + 1] = p
	end
	local fr, fc = floor(fim / W), fim % W
	r, c = TR.Cell(para.x, para.y)
	-- (the last stretch, to the end cell, may be over a bridge too)
	local lastHop = false
	for m = (v[#v - 1] or #cel) + 1, #v > 1 and v[#v] or 0 do if hop[m] then lastHop = true break end end
	if #cel > 1 and (r ~= fr or c ~= fc) then
		pts[#pts + 1] = TR.CellCenter(de.c, fr, fc)
		pts[#pts].span = lastHop or nil
		lastHop = false
	end
	-- NavKit: the search stopped short (the end is up a slope or on a ledge the map has walled off):
	-- the stretch from here to the end is a guess, drawn dotted with a "find a way up" hint
	if not achou and #pts >= 2 and (pts[#pts].x - para.x) ^ 2 + (pts[#pts].y - para.y) ^ 2 > 25 * 25 then
		pts[#pts].gapAfter = true
	end
	pts[#pts + 1] = { c = para.c, x = para.x, y = para.y, span = lastHop or nil }
	-- NavKit: what the way costs (road steps count less; a stretch the search didn't reach counts as
	-- straight walking) and how far it goes before it first steps on a road (nil = never), so
	-- Floors.lua can weigh several ways out of a building or city against each other
	local fr2, fc2 = TR.Cell(para.x, para.y)
	pts.cost = (g[fim] or 0) + CEL * math.sqrt((fr2 - floor(fim / W)) ^ 2 + (fc2 - fim % W) ^ 2)
	for n = 1, #cel do
		if fora[n] < n then pts.roadAt = (n - 1) * CEL break end
	end
	for n = #cel, 1, -1 do                       -- (and, the other way, before it ends)
		if fora[n] == fora[n - 1] then pts.roadEnd = (#cel - n) * CEL break end
	end
	pts.swum = nado
	return pts
end

-- NavKit (batch 30): with Swimming off, a swim costs SWIM_OFF-fold, so a route keeps to land when
-- it can. Where it can't (an island like Fenris Isle), that only sends it round the lake to save a
-- few yards of water: so when the best way still swims, it's worked out again at the normal swim
-- cost and that one is taken unless it swims more than SWIM_MORE cells (about 100 yd) further.
local SWIM_ON, SWIM_MORE = 2.5, 6
function TR.Path(dados, de, para, maxExp, ceder)
	local p = PathOnce(dados, de, para, maxExp, ceder)
	if p and (p.swum or 0) > 0 and TR.swim > SWIM_ON then
		local q = PathOnce(dados, de, para, maxExp, ceder, SWIM_ON)
		if q and q.swum <= p.swum + SWIM_MORE then return q end
	end
	return p
end

-- No caminho `path`, a partir do ponto mais perto do jogador: o ponto `look` jardas adiante
-- (para onde a seta aponta) e quanto falta até o fim, pelo caminho. Devolve x, y, falta, a
-- distância do jogador ao caminho e o índice do próximo ponto.
local LEVEL_GAP, LEVEL_PEN = 6, 60
-- (batch 37) from LEVEL_NEAR yards apart up to LEVEL_GAP it counts a little: LEVEL_STEP per yard
-- (the walkway in the Brill inn is 5 yards over the ground floor; a railing or a step isn't a level)
local LEVEL_NEAR, LEVEL_STEP = 3, 10
-- NavKit (batch 37): the height of each path point, as a range lo..hi. A floor point has its own. A
-- ground point has none in the data, so it takes the nearest floor point's along the path: the same
-- height for FLAT_YD yards of walking (a building's ground floor, its doorstep), then SLOPE yards
-- more either way per yard walked (hills). Nil where the path has no floor point, or past a gap.
local FLAT_YD, SLOPE = 20, 0.5
local function Levels(path)
	local L = path.levels
	if L and L.n == #path then return L end
	L = { n = #path, lo = {}, hi = {} }
	local near = {}
	local function pass(first, last, step)
		local z, d, prev
		for i = first, last, step do
			local p = path[i]
			if prev then
				local gap = step > 0 and prev.gapAfter or step < 0 and p.gapAfter
				if gap or (prev.c or 0) ~= (p.c or 0) then z = nil
				elseif z then d = d + math.sqrt((p.x - prev.x) ^ 2 + (p.y - prev.y) ^ 2) end
			end
			-- (batch 43: a Collision Routes point off the known floors (`wg`) has its own height too: the
			-- one at the foot of the Brill inn's stairs took the stairs' height, so the last stretch to
			-- Renee counted as your level and the line jumped to it from the first step)
			if (p.fl or p.wg) and p.z then z, d = p.z, 0 end
			if z and (not near[i] or d < near[i]) then
				local s = math.max(0, d - FLAT_YD) * SLOPE
				near[i], L.lo[i], L.hi[i] = d, z - s, z + s
			end
			prev = p
		end
	end
	pass(1, #path, 1)
	pass(#path, 1, -1)
	path.levels = L
	return L
end
TR.Levels = Levels
function TR.Ahead(path, pos, look, from, z, upFar)
	-- NavKit (batch 35): `upFar(p)` = true for a point on an upper floor (not at the ground's level).
	-- On the ground (z nil) a stretch with both ends up there counts as LEVEL_PEN further away too:
	-- inside the Brill inn the walkway right over you used to be "nearest" and the stairs part of
	-- the route was skipped for good.
	-- NavKit: `from` = the first segment to consider (the ones before it are already walked), so a
	-- path that winds back near itself (stairs, ramps) doesn't jump back to its start.
	-- `z` = the height of the floor you're on (nil = the ground or not known): a stretch of the path
	-- on another level (all of it more than LEVEL_GAP yards above or below you) counts as LEVEL_PEN
	-- yards further away (less when it's nearer your level), so standing right above the end of the route (a bank under you) doesn't
	-- put you at the end of it.
	-- (batch 37) The ground part of a path counts too, by the height of the floor it leads from or to
	-- (Levels): upstairs in the Brill inn, the way to Innkeeper Renee passes over the ground floor
	-- right under the walkway, and that part used to be "nearest", so the stairs were skipped.
	local L = z and Levels(path)
	local bi, bt, bd, best = 1, 0, math.huge, math.huge
	for i = math.max(1, math.min(from or 1, #path - 1)), #path - 1 do
		local a, b = path[i], path[i + 1]
		local vx, vy = b.x - a.x, b.y - a.y
		local l2 = vx * vx + vy * vy
		local t = l2 > 0 and math.max(0, math.min(1, ((pos.x - a.x) * vx + (pos.y - a.y) * vy) / l2)) or 0
		local px, py = a.x + vx * t, a.y + vy * t
		local d = (pos.x - px) ^ 2 + (pos.y - py) ^ 2
		local score = math.sqrt(d)
		if L and L.lo[i] and L.lo[i + 1] then
			local gap = math.max(math.min(L.lo[i], L.lo[i + 1]) - z, z - math.max(L.hi[i], L.hi[i + 1]))
			if gap > LEVEL_GAP then score = score + LEVEL_PEN
			elseif gap > LEVEL_NEAR then score = score + (gap - LEVEL_NEAR) * LEVEL_STEP end
		end
		if not z and upFar and upFar(a) and upFar(b) then score = score + LEVEL_PEN end
		if score < best then bi, bt, bd, best = i, t, d, score end
	end
	local a, b = path[bi], path[bi + 1] or path[bi]
	local x, y = a.x + (b.x - a.x) * bt, a.y + (b.y - a.y) * bt
	local falta, ax, ay, resto = 0, nil, nil, look
	local i = bi
	while path[i + 1] do
		local nx, ny = path[i + 1].x, path[i + 1].y
		local seg = math.sqrt((nx - x) ^ 2 + (ny - y) ^ 2)
		falta = falta + seg
		if not ax then
			if seg >= resto and seg > 0 then
				ax, ay = x + (nx - x) * resto / seg, y + (ny - y) * resto / seg
			else
				resto = resto - seg
			end
		end
		x, y, i = nx, ny, i + 1
	end
	return ax or path[#path].x, ay or path[#path].y, falta, math.sqrt(bd), bi + 1
end

-- How many 16.7-yard steps of a polyline (list of {c,x,y}) are in deep water, ignoring walls.
-- Returns wet, total. Used to refuse a route that swims when the way over land is just blocked in the data.
-- Does path pts swim a lot where the straight line doesn't? Then it's the map data's walls, not a real
-- way (a coast with no gap in it). The straight line is measured between the first and last points on
-- the ground: a leg that starts on Undercity's floors has none of its water under it, so measured
-- from there the lake to Fenris Isle looked like no water at all.
function TR.SwimsTooMuch(dados, pts)
	if pts.swim then return false end      -- (a Collision Routes path: its walls and water are the real ones)
	local pw = TR.Wet(dados, pts)
	if pw < 8 then return false end
	local a, b
	for i = 1, #pts do if not pts[i].fl then a = pts[i] break end end
	for i = #pts, 1, -1 do if not pts[i].fl then b = pts[i] break end end
	local lw = (a and b and a ~= b) and TR.Wet(dados, { a, b }) or 0
	return pw > lw * 2 + 4
end

-- NavKit (batch 35): the longest run of open water a path swims, in 16.7-yard steps (not city
-- canals, not stretches on floors or over bridges). Swimming off and a found way that still swims
-- this much: there was no dry way (an island), and the stop is unavailable without Swimming.
function TR.SwimRun(dados, pts)
	if pts and pts.swim then return math.floor(pts.swim.yd / CEL) end      -- (Collision Routes: WalkGrid.lua)
	local grid = dados and pts and pts[1] and dados[pts[1].c]
	if not grid then return 0 end
	local run, best = 0, 0
	for i = 2, #pts do
		local a, b = pts[i - 1], pts[i]
		if a.fl or b.fl or b.span then
			run = 0
		else
			local len = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
			local n = math.max(1, math.floor(len / CEL))
			for s = (i == 2) and 0 or 1, n do
				local t = s / n
				local r, c = TR.Cell(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
				local _, agua, _, canal = info(grid, r, c)
				if agua and not canal then
					run = run + 1
					if run > best then best = run end
				else
					run = 0
				end
			end
		end
	end
	return best
end

function TR.Wet(dados, pts)
	local grid = dados and pts and pts[1] and dados[pts[1].c]
	if not grid then return 0, 0 end
	local wet, tot = 0, 0
	for i = 2, #pts do
		local a, b = pts[i - 1], pts[i]
		-- (a stretch walked on floors, e.g. under Undercity, isn't in the water shown above it; nor is
		-- one over a bridge)
		local len = (a.fl or b.fl or b.span) and -1 or math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
		local n = len < 0 and -1 or math.max(1, math.floor(len / CEL))
		for s = 0, n do
			local t = s / n
			local r, c = TR.Cell(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
			local _, agua = info(grid, r, c)
			tot = tot + 1
			if agua then wet = wet + 1 end
		end
	end
	return wet, tot
end
