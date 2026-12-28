-- WorldInteract: short-tap vertical ornate tile context menu anchored BESIDE tapped tile
-- (doors, chests, fountains, sinks, altars, thrones, traps, pets, NPCs, shopkeepers, long-press
-- monsters) AND 8-direction isometric world compass with [Up] / [Down] / [Self] buttons.
local math_abs <const> = math.abs
local math_cos <const> = math.cos
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sin <const> = math.sin
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"

global <const> none

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

-- NHRT_TACT_* constants matching clibs/nhbridge/nh_runtime.h
local TACT_OPEN    <const> = 1
local TACT_CLOSE   <const> = 2
local TACT_KICK    <const> = 3
local TACT_CHAT    <const> = 4
local TACT_UNTAP   <const> = 5
local TACT_LOOT    <const> = 6
local TACT_FORCE   <const> = 7
local TACT_DRINK   <const> = 8
local TACT_DIP     <const> = 9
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
local TACT_ATTACK  <const> = 20

local TERR_STAIRS_UP   <const> = 9
local TERR_STAIRS_DOWN <const> = 10
local TERR_FOUNTAIN    <const> = 11
local TERR_ALTAR       <const> = 12
local TERR_SINK        <const> = 13
local TERR_THRONE      <const> = 14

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

local WorldInteract <const> = {}
WorldInteract.__index = WorldInteract

function WorldInteract:close()
	self._menu = nil
end

function WorldInteract:is_open()
	return self._menu ~= nil
end

-- Build contextual actions for a tapped tile via read-only `session:inspect_tile(tx, ty)`.
-- Returns true if an interactive context menu was opened, false if caller should walk/click directly.
function WorldInteract:try_open_tile(tx, ty, session, world, force_menu)
	local info <const> = session:inspect_tile(tx, ty)
	if not info then
		self._menu = nil
		return false
	end
	local snap <const> = session.snap
	local hero <const> = snap and snap.world and snap.world.hero
	local hx <const>, hy <const> = hero and hero.x or 0, hero and hero.y or 0
	local dist <const> = math_max(math_abs(tx - hx), math_abs(ty - hy))
	local adj <const> = dist <= 1
	local on_self <const> = (dist == 0)

	local actions <const> = {}
	local n = 0
	local function add(label_key, icon, kind, val, primary)
		n = n + 1
		actions[n] = { label = lang.t(label_key), icon = icon, kind = kind, val = val, primary = primary }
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
				self._menu = nil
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
				add("tile.close", "door", "tile", TACT_CLOSE, true)
				add("tile.travel", "map", "pos", 1, false)
			else
				self._menu = nil
				return false
			end
		elseif info.door_state == 2 then -- closed door
			if adj then
				add("tile.open", "door", "tile", TACT_OPEN, true)
				add("tile.kick", "action", "tile", TACT_KICK, false)
			else
				self._menu = nil
				return false
			end
		elseif info.door_state == 3 then -- locked door
			if adj then
				add("tile.kick", "action", "tile", TACT_KICK, true)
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
			add("tile.loot", "chest", "tile", TACT_LOOT, true)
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
		self._menu = nil
		return false
	end

	self._menu = {
		tx = tx, ty = ty,
		title = title,
		actions = actions,
		rects = table_create(n, 0),
		box = nil,
	}
	return true
end

function WorldInteract:is_over(x, y, prompt)
	if self._menu and self._menu.box and pt_in(x, y, self._menu.box) then
		return true
	end
	if prompt and prompt.is_dir and self._compass_rects then
		for i = 1, #self._compass_rects do
			if pt_in(x, y, self._compass_rects[i]) then
				return true
			end
		end
	end
	return false
end

function WorldInteract:hit_test(x, y, prompt, session, inp)
	-- 1. 8-dir isometric compass overlay (when prompt.is_dir)
	if prompt and prompt.is_dir and self._compass_rects then
		for i = 1, #self._compass_rects do
			local cr <const> = self._compass_rects[i]
			if pt_in(x, y, cr) then
				if cr.byte then
					session:send_key(cr.byte)
				end
				return "consume"
			end
		end
	end

	-- 2. Tile context menu
	local m <const> = self._menu
	if m then
		if m.box and pt_in(x, y, m.box) then
			for i = 1, #m.actions do
				if pt_in(x, y, m.rects[i]) then
					local act <const> = m.actions[i]
					local tx <const>, ty <const> = m.tx, m.ty
					self._menu = nil
					if act.kind == "tile" then
						session:do_tile_action(tx, ty, act.val, 0)
					elseif act.kind == "pos" then
						session:send_pos(tx, ty, act.val or 1)
					end
					return "consume"
				end
			end
			return "consume"
		else
			self._menu = nil
		end
	end
	return nil
end

function WorldInteract:draw(batch, ctx, world, session, prompt, inp, vw, vh, hover_x, hover_y, ui_font)
	if not ui_font or ui_font <= 0 then return end

	-- 1. Vertical ornate tile context menu anchored BESIDE tapped tile
	local m <const> = self._menu
	if m then
		local sx, sy = world:tile_to_screen(m.tx, m.ty, 0.35)
		if sx and sy then
			local row_h <const> = 28
			local hdr_h <const> = m.title and 22 or 0
			local pad <const> = 6
			local mw = 124
			if m.title then
				mw = math_max(mw, math_min(200, ctx:ui_text_width(m.title, 11) + 18))
			end
			for i = 1, #m.actions do
				mw = math_max(mw, math_min(200, ctx:ui_text_width(m.actions[i].label, 12) + 38))
			end
			local mh <const> = pad * 2 + hdr_h + #m.actions * row_h + (#m.actions - 1) * 3
			-- Anchor beside tile (prefer right side, flip left if near right edge)
			local bx = sx + 22
			if bx + mw > vw - 10 then
				bx = sx - mw - 22
			end
			bx = math_max(8, math_min(vw - mw - 8, bx))
			local by <const> = math_max(56, math_min(vh - mh - 86, sy - (mh // 2)))
			m.box = { x = bx, y = by, w = mw, h = mh }

			pui.indigo_panel(batch, bx, by, mw, mh, true, false)
			local cy = by + pad
			if m.title then
				pui.shadow_text(batch, ctx, ui_font, 11, m.title, bx + 8, cy, mw - 16, hdr_h - 2, pui.GOLD_HI, pui.INK, ALIGN_LV)
				pui.divider_h(batch, bx + 6, bx + mw - 6, cy + hdr_h - 2)
				cy = cy + hdr_h
			end
			for i = 1, #m.actions do
				local act <const> = m.actions[i]
				local rr <const> = { x = bx + pad, y = cy, w = mw - pad * 2, h = row_h }
				m.rects[i] = rr
				pui.btn(batch, ctx, ui_font, 12, rr, act.label, act.primary, pt_in(hover_x, hover_y, rr), false, false, act.icon)
				cy = cy + row_h + 3
			end
		end
	end

	-- 2. 8-Direction Isometric World Compass + [Up] / [Down] / [Self] when prompt.is_dir
	if prompt and prompt.is_dir then
		local snap <const> = session.snap
		local hero <const> = snap and snap.world and snap.world.hero
		if hero and hero.x and hero.y then
			local rects <const> = {}
			local rn = 0
			local btn_sz <const> = 32
			for i = 1, 8 do
				local cd <const> = COMPASS_DIRS[i]
				local sx, sy = world:tile_to_screen(hero.x + cd.dx, hero.y + cd.dy, 0.25)
				if sx and sy then
					local rx <const> = math_max(8, math_min(vw - btn_sz - 8, sx - (btn_sz // 2)))
					local ry <const> = math_max(60, math_min(vh - btn_sz - 110, sy - (btn_sz // 2)))
					local b <const> = inp:dir_slot_byte(cd.slot, false)
					local rr <const> = { x = rx, y = ry, w = btn_sz, h = btn_sz, byte = b }
					rn = rn + 1
					rects[rn] = rr
					local hov <const> = pt_in(hover_x, hover_y, rr)
					pui.icon_btn(batch, rr, cd.arrow, true, hov, false, false, hov and pui.GOLD_HI or pui.CYAN)
				end
			end
			-- Auxiliary [Up] / [Down] / [Self] buttons below hero compass!
			local cx, cy = world:tile_to_screen(hero.x, hero.y, 0.1)
			cx = cx or (vw // 2)
			cy = math_min(vh - 128, (cy or (vh // 2)) + 68)
			local aux <const> = {
				{ label = lang.t("hud.compass_up"),   byte = string_byte("<") },
				{ label = lang.t("hud.compass_self"), byte = string_byte(".") },
				{ label = lang.t("hud.compass_down"), byte = string_byte(">") },
			}
			local aw <const> = 64
			local ah <const> = 26
			local tot_w <const> = aw * 3 + 10
			local ax0 <const> = math_max(8, math_min(vw - tot_w - 8, cx - (tot_w // 2)))
			for i = 1, 3 do
				local rr <const> = { x = ax0 + (i - 1) * (aw + 5), y = cy, w = aw, h = ah, byte = aux[i].byte }
				rn = rn + 1
				rects[rn] = rr
				pui.btn(batch, ctx, ui_font, 11, rr, aux[i].label, false, pt_in(hover_x, hover_y, rr))
			end
			self._compass_rects = rects
		end
	else
		self._compass_rects = nil
	end
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 4), WorldInteract)
	self._menu = nil
	self._compass_rects = nil
	return self
end

return mod
