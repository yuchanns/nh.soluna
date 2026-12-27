-- World-anchored compact pixel context bubble (ui.signal + ui.view Yoga)
-- and rotated 8-direction isometric targeting compass for NetHack getdir() prompts.
local math_abs <const> = math.abs
local math_atan <const> = math.atan
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local coords <const> = require "world.coords"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local quad <const> = matquad.quad
local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row
local MAP_W <const> = coords.MAP_W
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local EFLAG_PEACEFUL <const> = 1
local EFLAG_CONTAINER <const> = 2

-- Terrain enums matching clibs/nhbridge/nh_runtime.h
local T_OPEN_DOOR <const> = 6
local T_CLOSED_DOOR <const> = 7
local T_STAIRS_UP <const> = 9
local T_STAIRS_DOWN <const> = 10
local T_FOUNTAIN <const> = 11
local T_ALTAR <const> = 12
local T_SINK <const> = 13
local T_THRONE <const> = 14

local MAX_BTNS <const> = 6
local BTN_IDS <const> = table_create(MAX_BTNS, 0)
for i = 1, MAX_BTNS do
	BTN_IDS[i] = "wcb_" .. i
end

-- NetHack movementdir slots 1..8 matching src/nh/input.lua (1=W,2=NW,3=N,4=NE,5=E,6=SE,7=S,8=SW)
local COMPASS_DIRS <const> = {
	{ slot = 1, dx = -1, dy =  0 },
	{ slot = 2, dx = -1, dy = -1 },
	{ slot = 3, dx =  0, dy = -1 },
	{ slot = 4, dx =  1, dy = -1 },
	{ slot = 5, dx =  1, dy =  0 },
	{ slot = 6, dx =  1, dy =  1 },
	{ slot = 7, dx =  0, dy =  1 },
	{ slot = 8, dx = -1, dy =  1 },
}

-- Map quantized (sx, sy) in {-1, 0, 1} to NetHack direction slot (1..8, 0 for self).
local function delta_to_dir_slot(dx, dy)
	if dx == 0 and dy == 0 then
		return 0
	end
	local sx, sy
	if dx > 2 * math_abs(dy) then
		sx, sy = 1, 0
	elseif dy > 2 * math_abs(dx) then
		sx, sy = 0, 1
	elseif dx < -2 * math_abs(dy) then
		sx, sy = -1, 0
	elseif dy < -2 * math_abs(dx) then
		sx, sy = 0, -1
	else
		sx = dx > 0 and 1 or (dx < 0 and -1 or 0)
		sy = dy > 0 and 1 or (dy < 0 and -1 or 0)
	end
	if sx == -1 and sy ==  0 then return 1 end
	if sx == -1 and sy == -1 then return 2 end
	if sx ==  0 and sy == -1 then return 3 end
	if sx ==  1 and sy == -1 then return 4 end
	if sx ==  1 and sy ==  0 then return 5 end
	if sx ==  1 and sy ==  1 then return 6 end
	if sx ==  0 and sy ==  1 then return 7 end
	if sx == -1 and sy ==  1 then return 8 end
	return 0
end

-- Strictly read-only player-visible tile inspection (never peeks unexplored vis == 0).
local function inspect_tile(world, tx, ty)
	if not world or not world.ready or not tx or not ty then
		return 0, 0, nil, nil, nil
	end
	local idx <const> = ty * MAP_W + tx + 1
	local vis <const> = world.vis and world.vis[idx] or 0
	if vis == 0 then
		return 0, 0, nil, nil, nil
	end
	local packed <const> = world.terrain and world.terrain[idx] or 0
	local terr <const> = packed & 0xff
	local mon, item, trap = nil, nil, nil
	local ents <const> = world.entities
	if ents then
		for i = 1, #ents do
			local e <const> = ents[i]
			if e.x == tx and e.y == ty then
				local k <const> = e.kind
				if (k == 1 or k == 2) and vis == 2 then
					mon = e
				elseif k == 3 then
					item = e
				elseif k == 4 then
					trap = e
				end
			end
		end
	end
	return vis, terr, mon, item, trap
end

local function is_peaceful_entity(mon)
	if not mon then return false end
	return mon.kind == 2 or (((mon.flags or 0) & EFLAG_PEACEFUL) ~= 0)
end

local function is_container_entity(item)
	if not item then return false end
	return ((item.flags or 0) & EFLAG_CONTAINER) ~= 0
end

local function build_tile_actions(world, tx, ty)
	local hero <const> = world and world.ready and world.hero or nil
	if not hero then
		return nil, nil
	end
	local dx <const> = tx - (hero.x or 0)
	local dy <const> = ty - (hero.y or 0)
	local dist <const> = math_max(math_abs(dx), math_abs(dy))
	if dist > 1 then
		return nil, nil
	end
	local vis <const>, terr <const>, mon <const>, item <const>, trap <const> = inspect_tile(world, tx, ty)
	if vis == 0 then
		return nil, nil
	end

	-- Hostile adjacent monster -> immediate 1-tap melee attack (never delay with popup).
	if dist == 1 and mon and not is_peaceful_entity(mon) then
		return nil, "attack"
	end

	local acts <const> = table_create(MAX_BTNS, 0)
	local n = 0
	local function add(id, key, primary, step_act)
		if n >= MAX_BTNS then return end
		n = n + 1
		acts[n] = { id = id, key = key, primary = primary == true, step_act = step_act }
	end

	local title_key = nil
	if dist == 1 then
		if mon and is_peaceful_entity(mon) then
			title_key = (mon.kind == 2) and "hud.ctx.pet" or "hud.ctx.npc"
			add("chat", "hud.ctx.talk", true)
			add("move", "hud.ctx.swap", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_CLOSED_DOOR then
			title_key = "hud.ctx.closed_door"
			add("open", "hud.ctx.open", true)
			if hero.has_lock_tool then
				add("unlock", "hud.ctx.unlock", false)
			end
			add("kick", "hud.ctx.kick", false)
			add("untrap", "hud.ctx.untrap", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_OPEN_DOOR then
			title_key = "hud.ctx.open_door"
			add("move", "hud.ctx.move", true)
			add("close", "hud.ctx.close", false)
			add("look", "hud.ctx.look", false)
		elseif trap then
			title_key = "hud.ctx.trap"
			add("untrap", "hud.ctx.disarm", true)
			add("idtrap", "hud.ctx.examine", false)
			add("move", "hud.ctx.step_on", false)
		elseif terr == T_STAIRS_UP then
			title_key = "hud.ctx.stairs_up"
			add("step_act", "hud.act.stairs_up", true, "up")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_STAIRS_DOWN then
			title_key = "hud.ctx.stairs_down"
			add("step_act", "hud.act.stairs_down", true, "down")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_FOUNTAIN then
			title_key = "hud.ctx.fountain"
			add("step_act", "hud.act.drink", true, "drink")
			add("step_act", "hud.ctx.dip", false, "dip")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_ALTAR then
			title_key = "hud.ctx.altar"
			add("step_act", "hud.act.offer", true, "offer")
			add("step_act", "hud.ctx.pray", false, "pray")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_SINK then
			title_key = "hud.ctx.sink"
			add("step_act", "hud.act.drink", true, "drink")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_THRONE then
			title_key = "hud.ctx.throne"
			add("step_act", "hud.act.sit", true, "sit")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		elseif is_container_entity(item) then
			title_key = "hud.ctx.container"
			add("step_act", "hud.act.loot", true, "loot")
			add("step_act", "hud.ctx.tip", false, "tip")
			add("move", "hud.ctx.step_on", false)
			add("look", "hud.ctx.look", false)
		else
			return nil, nil
		end
	else
		-- Self tile (dist == 0): inspect world.underfoot_kind (hero glyph covers underfoot entities).
		local uf <const> = world.underfoot_kind
		if terr == T_STAIRS_UP or uf == "stairs_up" then
			title_key = "hud.ctx.stairs_up"
			add("up", "hud.act.stairs_up", true)
			add("look", "hud.ctx.look", false)
		elseif terr == T_STAIRS_DOWN or uf == "stairs_down" then
			title_key = "hud.ctx.stairs_down"
			add("down", "hud.act.stairs_down", true)
			add("look", "hud.ctx.look", false)
		elseif uf == "container" or is_container_entity(item) then
			title_key = "hud.ctx.container"
			add("loot", "hud.act.loot", true)
			add("tip", "hud.ctx.tip", false)
			add("pickup", "hud.act.pickup", false)
			add("look", "hud.ctx.look", false)
		elseif uf == "item" or item then
			title_key = "hud.ctx.item"
			add("pickup", "hud.act.pickup", true)
			add("look", "hud.ctx.look", false)
		elseif terr == T_FOUNTAIN or uf == "fountain" then
			title_key = "hud.ctx.fountain"
			add("drink", "hud.act.drink", true)
			add("dip", "hud.ctx.dip", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_ALTAR or uf == "altar" then
			title_key = "hud.ctx.altar"
			add("offer", "hud.act.offer", true)
			add("pray", "hud.ctx.pray", false)
			add("look", "hud.ctx.look", false)
		elseif terr == T_SINK or uf == "sink" then
			title_key = "hud.ctx.sink"
			add("drink", "hud.act.drink", true)
			add("look", "hud.ctx.look", false)
		elseif terr == T_THRONE or uf == "throne" then
			title_key = "hud.ctx.throne"
			add("sit", "hud.act.sit", true)
			add("look", "hud.ctx.look", false)
		elseif uf == "trap" or trap then
			title_key = "hud.ctx.trap"
			add("untrap", "hud.ctx.disarm", true)
			add("look", "hud.ctx.look", false)
		else
			return nil, nil
		end
	end

	return {
		tx = tx,
		ty = ty,
		hero_x = hero.x,
		hero_y = hero.y,
		dnum = world.dnum,
		dlevel = world.dlevel,
		title_key = title_key,
		actions = acts,
		count = n,
	}, "bubble"
end

-- 8 hand-pixelled 9x9 directional arrows (offsets -4..4) indexed by screen octant 0..7
-- (0=E, 1=SE, 2=S, 3=SW, 4=W, 5=NW, 6=N, 7=NE) for razor-sharp pixel art at every rotation angle.
local OCT_ARROWS <const> = {
	[0] = { -- E ->
		-3, 0, -2, 0, -1, 0, 0, 0, 1, 0, 2, 0, 3, 0,
		1, -2, 2, -1, 1, 2, 2, 1,
		-3, -1, -2, -1, -1, -1, 0, -1, 1, -1,
	},
	[1] = { -- SE
		-3, -3, -2, -2, -1, -1, 0, 0, 1, 1, 2, 2, 3, 3,
		-2, -3, -1, -2, 0, -1, 1, 0, 2, 1,
		3, 0, 3, 1, 3, 2, 0, 3, 1, 3, 2, 3,
	},
	[2] = { -- S
		0, -3, 0, -2, 0, -1, 0, 0, 0, 1, 0, 2, 0, 3,
		-1, -3, -1, -2, -1, -1, -1, 0, -1, 1,
		-2, 1, -1, 2, 2, 1, 1, 2,
	},
	[3] = { -- SW
		3, -3, 2, -2, 1, -1, 0, 0, -1, 1, -2, 2, -3, 3,
		2, -3, 1, -2, 0, -1, -1, 0, -2, 1,
		-3, 0, -3, 1, -3, 2, 0, 3, -1, 3, -2, 3,
	},
	[4] = { -- W <-
		3, 0, 2, 0, 1, 0, 0, 0, -1, 0, -2, 0, -3, 0,
		-1, -2, -2, -1, -1, 2, -2, 1,
		3, -1, 2, -1, 1, -1, 0, -1, -1, -1,
	},
	[5] = { -- NW
		3, 3, 2, 2, 1, 1, 0, 0, -1, -1, -2, -2, -3, -3,
		3, 2, 2, 1, 1, 0, 0, -1, -1, -2,
		-3, 0, -3, -1, -3, -2, 0, -3, -1, -3, -2, -3,
	},
	[6] = { -- N
		0, 3, 0, 2, 0, 1, 0, 0, 0, -1, 0, -2, 0, -3,
		-1, 3, -1, 2, -1, 1, -1, 0, -1, -1,
		-2, -1, -1, -2, 2, -1, 1, -2,
	},
	[7] = { -- NE
		-3, 3, -2, 2, -1, 1, 0, 0, 1, -1, 2, -2, 3, -3,
		-3, 2, -2, 1, -1, 0, 0, -1, 1, -2,
		3, 0, 3, -1, 3, -2, 0, -3, 1, -3, 2, -3,
	},
}

local function draw_compass_arrow(batch, cx, cy, ux, uy, col, shadow)
	local ang <const> = math_atan(uy, ux)
	local oct <const> = math_floor(ang / (math_pi * 0.25) + 0.5) % 8
	local pts <const> = OCT_ARROWS[oct]
	local pn <const> = #pts
	if shadow then
		for i = 1, pn, 2 do
			batch:add(quad(1, 1, shadow), cx + pts[i], cy + pts[i + 1] + 1)
		end
	end
	for i = 1, pn, 2 do
		batch:add(quad(1, 1, col), cx + pts[i], cy + pts[i + 1])
	end
end

local HIDDEN_VM <const> = {
	visible = false,
	card_w = 180,
	card_h = 56,
	left = 0,
	top = 0,
	tail_x = 0,
	tail_up = false,
	title = "",
	fs = 11,
	bfs = 11,
	btn_h = 26,
	count = 0,
	btns = {},
}

local WorldInteract <const> = {}
WorldInteract.__index = WorldInteract

function WorldInteract:is_open()
	return self._bubble_sig() ~= nil
end

function WorldInteract:close()
	if self._bubble_sig() ~= nil then
		self._set_bubble(nil)
		return true
	end
	return false
end

function WorldInteract:try_open_for_tile(tx, ty)
	local snap <const> = self._session.snap
	local world <const> = snap and snap.world or nil
	local data <const>, mode <const> = build_tile_actions(world, tx, ty)
	if mode == "bubble" and data then
		local ax <const>, ay <const> = self._world:tile_to_screen(tx, ty, 0.36)
		if ax and ay then
			self._last_ax = math_floor(ax + 0.5)
			self._last_ay = math_floor(ay + 0.5)
			S.begin_batch()
			self._set_anchor_x(self._last_ax)
			self._set_anchor_y(self._last_ay)
			self._set_bubble(data)
			S.end_batch()
			return "bubble"
		end
	end
	self:close()
	return mode
end

function WorldInteract:sync_snapshot(snap)
	local cur <const> = self._bubble_sig()
	if not cur then
		return
	end
	local p <const> = snap and snap.prompt or nil
	local w <const> = snap and snap.world or nil
	if not p or not p.command or not w or not w.ready
		or w.dnum ~= cur.dnum or w.dlevel ~= cur.dlevel
		or not w.hero or w.hero.x ~= cur.hero_x or w.hero.y ~= cur.hero_y then
		self._set_bubble(nil)
	end
end

function WorldInteract:_sync_anchor()
	local cur <const> = self._bubble_sig()
	if not cur then
		return
	end
	local ax <const>, ay <const> = self._world:tile_to_screen(cur.tx, cur.ty, 0.36)
	if not ax or not ay then
		self._set_bubble(nil)
		return
	end
	local ix <const>, iy <const> = math_floor(ax + 0.5), math_floor(ay + 0.5)
	if ix ~= self._last_ax or iy ~= self._last_ay then
		self._last_ax = ix
		self._last_ay = iy
		S.begin_batch()
		self._set_anchor_x(ix)
		self._set_anchor_y(iy)
		S.end_batch()
	end
end

function WorldInteract:is_compass_active()
	if self._modal_kind() ~= nil or self._map_open() then
		return false
	end
	local ps <const> = self._prompt.state_sig()
	return ps ~= nil and ps.kind == "yn" and ps.is_dir == true
end

function WorldInteract:_update_compass_nodes()
	local snap <const> = self._session.snap
	local w <const> = snap and snap.world or nil
	local hero <const> = w and w.ready and w.hero or nil
	if not hero then
		self._compass_ready = false
		return false
	end
	local hx <const>, hy <const> = hero.x, hero.y
	local hpx <const>, hpy <const> = self._world:tile_to_screen(hx, hy, 0.08)
	if not hpx or not hpy then
		self._compass_ready = false
		return false
	end
	self._compass_hx = hx
	self._compass_hy = hy
	self._compass_hpx = hpx
	self._compass_hpy = hpy
	local touch <const> = self._touch_ui()
	local ch <const> = self._compact_h()
	local nw <const> = self._narrow_w()
	local sz <const> = (ch and nw) and 20 or (touch and 26 or 24)
	local gap <const> = (ch and nw) and 3 or 4
	local nodes <const> = self._compass_nodes
	-- Pass 1: project all 8 true isometric neighbor vectors (preserving 2:1 iso diamond geometry).
	local valid_n = 0
	for i = 1, 8 do
		local d <const> = COMPASS_DIRS[i]
		local tx <const>, ty <const> = hx + d.dx, hy + d.dy
		local px <const>, py <const> = self._world:tile_to_screen(tx, ty, 0.08)
		local nd <const> = nodes[i]
		if px and py then
			local vx <const>, vy <const> = px - hpx, py - hpy
			local len <const> = math_sqrt(vx * vx + vy * vy)
			nd.vx, nd.vy = vx, vy
			nd.ux = len > 0.01 and (vx / len) or 0
			nd.uy = len > 0.01 and (vy / len) or 0
			nd.slot = d.slot
			nd.dx, nd.dy = d.dx, d.dy
			nd.valid = true
			valid_n = valid_n + 1
		else
			nd.valid = false
		end
	end
	if valid_n == 0 then
		self._compass_ready = false
		return false
	end
	-- Pass 2: compute one uniform scale factor k guaranteeing ZERO pairwise node overlap
	-- at any zoom level and any 0..360 camera rotation angle.
	local min_sep = 1e9
	local max_vy = 0
	for i = 1, 8 do
		local a <const> = nodes[i]
		if a.valid then
			local avy <const> = math_abs(a.vy)
			if avy > max_vy then max_vy = avy end
			for j = i + 1, 8 do
				local b <const> = nodes[j]
				if b.valid then
					local sep <const> = math_max(math_abs(a.vx - b.vx), math_abs(a.vy - b.vy))
					if sep < min_sep then min_sep = sep end
				end
			end
		end
	end
	local req_sep <const> = sz + gap
	local k = (min_sep > 0.01 and min_sep < req_sep) and (req_sep / min_sep) or 1.0
	-- Clamp center slightly on ultra-short viewports (e.g. 320x240) so compass never touches HUD cards.
	local vh <const> = self._vh()
	local half_h <const> = max_vy * k + (sz // 2) + 2
	local min_cy <const> = (ch and nw) and (76 + half_h) or (half_h + 8)
	local max_cy <const> = vh - ((ch and nw) and 76 or 92) - half_h
	local cy_base = hpy
	if max_cy >= min_cy then
		cy_base = math_max(min_cy, math_min(max_cy, hpy))
	end
	local half_sz <const> = sz // 2
	for i = 1, 8 do
		local nd <const> = nodes[i]
		if nd.valid then
			local cx <const> = math_floor(hpx + nd.vx * k + 0.5)
			local cy <const> = math_floor(cy_base + nd.vy * k + 0.5)
			nd.cx, nd.cy = cx, cy
			nd.x = cx - half_sz
			nd.y = cy - half_sz
			nd.w, nd.h = sz, sz
		end
	end
	self._compass_ready = true
	return true
end

function WorldInteract:is_over(x, y)
	local vm <const> = self._vm()
	if vm.visible and pt_in(x, y, self._rects.card) then
		return true
	end
	if self:is_compass_active() and self._compass_ready then
		local nodes <const> = self._compass_nodes
		for i = 1, 8 do
			local nd <const> = nodes[i]
			if nd.valid and pt_in(x, y, nd) then
				return true
			end
		end
	end
	return false
end

-- Returns (hit_kind, payload, tx, ty, step_act)
--   "bubble_act": payload = action id ("open", "kick", "step_act", ...), tx, ty, step_act
--   "bubble_dismiss": clicked outside open context bubble
--   "compass_dir": payload = NetHack direction slot (0..8)
function WorldInteract:hit_test(x, y)
	-- Strictly pure & side-effect free (PlayScreen queries hit_test before dispatching).
	local vm <const> = self._vm()
	if vm.visible then
		local r <const> = self._rects
		local btns <const> = vm.btns
		for i = 1, vm.count do
			if pt_in(x, y, r[BTN_IDS[i]]) then
				local b <const> = btns[i]
				local cur <const> = self._bubble_sig()
				local tx <const>, ty <const> = cur and cur.tx or nil, cur and cur.ty or nil
				return "bubble_act", b.id, tx, ty, b.step_act
			end
		end
		if pt_in(x, y, r.card) then
			return "consume", nil, nil, nil, nil
		end
		-- Clicking outside dismisses the context bubble cleanly without unintended movement.
		return "bubble_dismiss", nil, nil, nil, nil
	end

	if self:is_compass_active() and self:_update_compass_nodes() then
		local nodes <const> = self._compass_nodes
		for i = 1, 8 do
			local nd <const> = nodes[i]
			if nd.valid and pt_in(x, y, nd) then
				return "compass_dir", nd.slot, nil, nil, nil
			end
		end
	end
	return nil, nil, nil, nil, nil
end

-- Map click during getdir(): aim directly at any monster/tile on the world canvas!
function WorldInteract:aim_world_click(mx, my)
	if not self:is_compass_active() then
		return nil
	end
	local snap <const> = self._session.snap
	local w <const> = snap and snap.world or nil
	local hero <const> = w and w.ready and w.hero or nil
	if not hero then
		return nil
	end
	local tx <const>, ty <const> = self._world:screen_to_tile(mx, my)
	if not tx or not ty then
		return nil
	end
	return delta_to_dir_slot(tx - hero.x, ty - hero.y)
end

function WorldInteract:draw(batch, ctx, hover_x, hover_y, ui_font)
	-- 1. 8-Direction Isometric World Compass during NetHack getdir() prompts
	if self:is_compass_active() and self:_update_compass_nodes() then
		local nodes <const> = self._compass_nodes
		local touch <const> = self._touch_ui()
		local hov_slot = nil
		if not touch and hover_x >= 0 and hover_y >= 0 then
			for i = 1, 8 do
				local nd <const> = nodes[i]
				if nd.valid and pt_in(hover_x, hover_y, nd) then
					hov_slot = nd.slot
					break
				end
			end
			if not hov_slot then
				local tx <const>, ty <const> = self._world:screen_to_tile(hover_x, hover_y)
				if tx and ty then
					local s <const> = delta_to_dir_slot(tx - self._compass_hx, ty - self._compass_hy)
					if s >= 1 and s <= 8 then
						hov_slot = s
					end
				end
			end
		end

		-- Draw subtle aim ray along hovered direction (stops at wall or first visible monster).
		if hov_slot then
			local d <const> = COMPASS_DIRS[hov_slot]
			local snap <const> = self._session.snap
			local w <const> = snap and snap.world or nil
			local hx <const>, hy <const> = self._compass_hx, self._compass_hy
			for step = 1, 7 do
				local rx <const>, ry <const> = hx + d.dx * step, hy + d.dy * step
				if rx < 1 or rx >= MAP_W or ry < 0 or ry >= 21 then break end
				local vis <const>, terr <const>, mon <const> = inspect_tile(w, rx, ry)
				if vis > 0 and (terr == 0 or terr == 1) then break end
				local px <const>, py <const> = self._world:tile_to_screen(rx, ry, 0.14)
				if px and py then
					local ix <const>, iy <const> = math_floor(px + 0.5), math_floor(py + 0.5)
					if mon then
						-- Highlight monster in line of fire
						batch:add(quad(12, 12, 0x48ff4455), ix - 6, iy - 6)
						batch:add(quad(12, 1, pui.CRIMSON), ix - 6, iy - 6)
						batch:add(quad(12, 1, pui.CRIMSON), ix - 6, iy + 5)
						batch:add(quad(1, 12, pui.CRIMSON), ix - 6, iy - 6)
						batch:add(quad(1, 12, pui.CRIMSON), ix + 5, iy - 6)
						break
					elseif step >= 2 then
						batch:add(quad(4, 4, 0xd0080a14), ix - 1, iy - 1)
						batch:add(quad(3, 3, pui.GOLD_HI), ix - 1, iy - 2)
					end
				end
			end
		end

		-- Draw 8 rotated Style C directional nodes
		for i = 1, 8 do
			local nd <const> = nodes[i]
			if nd.valid then
				local hov <const> = (hov_slot == nd.slot)
				local fill <const> = hov and pui.PRI_FILL or 0xde141d3c
				local rim <const> = hov and pui.GOLD_HI or pui.GOLD
				local fg <const> = hov and pui.GOLD_HI or pui.TXT
				batch:add(quad(nd.w + 2, nd.h + 2, pui.INK), nd.x - 1, nd.y - 1)
				batch:add(quad(nd.w, nd.h, fill), nd.x, nd.y)
				batch:add(quad(nd.w, 1, rim), nd.x, nd.y)
				batch:add(quad(nd.w, 1, rim), nd.x, nd.y + nd.h - 1)
				batch:add(quad(1, nd.h, rim), nd.x, nd.y)
				batch:add(quad(1, nd.h, rim), nd.x + nd.w - 1, nd.y)
				draw_compass_arrow(batch, nd.cx, nd.cy, nd.ux, nd.uy, fg, pui.INK)
			end
		end
		return
	end

	-- 2. World-Anchored Compact Pixel Context Bubble
	self:_sync_anchor()
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rc <const> = r.card
	if not rc or rc.w <= 0 or rc.h <= 0 then
		return
	end

	pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, false, false)

	-- Crisp pixel pointer tail anchored toward tile (ax, ay)
	local tx_px <const> = math_max(rc.x + 10, math_min(rc.x + rc.w - 11, vm.tail_x))
	if vm.tail_up then
		for row = 0, 3 do
			local hw <const> = 4 - row
			local y <const> = rc.y - 1 - row
			batch:add(quad(hw * 2 + 1, 1, pui.INK), tx_px - hw, y - 1)
			batch:add(quad(hw * 2 - 1, 1, row == 3 and pui.GOLD or pui.BODY), tx_px - hw + 1, y)
			batch:add(quad(1, 1, pui.GOLD), tx_px - hw + 1, y)
			batch:add(quad(1, 1, pui.GOLD), tx_px + hw - 1, y)
		end
	else
		for row = 0, 3 do
			local hw <const> = 4 - row
			local y <const> = rc.y + rc.h + row
			batch:add(quad(hw * 2 + 1, 1, pui.INK), tx_px - hw, y + 1)
			batch:add(quad(hw * 2 - 1, 1, row == 3 and pui.GOLD or pui.BODY_LO), tx_px - hw + 1, y)
			batch:add(quad(1, 1, pui.GOLD), tx_px - hw + 1, y)
			batch:add(quad(1, 1, pui.GOLD), tx_px + hw - 1, y)
		end
	end

	local rt <const> = r.title_row
	if rt and rt.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.fs, vm.title, rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end

	local btns <const> = vm.btns
	for i = 1, vm.count do
		local b <const> = btns[i]
		local rb <const> = r[BTN_IDS[i]]
		if rb and rb.w > 0 then
			local style <const> = b.primary and "primary" or "indigo"
			pui.btn(batch, ctx, rb, b.label, hover_x, hover_y, ui_font, vm.bfs, style, true, nil)
		end
	end
end

local mod <const> = {}
mod.inspect_tile = inspect_tile
mod.is_peaceful_entity = is_peaceful_entity
mod.is_container_entity = is_container_entity
mod.delta_to_dir_slot = delta_to_dir_slot

function mod.new(layout, ctx, session, prompt, world, modal_kind_sig, map_open_sig)
	local self <const> = setmetatable(table_create(0, 18), WorldInteract)
	self._session = session
	self._prompt = prompt
	self._world = world
	self._modal_kind = modal_kind_sig
	self._map_open = map_open_sig
	self._touch_ui = layout.touch_ui
	self._compact_h = layout.compact_h
	self._narrow_w = layout.narrow_w
	self._vh = layout.vh_sig
	self._last_ax = 0
	self._last_ay = 0
	self._compass_ready = false
	self._compass_hx = 0
	self._compass_hy = 0
	self._compass_hpx = 0
	self._compass_hpy = 0
	self._compass_nodes = table_create(8, 0)
	for i = 1, 8 do
		self._compass_nodes[i] = { valid = false, vx = 0, vy = 0, cx = 0, cy = 0, ux = 0, uy = 0, x = 0, y = 0, w = 24, h = 24, slot = i, dx = 0, dy = 0 }
	end

	local bubble_sig <const>, set_bubble <const> = S.signal(nil)
	local anchor_x_sig <const>, set_anchor_x <const> = S.signal(0)
	local anchor_y_sig <const>, set_anchor_y <const> = S.signal(0)
	self._bubble_sig = bubble_sig
	self._set_bubble = set_bubble
	self._set_anchor_x = set_anchor_x
	self._set_anchor_y = set_anchor_y

	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local narrow_w <const> = layout.narrow_w
	local compact_h <const> = layout.compact_h

	local vm <const> = S.memo(function()
		local data <const> = bubble_sig()
		if not data or modal_kind_sig() ~= nil or map_open_sig() then
			return HIDDEN_VM
		end
		local ps <const> = prompt.state_sig()
		if not ps or not ps.command then
			return HIDDEN_VM
		end
		local w <const>, h <const> = vw(), vh()
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local fs <const> = 11
		local bfs <const> = 11
		local btn_h <const> = ch and 24 or (nw and 28 or 26)
		local gap <const> = 4
		local pad_x <const> = 7
		local pad_y <const> = 6
		local title_h <const> = 14
		local title <const> = lang.t(data.title_key)
		local max_card_w <const> = math_max(140, math_min(260, w - 16))
		local inner_max <const> = max_card_w - pad_x * 2

		local btns <const> = table_create(data.count, 0)
		local row_w, rows = 0, 1
		local max_row_w = ctx:ui_text_width(title, fs) + 4
		for i = 1, data.count do
			local a <const> = data.actions[i]
			local lbl <const> = lang.t(a.key)
			local bw <const> = math_min(inner_max, math_max(46, ctx:ui_text_width(lbl, bfs) + 14))
			btns[i] = {
				id = a.id,
				step_act = a.step_act,
				label = lbl,
				w = bw,
				primary = a.primary,
			}
			if row_w > 0 and row_w + gap + bw > inner_max then
				if row_w > max_row_w then max_row_w = row_w end
				rows = rows + 1
				row_w = bw
			else
				row_w = (row_w > 0) and (row_w + gap + bw) or bw
			end
		end
		if row_w > max_row_w then max_row_w = row_w end

		local card_w <const> = math_min(max_card_w, math_max(116, max_row_w + pad_x * 2))
		local card_h <const> = pad_y * 2 + title_h + 4 + rows * btn_h + (rows - 1) * gap
		local ax <const>, ay <const> = anchor_x_sig(), anchor_y_sig()
		local left <const> = math_max(8, math_min(w - card_w - 8, ax - (card_w // 2)))
		local top_above <const> = ay - card_h - 14
		local top_limit <const> = ch and 52 or 84
		local bot_limit <const> = h - (nw and 104 or 74)
		local top, tail_up
		if top_above >= top_limit then
			top = top_above
			tail_up = false
		else
			top = math_min(math_max(8, bot_limit - card_h), ay + 18)
			tail_up = true
		end
		return {
			visible = true,
			card_w = card_w,
			card_h = card_h,
			left = left,
			top = top,
			tail_x = ax,
			tail_up = tail_up,
			title = title,
			fs = fs,
			bfs = bfs,
			btn_h = btn_h,
			count = data.count,
			btns = btns,
		}
	end)

	local btn_nodes <const> = table_create(MAX_BTNS, 0)
	for i = 1, MAX_BTNS do
		local idx <const> = i
		btn_nodes[i] = Box {
			id = BTN_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				local b <const> = v.btns[idx]
				return (idx <= v.count and b) and b.w or 0
			end),
			height = S.memo(function()
				local v <const> = vm()
				return idx <= v.count and v.btn_h or 0
			end),
			display = S.memo(function()
				return idx <= vm().count and "flex" or "none"
			end),
		}
	end

	local btn_row <const> = {
		id = "btn_row",
		width = "100%",
		wrap = "wrap",
		gap = 4,
	}
	for i = 1, MAX_BTNS do
		btn_row[i] = btn_nodes[i]
	end

	local view <const> = Box {
		width = vw,
		height = vh,
		Column {
			id = "card",
			position = "absolute",
			left = S.memo(function() return vm().left end),
			top = S.memo(function() return vm().top end),
			width = S.memo(function() return vm().card_w end),
			padding = "6 7 6 7",
			gap = 4,
			display = S.memo(function() return vm().visible and "flex" or "none" end),
			Box { id = "title_row", width = "100%", height = 14 },
			Row(btn_row),
		},
	}

	local ready <const> = S.memo(function()
		return vm().visible and vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._vm = vm
	self._rects = tree.rects
	return self
end

return mod
