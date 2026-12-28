-- Top-Right Plan A HUD: Twelve-Shichen & Floor Plaque, Pause/Debug/System Menu (☰),
-- anchored System Menu popover (all keyboard shortcuts hidden on touch_ui),
-- live explored 80x21 minimap with North-Reset (北↑) & Recenter (回中),
-- and centered clickable Expanded Floor Map modal.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local string_match <const> = string.match
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local quad <const> = matquad.quad
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local MAP_W <const> = 80
local MAP_H <const> = 21
local MAX_MENU_ITEMS <const> = 10

local MENU_ROW_IDS <const> = table_create(MAX_MENU_ITEMS, 0)
for i = 1, MAX_MENU_ITEMS do
	MENU_ROW_IDS[i] = "mrow_" .. i
end

-- Minimap terrain palette (indigo-gold aesthetic matching Style C)
local MM_BG          <const> = 0xe8080c18
local MM_WALL_VIS    <const> = 0xffb8c8e8
local MM_WALL_EXP    <const> = 0xff5a6a92
local MM_FLOOR_VIS   <const> = 0xff4c5e8a
local MM_FLOOR_EXP   <const> = 0xff222d4c
local MM_DOOR_CLOSED <const> = 0xffe6a244
local MM_DOOR_OPEN   <const> = 0xff8a6842
local MM_STAIR_UP    <const> = 0xff5ef2ff
local MM_STAIR_DN    <const> = 0xffffd854
local MM_WATER       <const> = 0xff3c78d8
local MM_LAVA        <const> = 0xffff642e
local MM_FEATURE     <const> = 0xffb884f4
local MM_ITEM        <const> = 0xff62e89c
local MM_MON         <const> = 0xffff5468
local MM_PET         <const> = 0xff7ef5dc
local MM_HERO        <const> = 0xfffff078

local function shichen_index(hour)
	local h <const> = math_floor((hour or 12) % 24)
	return ((h + 1) // 2) % 12
end

-- Uniform floor label across all viewports derived from NetHack's describe_level()
-- so branch levels (e.g. Gnomish Mines dlevel=4, level_desc="Dlvl:7") always show true
-- dungeon depth instead of branch-local dlevel, while keeping tutorial & special names.
local function format_floor_label(in_tut, w)
	local dlvl <const> = (w and w.dlevel and w.dlevel > 0) and w.dlevel or 1
	local ldesc <const> = (w and w.level_desc and w.level_desc ~= "") and w.level_desc or nil
	if in_tut then
		local tut_n <const> = ldesc and string_match(ldesc, "^Tutorial:(%d+)$")
		return lang.t("hud.tutorial_floor", { n = tut_n or dlvl })
	end
	if ldesc then
		local depth_n <const> = string_match(ldesc, "^Dlvl:(%d+)$")
		if depth_n then
			return lang.t("hud.dlvl_short", { n = depth_n })
		end
		return ldesc
	end
	return lang.t("hud.dlvl_short", { n = dlvl })
end

local function terrain_color(t, vis)
	local is_vis <const> = vis == 2
	if t == 1 then -- WALL
		return is_vis and MM_WALL_VIS or MM_WALL_EXP
	elseif t == 2 or t == 3 or t == 4 or t == 5 then -- ROOM / CORR / DOORWAY
		return is_vis and MM_FLOOR_VIS or MM_FLOOR_EXP
	elseif t == 6 or t == 8 then -- OPEN / BROKEN DOOR
		return MM_DOOR_OPEN
	elseif t == 7 then -- CLOSED DOOR
		return MM_DOOR_CLOSED
	elseif t == 9 then -- STAIRS UP
		return MM_STAIR_UP
	elseif t == 10 then -- STAIRS DOWN
		return MM_STAIR_DN
	elseif t == 15 or t == 17 then -- POOL / ICE
		return MM_WATER
	elseif t == 16 then -- LAVA
		return MM_LAVA
	elseif t >= 11 and t <= 14 or t == 18 or t == 19 or t == 20 or t == 21 then
		return MM_FEATURE
	end
	return nil
end

local function expanded_map_cs(rc)
	return math_max(2, math_min(6, rc.w // MAP_W, rc.h // MAP_H))
end

local function scan_minimap_cells(cache, terr, vis)
	local xs <const>, ys <const>, cols <const> = cache.xs, cache.ys, cache.cols
	local n = 0
	if terr and vis then
		local idx = 1
		for y = 0, MAP_H - 1 do
			for x = 0, MAP_W - 1 do
				local v <const> = vis[idx]
				if v and v > 0 then
					local t <const> = terr[idx] & 0xff
					if t ~= 0 then
						local col <const> = terrain_color(t, v)
						if col then
							n = n + 1
							xs[n] = x
							ys[n] = y
							cols[n] = col
						end
					end
				end
				idx = idx + 1
			end
		end
	end
	cache.count = n
end

local function draw_minimap_grid(batch, x0, y0, w, h, snap, cs, cache)
	pui.fill_rect(batch, x0, y0, w, h, MM_BG)
	local world <const> = snap and snap.world or nil
	if not world or not world.ready then
		return
	end
	local ox <const> = x0 + ((w - MAP_W * cs) // 2)
	local oy <const> = y0 + ((h - MAP_H * cs) // 2)

	-- Static explored terrain cells derived reactively from session.snap_sig & visibility
	local xs <const>, ys <const>, cols <const> = cache.xs, cache.ys, cache.cols
	local cn <const> = cache.count
	for i = 1, cn do
		batch:add(quad(cs, cs, cols[i]), ox + xs[i] * cs, oy + ys[i] * cs)
	end

	-- Live entities (items, monsters, pets) read directly from current snapshot
	local ents <const> = world.entities
	if ents then
		for i = 1, #ents do
			local e <const> = ents[i]
			local k <const> = e.kind
			local col = nil
			if k == 1 then col = MM_MON
			elseif k == 2 then col = MM_PET
			elseif k == 3 then col = MM_ITEM
			elseif k == 4 then col = MM_DOOR_CLOSED
			end
			if col then
				batch:add(quad(cs, cs, col), ox + e.x * cs, oy + e.y * cs)
			end
		end
	end

	-- Hero highlight marker
	local hero <const> = world.hero
	if hero then
		local hx <const> = ox + (hero.x or 0) * cs
		local hy <const> = oy + (hero.y or 0) * cs
		batch:add(quad(cs + 2, cs + 2, pui.INK), hx - 1, hy - 1)
		batch:add(quad(cs, cs, MM_HERO), hx, hy)
	end
end

local TopRightHud <const> = {}
TopRightHud.__index = TopRightHud

function TopRightHud:is_menu_open()
	return self.menu_open_sig()
end

function TopRightHud:is_map_open()
	return self.map_open_sig()
end

function TopRightHud:close_overlays()
	if self.menu_open_sig() or self.map_open_sig() then
		S.begin_batch()
		self._set_menu_open(false)
		self._set_map_open(false)
		S.end_batch()
		return true
	end
	return false
end

function TopRightHud:reset_cache()
	self._set_mm_epoch(S.untrack(self._mm_epoch) + 1)
end

function TopRightHud:toggle_menu()
	S.begin_batch()
	local next_v <const> = not self.menu_open_sig()
	self._set_menu_open(next_v)
	if next_v then
		self._set_map_open(false)
	end
	S.end_batch()
end

function TopRightHud:toggle_map()
	S.begin_batch()
	local next_v <const> = not self.map_open_sig()
	self._set_map_open(next_v)
	if next_v then
		self._set_menu_open(false)
	end
	S.end_batch()
end

function TopRightHud:is_over(x, y)
	if self.menu_open_sig() or self.map_open_sig() then
		return true
	end
	local r <const> = self._rects
	local vm <const> = self._vm()
	if pt_in(x, y, r.top_row) then
		return true
	end
	if vm.show_minimap and pt_in(x, y, r.minimap_card) then
		return true
	end
	if not vm.show_minimap then
		if (vm.nw and pt_in(x, y, r.time_plaque_m))
			or pt_in(x, y, r.btn_map_m)
			or (vm.cam_rotated and pt_in(x, y, r.btn_north_m)) then
			return true
		end
	end
	return false
end

function TopRightHud:hit_test_overlay(x, y)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if vm.is_debug and vm.can_dbg and pt_in(x, y, r.btn_debug) then
		return "debug"
	end
	return nil
end

function TopRightHud:hit_test(x, y)
	-- 1. Expanded Floor Map modal takes precedence when open
	if self.map_open_sig() then
		local er <const> = self._map_rects
		if pt_in(x, y, er.map_close) then
			return "close_overlays"
		end
		if pt_in(x, y, er.map_center) then
			return "recenter_cam"
		end
		if self._vm().cam_rotated and pt_in(x, y, er.map_north) then
			return "reset_north"
		end
		local rc <const> = er.map_canvas
		if pt_in(x, y, rc) then
			if not self._vm().can_travel or rc.w <= 0 or rc.h <= 0 then
				return "consume"
			end
			local cs <const> = expanded_map_cs(rc)
			local ox <const> = rc.x + ((rc.w - MAP_W * cs) // 2)
			local oy <const> = rc.y + ((rc.h - MAP_H * cs) // 2)
			local tx <const> = (x - ox) // cs
			local ty <const> = (y - oy) // cs
			if tx >= 1 and tx < MAP_W and ty >= 0 and ty < MAP_H then
				return "map_travel", tx, ty
			end
			return "consume"
		end
		if not pt_in(x, y, er.map_modal) then
			return "close_overlays"
		end
		return "consume"
	end

	-- 2. System Menu Popover when open
	if self.menu_open_sig() then
		local r <const> = self._rects
		if pt_in(x, y, r.btn_menu) then
			return "toggle_menu"
		end
		local mr <const> = self._menu_rects
		local mvm <const> = self._menu_vm()
		for i = 1, mvm.count do
			if pt_in(x, y, mr[MENU_ROW_IDS[i]]) then
				local item <const> = mvm.items[i]
				if item.enabled then
					return item.id
				end
				return "consume"
			end
		end
		if not pt_in(x, y, mr.popover) then
			return "close_overlays"
		end
		return "consume"
	end

	-- 3. Persistent Top-Right chrome & minimap
	local r <const> = self._rects
	local vm <const> = self._vm()
	if pt_in(x, y, r.btn_menu) then
		return "toggle_menu"
	end
	if vm.is_debug and vm.can_dbg and pt_in(x, y, r.btn_debug) then
		return "debug"
	end
	if vm.can_pause and pt_in(x, y, r.btn_pause) then
		return "pause"
	end
	if vm.is_debug and ((not vm.nw and pt_in(x, y, r.time_plaque)) or (vm.nw and pt_in(x, y, r.time_plaque_m))) then
		return "cycle_tod"
	end
	if vm.show_minimap then
		if vm.cam_rotated and pt_in(x, y, r.btn_north) then
			return "reset_north"
		end
		if pt_in(x, y, r.btn_center) then
			return "recenter_cam"
		end
		if vm.can_map and (pt_in(x, y, r.btn_expand) or pt_in(x, y, r.minimap_canvas)) then
			return "toggle_map"
		end
		if pt_in(x, y, r.minimap_card) then
			return "consume"
		end
	else
		if vm.cam_rotated and pt_in(x, y, r.btn_north_m) then
			return "reset_north"
		end
		if pt_in(x, y, r.btn_map_m) then
			return vm.can_map and "toggle_map" or "consume"
		end
	end
	return nil
end

function TopRightHud:draw(batch, ctx, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local vm <const> = self._vm()
	local rmb <const> = r.btn_menu
	if not rmb or rmb.w <= 0 then
		return
	end
	local snap <const> = self._snap()

	-- 1. Shichen & Floor Plaque (Row 1 on desktop/landscape; Row 2 on narrow mobile portrait for zero overlap)
	local rt <const> = vm.nw and r.time_plaque_m or r.time_plaque
	if rt and rt.w > 0 then
		local tp_hov <const> = vm.is_debug and pt_in(hover_x, hover_y, rt)
		pui.indigo_panel(batch, rt.x, rt.y, rt.w, rt.h, false, tp_hov)
		local icon_cx <const> = rt.x + 10
		local icon_cy <const> = rt.y + (rt.h // 2)
		pui.icon_shichen(batch, icon_cx, icon_cy, vm.hour)
		local tx <const> = rt.x + 19
		local tw <const> = rt.w - 22
		if tw > 10 then
			local y1 <const> = rt.y + math_max(2, (rt.h - 26) // 2)
			if vm.top_turns then
				local lw <const> = tw - vm.top_turns_w - 4
				if lw > 4 then
					if vm.tw1_base > lw then
						batch:add(matclip.rect(lw, rt.h), tx, rt.y)
						pui.shadow_text(batch, ctx, ui_font, vm.time_fs, vm.time_str, tx, y1, 400, 13, pui.GOLD_HI, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
					else
						pui.shadow_text(batch, ctx, ui_font, vm.time_fs, vm.time_str, tx, y1, lw + 2, 13, pui.GOLD_HI, pui.INK, ALIGN_LV)
					end
				end
				if vm.tw2 > tw then
					batch:add(matclip.rect(tw, rt.h), tx, rt.y)
					pui.shadow_text(batch, ctx, ui_font, 10, vm.top_turns, tx, y1, tw, 13, pui.SUB, pui.INK, ALIGN_RV)
					pui.shadow_text(batch, ctx, ui_font, 10, vm.sub_str, tx, y1 + 13, 400, 13, pui.SUB, pui.INK, ALIGN_LV)
					batch:add(matclip.rect())
				else
					pui.shadow_text(batch, ctx, ui_font, 10, vm.top_turns, tx, y1, tw, 13, pui.SUB, pui.INK, ALIGN_RV)
					pui.shadow_text(batch, ctx, ui_font, 10, vm.sub_str, tx, y1 + 13, tw + 2, 13, pui.SUB, pui.INK, ALIGN_LV)
				end
			elseif vm.tw1_base > tw or vm.tw2 > tw then
				batch:add(matclip.rect(tw, rt.h), tx, rt.y)
				pui.shadow_text(batch, ctx, ui_font, vm.time_fs, vm.time_str, tx, y1, 400, 13, pui.GOLD_HI, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, vm.sub_str, tx, y1 + 13, 400, 13, pui.SUB, pui.INK, ALIGN_LV)
				batch:add(matclip.rect())
			else
				pui.shadow_text(batch, ctx, ui_font, vm.time_fs, vm.time_str, tx, y1, tw + 2, 13, pui.GOLD_HI, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, vm.sub_str, tx, y1 + 13, tw + 2, 13, pui.SUB, pui.INK, ALIGN_LV)
			end
		end
	end

	-- 2. Pause / Resume Button
	local rp <const> = r.btn_pause
	local pstyle <const> = vm.paused and "amber" or "indigo"
	pui.btn(batch, ctx, rp, vm.pause_lbl, hover_x, hover_y, ui_font, vm.fs, pstyle, vm.can_pause, nil)
	if vm.pause_lbl == "" then
		local pcol <const> = vm.can_pause and (vm.paused and pui.AMBER or pui.TXT) or pui.MUTED
		if vm.paused then
			pui.icon_play(batch, rp.x + (rp.w // 2), rp.y + (rp.h // 2), pcol)
		else
			pui.icon_pause(batch, rp.x + (rp.w // 2), rp.y + (rp.h // 2), pcol)
		end
	end

	-- 3. Debug Badge/Button (only in -D mode)
	if vm.is_debug then
		pui.btn(batch, ctx, r.btn_debug, vm.dbg_lbl, hover_x, hover_y, ui_font, vm.fs, "violet", vm.can_dbg, nil)
	end

	-- 4. System Menu Toggle Button (☰)
	local mopen <const> = self.menu_open_sig()
	pui.btn(batch, ctx, rmb, "", hover_x, hover_y, ui_font, vm.fs, mopen and "gold" or "indigo", vm.can_menu, nil)
	pui.icon_menu(batch, rmb.x + (rmb.w // 2), rmb.y + (rmb.h // 2), vm.can_menu and (mopen and pui.GOLD_HI or pui.TXT) or pui.MUTED)

	-- 5. Desktop Live Minimap OR Mobile Compact Map Pill (skip small minimap while expanded map covers it)
	local map_open <const> = self.map_open_sig()
	if vm.show_minimap then
		local rmc <const> = r.minimap_card
		if not map_open and rmc and rmc.w > 0 then
			pui.indigo_panel(batch, rmc.x, rmc.y, rmc.w, rmc.h, false, false)
			local rcv <const> = r.minimap_canvas
			draw_minimap_grid(batch, rcv.x, rcv.y, rcv.w, rcv.h, snap, 2, self._mm_cache)
			pui.outline_rect(batch, rcv.x, rcv.y, rcv.w, rcv.h, (vm.can_map and pt_in(hover_x, hover_y, rcv)) and pui.GOLD_HI or pui.TRIM)
			if vm.cam_rotated then
				pui.btn(batch, ctx, r.btn_north, vm.north_lbl, hover_x, hover_y, ui_font, 10, "amber", true, nil)
			end
			pui.btn(batch, ctx, r.btn_center, vm.center_lbl, hover_x, hover_y, ui_font, 10, "subtle", true, nil)
			pui.btn(batch, ctx, r.btn_expand, "+", hover_x, hover_y, ui_font, 11, "subtle", vm.can_map, nil)
		end
	else
		if vm.cam_rotated then
			pui.btn(batch, ctx, r.btn_north_m, vm.north_lbl, hover_x, hover_y, ui_font, 11, "amber", true, nil)
		end
		pui.btn(batch, ctx, r.btn_map_m, vm.map_m_lbl, hover_x, hover_y, ui_font, 11, "indigo", vm.can_map, nil)
	end
end

function TopRightHud:draw_overlays(batch, ctx, hover_x, hover_y, ui_font)
	local mopen <const> = self.menu_open_sig()
	local map_open <const> = self.map_open_sig()
	if not mopen and not map_open then
		return
	end
	local vm <const> = self._vm()
	local snap <const> = self._snap()

	-- 6. Anchored System Menu Popover
	if mopen then
		local mr <const> = self._menu_rects
		local rpop <const> = mr.popover
		if rpop and rpop.w > 0 then
			local mvm <const> = self._menu_vm()
			pui.indigo_panel(batch, rpop.x, rpop.y, rpop.w, rpop.h, true, false)
			for i = 1, mvm.count do
				local item <const> = mvm.items[i]
				local rr <const> = mr[MENU_ROW_IDS[i]]
				if rr and rr.w > 0 then
					local hov <const> = item.enabled and pt_in(hover_x, hover_y, rr)
					if hov then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, item.danger and pui.CRIMSON_BG or 0xee243462)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, item.danger and pui.CRIMSON_RIM or pui.GOLD)
					end
					local fg <const> = (not item.enabled) and pui.MUTED
						or (item.danger and pui.CRIMSON or (hov and pui.GOLD_HI or pui.TXT))
					local lbl_w <const> = item.key_hint and (rr.w - 44) or (rr.w - 16)
					pui.shadow_text(batch, ctx, ui_font, mvm.fs, item.label, rr.x + 8, rr.y, lbl_w, rr.h, fg, item.enabled and pui.INK or nil, ALIGN_LV)
					if item.key_hint then
						pui.shadow_text(batch, ctx, ui_font, 10, item.key_hint, rr.x + rr.w - 42, rr.y, 34, rr.h, pui.SUB, pui.INK, ALIGN_RV)
					end
				end
			end
		end
	end

	-- 7. Centered Expanded Floor Map Overlay
	if map_open then
		local er <const> = self._map_rects
		local rm <const> = er.map_modal
		if rm and rm.w > 0 then
			local vw <const>, vh <const> = self._vw(), self._vh()
			batch:add(quad(vw, vh, 0xa8060a14), 0, 0)
			pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)
			local rh <const> = er.map_header
			pui.shadow_text(batch, ctx, ui_font, 14, vm.map_title, rh.x + 4, rh.y, rh.w - 8, rh.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
			pui.divider_h(batch, rm.x + 10, rm.x + rm.w - 10, rh.y + rh.h)

			local rcv <const> = er.map_canvas
			local cs <const> = expanded_map_cs(rcv)
			draw_minimap_grid(batch, rcv.x, rcv.y, rcv.w, rcv.h, snap, cs, self._mm_cache)
			pui.outline_rect(batch, rcv.x, rcv.y, rcv.w, rcv.h, pui.GOLD_DK)

			local rht <const> = er.map_hint
			if vm.can_travel and rht and rht.w > 20 then
				pui.shadow_text(batch, ctx, ui_font, 11, vm.map_hint, rht.x, rht.y, rht.w, rht.h, pui.SUB, pui.INK, ALIGN_LV)
			end
			if vm.cam_rotated then
				pui.btn(batch, ctx, er.map_north, vm.north_lbl, hover_x, hover_y, ui_font, 11, "amber", true, nil)
			end
			pui.btn(batch, ctx, er.map_center, vm.center_lbl, hover_x, hover_y, ui_font, 11, "indigo", true, nil)
			pui.btn(batch, ctx, er.map_close, vm.close_lbl, hover_x, hover_y, ui_font, 11, "primary", true, nil)
		end
	end
end

local function push_menu_item(items, n, touch, id, label, key_hint, enabled, danger)
	n = n + 1
	items[n] = {
		id = id,
		label = label,
		key_hint = (not touch) and key_hint or nil,
		enabled = enabled,
		danger = danger == true,
	}
	return n
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, world, modal_kind_sig)
	local self <const> = setmetatable(table_create(0, 16), TopRightHud)
	local mm_cache <const> = {
		epoch = -1, dnum = -1, dlevel = -1, tver = -1, vver = -1, count = 0,
		xs = table_create(256, 0), ys = table_create(256, 0), cols = table_create(256, 0),
	}
	self._mm_cache = mm_cache
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local narrow_w <const> = layout.narrow_w
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local menu_open_sig <const>, set_menu_open <const> = S.signal(false)
	local map_open_sig <const>, set_map_open <const> = S.signal(false)
	local mm_epoch_sig <const>, set_mm_epoch <const> = S.signal(0)
	self.menu_open_sig = menu_open_sig
	self.map_open_sig = map_open_sig
	self._set_menu_open = set_menu_open
	self._set_map_open = set_map_open
	self._mm_epoch = mm_epoch_sig
	self._set_mm_epoch = set_mm_epoch
	self._snap = session.snap_sig
	self._vw = vw
	self._vh = vh

	local show_minimap_sig <const> = S.memo(function()
		return (not narrow_w()) and (not compact_h())
	end)
	local map_visible_sig <const> = S.memo(function()
		return show_minimap_sig() or map_open_sig()
	end)

	-- Reactively maintain static explored minimap cells outside draw():
	-- skips 80x21 scan while hidden (mobile collapsed), refreshes on floor/terrain/vis/run change.
	S.effect(function()
		local epoch <const> = mm_epoch_sig()
		if not map_visible_sig() then
			mm_cache.epoch = -1
			mm_cache.count = 0
			return
		end
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		if not w or not w.ready or not w.terrain or not w.vis then
			mm_cache.epoch = -1
			mm_cache.dnum, mm_cache.dlevel, mm_cache.tver, mm_cache.vver, mm_cache.count = -1, -1, -1, -1, 0
			return
		end
		local dnum <const> = w.dnum or -1
		local dlevel <const> = w.dlevel or -1
		local tver <const> = w.terrain_ver or -1
		local vver <const> = w.vis_ver or -1
		if mm_cache.epoch == epoch and mm_cache.dnum == dnum and mm_cache.dlevel == dlevel
			and mm_cache.tver == tver and mm_cache.vver == vver then
			return
		end
		mm_cache.epoch, mm_cache.dnum, mm_cache.dlevel, mm_cache.tver, mm_cache.vver = epoch, dnum, dlevel, tver, vver
		scan_minimap_cells(mm_cache, w.terrain, w.vis)
	end)

	-- Auto-close HUD popovers whenever an engine modal or prompt opens
	S.effect(function()
		local mk <const> = modal_kind_sig()
		local ps <const> = prompt.state_sig()
		if mk ~= nil or (ps and (ps.is_inline or ps.targeting)) then
			if S.untrack(menu_open_sig) or S.untrack(map_open_sig) then
				S.begin_batch()
				set_menu_open(false)
				set_map_open(false)
				S.end_batch()
			end
		end
	end)

	local vm <const> = S.memo(function()
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local ps <const> = prompt.state_sig()
		local pkind <const> = ps and ps.kind or "none"
		local targeting <const> = ps and ps.targeting == true or false
		local ui_cmd <const> = prompt.ui_cmd_sig()
		local paused <const> = session.paused_sig()
		local mk <const> = modal_kind_sig()
		local is_debug <const> = session.debug == true
		local in_tut <const> = session:is_tutorial()
		local hour <const> = world.tod_hour_sig()
		local cam_rot <const> = world.cam_rotated_sig()

		local shichen <const> = lang.t("hud.shichen." .. shichen_index(hour))
		local turns <const> = (hero and hero.moves) or 0
		local floor_s <const> = format_floor_label(in_tut, w)
		local turns_s <const> = lang.t("hud.turns_short", { n = turns })

		local cur_vw <const> = vw()
		local fs <const> = (nw or ch) and 11 or 12
		local top_h <const> = nw and 30 or 32
		local north_lbl <const> = lang.t("hud.map.north")
		local center_lbl <const> = lang.t("hud.map.center")
		local map_m_lbl <const> = lang.t("hud.map.btn")
		local north_w <const> = math_max(32, ctx:ui_text_width(north_lbl, 10) + 10)
		local center_w <const> = math_max(34, ctx:ui_text_width(center_lbl, 10) + 10)
		local map_m_w <const> = math_max(40, ctx:ui_text_width(map_m_lbl, 11) + 14)

		local no_modal <const> = mk == nil
		local is_inline <const> = ps and ps.is_inline == true or false
		local can_pause <const> = no_modal and pkind ~= "exited"
		local can_menu <const> = no_modal
		local can_map <const> = no_modal and (not targeting) and (not is_inline) and pkind ~= "exited"
		local can_travel <const> = can_map and ui_cmd
		local can_dbg <const> = mk == "debug" or (no_modal and (ui_cmd or (paused and not targeting)))

		local wide_pause <const> = (not nw) and (cur_vw >= 760)
		local pause_lbl <const> = wide_pause and lang.t(paused and "hud.btn.resume_s" or "hud.btn.pause_s") or ""
		local pause_w <const> = wide_pause and math_max(48, ctx:ui_text_width(pause_lbl, fs) + 16) or top_h
		local dbg_lbl <const> = is_debug and lang.t(nw and "hud.btn.debug_s" or "hud.debug") or ""
		local dbg_w <const> = is_debug and math_max(nw and 28 or 44, ctx:ui_text_width(dbg_lbl, fs) + 12) or 0

		local hero_card_w <const> = math_max(162, math_min(204, cur_vw - 178))
		local nw_plaque_cap <const> = math_max(94, math_min(184, cur_vw - hero_card_w - map_m_w - 28))
		local non_nw_left_end <const> = (ch and 10 or 12) + (ch and 228 or 264)
		local non_nw_right_btns <const> = pause_w + 4 + (is_debug and (dbg_w + 4) or 0) + top_h + 4
		local non_nw_cap <const> = math_max(104, math_min(184, cur_vw - non_nw_left_end - (ch and 10 or 12) - non_nw_right_btns - 8))
		local plaque_cap <const> = nw and nw_plaque_cap or non_nw_cap
		local text_cap <const> = plaque_cap - 24 -- 22px icon+margins + 2px headroom

		-- Format line 1 (time-of-day) and line 2 ("floor · turns"); if line 2 exceeds the
		-- available plaque width, promote turns to line 1 right so floor and turn digits never clip.
		local time_str = nw and shichen or string_format("%s %02d:00", shichen, hour % 24)
		local time_fs = fs
		local sub_str = string_format("%s · %s", floor_s, turns_s)
		local top_turns, top_turns_w = nil, 0
		local tw1 = ctx:ui_text_width(time_str, time_fs)
		local tw1_base = tw1
		local tw2 = ctx:ui_text_width(sub_str, 10)
		if tw2 > text_cap then
			sub_str = floor_s
			tw2 = ctx:ui_text_width(sub_str, 10)
			top_turns = turns_s
			top_turns_w = ctx:ui_text_width(turns_s, 10)
			if not nw and (tw1 + 4 + top_turns_w > text_cap) then
				time_str = shichen
				tw1 = ctx:ui_text_width(time_str, time_fs)
			end
			if (tw1 + 4 + top_turns_w > text_cap) and time_fs > 10 then
				time_fs = 10
				tw1 = ctx:ui_text_width(time_str, time_fs)
			end
			tw1_base = tw1
			tw1 = tw1 + 4 + top_turns_w
		elseif (not nw) and tw1 > text_cap then
			time_str = shichen
			tw1 = ctx:ui_text_width(time_str, time_fs)
			tw1_base = tw1
		end

		local plaque_min <const> = nw and 86 or math_min(116, non_nw_cap)
		local plaque_w <const> = math_max(plaque_min, math_min(plaque_cap, math_max(tw1, tw2) + 26))

		local show_minimap <const> = show_minimap_sig()
		local outer_pad <const> = nw and "8 8 0 0" or (ch and "8 10 0 0" or "10 12 0 0")

		return {
			nw = nw, ch = ch, fs = fs, time_fs = time_fs, top_h = top_h, outer_pad = outer_pad,
			hour = hour, time_str = time_str, sub_str = sub_str,
			tw1_base = tw1_base, tw2 = tw2,
			top_turns = top_turns, top_turns_w = top_turns_w, plaque_w = plaque_w,
			paused = paused, can_pause = can_pause, can_menu = can_menu, can_map = can_map, can_travel = can_travel,
			pause_lbl = pause_lbl, pause_w = pause_w,
			is_debug = is_debug, can_dbg = can_dbg, dbg_lbl = dbg_lbl, dbg_w = dbg_w,
			cam_rotated = cam_rot, show_minimap = show_minimap,
			north_lbl = north_lbl, north_w = north_w,
			center_lbl = center_lbl, center_w = center_w,
			map_m_lbl = map_m_lbl, map_m_w = map_m_w,
			map_title = string_format("%s · %s", lang.t("hud.map.title"), floor_s),
			map_hint = lang.t("hud.map.travel_hint"),
			close_lbl = lang.t("modal.close_s"),
			close_w = math_max(54, ctx:ui_text_width(lang.t("modal.close_s"), 11) + 16),
		}
	end)

	local HIDDEN_MENU_VM <const> = {
		items = {},
		count = 0,
		w = 196,
		row_h = 26,
		fs = 12,
		gap = 2,
		pop_pad = "46 12 0 0",
		box_pad = "6 6 6 6",
	}

	local menu_vm <const> = S.memo(function()
		if not menu_open_sig() then
			return HIDDEN_MENU_VM
		end
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local ps <const> = prompt.state_sig()
		local pkind <const> = ps and ps.kind or "none"
		local targeting <const> = ps and ps.targeting == true or false
		local ui_cmd <const> = prompt.ui_cmd_sig()
		local paused <const> = session.paused_sig()
		local mk <const> = modal_kind_sig()
		local no_modal <const> = mk == nil
		local can_cmd <const> = no_modal and ui_cmd
		local in_tut <const> = session:is_tutorial()
		local is_debug <const> = session.debug == true
		local touch <const> = touch_ui()
		local autopickup <const> = hero and hero.autopickup == true

		local items <const> = table_create(MAX_MENU_ITEMS, 0)
		local n = 0
		if in_tut then
			n = push_menu_item(items, n, touch, "exit_tutorial", lang.t("hud.menu.exit_tutorial"), nil, pkind ~= "exited", false)
		else
			n = push_menu_item(items, n, touch, "save", lang.t("hud.menu.save"), "S", can_cmd, false)
		end
		n = push_menu_item(items, n, touch, "autopickup", lang.t(autopickup and "hud.menu.autopickup_on" or "hud.menu.autopickup_off"), "@", can_cmd, false)
		n = push_menu_item(items, n, touch, "history", lang.t("hud.menu.history"), "^P", can_cmd, false)
		n = push_menu_item(items, n, touch, "extcmd", lang.t("hud.menu.extcmd"), "#", can_cmd, false)
		n = push_menu_item(items, n, touch, "options", lang.t("hud.menu.options"), "O", can_cmd, false)
		n = push_menu_item(items, n, touch, "help", lang.t("hud.menu.help"), "?", no_modal and (ui_cmd or targeting), false)
		n = push_menu_item(items, n, touch, "lang", lang.t("hud.menu.lang"), "F2", true, false)
		if is_debug then
			local can_dbg <const> = mk == "debug" or (no_modal and (ui_cmd or (paused and not targeting)))
			n = push_menu_item(items, n, touch, "debug", lang.t("hud.menu.debug"), "F3", can_dbg, false)
		end
		if not in_tut then
			n = push_menu_item(items, n, touch, "quit", lang.t("hud.menu.quit"), nil, can_cmd, true)
		end

		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local cur_vh <const> = vh()
		local outer_top <const> = (nw or ch) and 8 or 10
		local right_pad <const> = nw and 8 or (ch and 10 or 12)
		local top_h <const> = nw and 30 or 32

		-- Keep comfortable defaults whenever viewport height allows; compact vertical
		-- padding, row gap, row height, and font size reactively on short viewports
		-- down to the 320x240 floor (covering tutorial, normal 8-row, and debug 9-row).
		local base_top <const> = outer_top + top_h + (nw and 4 or 5)
		local base_row_h <const> = nw and 28 or 26
		local base_pad_v <const> = 6
		local base_gap <const> = 2
		local base_fs <const> = nw and 11 or 12
		local base_h <const> = base_pad_v * 2 + n * base_row_h + math_max(0, n - 1) * base_gap

		local pop_top = base_top
		local pad_v = base_pad_v
		local gap = base_gap
		local row_h = base_row_h
		local fs = base_fs

		if cur_vh > 0 and (base_top + base_h + 4) > cur_vh then
			pop_top = outer_top + top_h + 3
			local avail_h <const> = math_max(1, cur_vh - pop_top - 3)
			pad_v = 4
			gap = 1
			local chrome <const> = pad_v * 2 + math_max(0, n - 1) * gap
			row_h = (avail_h - chrome) // n
			if row_h < 20 then
				pad_v = 3
				gap = 0
				row_h = (avail_h - pad_v * 2) // n
			end
			row_h = math_max(16, math_min(base_row_h, row_h))
			if row_h <= 20 then
				fs = 10
			elseif row_h <= 23 then
				fs = 11
			end
		end

		local cap_w <const> = nw and 200 or 240
		local max_w = nw and 148 or 196
		for i = 1, n do
			local tw <const> = ctx:ui_text_width(items[i].label, fs) + (touch and 24 or 56)
			if tw > max_w then
				max_w = math_min(cap_w, tw)
			end
		end
		return {
			items = items,
			count = n,
			w = max_w,
			row_h = row_h,
			fs = fs,
			gap = gap,
			pop_pad = string_format("%d %d 0 0", pop_top, right_pad),
			box_pad = string_format("%d 6 %d 6", pad_v, pad_v),
		}
	end)

	local map_modal_w <const> = S.memo(function() return math_max(280, math_min(520, vw() - 24)) end)
	local map_modal_h <const> = S.memo(function() return math_max(180, math_min(276, vh() - 32)) end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "flex-end",
		padding = S.memo(function() return vm().outer_pad end),
		gap = 5,
		Row {
			id = "top_row",
			alignItems = "center",
			gap = 4,
			Box {
				id = "time_plaque",
				width = S.memo(function() return vm().plaque_w end),
				height = S.memo(function() return vm().top_h end),
				display = S.memo(function() return vm().nw and "none" or "flex" end),
			},
			Box {
				id = "btn_pause",
				width = S.memo(function() return vm().pause_w end),
				height = S.memo(function() return vm().top_h end),
			},
			Box {
				id = "btn_debug",
				width = S.memo(function() return vm().dbg_w end),
				height = S.memo(function() return vm().top_h end),
				display = S.memo(function() return vm().is_debug and "flex" or "none" end),
			},
			Box {
				id = "btn_menu",
				width = S.memo(function() return vm().top_h end),
				height = S.memo(function() return vm().top_h end),
			},
		},
		Row {
			id = "map_row",
			alignItems = "center",
			gap = 4,
			Column {
				id = "minimap_card",
				width = 168,
				padding = "4 4 4 4",
				gap = 3,
				display = S.memo(function() return vm().show_minimap and "flex" or "none" end),
				Box { id = "minimap_canvas", width = 160, height = 42 },
				Row {
					id = "map_tools",
					width = "100%",
					height = 18,
					justify = "flex-end",
					alignItems = "center",
					gap = 3,
					Box {
						id = "btn_north",
						width = S.memo(function() return vm().north_w end),
						height = 18,
						display = S.memo(function() return vm().cam_rotated and "flex" or "none" end),
					},
					Box { id = "btn_center", width = S.memo(function() return vm().center_w end), height = 18 },
					Box { id = "btn_expand", width = 22, height = 18 },
				},
			},
			Box {
				id = "time_plaque_m",
				width = S.memo(function() return vm().plaque_w end),
				height = 32,
				display = S.memo(function() return vm().nw and "flex" or "none" end),
			},
			Box {
				id = "btn_map_m",
				width = S.memo(function() return vm().map_m_w end),
				height = 32,
				display = S.memo(function() return (not vm().show_minimap) and "flex" or "none" end),
			},
		},
		Box {
			id = "btn_north_m",
			width = S.memo(function() return vm().north_w end),
			height = 24,
			display = S.memo(function() return (not vm().show_minimap and vm().cam_rotated) and "flex" or "none" end),
		},
	}

	local pop_children <const> = {
		id = "popover",
		width = S.memo(function() return menu_vm().w end),
		padding = S.memo(function() return menu_vm().box_pad end),
		gap = S.memo(function() return menu_vm().gap end),
	}
	for i = 1, MAX_MENU_ITEMS do
		local idx <const> = i
		pop_children[i] = Box {
			id = MENU_ROW_IDS[i],
			width = "100%",
			height = S.memo(function() return idx <= menu_vm().count and menu_vm().row_h or 0 end),
			display = S.memo(function() return idx <= menu_vm().count and "flex" or "none" end),
		}
	end

	local menu_view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "flex-end",
		padding = S.memo(function() return menu_vm().pop_pad end),
		Column(pop_children),
	}

	local map_view <const> = Column {
		width = vw,
		height = vh,
		justify = "center",
		alignItems = "center",
		Column {
			id = "map_modal",
			width = map_modal_w,
			height = map_modal_h,
			padding = "8 10 8 10",
			gap = 6,
			Box { id = "map_header", width = "100%", height = 24 },
			Box { id = "map_canvas", width = "100%", flex = 1 },
			Row {
				id = "map_footer",
				width = "100%",
				height = 26,
				alignItems = "center",
				gap = 5,
				Box { id = "map_hint", flex = 1, height = "100%" },
				Box {
					id = "map_north",
					width = S.memo(function() return vm().north_w + 6 end),
					height = 24,
					display = S.memo(function() return vm().cam_rotated and "flex" or "none" end),
				},
				Box { id = "map_center", width = S.memo(function() return vm().center_w + 8 end), height = 24 },
				Box { id = "map_close", width = S.memo(function() return vm().close_w end), height = 24 },
			},
		},
	}

	local tree <const> = V.mount(view, { ready = ready })
	local menu_tree <const> = V.mount(menu_view, { ready = S.memo(function() return ready() and menu_open_sig() end) })
	local map_tree <const> = V.mount(map_view, { ready = S.memo(function() return ready() and map_open_sig() end) })

	-- Actual Yoga rects of persistent top-right controls so top-center banners and
	-- targeting ribbons clear top_row, minimap / mobile map row, and rotated N↑.
	-- Subscribe strictly to layout_ver, show_minimap_sig, and (only while collapsed)
	-- cam_rotated_sig so per-turn vm() refreshes never trigger spurious HeroCard rebuilds.
	local obstacles_sig <const> = S.memo(function()
		local _ <const> = tree.layout_ver()
		local show_mm <const> = show_minimap_sig()
		local r <const> = tree.rects
		local obs <const> = table_create(4, 0)
		local n = 0
		local r_top <const> = r.top_row
		if r_top and r_top.w > 0 and r_top.h > 0 then
			n = n + 1
			obs[n] = { x = r_top.x, y = r_top.y, w = r_top.w, h = r_top.h }
		end
		if show_mm then
			local r_mm <const> = r.minimap_card
			if r_mm and r_mm.w > 0 and r_mm.h > 0 then
				n = n + 1
				obs[n] = { x = r_mm.x, y = r_mm.y, w = r_mm.w, h = r_mm.h }
			end
		else
			local r_mr <const> = r.map_row
			if r_mr and r_mr.w > 0 and r_mr.h > 0 then
				n = n + 1
				obs[n] = { x = r_mr.x, y = r_mr.y, w = r_mr.w, h = r_mr.h }
			end
			if world.cam_rotated_sig() then
				local r_nm <const> = r.btn_north_m
				if r_nm and r_nm.w > 0 and r_nm.h > 0 then
					n = n + 1
					obs[n] = { x = r_nm.x, y = r_nm.y, w = r_nm.w, h = r_nm.h }
				end
			end
		end
		return obs
	end)

	self._vm = vm
	self._menu_vm = menu_vm
	self.obstacles_sig = obstacles_sig
	self._rects = tree.rects
	self._menu_rects = menu_tree.rects
	self._map_rects = map_tree.rects
	return self
end

return mod
