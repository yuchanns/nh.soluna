-- WorldInteract: short-tap vertical ornate tile context menu AND 8-direction isometric world
-- compass with [Up] / [Self] / [Down] — 100% mounted via ui.signal + ui.view (Yoga) so draw
-- and hit_test read the exact same Yoga layout with zero draw-time rect tables and zero overlap
-- even at 320x240!
local math_abs <const> = math.abs
local math_ceil <const> = math.ceil
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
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

-- Compass 8 world directions: { dir_slot (1..8 matching nh.input), world dx, world dy, arrow, gx, gy }
local COMPASS_DIRS <const> = {
	{ slot = 1, dx = -1, dy =  0, arrow = "arrow_left",  gx = -1, gy =  0 },
	{ slot = 2, dx = -1, dy = -1, arrow = "arrow_nw",    gx = -1, gy = -1 },
	{ slot = 3, dx =  0, dy = -1, arrow = "arrow_up",    gx =  0, gy = -1 },
	{ slot = 4, dx =  1, dy = -1, arrow = "arrow_ne",    gx =  1, gy = -1 },
	{ slot = 5, dx =  1, dy =  0, arrow = "arrow_right", gx =  1, gy =  0 },
	{ slot = 6, dx =  1, dy =  1, arrow = "arrow_se",    gx =  1, gy =  1 },
	{ slot = 7, dx =  0, dy =  1, arrow = "arrow_down",  gx =  0, gy =  1 },
	{ slot = 8, dx = -1, dy =  1, arrow = "arrow_sw",    gx = -1, gy =  1 },
}

local AUX_KEYS <const> = {
	{ key = "hud.compass_up",   byte = string_byte("<") },
	{ key = "hud.compass_self", byte = string_byte(".") },
	{ key = "hud.compass_down", byte = string_byte(">") },
}

local function compute_menu_layout(actions, n, title, world, tx, ty, vw, vh, top_safe_fn, dock_h, ctx)
	local sx, sy = nil, nil
	if world then
		sx, sy = world:tile_to_screen(tx, ty, 0.35)
	end
	local ok <const> = (sx ~= nil and sy ~= nil)
	local cx <const> = sx or (vw // 2)
	local cy <const> = sy or (vh // 2)
	local bot_y <const> = vh - (dock_h or 68) - 4

	-- 1. Try standard single-column menu first
	local max_w1 <const> = math_min(210, vw - 16)
	local mw1 = math_min(124, max_w1)
	if title then
		mw1 = math_max(mw1, math_min(max_w1, ctx:ui_text_width(title, 11) + 20))
	end
	for i = 1, n do
		local w_lbl <const> = ctx:ui_text_width(actions[i].label, 12) + 42
		if w_lbl > mw1 then
			mw1 = math_min(max_w1, w_lbl)
		end
	end
	local mh1 <const> = 12 + (title and 24 or 0) + n * 28 + math_max(0, n - 1) * 3
	local bx1 = cx + 22
	if bx1 + mw1 > vw - 10 then
		bx1 = cx - mw1 - 22
	end
	bx1 = math_max(8, math_min(vw - mw1 - 8, bx1))
	local top_y1 <const> = top_safe_fn and top_safe_fn(bx1, mw1) or 56
	local avail_h1 <const> = bot_y - top_y1

	if mh1 <= avail_h1 or n <= 2 then
		local row_h = 28
		local title_h = title and 21 or 0
		local pad = 6
		local gap = 3
		local fs = 12
		local mh = mh1
		if mh > avail_h1 and avail_h1 > 40 then
			pad = 4; gap = 2; fs = 10
			title_h = title and 18 or 0
			local th_tot <const> = title and (title_h + gap) or 0
			row_h = math_max(18, math_min(26, math_floor((avail_h1 - pad * 2 - th_tot - math_max(0, n - 1) * gap) / n)))
			mh = pad * 2 + th_tot + n * row_h + math_max(0, n - 1) * gap
		end
		local by1 <const> = math_max(top_y1, math_min(bot_y - mh, cy - (mh // 2)))
		return bx1, by1, mw1, mh, false, row_h, title_h, pad, gap, fs, ok
	end

	-- 2. Compact 2-column Yoga grid when 1-column menu exceeds usable height (e.g. 320x240 with 4-6 actions)
	local pad <const> = 4
	local gap <const> = 2
	local fs <const> = 10
	local title_h <const> = title and 18 or 0
	local th_tot <const> = title and (title_h + gap) or 0
	local rows <const> = math_ceil(n / 2)
	local max_cell <const> = math_max(72, math_floor((vw - 16 - pad * 2 - gap) / 2))
	local cell_w = math_min(96, max_cell)
	for i = 1, n do
		local w_lbl <const> = ctx:ui_text_width(actions[i].label, fs) + 34
		if w_lbl > cell_w then
			cell_w = math_min(max_cell, w_lbl)
		end
	end
	local mw2 = math_min(vw - 16, cell_w * 2 + pad * 2 + gap)
	if title then
		mw2 = math_max(mw2, math_min(vw - 16, ctx:ui_text_width(title, 10) + 16))
	end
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
	local eff_title_h <const> = title and (avail_h2 < 82 and 15 or title_h) or 0
	local eff_th_tot <const> = title and (eff_title_h + gap) or 0
	local row_h <const> = math_max(16, math_min(24, math_floor((avail_h2 - pad * 2 - eff_th_tot - math_max(0, rows - 1) * gap) / rows)))
	local mh2 <const> = pad * 2 + eff_th_tot + rows * row_h + math_max(0, rows - 1) * gap
	local by2 <const> = math_max(top_y2, math_min(bot_y - mh2, cy - (mh2 // 2)))
	return bx2, by2, mw2, mh2, true, row_h, eff_title_h, pad, gap, fs, ok
end

local WorldInteract <const> = {}
WorldInteract.__index = WorldInteract

function WorldInteract:close()
	self._menu_vis = false
	if self._menu_sig() ~= nil then
		self._set_menu(nil)
	end
end

function WorldInteract:is_open()
	return self._menu_sig() ~= nil
end

function WorldInteract:is_menu_visible()
	return self._menu_sig() ~= nil and self._menu_vis == true
end

function WorldInteract:dismiss_if_open()
	if self._menu_sig() ~= nil then
		local was_vis <const> = self._menu_vis == true
		self:close()
		return was_vis
	end
	return false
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
			or (info.has_container == true) ~= m.had_container then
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
			label = lang.t(label_key),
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

	local title = nil
	if info.has_mon then
		title = L.monster(info.mon_name)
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
		if ds == 1 then
			title = lang.t("tile.door_open")
		elseif ds == 2 then
			title = lang.t("tile.door_closed")
		elseif ds == 3 then
			title = lang.t("tile.door_locked")
		else
			title = lang.t("tile.door_broken")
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
		title = top_item ~= "" and L.item(top_item) or lang.t("tile.container")
		add("tile.loot", "chest", "tile", TACT_LOOT, true)
		if info.key_o_id and info.key_o_id > 0 then
			add("tile.unlock", "key", "tile", TACT_UNLOCK, false, info.key_o_id)
		end
		add("tile.force", "weapon", "tile", TACT_FORCE, false)
		add("tile.untrap", "trap", "tile", TACT_UNTAP, false)
		add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
	elseif info.trap_known and adj then
		title = (info.trap_name and info.trap_name ~= "") and L.message(info.trap_name, true) or lang.t("tile.trap")
		add("tile.untrap", "trap", "tile", TACT_UNTAP, true)
		add("tile.look", "eye", "tile", TACT_LOOK, false)
	elseif on_self then
		local t <const> = info.terrain or 0
		if obj_total > 0 then
			title = top_item ~= "" and L.item(top_item) or nil
			if title and obj_total > 1 then
				title = title .. " (+" .. (obj_total - 1) .. ")"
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
		if top_item ~= "" then
			title = L.item(top_item)
			if obj_total > 1 then
				title = title .. " (+" .. (obj_total - 1) .. ")"
			end
		end
		add("tile.look", "eye", "tile", TACT_LOOK, true)
		add("tile.travel", "stairs_down", "pos", 1, false)
	else
		self:close()
		return false
	end

	if n == 0 then
		self:close()
		return false
	end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local dock_h <const> = self._dock_h_sig and self._dock_h_sig() or 68
	local bx, by, mw, mh, is_2col, row_h, title_h, pad, gap, fs, ok = compute_menu_layout(
		actions, n, title, world, tx, ty, vw, vh, self._top_safe_fn, dock_h, self._ctx)
	if not ok then
		self:close()
		return false
	end
	self._menu_vis = true

	local w <const> = snap and snap.world
	S.begin_batch()
	self._set_mw(mw)
	self._set_bx(bx)
	self._set_by(by)
	self._set_2col(is_2col)
	self._set_row_h(row_h)
	self._set_title_h(title_h)
	self._set_pad(pad)
	self._set_gap(gap)
	self._set_menu({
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
		title = title,
		actions = actions,
		count = n,
		mh = mh,
		is_2col = is_2col,
		fs = fs,
	})
	S.end_batch()
	return true
end

-- Update reactive Yoga compass positions (called before draw/hit_test whenever prompt.is_dir is active).
-- Keeps projected anchor on wide viewports while guaranteeing ZERO overlap among all 11 buttons
-- even on 320x240!
function WorldInteract:_sync_compass(world, session, prompt, inp, vw, vh)
	local active <const> = (prompt ~= nil and prompt.is_dir == true)
	local snap <const> = active and session and session.snap or nil
	local hero <const> = snap and snap.world and snap.world.hero or nil
	if not active or not hero or not hero.x or not hero.y then
		if self._cmp_active_sig() then
			self._set_cmp_active(false)
		end
		return false
	end

	local small <const> = (vh < 320 or vw < 380)
	local btn_sz <const> = small and 24 or 32
	local hx, hy = world:tile_to_screen(hero.x, hero.y, 0.25)
	hx = hx or (vw // 2)
	hy = hy or (vh // 2)

	local top_min <const> = small and 38 or 54
	local bot_max <const> = small and (vh - 68) or (vh - 88)
	local aux_h <const> = small and 22 or 24
	local aux_gap <const> = small and 4 or 8

	local px = self._cmp_px_buf
	local py = self._cmp_py_buf
	local bytes = self._cmp_bytes
	local min_x, max_x = 1e9, -1e9
	local min_y, max_y = 1e9, -1e9

	if small then
		-- Rigid 3x3 non-overlapping compass ring centered on hero anchor (total 80x80 at btn_sz=24, step=28)
		local step <const> = btn_sz + 4
		for i = 1, 8 do
			local cd <const> = COMPASS_DIRS[i]
			local x0 <const> = hx + cd.gx * step - (btn_sz // 2)
			local y0 <const> = hy + cd.gy * step - (btn_sz // 2)
			px[i] = x0
			py[i] = y0
			bytes[i] = inp:dir_slot_byte(cd.slot, false)
			if x0 < min_x then min_x = x0 end
			if x0 + btn_sz > max_x then max_x = x0 + btn_sz end
			if y0 < min_y then min_y = y0 end
			if y0 + btn_sz > max_y then max_y = y0 + btn_sz end
		end
	else
		-- Projected isometric directions with minimum non-overlapping radial separation from hero center
		local min_rx <const> = btn_sz + 24
		local min_ry <const> = btn_sz + 14
		for i = 1, 8 do
			local cd <const> = COMPASS_DIRS[i]
			local sx, sy = world:tile_to_screen(hero.x + cd.dx, hero.y + cd.dy, 0.25)
			local dx <const> = (sx or (hx + cd.gx * 48)) - hx
			local dy <const> = (sy or (hy + cd.gy * 32)) - hy
			local len <const> = math_sqrt(dx * dx + dy * dy)
			local ux, uy
			if len > 1e-3 then
				ux, uy = dx / len, dy / len
			else
				local gl <const> = math_sqrt(cd.gx * cd.gx + cd.gy * cd.gy)
				ux, uy = cd.gx / gl, cd.gy / gl
			end
			local rad_x <const> = math_max(math_abs(dx), math_abs(ux) * min_rx)
			local rad_y <const> = math_max(math_abs(dy), math_abs(uy) * min_ry)
			local ox <const> = (ux < 0 and -rad_x or rad_x)
			local oy <const> = (uy < 0 and -rad_y or rad_y)
			local x0 <const> = math_floor(hx + ox - btn_sz * 0.5 + 0.5)
			local y0 <const> = math_floor(hy + oy - btn_sz * 0.5 + 0.5)
			px[i] = x0
			py[i] = y0
			bytes[i] = inp:dir_slot_byte(cd.slot, false)
			if x0 < min_x then min_x = x0 end
			if x0 + btn_sz > max_x then max_x = x0 + btn_sz end
			if y0 < min_y then min_y = y0 end
			if y0 + btn_sz > max_y then max_y = y0 + btn_sz end
		end
	end

	-- Shift the entire 8-dir ring + below-ring aux row as ONE rigid unit so NO button ever overlaps!
	local total_h <const> = (max_y - min_y) + aux_gap + aux_h
	local shift_x = 0
	if min_x < 8 then shift_x = 8 - min_x
	elseif max_x > vw - 8 then shift_x = (vw - 8) - max_x end
	local shift_y = 0
	if min_y < top_min then
		shift_y = top_min - min_y
	elseif min_y + total_h > bot_max then
		shift_y = math_max(top_min - min_y, bot_max - (min_y + total_h))
	end

	local ring_cx <const> = math_floor((min_x + max_x) * 0.5 + shift_x)
	local aux_y <const> = math_floor(max_y + shift_y + aux_gap)
	local aw <const> = small and math_min(58, math_floor((vw - 24) / 3)) or 64
	local tot_aw <const> = aw * 3 + 8
	local aux_x <const> = math_max(8, math_min(vw - tot_aw - 8, ring_cx - (tot_aw // 2)))

	-- Commit to Yoga signals only when values actually changed
	local changed = not self._cmp_active_sig()
		or self._cmp_sz_sig() ~= btn_sz
		or self._aux_x_sig() ~= aux_x
		or self._aux_y_sig() ~= aux_y
		or self._aux_w_sig() ~= tot_aw
		or self._aux_h_sig() ~= aux_h
	if not changed then
		for i = 1, 8 do
			if self._cmp_x_sigs[i]() ~= (px[i] + shift_x) or self._cmp_y_sigs[i]() ~= (py[i] + shift_y) then
				changed = true
				break
			end
		end
	end
	if changed then
		S.begin_batch()
		self._set_cmp_active(true)
		self._set_cmp_sz(btn_sz)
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
		for i = 1, 8 do
			if pt_in(x, y, r[CMP_IDS[i]]) then return true end
		end
		for i = 1, 3 do
			if pt_in(x, y, r[AUX_IDS[i]]) then return true end
		end
	end
	return false
end

function WorldInteract:hit_test_inside(x, y, prompt, session, inp)
	self:validate(session)
	local r <const> = self._rects
	-- 1. Yoga-mounted 8-dir isometric compass + 3 aux buttons
	if prompt and prompt.is_dir and self._cmp_active_sig() then
		for i = 1, 8 do
			local cr <const> = r[CMP_IDS[i]]
			if cr and cr.w > 0 and pt_in(x, y, cr) then
				local b <const> = self._cmp_bytes[i] or inp:dir_slot_byte(COMPASS_DIRS[i].slot, false)
				if b then session:send_key(b) end
				return "consume"
			end
		end
		for i = 1, 3 do
			local ar <const> = r[AUX_IDS[i]]
			if ar and ar.w > 0 and pt_in(x, y, ar) then
				session:send_key(AUX_KEYS[i].byte)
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
				local ids <const> = m.is_2col and GACT_IDS or ACT_IDS
				for i = 1, m.count do
					if pt_in(x, y, r[ids[i]]) then
						local act <const> = m.actions[i]
						local tx <const>, ty <const> = m.tx, m.ty
						self:close()
						if act.kind == "tile" then
							session:do_tile_action(tx, ty, act.val, act.oid or 0)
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
	local m <const> = self._menu_sig()
	if m then
		local dock_h <const> = self._dock_h_sig and self._dock_h_sig() or 68
		local bx, by, mw, mh, is_2col, row_h, title_h, pad, gap, fs, ok = compute_menu_layout(
			m.actions, m.count, m.title, world, m.tx, m.ty, vw, vh, self._top_safe_fn, dock_h, ctx)
		self._menu_vis = ok
		if ok then
			m.mh = mh
			m.is_2col = is_2col
			m.fs = fs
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
				if m.title and r.wi_title and r.wi_title.w > 0 then
					local rt <const> = r.wi_title
					pui.shadow_text(batch, ctx, ui_font, is_2col and 10 or 11, m.title, rt.x + 2, rt.y, rt.w - 4, rt.h - 2, pui.GOLD_HI, pui.INK, ALIGN_LV)
					pui.divider_h(batch, rb.x + 6, rb.x + rb.w - 6, rt.y + rt.h - 1)
				end
				local ids <const> = is_2col and GACT_IDS or ACT_IDS
				for i = 1, m.count do
					local act <const> = m.actions[i]
					local rr <const> = r[ids[i]]
					if rr and rr.w > 0 then
						pui.btn(batch, ctx, ui_font, fs, rr, act.label, act.primary, pt_in(hover_x, hover_y, rr), false, false, act.icon)
					end
				end
			end
		end
	else
		self._menu_vis = false
	end

	-- 2. Yoga-mounted 8-direction compass + [Up] / [Self] / [Down]
	if self:_sync_compass(world, session, prompt, inp, vw, vh) then
		for i = 1, 8 do
			local rr <const> = r[CMP_IDS[i]]
			if rr and rr.w > 0 then
				local hov <const> = pt_in(hover_x, hover_y, rr)
				pui.icon_btn(batch, rr, COMPASS_DIRS[i].arrow, true, hov, false, false, hov and pui.GOLD_HI or pui.CYAN)
			end
		end
		for i = 1, 3 do
			local rr <const> = r[AUX_IDS[i]]
			if rr and rr.w > 0 then
				pui.btn(batch, ctx, ui_font, vh < 320 and 10 or 11, rr, lang.t(AUX_KEYS[i].key), false, pt_in(hover_x, hover_y, rr))
			end
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, top_safe_fn, dock_h_sig)
	local self <const> = setmetatable(table_create(0, 32), WorldInteract)
	self._layout = layout
	self._ctx = ctx
	self._top_safe_fn = top_safe_fn
	self._dock_h_sig = dock_h_sig
	self._menu_vis = false

	local menu_sig <const>, set_menu <const> = S.signal(nil)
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

	local cmp_active_sig <const>, set_cmp_active <const> = S.signal(false)
	local cmp_sz_sig <const>, set_cmp_sz <const> = S.signal(32)
	local aux_x_sig <const>, set_aux_x <const> = S.signal(8)
	local aux_y_sig <const>, set_aux_y <const> = S.signal(120)
	local aux_w_sig <const>, set_aux_w <const> = S.signal(200)
	local aux_h_sig <const>, set_aux_h <const> = S.signal(24)
	self._cmp_active_sig = cmp_active_sig; self._set_cmp_active = set_cmp_active
	self._cmp_sz_sig = cmp_sz_sig; self._set_cmp_sz = set_cmp_sz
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
	self._cmp_bytes = table_create(8, 0)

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
				local m <const> = menu_sig()
				return (m and m.title ~= nil) and "flex" or "none"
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
		display = cmp_disp,
		Box { id = AUX_IDS[1], flex = 1, height = "100%" },
		Box { id = AUX_IDS[2], flex = 1, height = "100%" },
		Box { id = AUX_IDS[3], flex = 1, height = "100%" },
	}

	local ready <const> = S.memo(function()
		return (menu_sig() ~= nil or cmp_active_sig()) and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(Box(root_children), { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
