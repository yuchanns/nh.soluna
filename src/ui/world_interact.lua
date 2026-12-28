-- WorldInteract: short-tap vertical ornate tile context menu (mounted via ui.signal + ui.view Yoga)
-- anchored BESIDE tapped tile (doors, chests, fountains, sinks, altars, thrones, traps, pets, NPCs,
-- shopkeepers, long-press monsters) AND 8-direction isometric world compass with [Up] / [Self] / [Down].
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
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

local MAX_TILE_ACTS <const> = 6
local ACT_IDS <const> = table_create(MAX_TILE_ACTS, 0)
for i = 1, MAX_TILE_ACTS do ACT_IDS[i] = "wi_act_" .. i end

-- Compass 8 world directions: { dir_slot (1..8 matching nh.input), world dx, world dy, arrow }
local COMPASS_DIRS <const> = {
	{ slot = 1, dx = -1, dy =  0, arrow = "arrow_left" },
	{ slot = 2, dx = -1, dy = -1, arrow = "arrow_nw" },
	{ slot = 3, dx =  0, dy = -1, arrow = "arrow_up" },
	{ slot = 4, dx =  1, dy = -1, arrow = "arrow_ne" },
	{ slot = 5, dx =  1, dy =  0, arrow = "arrow_right" },
	{ slot = 6, dx =  1, dy =  1, arrow = "arrow_se" },
	{ slot = 7, dx =  0, dy =  1, arrow = "arrow_down" },
	{ slot = 8, dx = -1, dy =  1, arrow = "arrow_sw" },
}

local AUX_KEYS <const> = {
	{ key = "hud.compass_up",   byte = string_byte("<") },
	{ key = "hud.compass_self", byte = string_byte(".") },
	{ key = "hud.compass_down", byte = string_byte(">") },
}

local WorldInteract <const> = {}
WorldInteract.__index = WorldInteract

function WorldInteract:close()
	if self._menu_sig() ~= nil then
		self._set_menu(nil)
	end
end

function WorldInteract:is_open()
	return self._menu_sig() ~= nil
end

-- Build contextual actions for a tapped tile via read-only `session:inspect_tile(tx, ty)`.
-- Returns true if an interactive context menu was opened, false if caller should walk/click directly.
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
			primary = primary,
			oid = oid or 0,
		}
	end

	local title = nil

	-- 1. Creature on tile
	if info.has_mon then
		title = L.monster(info.mon_name)
		if info.mon_tame then
			if adj then
				if info.mon_can_ride then
					add("tile.ride", "horse", "tile", TACT_RIDE, true)
				end
				add("tile.chat", "pet", "tile", TACT_CHAT, false)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		elseif info.mon_shk then
			if adj then
				add("tile.pay", "coin", "tile", TACT_PAY, true)
				add("tile.chat", "shopkeeper", "tile", TACT_CHAT, false)
			else
				add("tile.travel", "map", "pos", 1, true)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		elseif info.mon_peaceful then
			if adj then
				add("tile.chat", "npc", "tile", TACT_CHAT, true)
			else
				add("tile.travel", "map", "pos", 1, true)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		else
			-- Hostile monster: direct tap attacks; long-press (force_menu) opens Attack / Inspect!
			if not force_menu then
				self:close()
				return false
			end
			add("tile.attack", "weapon", "pos", 1, true)
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		end
	end

	-- 2. Door states (1=open, 2=closed, 3=locked)
	if n == 0 and info.door_state and info.door_state >= 1 and info.door_state <= 3 then
		if info.door_state == 1 then -- open door
			if adj then
				title = lang.t("tile.door_open")
				add("tile.close", "door", "tile", TACT_CLOSE, true)
				add("tile.travel", "map", "pos", 1, false)
			else
				self:close()
				return false
			end
		elseif info.door_state == 2 then -- closed door
			if adj then
				title = lang.t("tile.door_closed")
				add("tile.open", "door", "tile", TACT_OPEN, true)
				add("tile.kick", "action", "tile", TACT_KICK, false)
			else
				self:close()
				return false
			end
		elseif info.door_state == 3 then -- locked door
			title = lang.t("tile.door_locked")
			if adj then
				if info.has_key_tool and info.key_o_id and info.key_o_id > 0 then
					add("tile.unlock", "tool", "tile", TACT_UNLOCK, true, info.key_o_id)
					add("tile.kick", "action", "tile", TACT_KICK, false)
				else
					add("tile.kick", "action", "tile", TACT_KICK, true)
				end
				add("tile.open", "door", "tile", TACT_OPEN, false)
			else
				add("tile.travel", "map", "pos", 1, true)
			end
		end
	end

	-- 3. Known trap
	if n == 0 and info.trap_known then
		title = L.message(info.trap_name, false)
		if adj then
			add("tile.untrap", "trap", "tile", TACT_UNTAP, true)
		end
		add("tile.travel", "map", "pos", 1, false)
		add("tile.look", "eye", "tile", TACT_LOOK, false)
	end

	-- 4. Container / Fountain / Altar / Sink / Throne / Floor items when adjacent or on_self
	if n == 0 then
		local terr <const> = info.terrain or 0
		if info.has_container and on_self then
			title = info.objs and info.objs[1] and L.item(info.objs[1].name) or nil
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
			add("tile.force", "weapon", "tile", TACT_FORCE, false)
			add("tile.pickup", "bag", "tile", TACT_PICKUP, false)
		elseif (terr == TERR_FOUNTAIN or terr == TERR_SINK) and on_self then
			add("tile.drink", "fountain", "tile", TACT_DRINK, true)
			add("tile.sit", "hero", "tile", TACT_SIT, false)
		elseif terr == TERR_ALTAR and on_self then
			add("tile.pray", "altar", "tile", TACT_PRAY, true)
			add("tile.offer", "amulet", "tile", TACT_OFFER, false)
		elseif terr == TERR_THRONE and on_self then
			add("tile.sit", "hero", "tile", TACT_SIT, true)
		elseif terr == TERR_STAIRS_DOWN and on_self then
			add("hud.prim_down", "stairs_down", "tile", TACT_DOWN, true)
		elseif terr == TERR_STAIRS_UP and on_self then
			add("hud.prim_up", "stairs_up", "tile", TACT_UP, true)
		elseif info.obj_total and info.obj_total > 0 and (on_self or force_menu) then
			title = info.objs and info.objs[1] and L.item(info.objs[1].name) or nil
			if on_self then
				add("tile.pickup", "bag", "tile", TACT_PICKUP, true)
			else
				add("tile.travel", "map", "pos", 1, true)
			end
			add("tile.look", "eye", "tile", TACT_LOOK, false)
		end
	end

	if n == 0 then
		self:close()
		return false
	end

	-- Compute exact Yoga menu width and initial screen anchor synchronously
	local ctx <const> = self._ctx
	local mw = 124
	if title and ctx then
		mw = math_max(mw, math_min(200, ctx:ui_text_width(title, 11) + 18))
	end
	if ctx then
		for i = 1, n do
			mw = math_max(mw, math_min(200, ctx:ui_text_width(actions[i].label, 12) + 38))
		end
	end
	local mh <const> = 12 + (title and 24 or 0) + n * 28 + math_max(0, n - 1) * 3
	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local sx, sy = world and world:tile_to_screen(tx, ty, 0.35)
	local bx = (sx or (vw // 2)) + 22
	if bx + mw > vw - 10 then
		bx = (sx or (vw // 2)) - mw - 22
	end
	bx = math_max(8, math_min(vw - mw - 8, bx))
	local by <const> = math_max(56, math_min(vh - mh - 86, (sy or (vh // 2)) - (mh // 2)))

	S.begin_batch()
	self._set_mw(mw)
	self._set_bx(bx)
	self._set_by(by)
	self._set_menu({
		tx = tx, ty = ty,
		title = title,
		actions = actions,
		count = n,
		mh = mh,
	})
	S.end_batch()
	return true
end

function WorldInteract:is_over(x, y, prompt)
	if self._menu_sig() ~= nil then
		local r <const> = self._rects
		if r.wi_box and r.wi_box.w > 0 and pt_in(x, y, r.wi_box) then
			return true
		end
	end
	if prompt and prompt.is_dir and self._compass_n > 0 then
		local rects <const> = self._compass_rects
		for i = 1, self._compass_n do
			if pt_in(x, y, rects[i]) then
				return true
			end
		end
	end
	return false
end

function WorldInteract:hit_test(x, y, prompt, session, inp)
	-- 1. 8-dir isometric compass overlay (when prompt.is_dir)
	if prompt and prompt.is_dir and self._compass_n > 0 then
		local rects <const> = self._compass_rects
		for i = 1, self._compass_n do
			local cr <const> = rects[i]
			if pt_in(x, y, cr) then
				if cr.byte then
					session:send_key(cr.byte)
				end
				return "consume"
			end
		end
	end

	-- 2. Yoga-mounted tile context menu
	local m <const> = self._menu_sig()
	if m then
		local r <const> = self._rects
		if r.wi_box and r.wi_box.w > 0 and pt_in(x, y, r.wi_box) then
			for i = 1, m.count do
				if pt_in(x, y, r[ACT_IDS[i]]) then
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
		else
			self:close()
		end
	end
	return nil
end

function WorldInteract:draw(batch, ctx, world, session, prompt, inp, vw, vh, hover_x, hover_y, ui_font)
	if not ui_font or ui_font <= 0 then return end

	-- 1. Vertical ornate tile context menu anchored BESIDE tapped tile via Yoga V.mount
	local m <const> = self._menu_sig()
	if m then
		local sx, sy = world:tile_to_screen(m.tx, m.ty, 0.35)
		if sx and sy then
			local mw <const> = self._mw_sig()
			local mh <const> = m.mh
			local bx = sx + 22
			if bx + mw > vw - 10 then
				bx = sx - mw - 22
			end
			bx = math_max(8, math_min(vw - mw - 8, bx))
			local by <const> = math_max(56, math_min(vh - mh - 86, sy - (mh // 2)))
			if bx ~= self._bx_sig() or by ~= self._by_sig() then
				S.begin_batch()
				self._set_bx(bx)
				self._set_by(by)
				S.end_batch()
			end
			local r <const> = self._rects
			local rb <const> = r.wi_box
			if rb and rb.w > 0 then
				pui.indigo_panel(batch, rb.x, rb.y, rb.w, rb.h, true, false)
				if m.title and r.wi_title and r.wi_title.w > 0 then
					local rt <const> = r.wi_title
					pui.shadow_text(batch, ctx, ui_font, 11, m.title, rt.x + 2, rt.y, rt.w - 4, rt.h - 2, pui.GOLD_HI, pui.INK, ALIGN_LV)
					pui.divider_h(batch, rb.x + 6, rb.x + rb.w - 6, rt.y + rt.h - 1)
				end
				for i = 1, m.count do
					local act <const> = m.actions[i]
					local rr <const> = r[ACT_IDS[i]]
					if rr and rr.w > 0 then
						pui.btn(batch, ctx, ui_font, 12, rr, act.label, act.primary, pt_in(hover_x, hover_y, rr), false, false, act.icon)
					end
				end
			end
		end
	end

	-- 2. 8-Direction Isometric World Compass + [Up] / [Self] / [Down] when prompt.is_dir
	if prompt and prompt.is_dir then
		local snap <const> = session.snap
		local hero <const> = snap and snap.world and snap.world.hero
		if hero and hero.x and hero.y then
			local rects <const> = self._compass_rects
			local rn = 0
			local btn_sz <const> = vw < 360 and 28 or 32
			for i = 1, 8 do
				local cd <const> = COMPASS_DIRS[i]
				local sx, sy = world:tile_to_screen(hero.x + cd.dx, hero.y + cd.dy, 0.25)
				if sx and sy then
					rn = rn + 1
					local rr <const> = rects[rn]
					rr.x = math_max(8, math_min(vw - btn_sz - 8, sx - (btn_sz // 2)))
					rr.y = math_max(54, math_min(vh - btn_sz - 96, sy - (btn_sz // 2)))
					rr.w = btn_sz
					rr.h = btn_sz
					rr.byte = inp:dir_slot_byte(cd.slot, false)
					local hov <const> = pt_in(hover_x, hover_y, rr)
					pui.icon_btn(batch, rr, cd.arrow, true, hov, false, false, hov and pui.GOLD_HI or pui.CYAN)
				end
			end
			-- Auxiliary [Up] / [Self] / [Down] buttons below hero compass (clamped cleanly to 320px floor!)
			local cx, cy = world:tile_to_screen(hero.x, hero.y, 0.1)
			cx = cx or (vw // 2)
			cy = math_max(54, math_min(vh - 112, (cy or (vh // 2)) + 64))
			local aw <const> = math_min(64, math_max(44, math_floor((vw - 26) / 3)))
			local ah <const> = 24
			local tot_w <const> = aw * 3 + 10
			local ax0 <const> = math_max(8, math_min(vw - tot_w - 8, cx - (tot_w // 2)))
			for i = 1, 3 do
				rn = rn + 1
				local rr <const> = rects[rn]
				rr.x = ax0 + (i - 1) * (aw + 5)
				rr.y = cy
				rr.w = aw
				rr.h = ah
				rr.byte = AUX_KEYS[i].byte
				pui.btn(batch, ctx, ui_font, 11, rr, lang.t(AUX_KEYS[i].key), false, pt_in(hover_x, hover_y, rr))
			end
			self._compass_n = rn
		else
			self._compass_n = 0
		end
	else
		self._compass_n = 0
	end
end

local mod <const> = {}

function mod.new(layout, ctx)
	local self <const> = setmetatable(table_create(0, 12), WorldInteract)
	self._layout = layout
	self._ctx = ctx

	local menu_sig <const>, set_menu <const> = S.signal(nil)
	local bx_sig <const>, set_bx <const> = S.signal(8)
	local by_sig <const>, set_by <const> = S.signal(56)
	local mw_sig <const>, set_mw <const> = S.signal(124)
	self._menu_sig = menu_sig
	self._set_menu = set_menu
	self._bx_sig = bx_sig
	self._set_bx = set_bx
	self._by_sig = by_sig
	self._set_by = set_by
	self._mw_sig = mw_sig
	self._set_mw = set_mw

	-- Preallocate 11 reusable compass rect slots (8 directions + 3 aux buttons)
	local crects <const> = table_create(11, 0)
	for i = 1, 11 do
		crects[i] = { x = 0, y = 0, w = 0, h = 0, byte = 0 }
	end
	self._compass_rects = crects
	self._compass_n = 0

	local box_props <const> = {
		id = "wi_box",
		position = "absolute",
		left = bx_sig,
		top = by_sig,
		width = mw_sig,
		padding = "6 6 6 6",
		gap = 3,
		display = S.memo(function() return menu_sig() ~= nil and "flex" or "none" end),
		Box {
			id = "wi_title",
			width = "100%",
			height = 21,
			display = S.memo(function()
				local m <const> = menu_sig()
				return (m and m.title ~= nil) and "flex" or "none"
			end),
		},
	}
	for i = 1, MAX_TILE_ACTS do
		local idx <const> = i
		box_props[#box_props + 1] = Box {
			id = ACT_IDS[i],
			width = "100%",
			height = 28,
			display = S.memo(function()
				local m <const> = menu_sig()
				return (m and idx <= m.count) and "flex" or "none"
			end),
		}
	end

	local view <const> = Box {
		position = "absolute",
		left = 0,
		top = 0,
		width = layout.vw_sig,
		height = layout.vh_sig,
		Column(box_props),
	}

	local ready <const> = S.memo(function()
		return menu_sig() ~= nil and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
