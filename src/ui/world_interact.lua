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
local palette <const> = require "nh.palette"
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
local T <const> = palette.TERRAIN

local EFLAG_PEACEFUL <const> = 1
local EFLAG_CONTAINER <const> = 2

local T_STONE       <const> = T.STONE
local T_WALL        <const> = T.WALL
local T_OPEN_DOOR   <const> = T.OPEN_DOOR
local T_CLOSED_DOOR <const> = T.CLOSED_DOOR
local T_STAIRS_UP   <const> = T.STAIRS_UP
local T_STAIRS_DOWN <const> = T.STAIRS_DOWN
local T_FOUNTAIN    <const> = T.FOUNTAIN
local T_ALTAR       <const> = T.ALTAR
local T_SINK        <const> = T.SINK
local T_THRONE      <const> = T.THRONE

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

-- Shared single source of truth for adjacent/self interactive classification (used by both
-- build_tile_actions() and desktop PixelCursor so hover badges always match click behavior).
local function classify_tile_interaction(dist, terr, mon, item, trap, underfoot_kind)
	if dist == 1 then
		if mon then
			return is_peaceful_entity(mon) and "bubble" or "attack"
		end
		if terr == T_CLOSED_DOOR or terr == T_OPEN_DOOR
			or trap
			or terr == T_STAIRS_UP or terr == T_STAIRS_DOWN
			or terr == T_FOUNTAIN or terr == T_ALTAR
			or terr == T_SINK or terr == T_THRONE
			or is_container_entity(item) then
			return "bubble"
		end
		return nil
	elseif dist == 0 then
		if terr == T_STAIRS_UP or underfoot_kind == "stairs_up"
			or terr == T_STAIRS_DOWN or underfoot_kind == "stairs_down"
			or underfoot_kind == "container" or is_container_entity(item)
			or underfoot_kind == "item" or item
			or terr == T_FOUNTAIN or underfoot_kind == "fountain"
			or terr == T_ALTAR or underfoot_kind == "altar"
			or terr == T_SINK or underfoot_kind == "sink"
			or terr == T_THRONE or underfoot_kind == "throne"
			or underfoot_kind == "trap" or trap then
			return "bubble"
		end
	end
	return nil
end

local function push_act(acts, n, id, key, primary, step_act)
	if n >= MAX_BTNS then
		return n
	end
	n = n + 1
	acts[n] = { id = id, key = key, primary = primary == true, step_act = step_act }
	return n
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
	local uf <const> = world.underfoot_kind
	local mode <const> = classify_tile_interaction(dist, terr, mon, item, trap, uf)
	if mode ~= "bubble" then
		return nil, mode
	end

	local acts <const> = table_create(MAX_BTNS, 0)
	local n = 0
	local title_key = nil
	if dist == 1 then
		if mon and is_peaceful_entity(mon) then
			title_key = (mon.kind == 2) and "hud.ctx.pet" or "hud.ctx.npc"
			n = push_act(acts, n, "chat", "hud.ctx.talk", true)
			n = push_act(acts, n, "move", "hud.ctx.swap", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_CLOSED_DOOR then
			title_key = "hud.ctx.closed_door"
			n = push_act(acts, n, "open", "hud.ctx.open", true)
			if hero.has_lock_tool then
				n = push_act(acts, n, "unlock", "hud.ctx.unlock", false)
			end
			n = push_act(acts, n, "kick", "hud.ctx.kick", false)
			n = push_act(acts, n, "untrap", "hud.ctx.untrap", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_OPEN_DOOR then
			title_key = "hud.ctx.open_door"
			n = push_act(acts, n, "move", "hud.ctx.move", true)
			n = push_act(acts, n, "close", "hud.ctx.close", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif trap then
			title_key = "hud.ctx.trap"
			n = push_act(acts, n, "untrap", "hud.ctx.disarm", true)
			n = push_act(acts, n, "idtrap", "hud.ctx.examine", false)
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
		elseif terr == T_STAIRS_UP then
			title_key = "hud.ctx.stairs_up"
			n = push_act(acts, n, "step_act", "hud.act.stairs_up", true, "up")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_STAIRS_DOWN then
			title_key = "hud.ctx.stairs_down"
			n = push_act(acts, n, "step_act", "hud.act.stairs_down", true, "down")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_FOUNTAIN then
			title_key = "hud.ctx.fountain"
			n = push_act(acts, n, "step_act", "hud.act.drink", true, "drink")
			n = push_act(acts, n, "step_act", "hud.ctx.dip", false, "dip")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_ALTAR then
			title_key = "hud.ctx.altar"
			n = push_act(acts, n, "step_act", "hud.act.offer", true, "offer")
			n = push_act(acts, n, "step_act", "hud.ctx.pray", false, "pray")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_SINK then
			title_key = "hud.ctx.sink"
			n = push_act(acts, n, "step_act", "hud.act.drink", true, "drink")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_THRONE then
			title_key = "hud.ctx.throne"
			n = push_act(acts, n, "step_act", "hud.act.sit", true, "sit")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif is_container_entity(item) then
			title_key = "hud.ctx.container"
			n = push_act(acts, n, "step_act", "hud.act.loot", true, "loot")
			n = push_act(acts, n, "step_act", "hud.ctx.tip", false, "tip")
			n = push_act(acts, n, "move", "hud.ctx.step_on", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		end
	else
		-- Self tile (dist == 0): inspect world.underfoot_kind (hero glyph covers underfoot entities).
		if terr == T_STAIRS_UP or uf == "stairs_up" then
			title_key = "hud.ctx.stairs_up"
			n = push_act(acts, n, "up", "hud.act.stairs_up", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_STAIRS_DOWN or uf == "stairs_down" then
			title_key = "hud.ctx.stairs_down"
			n = push_act(acts, n, "down", "hud.act.stairs_down", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif uf == "container" or is_container_entity(item) then
			title_key = "hud.ctx.container"
			n = push_act(acts, n, "loot", "hud.act.loot", true)
			n = push_act(acts, n, "tip", "hud.ctx.tip", false)
			n = push_act(acts, n, "pickup", "hud.act.pickup", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif uf == "item" or item then
			title_key = "hud.ctx.item"
			n = push_act(acts, n, "pickup", "hud.act.pickup", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_FOUNTAIN or uf == "fountain" then
			title_key = "hud.ctx.fountain"
			n = push_act(acts, n, "drink", "hud.act.drink", true)
			n = push_act(acts, n, "dip", "hud.ctx.dip", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_ALTAR or uf == "altar" then
			title_key = "hud.ctx.altar"
			n = push_act(acts, n, "offer", "hud.act.offer", true)
			n = push_act(acts, n, "pray", "hud.ctx.pray", false)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_SINK or uf == "sink" then
			title_key = "hud.ctx.sink"
			n = push_act(acts, n, "drink", "hud.act.drink", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif terr == T_THRONE or uf == "throne" then
			title_key = "hud.ctx.throne"
			n = push_act(acts, n, "sit", "hud.act.sit", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
		elseif uf == "trap" or trap then
			title_key = "hud.ctx.trap"
			n = push_act(acts, n, "untrap", "hud.ctx.disarm", true)
			n = push_act(acts, n, "look", "hud.ctx.look", false)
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
	local pv <const> = self._world:play_view()
	local touch <const> = self._touch_ui()
	local ch <const> = self._compact_h()
	local nw <const> = self._narrow_w()
	local vh <const> = self._vh()
	local tc <const> = self._top_center_layout and self._top_center_layout() or nil
	local card_y <const> = self._prompt_overlay and self._prompt_overlay:card_top_y() or nil

	-- Reuse cached compass nodes when hero tile, projection view, and HUD bounds are unchanged.
	if self._compass_ready and pv
		and hx == self._compass_hx and hy == self._compass_hy
		and pv.sx == self._cc_sx and pv.sy == self._cc_sy
		and pv.scale == self._cc_scale and pv.proj_scale == self._cc_ps
		and pv.vw == self._cc_vw and pv.vh == self._cc_vh
		and pv.cam_wx == self._cc_cwx and pv.cam_wy == self._cc_cwy
		and pv.ca == self._cc_ca and pv.sa == self._cc_sa
		and touch == self._cc_touch and ch == self._cc_ch and nw == self._cc_nw
		and vh == self._cc_vh_win and tc == self._cc_tc and card_y == self._cc_card_y then
		return true
	end

	local hpx <const>, hpy <const> = self._world:tile_to_screen(hx, hy, 0.08)
	if not hpx or not hpy then
		self._compass_ready = false
		return false
	end
	self._compass_hx = hx
	self._compass_hy = hy
	self._compass_hpx = hpx
	self._compass_hpy = hpy
	local sz = (ch and nw) and 20 or (touch and 26 or 24)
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
	local max_vx, max_vy = 0, 0
	for i = 1, 8 do
		local a <const> = nodes[i]
		if a.valid then
			local avx <const>, avy <const> = math_abs(a.vx), math_abs(a.vy)
			if avx > max_vx then max_vx = avx end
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

	-- Enforce real top HUD obstacle bottom and real bottom prompt card top so compass
	-- never overlaps either card even on 320x240 or after zooming in.
	local top_limit = 8
	if tc then
		if tc.banner_bottom_y and tc.banner_bottom_y > 0 then
			top_limit = math_max(top_limit, tc.banner_bottom_y + 4)
		end
		local obs <const> = tc.obstacles
		if obs then
			local est_hw <const> = max_vx * k + (sz // 2) + 4
			local cx0 <const>, cx1 <const> = hpx - est_hw, hpx + est_hw
			for i = 1, #obs do
				local ro <const> = obs[i]
				if ro and ro.w > 0 and ro.h > 0 and cx1 > ro.x and cx0 < (ro.x + ro.w) then
					local bot <const> = ro.y + ro.h + 4
					if bot > top_limit then
						top_limit = bot
					end
				end
			end
		end
	end
	local bot_limit <const> = card_y and (card_y - 4) or (vh - 8)
	local band_h <const> = bot_limit - top_limit
	if band_h > 0 and max_vy > 0.01 and (2 * max_vy * k + sz + 4) > band_h then
		local max_k <const> = (band_h - sz - 4) / (2 * max_vy)
		if max_k > 0 and min_sep * max_k >= req_sep then
			k = max_k
		else
			local gap_min <const> = 2
			local ratio <const> = max_vy / math_max(min_sep, 0.01)
			local fit_sz <const> = math_floor((band_h - 4 - 2 * gap_min * ratio) / (1 + 2 * ratio))
			sz = math_max(14, math_min(sz, fit_sz))
			local k_fit <const> = math_max(0.01, (band_h - sz - 4) / (2 * max_vy))
			if k > k_fit then
				k = k_fit
			end
		end
	end

	local half_h <const> = max_vy * k + (sz // 2) + 2
	local min_cy <const> = top_limit + half_h
	local max_cy <const> = bot_limit - half_h
	local cy_base
	if max_cy >= min_cy then
		cy_base = math_max(min_cy, math_min(max_cy, hpy))
	else
		cy_base = math_floor((top_limit + bot_limit) * 0.5)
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
	if pv then
		self._cc_sx, self._cc_sy = pv.sx, pv.sy
		self._cc_scale, self._cc_ps = pv.scale, pv.proj_scale
		self._cc_vw, self._cc_vh = pv.vw, pv.vh
		self._cc_cwx, self._cc_cwy = pv.cam_wx, pv.cam_wy
		self._cc_ca, self._cc_sa = pv.ca, pv.sa
	end
	self._cc_touch, self._cc_ch, self._cc_nw = touch, ch, nw
	self._cc_vh_win, self._cc_tc, self._cc_card_y = vh, tc, card_y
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

-- Map click during getdir(): aim directly at any visible entity or tile on the world canvas!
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
	local tx <const>, ty <const> = self._world:pick_world_tile(mx, my, w)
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
		local snap <const> = self._session.snap
		local w <const> = snap and snap.world or nil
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
				local tx <const>, ty <const> = self._world:pick_world_tile(hover_x, hover_y, w)
				if tx and ty then
					local s <const> = delta_to_dir_slot(tx - self._compass_hx, ty - self._compass_hy)
					if s >= 1 and s <= 8 then
						hov_slot = s
					end
				end
			end
		end

		-- Draw subtle aim ray along hovered direction (stops at wall or first visible monster).
		if hov_slot and w and w.ready then
			local d <const> = COMPASS_DIRS[hov_slot]
			local hx <const>, hy <const> = self._compass_hx, self._compass_hy
			local wvis <const> = w.vis
			local wterr <const> = w.terrain
			local max_step = 0
			for step = 1, 7 do
				local rx <const>, ry <const> = hx + d.dx * step, hy + d.dy * step
				if rx < 1 or rx >= MAP_W or ry < 0 or ry >= 21 then break end
				local idx <const> = ry * MAP_W + rx + 1
				local vis <const> = wvis and wvis[idx] or 0
				local terr <const> = wterr and (wterr[idx] & 0xff) or 0
				if vis > 0 and (terr == T_STONE or terr == T_WALL) then break end
				max_step = step
			end
			-- Single pass over visible entities to find the closest monster on the ray.
			local hit_step = 0
			local ents <const> = max_step > 0 and w.entities or nil
			if ents then
				local best_step = max_step + 1
				for i = 1, #ents do
					local e <const> = ents[i]
					local k <const> = e.kind
					if k == 1 or k == 2 then
						local ex <const>, ey <const> = e.x, e.y
						local edx <const>, edy <const> = ex - hx, ey - hy
						local st = 0
						if d.dx ~= 0 then
							local q <const> = edx // d.dx
							if q >= 1 and q < best_step and q * d.dx == edx and q * d.dy == edy then
								st = q
							end
						elseif edx == 0 and d.dy ~= 0 then
							local q <const> = edy // d.dy
							if q >= 1 and q < best_step and q * d.dy == edy then
								st = q
							end
						end
						if st > 0 and wvis and (wvis[ey * MAP_W + ex + 1] or 0) == 2 then
							best_step = st
						end
					end
				end
				if best_step <= max_step then
					hit_step = best_step
					max_step = best_step
				end
			end
			for step = 1, max_step do
				local rx <const>, ry <const> = hx + d.dx * step, hy + d.dy * step
				if step == hit_step then
					local px <const>, py <const> = self._world:tile_to_screen(rx, ry, 0.35)
					if px and py then
						local ix <const>, iy <const> = math_floor(px + 0.5), math_floor(py + 0.5)
						batch:add(quad(14, 14, 0x48ff4455), ix - 7, iy - 7)
						pui.outline_rect(batch, ix - 7, iy - 7, 14, 14, pui.CRIMSON)
					end
				elseif step >= 2 then
					local px <const>, py <const> = self._world:tile_to_screen(rx, ry, 0.14)
					if px and py then
						local ix <const>, iy <const> = math_floor(px + 0.5), math_floor(py + 0.5)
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
mod.classify_tile_interaction = classify_tile_interaction
mod.delta_to_dir_slot = delta_to_dir_slot

function mod.new(layout, ctx, session, prompt, world, modal_kind_sig, map_open_sig, top_center_layout_sig, prompt_overlay)
	local self <const> = setmetatable(table_create(0, 32), WorldInteract)
	self._session = session
	self._prompt = prompt
	self._world = world
	self._modal_kind = modal_kind_sig
	self._map_open = map_open_sig
	self._top_center_layout = top_center_layout_sig
	self._prompt_overlay = prompt_overlay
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
