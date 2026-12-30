-- WorldInteract: short-tap vertical/2-col ornate tile context menu AND 8-direction isometric
-- world compass with [Up] / [Self] / [Down] — 100% mounted via ui.signal + ui.view (Yoga) so
-- draw and hit_test read the exact same Yoga layout with zero draw-time text measurement and
-- mathematically guaranteed zero overlap across all viewports and 360-degree camera rotations.
local math_abs <const> = math.abs
local math_atan <const> = math.atan
local math_ceil <const> = math.ceil
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

-- NHRT_TACT_* constants matching clibs/nhbridge/nh_runtime.h
local TACT_OPEN    <const> = 1
local TACT_CLOSE   <const> = 2
local TACT_KICK    <const> = 3
local TACT_CHAT    <const> = 4
local TACT_UNTAP   <const> = 5
local TACT_LOOT    <const> = 6
local TACT_FORCE   <const> = 7
local TACT_DRINK   <const> = 8
local TACT_PRAY    <const> = 10
local TACT_OFFER   <const> = 11
local TACT_SIT     <const> = 12
local TACT_PAY     <const> = 13
local TACT_UNLOCK  <const> = 14
local TACT_RIDE    <const> = 15
local TACT_PICKUP  <const> = 16
local TACT_DOWN    <const> = 17
local TACT_UP      <const> = 18
local TACT_LOOK    <const> = 19

local TERR_STAIRS_UP   <const> = 9
local TERR_STAIRS_DOWN <const> = 10
local TERR_FOUNTAIN    <const> = 11
local TERR_ALTAR       <const> = 12
local TERR_SINK        <const> = 13
local TERR_THRONE      <const> = 14
local TERR_POOL        <const> = 15
local TERR_LAVA        <const> = 16
local SFLAG_HAS_UNPAID <const> = 256 -- NHRT_SFLAG_HAS_UNPAID = 1u << 8

local MAX_TILE_ACTS <const> = 6
local ACT_IDS <const> = table_create(MAX_TILE_ACTS, 0)
local GACT_IDS <const> = table_create(MAX_TILE_ACTS, 0)
for i = 1, MAX_TILE_ACTS do
	ACT_IDS[i] = "wi_act_" .. i
	GACT_IDS[i] = "wi_gact_" .. i
end

local CMP_IDS <const> = table_create(8, 0)
for i = 1, 8 do CMP_IDS[i] = "wi_cmp_" .. i end
local AUX_IDS <const> = { "wi_aux_1", "wi_aux_2", "wi_aux_3" }
local AUX_COL_IDS <const> = { "wi_auxc_1", "wi_auxc_2", "wi_auxc_3" }

-- Compass 8 world directions: { dir_slot (1..8 matching nh.input), world dx, world dy }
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

-- Screen-space octants in clockwise order starting at +X (0 deg): E, SE, S, SW, W, NW, N, NE
local OCT_GX <const> = {  1,  1,  0, -1, -1, -1,  0,  1 }
local OCT_GY <const> = {  0,  1,  1,  1,  0, -1, -1, -1 }
local OCT_ANG <const> = {
	0,
	math_pi * 0.25,
	math_pi * 0.5,
	math_pi * 0.75,
	math_pi,
	-math_pi * 0.75,
	-math_pi * 0.5,
	-math_pi * 0.25,
}
local OCT_ARROW <const> = {
	"arrow_right", "arrow_se", "arrow_down", "arrow_sw",
	"arrow_left",  "arrow_nw", "arrow_up",   "arrow_ne",
}

local function wrap_pi(a)
	if a > math_pi then return a - math_pi * 2 end
	if a <= -math_pi then return a + math_pi * 2 end
	return a
end

-- Assign the 8 distinct octant arrow icons bijectively in clockwise screen order with
-- minimum total angular error, eliminating duplicate arrows under 2:1 isometric squash.
local function assign_bijective_octants(angs, order, arrows)
	for i = 1, 8 do order[i] = i end
	for i = 2, 8 do
		local cur <const> = order[i]
		local ca <const> = angs[cur]
		local j = i - 1
		while j >= 1 and angs[order[j]] > ca do
			order[j + 1] = order[j]
			j = j - 1
		end
		order[j + 1] = cur
	end
	local best_base = 1
	local best_err = 1e9
	for base = 1, 8 do
		local err = 0
		for k = 1, 8 do
			local oct <const> = ((base - 1 + (k - 1)) % 8) + 1
			err = err + math_abs(wrap_pi(angs[order[k]] - OCT_ANG[oct]))
		end
		if err < best_err then
			best_err = err
			best_base = base
		end
	end
	for k = 1, 8 do
		local oct <const> = ((best_base - 1 + (k - 1)) % 8) + 1
		arrows[order[k]] = OCT_ARROW[oct]
	end
	return best_base
end

local AUX_KEYS <const> = {
	{ key = "hud.compass_up",   byte = string_byte("<") },
	{ key = "hud.compass_self", byte = string_byte(".") },
	{ key = "hud.compass_down", byte = string_byte(">") },
}

local EMPTY_MENU_VM <const> = {
	title = nil,
	labels = {},
	count = 0,
	mw1 = 124,
	mh1 = 40,
	mw2 = 160,
	rows2 = 1,
}

-- Pure arithmetic placement from pre-measured reactive menu_vm (ZERO text measurement per frame).
local function place_menu_from_vm(vm, world, tx, ty, vw, vh, top_safe_fn, dock_h)
	local sx, sy = nil, nil
	if world then
		sx, sy = world:tile_to_screen(tx, ty, 0.35)
	end
	local ok <const> = (sx ~= nil and sy ~= nil)
	local cx <const> = sx or (vw // 2)
	local cy <const> = sy or (vh // 2)
	local bot_y <const> = vh - (dock_h or 68) - 4
	local n <const> = vm.count
	local has_title <const> = vm.title ~= nil

	-- 1. Prefer standard 1-column popover when it fits cleanly inside [top_safe, bot_y]
	local mw1 <const> = vm.mw1
	local mh1 <const> = vm.mh1
	local bx1 = cx + 22
	if bx1 + mw1 > vw - 10 then
		bx1 = cx - mw1 - 22
	end
	bx1 = math_max(8, math_min(vw - mw1 - 8, bx1))
	local top_y1 = top_safe_fn and top_safe_fn(bx1, mw1) or 56
	if top_safe_fn and mh1 > (bot_y - top_y1) then
		local bx1_r <const> = math_max(8, vw - mw1 - 8)
		local top_r <const> = top_safe_fn(bx1_r, mw1)
		if top_r < top_y1 then
			bx1 = bx1_r
			top_y1 = top_r
		end
	end
	local avail_h1 <const> = bot_y - top_y1

	if mh1 <= avail_h1 or n <= 2 then
		local row_h = 28
		local title_h = has_title and 21 or 0
		local pad = 6
		local gap = 3
		local fs = 12
		local mh = mh1
		if mh > avail_h1 and avail_h1 > 40 then
			pad = 4; gap = 2; fs = 10
			title_h = has_title and 18 or 0
			local th_tot <const> = has_title and (title_h + gap) or 0
			row_h = math_max(18, math_min(26, math_floor((avail_h1 - pad * 2 - th_tot - math_max(0, n - 1) * gap) / n)))
			mh = pad * 2 + th_tot + n * row_h + math_max(0, n - 1) * gap
		end
		local by1 <const> = math_max(top_y1, math_min(bot_y - mh, cy - (mh // 2)))
		return bx1, by1, mw1, mh, false, row_h, title_h, pad, gap, fs, ok
	end

	-- 2. Compact 2-column Yoga grid when 1-column exceeds usable vertical clearance
	local pad <const> = 4
	local gap <const> = 2
	local fs <const> = 10
	local title_h <const> = has_title and 18 or 0
	local th_tot <const> = has_title and (title_h + gap) or 0
	local rows <const> = vm.rows2
	local mw2 <const> = vm.mw2
	local bx2 = cx + 18
	if bx2 + mw2 > vw - 8 then
		bx2 = cx - mw2 - 18
	end
	bx2 = math_max(8, math_min(vw - mw2 - 8, bx2))
	local top_y2 = top_safe_fn and top_safe_fn(bx2, mw2) or 56
	local min_need <const> = pad * 2 + th_tot + rows * 20 + math_max(0, rows - 1) * gap
	if top_safe_fn and (bot_y - top_y2) < min_need then
		local bx_right <const> = math_max(8, vw - mw2 - 8)
		local top_r <const> = top_safe_fn(bx_right, mw2)
		if top_r < top_y2 then
			bx2 = bx_right
			top_y2 = top_r
		end
	end
	local avail_h2 <const> = math_max(54, bot_y - top_y2)
	local eff_title_h <const> = has_title and (avail_h2 < 82 and 15 or title_h) or 0
	local eff_th_tot <const> = has_title and (eff_title_h + gap) or 0
	local row_h <const> = math_max(16, math_min(24, math_floor((avail_h2 - pad * 2 - eff_th_tot - math_max(0, rows - 1) * gap) / rows)))
	local mh2 <const> = pad * 2 + eff_th_tot + rows * row_h + math_max(0, rows - 1) * gap
	local by2 <const> = math_max(top_y2, math_min(bot_y - mh2, cy - (mh2 // 2)))
	return bx2, by2, mw2, mh2, true, row_h, eff_title_h, pad, gap, fs, ok
end

local WorldInteract <const> = {}
WorldInteract.__index = WorldInteract

function WorldInteract:close()
	if self._menu_vis then
		self._menu_vis = false
		self._set_menu_vis(false)
	end
	self._cmp_cache_ok = false
	if self._menu_sig() ~= nil then
		self._set_menu(nil)
	end
end

function WorldInteract:is_open()
	return self._menu_sig() ~= nil
end

-- Invalidate open tile context menu when hero moved, changed dungeon level, or target tile changed
-- (e.g. keyboard move in stay5 or real-time monster/item drift in pet5).
function WorldInteract:validate(session)
	local m <const> = self._menu_sig()
	if not m then return end
	local snap <const> = session and session.snap or nil
	local w <const> = snap and snap.world or nil
	local hero <const> = w and w.hero or nil
	if not hero or hero.x ~= m.hx or hero.y ~= m.hy
		or (w.dnum or 0) ~= m.dnum or (w.dlevel or 0) ~= m.dlevel then
		self:close()
		return
	end
	local gen <const> = snap.gen or 0
	if gen ~= m.snap_gen then
		m.snap_gen = gen
		local info <const> = session:inspect_tile(m.tx, m.ty)
		if not info
			or (info.has_mon == true) ~= m.had_mon
			or (m.had_mon and info.mon_name ~= m.mon_name)
			or (info.door_state or 0) ~= m.door_state
			or (info.obj_total or 0) ~= m.obj_total
			or (info.has_container == true) ~= m.had_container
			or (info.box_state or 0) ~= m.box_state then
			self:close()
		end
	end
end

function WorldInteract:try_open_tile(tx, ty, session, world, force_menu)
	local info <const> = session:inspect_tile(tx, ty)
	if not info then
		self:close()
		return false
	end
	local snap <const> = session.snap
	local hero <const> = snap and snap.world and snap.world.hero
	local hx <const>, hy <const> = hero and hero.x or 0, hero and hero.y or 0
	local dist <const> = math_max(math_abs(tx - hx), math_abs(ty - hy))
	local adj <const> = dist <= 1
	local on_self <const> = (dist == 0)

	local actions <const> = table_create(MAX_TILE_ACTS, 0)
	local n = 0
	local function add(label_key, icon, kind, val, primary, oid)
		if n >= MAX_TILE_ACTS then return end
		n = n + 1
		actions[n] = {
			label_key = label_key,
			icon = icon,
			kind = kind,
			val = val,
			primary = primary == true,
			oid = oid or 0,
		}
	end

	local obj_total <const> = info.obj_total or 0
	local top_item <const> = (info.objs and info.objs[1] and info.objs[1].name) or ""
	local has_unpaid <const> = hero ~= nil and (((hero.state_flags or 0) & SFLAG_HAS_UNPAID) ~= 0)
	local box_state <const> = info.box_state or 0 -- 0=none, 1=unknown, 2=locked, 3=unlocked, 4=broken

	-- Store language-independent title descriptor so F2 language switches update live
	local title_kind, title_val, title_extra, title_fallback = nil, nil, 0, nil

	if info.has_mon then
		title_kind, title_val = "mon", info.mon_name
		if info.mon_tame then
			if adj and not on_self then
				add("tile.chat", "chat", "tile", TACT_CHAT, true)
				if info.mon_can_ride then
					add("tile.ride", "hero", "tile", TACT_RIDE, false)
				end
				add("tile.swap_pos", "swap", "pos", 1, false)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		elseif info.mon_peaceful or info.mon_shk then
			if adj and not on_self then
				add("tile.chat", "chat", "tile", TACT_CHAT, true)
			end
			if info.mon_shk and has_unpaid then
				add("tile.pay", "coin", "tile", TACT_PAY, false)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		elseif force_menu then
			if adj and not on_self then
				add("tile.attack", "weapon", "pos", 1, true)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		else
			self:close()
			return false
		end
	elseif info.door_state and info.door_state > 0 and not on_self then
		-- Matches nh_runtime.c: 1=OPEN, 2=CLOSED, 3=LOCKED, 4=BROKEN
		local ds <const> = info.door_state
		title_kind = "key"
		if ds == 1 then
			title_val = "tile.door_open"
		elseif ds == 2 then
			title_val = "tile.door_closed"
		elseif ds == 3 then
			title_val = "tile.door_locked"
		else
			title_val = "tile.door_broken"
		end
		if adj then
			if ds == 1 then
				add("tile.close", "door", "tile", TACT_CLOSE, true)
				add("tile.travel", "stairs_down", "pos", 1, false)
			elseif ds == 2 then
				add("tile.open", "door", "tile", TACT_OPEN, true)
				add("tile.kick", "action", "tile", TACT_KICK, false)
				add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			elseif ds == 3 then
				if info.key_o_id and info.key_o_id > 0 then
					add("tile.unlock", "key", "tile", TACT_UNLOCK, true, info.key_o_id)
					add("tile.kick", "action", "tile", TACT_KICK, false)
				else
					add("tile.kick", "action", "tile", TACT_KICK, true)
				end
				add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			else
				add("tile.travel", "stairs_down", "pos", 1, true)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		elseif force_menu then
			add("tile.look", "eye", "tile", TACT_LOOK, true)
			if ds == 1 or ds == 4 then
				add("tile.travel", "stairs_down", "pos", 1, false)
			end
		else
			self:close()
			return false
		end
	elseif info.has_container and on_self then
		title_kind, title_val, title_fallback = "item", top_item, "tile.container"
		-- Only lockable boxes (Is_box: chest / large box) support unlock/lock/force/untrap.
		-- Sacks and bags only offer loot and pickup (matches NetHack lock.c:467/:737 & trap.c:5925).
		if box_state == 2 then
			-- Known locked box
			if info.key_o_id and info.key_o_id > 0 then
				add("tile.unlock", "key", "tile", TACT_UNLOCK, true, info.key_o_id)
				add("tile.force", "weapon", "tile", TACT_FORCE, false)
			else
				add("tile.force", "weapon", "tile", TACT_FORCE, true)
			end
			add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			add("tile.loot", "chest", "tile", TACT_LOOT, false)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		elseif box_state == 3 then
			-- Known unlocked box
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
			if info.key_o_id and info.key_o_id > 0 and info.key_can_lock then
				add("tile.lock", "key", "tile", TACT_UNLOCK, false, info.key_o_id)
			end
			add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		elseif box_state == 4 then
			-- Known broken lock box
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
			add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		elseif box_state == 1 then
			-- Uninspected box (chest / large box)
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
			if info.key_o_id and info.key_o_id > 0 then
				add("tile.unlock", "key", "tile", TACT_UNLOCK, false, info.key_o_id)
			end
			add("tile.force", "weapon", "tile", TACT_FORCE, false)
			add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		else
			-- Non-box container (sack / bag / ice box)
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		end
	elseif info.trap_known and adj then
		title_kind, title_val, title_fallback = "trap", info.trap_name, "tile.trap"
		add("tile.untrap", "trap", "tile", TACT_UNTAP, true)
		add("tile.look", "eye", "tile", TACT_LOOK, false)
	elseif on_self then
		local t <const> = info.terrain or 0
		if obj_total > 0 then
			if top_item ~= "" then
				title_kind, title_val, title_extra = "item", top_item, obj_total - 1
			end
			add("tile.pickup", "bag", "tile", TACT_PICKUP, true)
		end
		if t == TERR_STAIRS_DOWN then add("tile.descend", "stairs_down", "tile", TACT_DOWN, n == 0) end
		if t == TERR_STAIRS_UP then add("tile.ascend", "stairs_up", "tile", TACT_UP, n == 0) end
		if t == TERR_FOUNTAIN or t == TERR_SINK then add("tile.drink", "fountain", "tile", TACT_DRINK, n == 0) end
		if t == TERR_ALTAR then
			add("tile.pray", "altar", "tile", TACT_PRAY, n == 0)
			add("tile.offer", "altar", "tile", TACT_OFFER, false)
		end
		if t == TERR_THRONE then add("tile.sit", "hero", "tile", TACT_SIT, n == 0) end
		if n == 0 and not force_menu then
			self:close()
			return false
		end
		add("tile.look", "eye", "tile", TACT_LOOK, n == 0)
	elseif force_menu then
		local t <const> = info.terrain or 0
		if adj and not on_self and (t == TERR_POOL or t == TERR_LAVA) then
			title_kind = "key"
			title_val = (t == TERR_LAVA) and "tile.lava" or "tile.pool"
			add("tile.step_in", "stairs_down", "nopick", 1, true)
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		else
			if top_item ~= "" then
				title_kind, title_val, title_extra = "item", top_item, obj_total - 1
			end
			add("tile.look", "eye", "tile", TACT_LOOK, true)
			add("tile.travel", "stairs_down", "pos", 1, false)
		end
	else
		self:close()
		return false
	end

	if n == 0 then
		self:close()
		return false
	end

	-- Verify target tile is currently projectable before opening
	if world then
		local sx, sy = world:tile_to_screen(tx, ty, 0.35)
		if not sx or not sy then
			self:close()
			return false
		end
	end

	local w <const> = snap and snap.world
	local menu_rec <const> = {
		tx = tx, ty = ty,
		hx = hx, hy = hy,
		dnum = w and w.dnum or 0,
		dlevel = w and w.dlevel or 0,
		snap_gen = snap and snap.gen or 0,
		had_mon = info.has_mon == true,
		mon_name = info.mon_name,
		door_state = info.door_state or 0,
		obj_total = obj_total,
		had_container = info.has_container == true,
		box_state = box_state,
		title_kind = title_kind,
		title_val = title_val,
		title_extra = title_extra,
		title_fallback = title_fallback,
		actions = actions,
		count = n,
	}
	self._set_menu(menu_rec)
	local vm <const> = self._menu_vm()
	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local dock_h <const> = self._dock_h_sig and self._dock_h_sig() or 68
	local bx, by, mw, _, is_2col, row_h, title_h, pad, gap, fs, ok = place_menu_from_vm(
		vm, world, tx, ty, vw, vh, self._top_safe_fn, dock_h)
	if not ok then
		self:close()
		return false
	end
	if not self._menu_vis then
		self._menu_vis = true
		self._set_menu_vis(true)
	end
	self._menu_fs = fs
	S.begin_batch()
	self._set_bx(bx)
	self._set_by(by)
	self._set_mw(mw)
	self._set_2col(is_2col)
	self._set_row_h(row_h)
	self._set_title_h(title_h)
	self._set_pad(pad)
	self._set_gap(gap)
	S.end_batch()
	return true
end

-- Update reactive Yoga compass positions (called before draw/hit_test whenever prompt.is_dir is active).
-- Mathematically guarantees ZERO overlap among all 8 direction buttons AND the 3 bottom aux buttons
-- at every viewport size and every 360-degree camera rotation while keeping isometric projection.
function WorldInteract:_sync_compass(world, session, prompt, inp, vw, vh)
	local active <const> = (prompt ~= nil and prompt.is_dir == true)
	local snap <const> = active and session and session.snap or nil
	local hero <const> = snap and snap.world and snap.world.hero or nil
	if not active or not hero or not hero.x or not hero.y then
		self._cmp_cache_ok = false
		if self._cmp_active_sig() then
			self._set_cmp_active(false)
		end
		return false
	end

	local small <const> = (vh < 320 or vw < 380)
	local dock_h <const> = self._dock_h_sig and self._dock_h_sig() or (small and 68 or 88)
	local top_ver <const> = self._top_ver_fn and self._top_ver_fn() or -1
	local dir_ser <const> = inp and inp._dir_serial or 0
	local pv <const> = world and world._play_view
	if self._cmp_cache_ok and self._cmp_active_sig() and pv
		and world.ready and not world.unsupported and world._scene ~= nil
		and self._cc_hx == hero.x and self._cc_hy == hero.y
		and self._cc_vw == vw and self._cc_vh == vh
		and self._cc_dock == dock_h and self._cc_tver == top_ver and self._cc_dser == dir_ser
		and self._cc_cwx == pv.cam_wx and self._cc_cwy == pv.cam_wy
		and self._cc_ca == pv.ca and self._cc_sa == pv.sa
		and self._cc_ps == pv.proj_scale and self._cc_sc == pv.scale
		and self._cc_sx == pv.sx and self._cc_sy == pv.sy
		and self._cc_pvw == pv.vw and self._cc_pvh == pv.vh then
		return true
	end

	local btn_sz = small and 24 or 32
	local sep <const> = small and 4 or 6
	local hx, hy = world:tile_to_screen(hero.x, hero.y, 0.25)
	hx = hx or (vw // 2)
	hy = hy or (vh // 2)

	local bot_max <const> = vh - dock_h - 6
	local aux_h = small and 22 or 24
	local aux_gap <const> = small and 4 or 8

	local px <const> = self._cmp_px_buf
	local py <const> = self._cmp_py_buf
	local ux <const> = self._cmp_ux_buf
	local uy <const> = self._cmp_uy_buf
	local angs <const> = self._cmp_ang_buf
	local order <const> = self._cmp_ord_buf
	local bytes <const> = self._cmp_bytes
	local arrows <const> = self._cmp_arrows

	-- 1. Project all 8 world directions to unit screen vectors & assign bijective 8-dir arrow icons
	for i = 1, 8 do
		local cd <const> = COMPASS_DIRS[i]
		local sx, sy = world:tile_to_screen(hero.x + cd.dx, hero.y + cd.dy, 0.25)
		local dx <const> = (sx or (hx + cd.dx * 48)) - hx
		local dy <const> = (sy or (hy + cd.dy * 32)) - hy
		local len <const> = math_sqrt(dx * dx + dy * dy)
		if len > 1e-3 then
			ux[i] = dx / len
			uy[i] = dy / len
		else
			local gl <const> = math_sqrt(cd.dx * cd.dx + cd.dy * cd.dy)
			ux[i] = cd.dx / gl
			uy[i] = cd.dy / gl
		end
		angs[i] = math_atan(uy[i], ux[i])
		bytes[i] = inp:dir_slot_byte(cd.slot, false)
	end
	local base_oct <const> = assign_bijective_octants(angs, order, arrows)

	-- 2. Compute exact minimum uniform radial scale so ALL 28 pairs satisfy Chebyshev gap >= btn_sz + sep
	local need_dist <const> = btn_sz + sep
	local req_r = btn_sz + (small and 10 or 18)
	for i = 1, 8 do
		for j = i + 1, 8 do
			local d <const> = math_max(math_abs(ux[i] - ux[j]), math_abs(uy[i] - uy[j]))
			if d > 1e-3 then
				local r_pair <const> = need_dist / d
				if r_pair > req_r then
					req_r = r_pair
				end
			end
		end
	end

	-- Compute ring bounds at exact isometric radius req_r
	local min_x, max_x = 1e9, -1e9
	local min_y, max_y = 1e9, -1e9
	for i = 1, 8 do
		local x0 <const> = math_floor(hx + ux[i] * req_r - btn_sz * 0.5 + 0.5)
		local y0 <const> = math_floor(hy + uy[i] * req_r - btn_sz * 0.5 + 0.5)
		px[i] = x0
		py[i] = y0
		if x0 < min_x then min_x = x0 end
		if x0 + btn_sz > max_x then max_x = x0 + btn_sz end
		if y0 < min_y then min_y = y0 end
		if y0 + btn_sz > max_y then max_y = y0 + btn_sz end
	end

	local ring_w <const> = max_x - min_x
	local ring_h <const> = max_y - min_y
	local test_left <const> = math_max(8, math_min(vw - ring_w - 8, min_x))
	local top_min = self._top_safe_fn and self._top_safe_fn(test_left, ring_w) or (small and 56 or 72)
	local avail_h = bot_max - top_min
	local aux_vert = false
	local aux_x, aux_y, tot_aw

	-- 3. If the full isometric ring exceeds tight viewport height/width (e.g. 320x240 / 844x390
	-- or fatal banner reducing vertical room), fall back to a camera-rotated rigid 3x3 perimeter
	-- grid; if vertical room still cannot fit a below-ring aux row, dock aux vertically beside the ring!
	if ring_w > vw - 16 or (ring_h + aux_gap + aux_h) > avail_h then
		local g_sep = small and 3 or sep
		local g_sz = btn_sz
		local gw_est <const> = g_sz * 3 + g_sep * 2
		-- Check horizontal candidate spans to find maximum vertical clearance (e.g. right of PAUSED)
		local cand_l = math_max(8, math_min(vw - gw_est - 8, hx - (gw_est // 2)))
		local best_top = self._top_safe_fn and self._top_safe_fn(cand_l, gw_est) or (small and 56 or 72)
		if self._top_safe_fn then
			local right_l <const> = math_max(8, vw - gw_est - 8)
			local tr <const> = self._top_safe_fn(right_l, gw_est)
			if tr < best_top then
				cand_l = right_l
				best_top = tr
			end
		end
		local g_avail <const> = bot_max - best_top
		if (gw_est + aux_gap + aux_h) > g_avail then
			-- Switch aux to a vertical column beside the 3x3 grid and fit strictly inside g_avail!
			aux_vert = true
			local aw_v <const> = small and 54 or 64
			local gap_v <const> = 4
			g_sep = 2
			-- Re-evaluate top_min over the combined [3x3 + gap + aux_col] span (prefer right-clear of PAUSED)
			local max_gh <const> = math_max(58, g_avail)
			g_sz = math_max(18, math_min(btn_sz, math_floor((max_gh - g_sep * 2) / 3)))
			local gw_v <const> = g_sz * 3 + g_sep * 2
			local comb_w <const> = gw_v + gap_v + aw_v
			cand_l = math_max(8, math_min(vw - comb_w - 8, hx - (comb_w // 2)))
			best_top = self._top_safe_fn and self._top_safe_fn(cand_l, comb_w) or (small and 56 or 72)
			if self._top_safe_fn then
				local right_l <const> = math_max(8, vw - comb_w - 8)
				local tr <const> = self._top_safe_fn(right_l, comb_w)
				if tr < best_top then
					cand_l = right_l
					best_top = tr
				end
			end
			local avail_v <const> = math_max(58, bot_max - best_top)
			g_sz = math_max(18, math_min(btn_sz, math_floor((avail_v - g_sep * 2) / 3)))
			btn_sz = g_sz
			local step <const> = btn_sz + g_sep
			local g_dim <const> = btn_sz * 3 + g_sep * 2
			local final_comb_w <const> = g_dim + gap_v + aw_v
			local base_x <const> = math_max(8, math_min(vw - final_comb_w - 8, cand_l))
			local base_y <const> = math_max(best_top, math_min(bot_max - g_dim, hy - (g_dim // 2)))
			local cx_g <const> = base_x + step + (btn_sz * 0.5)
			local cy_g <const> = base_y + step + (btn_sz * 0.5)
			for k = 1, 8 do
				local idx <const> = order[k]
				local oct <const> = ((base_oct - 1 + (k - 1)) % 8) + 1
				px[idx] = math_floor(cx_g + OCT_GX[oct] * step - btn_sz * 0.5 + 0.5)
				py[idx] = math_floor(cy_g + OCT_GY[oct] * step - btn_sz * 0.5 + 0.5)
			end
			min_x, max_x = base_x, base_x + g_dim
			min_y, max_y = base_y, base_y + g_dim
			top_min = best_top
			aux_x = base_x + g_dim + gap_v
			aux_y = base_y
			tot_aw = aw_v
			aux_h = g_dim
		else
			btn_sz = g_sz
			local step <const> = btn_sz + g_sep
			local g_dim <const> = btn_sz * 3 + g_sep * 2
			local base_x <const> = math_max(8, math_min(vw - g_dim - 8, cand_l))
			local base_y <const> = math_max(best_top, math_min(bot_max - (g_dim + aux_gap + aux_h), hy - (g_dim // 2)))
			local cx_g <const> = base_x + step + (btn_sz * 0.5)
			local cy_g <const> = base_y + step + (btn_sz * 0.5)
			for k = 1, 8 do
				local idx <const> = order[k]
				local oct <const> = ((base_oct - 1 + (k - 1)) % 8) + 1
				px[idx] = math_floor(cx_g + OCT_GX[oct] * step - btn_sz * 0.5 + 0.5)
				py[idx] = math_floor(cy_g + OCT_GY[oct] * step - btn_sz * 0.5 + 0.5)
			end
			min_x, max_x = base_x, base_x + g_dim
			min_y, max_y = base_y, base_y + g_dim
			top_min = best_top
		end
	end

	-- 4. For horizontal-aux modes, shift the entire 8-dir ring + below-ring aux row inside [top_min, bot_max]
	local shift_x, shift_y = 0, 0
	if not aux_vert then
		local total_h <const> = (max_y - min_y) + aux_gap + aux_h
		if min_x < 8 then shift_x = 8 - min_x
		elseif max_x > vw - 8 then shift_x = (vw - 8) - max_x end
		if min_y < top_min then
			shift_y = top_min - min_y
		elseif min_y + total_h > bot_max then
			shift_y = math_max(top_min - min_y, bot_max - (min_y + total_h))
		end
		local ring_cx <const> = math_floor((min_x + max_x) * 0.5 + shift_x)
		aux_y = math_floor(max_y + shift_y + aux_gap)
		local aw <const> = small and math_min(58, math_floor((vw - 24) / 3)) or 64
		tot_aw = aw * 3 + 8
		aux_x = math_max(8, math_min(vw - tot_aw - 8, ring_cx - (tot_aw // 2)))
	end

	-- Commit to Yoga signals only when values actually changed
	local changed = not self._cmp_active_sig()
		or self._cmp_sz_sig() ~= btn_sz
		or self._aux_vert_sig() ~= aux_vert
		or self._aux_x_sig() ~= aux_x
		or self._aux_y_sig() ~= aux_y
		or self._aux_w_sig() ~= tot_aw
		or self._aux_h_sig() ~= aux_h
	if not changed then
		for i = 1, 8 do
			if self._cmp_x_sigs[i]() ~= math_floor(px[i] + shift_x)
				or self._cmp_y_sigs[i]() ~= math_floor(py[i] + shift_y) then
				changed = true
				break
			end
		end
	end
	if changed then
		S.begin_batch()
		self._set_cmp_active(true)
		self._set_cmp_sz(btn_sz)
		self._set_aux_vert(aux_vert)
		self._set_aux_x(aux_x)
		self._set_aux_y(aux_y)
		self._set_aux_w(tot_aw)
		self._set_aux_h(aux_h)
		for i = 1, 8 do
			self._cmp_set_x[i](math_floor(px[i] + shift_x))
			self._cmp_set_y[i](math_floor(py[i] + shift_y))
		end
		S.end_batch()
	end
	if pv and world.ready and not world.unsupported and world._scene ~= nil then
		self._cmp_cache_ok = true
		self._cc_hx, self._cc_hy = hero.x, hero.y
		self._cc_vw, self._cc_vh = vw, vh
		self._cc_dock, self._cc_tver, self._cc_dser = dock_h, top_ver, dir_ser
		self._cc_cwx, self._cc_cwy = pv.cam_wx, pv.cam_wy
		self._cc_ca, self._cc_sa = pv.ca, pv.sa
		self._cc_ps, self._cc_sc = pv.proj_scale, pv.scale
		self._cc_sx, self._cc_sy = pv.sx, pv.sy
		self._cc_pvw, self._cc_pvh = pv.vw, pv.vh
	else
		self._cmp_cache_ok = false
	end
	return true
end

function WorldInteract:is_over(x, y, prompt)
	local r <const> = self._rects
	if self._menu_sig() ~= nil and self._menu_vis then
		if r.wi_box and r.wi_box.w > 0 and pt_in(x, y, r.wi_box) then
			return true
		end
	end
	if prompt and prompt.is_dir and self._cmp_active_sig() then
		for i = 8, 1, -1 do
			if pt_in(x, y, r[CMP_IDS[i]]) then return true end
		end
		local aids <const> = self._aux_vert_sig() and AUX_COL_IDS or AUX_IDS
		for i = 3, 1, -1 do
			if pt_in(x, y, r[aids[i]]) then return true end
		end
	end
	return false
end

function WorldInteract:hit_test_inside(x, y, prompt, session, inp)
	self:validate(session)
	local r <const> = self._rects
	-- 1. Yoga-mounted 8-dir isometric compass + 3 aux buttons (reverse draw order 8..1, 3..1)
	if prompt and prompt.is_dir and self._cmp_active_sig() then
		local aids <const> = self._aux_vert_sig() and AUX_COL_IDS or AUX_IDS
		for i = 3, 1, -1 do
			local ar <const> = r[aids[i]]
			if ar and ar.w > 0 and pt_in(x, y, ar) then
				session:send_key(AUX_KEYS[i].byte)
				return "consume"
			end
		end
		for i = 8, 1, -1 do
			local cr <const> = r[CMP_IDS[i]]
			if cr and cr.w > 0 and pt_in(x, y, cr) then
				local b <const> = self._cmp_bytes[i] or inp:dir_slot_byte(COMPASS_DIRS[i].slot, false)
				if b then session:send_key(b) end
				return "consume"
			end
		end
	end

	-- 2. Yoga-mounted tile context menu (strictly hits inside visible wi_box so clicks on
	-- visible HeroCard/ActionDock pass through cleanly after dismissing the menu)
	local m <const> = self._menu_sig()
	if m then
		if self._menu_vis then
			if r.wi_box and r.wi_box.w > 0 and pt_in(x, y, r.wi_box) then
				local ids <const> = self._2col_sig() and GACT_IDS or ACT_IDS
				for i = 1, m.count do
					if pt_in(x, y, r[ids[i]]) then
						local act <const> = m.actions[i]
						local tx <const>, ty <const> = m.tx, m.ty
						self:close()
						if act.kind == "tile" then
							session:do_tile_action(tx, ty, act.val, act.oid or 0)
						elseif act.kind == "nopick" then
							local dx <const> = tx - m.hx
							local dy <const> = ty - m.hy
							local slot = 0
							for di = 1, 8 do
								local cd <const> = COMPASS_DIRS[di]
								if cd.dx == dx and cd.dy == dy then
									slot = cd.slot
									break
								end
							end
							local b <const> = slot > 0 and inp and inp:dir_slot_byte(slot, false) or nil
							if b then
								session:send_key_seq({ string_byte("m"), b })
							end
						elseif act.kind == "pos" then
							session:send_pos(tx, ty, act.val or 1)
						end
						return "consume"
					end
				end
				return "consume"
			end
		else
			self:close()
		end
	end
	return nil
end

function WorldInteract:draw(batch, ctx, world, session, prompt, inp, vw, vh, hover_x, hover_y, ui_font)
	if not ui_font or ui_font <= 0 then return end
	self:validate(session)
	local r <const> = self._rects

	-- 1. Ornate tile context menu anchored BESIDE tapped tile via Yoga V.mount
	-- Text and widths come strictly from reactive _menu_vm (zero per-frame text measurement!).
	local m <const> = self._menu_sig()
	if m then
		local vm <const> = self._menu_vm()
		local dock_h <const> = self._dock_h_sig and self._dock_h_sig() or 68
		local bx, by, mw, _, is_2col, row_h, title_h, pad, gap, fs, ok = place_menu_from_vm(
			vm, world, m.tx, m.ty, vw, vh, self._top_safe_fn, dock_h)
		if self._menu_vis ~= ok then
			self._menu_vis = ok
			self._set_menu_vis(ok)
		end
		if ok then
			self._menu_fs = fs
			if bx ~= self._bx_sig() or by ~= self._by_sig() or mw ~= self._mw_sig()
				or is_2col ~= self._2col_sig() or row_h ~= self._row_h_sig()
				or title_h ~= self._title_h_sig() or pad ~= self._pad_sig() or gap ~= self._gap_sig() then
				S.begin_batch()
				self._set_bx(bx)
				self._set_by(by)
				self._set_mw(mw)
				self._set_2col(is_2col)
				self._set_row_h(row_h)
				self._set_title_h(title_h)
				self._set_pad(pad)
				self._set_gap(gap)
				S.end_batch()
			end
			local rb <const> = r.wi_box
			if rb and rb.w > 0 then
				pui.indigo_panel(batch, rb.x, rb.y, rb.w, rb.h, not is_2col, false)
				if vm.title and r.wi_title and r.wi_title.w > 0 then
					local rt <const> = r.wi_title
					pui.shadow_text(batch, ctx, ui_font, is_2col and 10 or 11, vm.title, rt.x + 2, rt.y, rt.w - 4, rt.h - 2, pui.GOLD_HI, pui.INK, ALIGN_LV)
					pui.divider_h(batch, rb.x + 6, rb.x + rb.w - 6, rt.y + rt.h - 1)
				end
				local ids <const> = is_2col and GACT_IDS or ACT_IDS
				local labels <const> = vm.labels
				for i = 1, vm.count do
					local act <const> = m.actions[i]
					local rr <const> = r[ids[i]]
					if rr and rr.w > 0 then
						pui.btn(batch, ctx, ui_font, fs, rr, labels[i], act.primary, pt_in(hover_x, hover_y, rr), false, false, act.icon)
					end
				end
			end
		end
	else
		if self._menu_vis then
			self._menu_vis = false
			self._set_menu_vis(false)
		end
	end

	-- 2. Yoga-mounted 8-direction compass + [Up] / [Self] / [Down]
	if self:_sync_compass(world, session, prompt, inp, vw, vh) then
		local arrows <const> = self._cmp_arrows
		for i = 1, 8 do
			local rr <const> = r[CMP_IDS[i]]
			if rr and rr.w > 0 then
				local hov <const> = pt_in(hover_x, hover_y, rr)
				pui.icon_btn(batch, rr, arrows[i] or "arrow_up", true, hov, false, false, hov and pui.GOLD_HI or pui.CYAN)
			end
		end
		local aids <const> = self._aux_vert_sig() and AUX_COL_IDS or AUX_IDS
		local aux_fs <const> = (self._aux_vert_sig() or vh < 320) and 10 or 11
		for i = 1, 3 do
			local rr <const> = r[aids[i]]
			if rr and rr.w > 0 then
				pui.btn(batch, ctx, ui_font, aux_fs, rr, lang.t(AUX_KEYS[i].key), false, pt_in(hover_x, hover_y, rr))
			end
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, top_safe_fn, dock_h_sig, top_ver_fn)
	local self <const> = setmetatable(table_create(0, 56), WorldInteract)
	self._layout = layout
	self._ctx = ctx
	self._top_safe_fn = top_safe_fn
	self._dock_h_sig = dock_h_sig
	self._top_ver_fn = top_ver_fn
	self._cmp_cache_ok = false
	self._menu_vis = false
	self._menu_fs = 12

	local menu_sig <const>, set_menu <const> = S.signal(nil)
	local menu_vis_sig <const>, set_menu_vis <const> = S.signal(false)
	self._set_menu_vis = set_menu_vis
	self.menu_open_sig = S.memo(function()
		return menu_sig() ~= nil and menu_vis_sig()
	end)
	local bx_sig <const>, set_bx <const> = S.signal(8)
	local by_sig <const>, set_by <const> = S.signal(56)
	local mw_sig <const>, set_mw <const> = S.signal(124)
	local is_2col_sig <const>, set_2col <const> = S.signal(false)
	local row_h_sig <const>, set_row_h <const> = S.signal(28)
	local title_h_sig <const>, set_title_h <const> = S.signal(21)
	local pad_sig <const>, set_pad <const> = S.signal(6)
	local gap_sig <const>, set_gap <const> = S.signal(3)
	self._menu_sig = menu_sig; self._set_menu = set_menu
	self._bx_sig = bx_sig; self._set_bx = set_bx
	self._by_sig = by_sig; self._set_by = set_by
	self._mw_sig = mw_sig; self._set_mw = set_mw
	self._2col_sig = is_2col_sig; self._set_2col = set_2col
	self._row_h_sig = row_h_sig; self._set_row_h = set_row_h
	self._title_h_sig = title_h_sig; self._set_title_h = set_title_h
	self._pad_sig = pad_sig; self._set_pad = set_pad
	self._gap_sig = gap_sig; self._set_gap = set_gap

	-- Reactive view-model for tile context menu: derives localized title, action labels, and
	-- measured 1-col / 2-col widths ONLY when menu, language, font, or viewport changes.
	local menu_vm <const> = S.memo(function()
		local m <const> = menu_sig()
		if not m then return EMPTY_MENU_VM end
		local _lang <const> = lang.current()
		local _font <const> = ctx.ui_font()
		local vw <const> = layout.vw_sig()
		local n <const> = m.count

		local title = nil
		local tk <const> = m.title_kind
		if tk == "mon" then
			title = L.monster(m.title_val)
		elseif tk == "key" then
			title = lang.t(m.title_val)
		elseif tk == "item" then
			if m.title_val and m.title_val ~= "" then
				title = L.item(m.title_val)
				if m.title_extra and m.title_extra > 0 then
					title = title .. " (+" .. m.title_extra .. ")"
				end
			elseif m.title_fallback then
				title = lang.t(m.title_fallback)
			end
		elseif tk == "trap" then
			if m.title_val and m.title_val ~= "" then
				title = L.message(m.title_val, true)
			elseif m.title_fallback then
				title = lang.t(m.title_fallback)
			end
		end

		local labels <const> = table_create(n, 0)
		local max_w1 <const> = math_max(96, math_min(210, vw - 16))
		local mw1 = math_min(124, max_w1)
		if title then
			mw1 = math_max(mw1, math_min(max_w1, ctx:ui_text_width(title, 11) + 20))
		end
		local pad2 <const> = 4
		local gap2 <const> = 2
		local max_cell <const> = math_max(72, math_floor((vw - 16 - pad2 * 2 - gap2) / 2))
		local cell_w = math_min(96, max_cell)
		for i = 1, n do
			local lbl <const> = lang.t(m.actions[i].label_key)
			labels[i] = lbl
			local w1 <const> = ctx:ui_text_width(lbl, 12) + 42
			if w1 > mw1 then
				mw1 = math_min(max_w1, w1)
			end
			local w2 <const> = ctx:ui_text_width(lbl, 10) + 34
			if w2 > cell_w then
				cell_w = math_min(max_cell, w2)
			end
		end
		local mh1 <const> = 12 + (title and 24 or 0) + n * 28 + math_max(0, n - 1) * 3
		local mw2 = math_min(vw - 16, cell_w * 2 + pad2 * 2 + gap2)
		if title then
			mw2 = math_max(mw2, math_min(vw - 16, ctx:ui_text_width(title, 10) + 16))
		end
		return {
			title = title,
			labels = labels,
			count = n,
			mw1 = mw1,
			mh1 = mh1,
			mw2 = mw2,
			rows2 = math_ceil(n / 2),
		}
	end)
	self._menu_vm = menu_vm

	local cmp_active_sig <const>, set_cmp_active <const> = S.signal(false)
	local cmp_sz_sig <const>, set_cmp_sz <const> = S.signal(32)
	local aux_vert_sig <const>, set_aux_vert <const> = S.signal(false)
	local aux_x_sig <const>, set_aux_x <const> = S.signal(8)
	local aux_y_sig <const>, set_aux_y <const> = S.signal(120)
	local aux_w_sig <const>, set_aux_w <const> = S.signal(200)
	local aux_h_sig <const>, set_aux_h <const> = S.signal(24)
	self._cmp_active_sig = cmp_active_sig; self._set_cmp_active = set_cmp_active
	self._cmp_sz_sig = cmp_sz_sig; self._set_cmp_sz = set_cmp_sz
	self._aux_vert_sig = aux_vert_sig; self._set_aux_vert = set_aux_vert
	self._aux_x_sig = aux_x_sig; self._set_aux_x = set_aux_x
	self._aux_y_sig = aux_y_sig; self._set_aux_y = set_aux_y
	self._aux_w_sig = aux_w_sig; self._set_aux_w = set_aux_w
	self._aux_h_sig = aux_h_sig; self._set_aux_h = set_aux_h

	local cmp_x_sigs <const>, cmp_set_x <const> = table_create(8, 0), table_create(8, 0)
	local cmp_y_sigs <const>, cmp_set_y <const> = table_create(8, 0), table_create(8, 0)
	for i = 1, 8 do
		cmp_x_sigs[i], cmp_set_x[i] = S.signal(0)
		cmp_y_sigs[i], cmp_set_y[i] = S.signal(0)
	end
	self._cmp_x_sigs = cmp_x_sigs; self._cmp_set_x = cmp_set_x
	self._cmp_y_sigs = cmp_y_sigs; self._cmp_set_y = cmp_set_y
	self._cmp_px_buf = table_create(8, 0)
	self._cmp_py_buf = table_create(8, 0)
	self._cmp_ux_buf = table_create(8, 0)
	self._cmp_uy_buf = table_create(8, 0)
	self._cmp_ang_buf = table_create(8, 0)
	self._cmp_ord_buf = table_create(8, 0)
	self._cmp_bytes = table_create(8, 0)
	self._cmp_arrows = table_create(8, 0)

	local col_props <const> = {
		width = "100%",
		gap = gap_sig,
		display = S.memo(function() return (menu_sig() ~= nil and not is_2col_sig()) and "flex" or "none" end),
	}
	for i = 1, MAX_TILE_ACTS do
		local idx <const> = i
		col_props[#col_props + 1] = Box {
			id = ACT_IDS[i],
			width = "100%",
			height = row_h_sig,
			display = S.memo(function()
				local m <const> = menu_sig()
				return (m and not is_2col_sig() and idx <= m.count) and "flex" or "none"
			end),
		}
	end

	local grid_props <const> = {
		width = "100%",
		gap = gap_sig,
		display = S.memo(function() return (menu_sig() ~= nil and is_2col_sig()) and "flex" or "none" end),
	}
	for r_i = 1, 3 do
		local i1 <const> = (r_i - 1) * 2 + 1
		local i2 <const> = i1 + 1
		grid_props[#grid_props + 1] = Row {
			width = "100%",
			height = row_h_sig,
			gap = gap_sig,
			display = S.memo(function()
				local m <const> = menu_sig()
				return (m and is_2col_sig() and i1 <= m.count) and "flex" or "none"
			end),
			Box {
				id = GACT_IDS[i1],
				flex = 1,
				height = "100%",
			},
			Box {
				id = GACT_IDS[i2],
				flex = 1,
				height = "100%",
				display = S.memo(function()
					local m <const> = menu_sig()
					return (m and i2 <= m.count) and "flex" or "none"
				end),
			},
		}
	end

	local box_props <const> = {
		id = "wi_box",
		position = "absolute",
		left = bx_sig,
		top = by_sig,
		width = mw_sig,
		padding = S.memo(function() return pad_sig() == 4 and "4 4 4 4" or "6 6 6 6" end),
		gap = gap_sig,
		display = S.memo(function() return menu_sig() ~= nil and "flex" or "none" end),
		Box {
			id = "wi_title",
			width = "100%",
			height = title_h_sig,
			display = S.memo(function()
				return menu_vm().title ~= nil and "flex" or "none"
			end),
		},
		Column(col_props),
		Column(grid_props),
	}

	local cmp_disp <const> = S.memo(function() return cmp_active_sig() and "flex" or "none" end)
	local root_children <const> = {
		position = "absolute",
		left = 0,
		top = 0,
		width = layout.vw_sig,
		height = layout.vh_sig,
		Column(box_props),
	}
	for i = 1, 8 do
		root_children[#root_children + 1] = Box {
			id = CMP_IDS[i],
			position = "absolute",
			left = cmp_x_sigs[i],
			top = cmp_y_sigs[i],
			width = cmp_sz_sig,
			height = cmp_sz_sig,
			display = cmp_disp,
		}
	end
	root_children[#root_children + 1] = Row {
		id = "wi_aux_row",
		position = "absolute",
		left = aux_x_sig,
		top = aux_y_sig,
		width = aux_w_sig,
		height = aux_h_sig,
		gap = 4,
		display = S.memo(function() return (cmp_active_sig() and not aux_vert_sig()) and "flex" or "none" end),
		Box { id = AUX_IDS[1], flex = 1, height = "100%" },
		Box { id = AUX_IDS[2], flex = 1, height = "100%" },
		Box { id = AUX_IDS[3], flex = 1, height = "100%" },
	}
	root_children[#root_children + 1] = Column {
		id = "wi_aux_col",
		position = "absolute",
		left = aux_x_sig,
		top = aux_y_sig,
		width = aux_w_sig,
		height = aux_h_sig,
		gap = 2,
		display = S.memo(function() return (cmp_active_sig() and aux_vert_sig()) and "flex" or "none" end),
		Box { id = AUX_COL_IDS[1], width = "100%", flex = 1 },
		Box { id = AUX_COL_IDS[2], width = "100%", flex = 1 },
		Box { id = AUX_COL_IDS[3], width = "100%", flex = 1 },
	}

	local ready <const> = S.memo(function()
		return (menu_sig() ~= nil or cmp_active_sig()) and layout.vw_sig() > 0 and layout.vh_sig() > 0
	end)
	local tree <const> = V.mount(Box(root_children), { ready = ready })
	self._tree = tree
	self._rects = tree.rects
	return self
end

return mod
