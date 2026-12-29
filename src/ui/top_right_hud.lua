-- TopRightHud: calendar.c TOD/shichen indicator, live 80x21 desktop minimap with North/Center,
-- mobile single-row [TOD][Map][Pause][Menu] bar + slim floor/turn strip, anchored System Menu
-- popover (with Tutorial End support), and Expanded Floor Map + ^O Dungeon Overview modal.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local coords <const> = require "world.coords"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H

-- Terrain color classification matching clibs/nhbridge/nh_runtime.h NHRT_TERRAIN_* (low byte of packed terrain)
local function terrain_minimap_col(packed_t, vis)
	if vis == 0 then return nil end
	local t <const> = packed_t & 0xff
	local bright <const> = (vis == 2)
	if t == 0 then -- stone
		return bright and 0xff161c30 or 0xff0f1424
	elseif t == 1 then -- wall
		return bright and 0xff6a79a4 or 0xff38415c
	elseif t >= 2 and t <= 5 then -- room lit/dark, corridor, doorway
		return bright and 0xff283454 or 0xff182034
	elseif t >= 6 and t <= 8 then -- open/closed/broken door
		return bright and 0xffd49e48 or 0xff80602c
	elseif t == 9 then -- stairs up
		return 0xff62e0a8
	elseif t == 10 then -- stairs down
		return 0xffffa644
	elseif t >= 11 and t <= 14 then -- fountain / altar / sink / throne
		return (t == 12 or t == 14) and 0xfff4ca5c or 0xff7ae8ff
	elseif t == 15 or t == 17 then -- pool / ice
		return t == 17 and 0xffa8e4ff or 0xff3b9ec4
	elseif t == 16 then -- lava
		return 0xffe85038
	elseif t == 19 then -- tree
		return bright and 0xff3e8858 or 0xff244e34
	elseif t == 18 or t == 20 or t == 21 then -- grave / ironbars / drawbridge
		return bright and 0xff8894b4 or 0xff4c546e
	end
	return bright and 0xff2c3858 or 0xff1a2236
end

-- Build/reuse compact horizontal terrain runs per (dnum, dlevel, terrain_ver, vis_ver)
-- so desktop minimap & expanded floor map never rescan 80x21 cells on unchanged frames.
local function sync_map_runs(cache, world)
	local dnum <const> = world.dnum or 0
	local dlvl <const> = world.dlevel or 0
	local tver <const> = world.terrain_ver or -1
	local vver <const> = world.vis_ver or -1
	if cache.dnum == dnum and cache.dlvl == dlvl and cache.tver == tver and cache.vver == vver then
		return cache.runs, cache.n
	end
	cache.dnum, cache.dlvl, cache.tver, cache.vver = dnum, dlvl, tver, vver
	local terrain <const> = world.terrain
	local vis <const> = world.vis
	local runs <const> = cache.runs
	local rn = 0
	if terrain and vis then
		for ty = 0, MAP_H - 1 do
			local row_base <const> = ty * MAP_W
			local tx = 0
			while tx < MAP_W do
				local idx <const> = row_base + tx + 1
				local col <const> = terrain_minimap_col(terrain[idx] or 0, vis[idx] or 0)
				if col then
					local tx2 = tx + 1
					while tx2 < MAP_W do
						local idx2 <const> = row_base + tx2 + 1
						if terrain_minimap_col(terrain[idx2] or 0, vis[idx2] or 0) ~= col then
							break
						end
						tx2 = tx2 + 1
					end
					rn = rn + 1
					local entry = runs[rn]
					if not entry then
						entry = { x = tx, y = ty, len = tx2 - tx, col = col }
						runs[rn] = entry
					else
						entry.x, entry.y, entry.len, entry.col = tx, ty, tx2 - tx, col
					end
					tx = tx2
				else
					tx = tx + 1
				end
			end
		end
	end
	cache.n = rn
	return runs, rn
end

-- Draw live 80x21 NetHack floor map inside rect `r` with integer cell scaling.
-- Returns (ox, oy, cw, ch) for click-to-travel mapping.
local function draw_floor_map(batch, r, world, run_cache)
	if not r or r.w < 40 or r.h < 18 or not world or not world.ready then
		return nil
	end
	if not world.terrain or not world.vis then return nil end

	batch:add(quad(r.w, r.h, 0xf0080b18), r.x, r.y)
	draw_mod.border(batch, r.x, r.y, r.w, r.h, pui.TRIM)

	local iw <const> = r.w - 4
	local ih <const> = r.h - 4
	local cw <const> = math_max(1, math_floor(iw / MAP_W))
	local ch <const> = math_max(1, math_floor(ih / MAP_H))
	local mw <const> = cw * MAP_W
	local mh <const> = ch * MAP_H
	local ox <const> = r.x + ((r.w - mw) // 2)
	local oy <const> = r.y + ((r.h - mh) // 2)

	local runs <const>, rn <const> = sync_map_runs(run_cache, world)
	for i = 1, rn do
		local e <const> = runs[i]
		batch:add(quad(e.len * cw, ch, e.col), ox + e.x * cw, oy + e.y * ch)
	end

	-- Entities dots
	local ents <const> = world.entities
	if ents then
		for i = 1, #ents do
			local e <const> = ents[i]
			local k <const> = e.kind
			local col
			if k == 2 then col = 0xff62e0a8
			elseif k == 1 then col = 0xfff0646c
			elseif k == 5 then col = 0xff7ae8ff
			elseif k == 4 then col = 0xffffa644
			else col = 0xfff4ca5c end
			batch:add(quad(math_max(2, cw), math_max(2, ch), col), ox + e.x * cw, oy + e.y * ch)
		end
	end

	-- Hero pulsing gold marker
	local hero <const> = world.hero
	if hero and hero.x and hero.y then
		local hx <const> = ox + hero.x * cw
		local hy <const> = oy + hero.y * ch
		local sz <const> = math_max(3, cw + 1)
		batch:add(quad(sz + 2, sz + 2, pui.INK), hx - 1, hy - 1)
		batch:add(quad(sz, sz, pui.GOLD_HI), hx, hy)
	end

	return ox, oy, cw, ch
end

local MAX_SYS_ITEMS <const> = 9
local SYS_IDS <const> = table_create(MAX_SYS_ITEMS, 0)
for i = 1, MAX_SYS_ITEMS do SYS_IDS[i] = "sys_" .. i end

local TopRightHud <const> = {}
TopRightHud.__index = TopRightHud

function TopRightHud:close_popovers()
	S.begin_batch()
	self._set_sys_open(false)
	self._set_map_open(false)
	S.end_batch()
end

function TopRightHud:toggle_map()
	S.begin_batch()
	self._set_sys_open(false)
	self._set_map_open(not self.map_open_sig())
	self._set_map_tab(1)
	S.end_batch()
end

function TopRightHud:toggle_sys()
	S.begin_batch()
	self._set_map_open(false)
	self._set_sys_open(not self.sys_open_sig())
	S.end_batch()
end

function TopRightHud:is_modal_open()
	return self.map_open_sig()
end

function TopRightHud:is_over(x, y)
	local r <const> = self._rects
	if self.map_open_sig() then return true end
	if pt_in(x, y, r.top_box) then return true end
	if self.sys_open_sig() and pt_in(x, y, r.sys_pop) then return true end
	return false
end

function TopRightHud:hit_test(x, y, world)
	local r <const> = self._rects
	if self.map_open_sig() then
		if pt_in(x, y, r.map_close) or not pt_in(x, y, r.map_modal) then
			self._set_map_open(false)
			return "consume"
		end
		if pt_in(x, y, r.tab_floor) then
			self._set_map_tab(1)
			return "consume"
		end
		if pt_in(x, y, r.tab_over) then
			self._set_map_tab(2)
			return "open_overview"
		end
		-- Tap on floor map tile -> travel there!
		if self._map_tab() == 1 and pt_in(x, y, r.map_canvas) and self._big_map_ox then
			local tx <const> = math_floor((x - self._big_map_ox) / self._big_map_cw)
			local ty <const> = math_floor((y - self._big_map_oy) / self._big_map_ch)
			if tx >= 1 and tx < MAP_W and ty >= 0 and ty < MAP_H then
				local snap <const> = self._session.snap
				local vis <const> = snap and snap.world and snap.world.vis
				if vis and (vis[ty * MAP_W + tx + 1] or 0) > 0 then
					self._set_map_open(false)
					return "travel_tile", tx, ty
				end
			end
		end
		return "consume"
	end

	if self.sys_open_sig() then
		if pt_in(x, y, r.sys_pop) then
			local items <const> = self._sys_items()
			for i = 1, #items do
				if pt_in(x, y, r[SYS_IDS[i]]) then
					self._set_sys_open(false)
					return items[i].action
				end
			end
			return "consume"
		else
			self._set_sys_open(false)
			-- Fall through if user tapped top_box buttons
		end
	end

	if not pt_in(x, y, r.top_box) then
		return nil
	end
	if pt_in(x, y, r.btn_pause) then return "toggle_pause" end
	if pt_in(x, y, r.btn_menu) then self:toggle_sys(); return "consume" end
	if pt_in(x, y, r.btn_map) then self:toggle_map(); return "consume" end
	if not self._layout.compact() then
		if pt_in(x, y, r.btn_north) then return "reset_north" end
		if pt_in(x, y, r.btn_center) then return "center_hero" end
		if pt_in(x, y, r.mini_canvas) then self:toggle_map(); return "consume" end
	end
	return "consume"
end

function TopRightHud:draw(batch, ctx, world, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if not vm.ready or not r.top_box or r.top_box.w <= 0 then
		return
	end

	local rt <const> = r.top_box
	pui.indigo_panel(batch, rt.x, rt.y, rt.w, rt.h, not vm.compact, false)

	-- PASS 1: All top_box quads, icons, minimap, and button chromes (0 quad/text interleaving!)
	if r.tod_chip and r.tod_chip.w > 0 then
		local ico_w <const> = vm.tiny and 14 or 16
		icons.draw(batch, vm.tod_ico, r.tod_chip.x + 1, r.tod_chip.y, ico_w, r.tod_chip.h, 1)
	end
	if r.btn_map and r.btn_map.w > 0 then
		pui.icon_btn(batch, r.btn_map, "map", false, pt_in(hover_x, hover_y, r.btn_map), self.map_open_sig(), false)
	end
	if r.btn_pause and r.btn_pause.w > 0 then
		pui.icon_btn(batch, r.btn_pause, vm.paused and "play" or "pause", true,
			pt_in(hover_x, hover_y, r.btn_pause), vm.paused, false, vm.paused and pui.AMBER or pui.TXT)
	end
	if r.btn_menu and r.btn_menu.w > 0 then
		pui.icon_btn(batch, r.btn_menu, "menu", true,
			pt_in(hover_x, hover_y, r.btn_menu), self.sys_open_sig(), false)
	end
	if not vm.compact then
		local snap <const> = self._session.snap
		if r.mini_canvas and r.mini_canvas.w > 0 and snap and snap.world then
			draw_floor_map(batch, r.mini_canvas, snap.world, self._map_cache)
		end
		if r.btn_north and r.btn_north.w > 0 then
			pui.btn_chrome(batch, r.btn_north, false, pt_in(hover_x, hover_y, r.btn_north), false, false)
		end
		if r.btn_center and r.btn_center.w > 0 then
			pui.btn_chrome(batch, r.btn_center, false, pt_in(hover_x, hover_y, r.btn_center), false, false)
		end
	end

	-- PASS 2: All top_box text labels in one contiguous run!
	if r.tod_chip and r.tod_chip.w > 0 then
		local ico_w <const> = vm.tiny and 14 or 16
		local tx <const> = r.tod_chip.x + ico_w + 3
		local tw <const> = math_max(8, r.tod_chip.w - ico_w - 3)
		batch:add(matclip.rect(tw, r.tod_chip.h), tx, r.tod_chip.y)
		batch:add(ctx:make_text(ui_font, vm.tod_fs, pui.GOLD_HI, ALIGN_LV, vm.tod_label, tw, r.tod_chip.h), tx, r.tod_chip.y)
		batch:add(matclip.rect())
	end
	if r.floor_row and r.floor_row.w > 0 then
		batch:add(matclip.rect(r.floor_row.w, r.floor_row.h), r.floor_row.x, r.floor_row.y)
		batch:add(ctx:make_text(ui_font, 10, pui.SUB, ALIGN_LV, vm.floor_line, r.floor_row.w - 4, r.floor_row.h), r.floor_row.x + 2, r.floor_row.y)
		batch:add(matclip.rect())
	end
	if not vm.compact then
		if r.btn_north and r.btn_north.w > 0 then
			batch:add(ctx:make_text(ui_font, 10, pui.TXT, ALIGN_CV, vm.north_lbl, r.btn_north.w - 4, r.btn_north.h), r.btn_north.x + 2, r.btn_north.y)
		end
		if r.btn_center and r.btn_center.w > 0 then
			batch:add(ctx:make_text(ui_font, 10, pui.TXT, ALIGN_CV, vm.center_lbl, r.btn_center.w - 4, r.btn_center.h), r.btn_center.x + 2, r.btn_center.y)
		end
	end

	-- Anchored System Menu Popover
	if self.sys_open_sig() and r.sys_pop and r.sys_pop.w > 0 then
		local rsp <const> = r.sys_pop
		pui.indigo_panel(batch, rsp.x, rsp.y, rsp.w, rsp.h, true, false)
		local items <const> = self._sys_items()
		for i = 1, #items do
			local it <const> = items[i]
			local ri <const> = r[SYS_IDS[i]]
			if ri and ri.w > 0 then
				local hov <const> = pt_in(hover_x, hover_y, ri)
				if hov then
					batch:add(quad(ri.w, ri.h, 0xff283868), ri.x, ri.y)
					draw_mod.border(batch, ri.x, ri.y, ri.w, ri.h, pui.GOLD)
				end
				icons.draw(batch, it.icon, ri.x + 4, ri.y, 16, ri.h, 1)
				local col <const> = it.danger and pui.RED or (hov and pui.GOLD_HI or pui.TXT)
				local sfs <const> = vm.short and 11 or 12
				pui.shadow_text(batch, ctx, ui_font, sfs, it.label, ri.x + 24, ri.y, ri.w - 28, ri.h, col, pui.INK, ALIGN_LV)
			end
		end
	end

	-- Expanded Floor Map + Overview Modal
	if self.map_open_sig() and r.map_modal and r.map_modal.w > 0 then
		batch:add(quad(self._layout.vw_sig(), self._layout.vh_sig(), pui.BACKDROP), 0, 0)
		local rm <const> = r.map_modal
		pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)
		-- Title & close 'x'
		if r.map_title and r.map_title.w > 0 then
			pui.shadow_text(batch, ctx, ui_font, 14, vm.map_title, r.map_title.x + 4, r.map_title.y, r.map_title.w - 8, r.map_title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
		end
		pui.icon_close(batch, r.map_close, pt_in(hover_x, hover_y, r.map_close), false)
		-- Tabs
		local tab <const> = self._map_tab()
		pui.btn(batch, ctx, ui_font, 11, r.tab_floor, vm.tab_floor, false, pt_in(hover_x, hover_y, r.tab_floor), tab == 1)
		pui.btn(batch, ctx, ui_font, 11, r.tab_over, vm.tab_over, false, pt_in(hover_x, hover_y, r.tab_over), tab == 2)
		-- Live enlarged floor map
		local snap <const> = self._session.snap
		if r.map_canvas and r.map_canvas.w > 0 and snap and snap.world then
			local ox, oy, cw, ch = draw_floor_map(batch, r.map_canvas, snap.world, self._map_cache)
			self._big_map_ox, self._big_map_oy, self._big_map_cw, self._big_map_ch = ox, oy, cw, ch
		end
		if r.map_hint and r.map_hint.w > 0 then
			pui.shadow_text(batch, ctx, ui_font, 11, vm.map_hint, r.map_hint.x, r.map_hint.y, r.map_hint.w, r.map_hint.h, pui.SUB, pui.INK, ALIGN_CV)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, world)
	local self <const> = setmetatable(table_create(0, 15), TopRightHud)
	self._layout = layout
	self._session = session
	self._world = world
	self._map_cache = { dnum = -1, dlvl = -1, tver = -1, vver = -1, runs = table_create(128, 0), n = 0 }

	local sys_open_sig <const>, set_sys_open <const> = S.signal(false)
	local map_open_sig <const>, set_map_open <const> = S.signal(false)
	local map_tab <const>, set_map_tab <const> = S.signal(1)
	self.sys_open_sig = sys_open_sig
	self._set_sys_open = set_sys_open
	self.map_open_sig = map_open_sig
	self._set_map_open = set_map_open
	self._map_tab = map_tab
	self._set_map_tab = set_map_tab

	local head_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world
		if not w or not w.ready then return nil end
		local h <const> = w.hero
		return {
			dlevel = w.dlevel or 1,
			level_desc = w.level_desc or "",
			moves = h and h.moves or 0,
			cal_hour = w.cal_hour or 14,
			paused = session.paused_sig(),
			tutorial = w.tutorial == true,
		}
	end)

	local vm <const> = S.memo(function()
		local hd <const> = head_sig()
		local compact <const> = layout.compact()
		local tiny <const> = layout.vw_sig() < 360
		local short <const> = layout.vh_sig() < 320
		local _ <const> = lang.current()
		if not hd then
			return { ready = false, compact = compact, tiny = tiny, short = short, tod_fs = 10 }
		end
		local tod_lbl <const>, tod_ico <const> = L.shichen(hd.cal_hour)
		local floor_str <const> = L.dungeon(hd.level_desc, hd.dlevel)
		local floor_short <const> = L.dungeon_short(hd.level_desc, hd.dlevel)
		local turn_str <const> = lang.t("hud.turn_short", { n = hd.moves })
		return {
			ready = true,
			compact = compact,
			tiny = tiny,
			short = short,
			tod_fs = tiny and 9 or (compact and 10 or 11),
			paused = hd.paused,
			tutorial = hd.tutorial,
			tod_label = tod_lbl,
			tod_ico = tod_ico,
			floor_line = compact and (floor_short .. " · " .. turn_str) or (floor_str .. "  " .. turn_str),
			north_lbl = lang.t("hud.map_north"),
			center_lbl = lang.t("hud.map_center"),
			map_title = lang.t("hud.map_title"),
			tab_floor = lang.t("hud.map_tab_floor"),
			tab_over = lang.t("hud.map_tab_overview"),
			map_hint = lang.t("hud.map_tap_hint"),
		}
	end)
	self._vm = vm

	local sys_items <const> = S.memo(function()
		local _ <const> = lang.current()
		local is_tut <const> = session:is_tutorial()
		local list <const> = {
			{ icon = "gear",  label = lang.t("hud.sys_options"),     action = "open_options" },
			{ icon = "scroll",label = lang.t("hud.sys_chronicle"),   action = "open_chronicle" },
			{ icon = "eye",   label = lang.t("hud.sys_discoveries"), action = "open_discoveries" },
			{ icon = "help",  label = lang.t("hud.sys_help"),        action = "open_help" },
			{ icon = "globe", label = lang.t("hud.sys_lang") .. " (" .. lang.short_label(lang.toggle_target()) .. ")", action = "toggle_lang" },
		}
		if session.debug then
			list[#list + 1] = { icon = "bug", label = lang.t("hud.sys_debug"), action = "toggle_debug" }
		end
		if is_tut then
			list[#list + 1] = { icon = "save", label = lang.t("hud.sys_end_tut"), action = "exit_tutorial", danger = true }
		else
			list[#list + 1] = { icon = "save", label = lang.t("hud.sys_save"), action = "save_exit" }
			list[#list + 1] = { icon = "skull", label = lang.t("hud.sys_quit"), action = "quit_run", danger = true }
		end
		return list
	end)
	self._sys_items = sys_items

	local is_tiny <const> = S.memo(function() return layout.vw_sig() < 360 end)
	local is_short <const> = S.memo(function() return layout.vh_sig() < 320 end)
	local sys_row_h <const> = S.memo(function() return is_short() and 21 or 28 end)

	local sys_nodes <const> = table_create(MAX_SYS_ITEMS, 0)
	for i = 1, MAX_SYS_ITEMS do
		local idx <const> = i
		sys_nodes[i] = Box {
			id = SYS_IDS[i],
			width = "100%",
			height = sys_row_h,
			display = S.memo(function() return idx <= #sys_items() and "flex" or "none" end),
		}
	end
	local sys_pop_props <const> = {
		id = "sys_pop",
		position = "absolute",
		right = S.memo(function() return layout.compact() and 8 or 12 end),
		top = S.memo(function()
			if is_short() then return 38 end
			return layout.compact() and 64 or 46
		end),
		width = S.memo(function() return is_short() and 154 or 164 end),
		padding = S.memo(function() return is_short() and "4 5 4 5" or "6 6 6 6" end),
		gap = S.memo(function() return is_short() and 1 or 2 end),
		display = S.memo(function() return sys_open_sig() and "flex" or "none" end),
	}
	for i = 1, MAX_SYS_ITEMS do sys_pop_props[i] = sys_nodes[i] end

	local box_w <const> = S.memo(function()
		if is_tiny() then return math_min(148, math_floor(layout.vw_sig() * 0.46)) end
		return layout.compact() and math_min(176, math_floor(layout.vw_sig() * 0.46)) or 194
	end)
	local btn_sz <const> = S.memo(function()
		if is_tiny() then return 20 end
		return layout.compact() and 24 or 22
	end)
	local box_top <const> = S.memo(function() return layout.compact() and 8 or 12 end)
	local box_gap <const> = S.memo(function() return is_tiny() and 3 or 4 end)
	self.box_w_sig = box_w
	self.bottom_sig = S.memo(function()
		local top_y <const> = box_top()
		local pad_v <const> = is_tiny() and 8 or (layout.compact() and 9 or 12)
		local g <const> = box_gap()
		local h = pad_v + btn_sz() + g + 13
		if not layout.compact() then
			h = h + g + 52 + g + 18
		end
		return top_y + h
	end)

	local view <const> = Box {
		width = layout.vw_sig,
		height = layout.vh_sig,
		Column {
			id = "top_box",
			position = "absolute",
			right = S.memo(function() return layout.compact() and 8 or 12 end),
			top = box_top,
			width = box_w,
			padding = S.memo(function()
				if is_tiny() then return "4 5 4 5" end
				return layout.compact() and "5 6 4 6" or "6 7 6 7"
			end),
			gap = box_gap,
			Row {
				width = "100%",
				height = btn_sz,
				gap = S.memo(function() return is_tiny() and 3 or 4 end),
				alignItems = "center",
				Box { id = "tod_chip", flex = 1, height = "100%" },
				Box { id = "btn_map", width = btn_sz, height = btn_sz, display = S.memo(function() return layout.compact() and "flex" or "none" end) },
				Box { id = "btn_pause", width = btn_sz, height = btn_sz },
				Box { id = "btn_menu", width = btn_sz, height = btn_sz },
			},
			Box { id = "floor_row", width = "100%", height = 13 },
			Box {
				id = "mini_canvas",
				width = "100%",
				height = 52,
				display = S.memo(function() return layout.compact() and "none" or "flex" end),
			},
			Row {
				width = "100%",
				height = 18,
				gap = 4,
				display = S.memo(function() return layout.compact() and "none" or "flex" end),
				Box { id = "btn_north", flex = 1, height = "100%" },
				Box { id = "btn_center", flex = 1, height = "100%" },
			},
		},
		Column(sys_pop_props),
		-- Expanded Floor Map Modal
		Column {
			position = "absolute",
			left = 0,
			top = 0,
			width = layout.vw_sig,
			height = layout.vh_sig,
			justify = "center",
			alignItems = "center",
			display = S.memo(function() return map_open_sig() and "flex" or "none" end),
			Column {
				id = "map_modal",
				width = S.memo(function() return math_min(680, layout.vw_sig() - 24) end),
				height = S.memo(function() return math_min(380, layout.vh_sig() - 28) end),
				padding = "10 12 10 12",
				gap = 8,
				Row {
					width = "100%",
					height = 26,
					alignItems = "center",
					gap = 6,
					Box { id = "map_title", flex = 1, height = "100%" },
					Box { id = "tab_floor", width = 82, height = 24 },
					Box { id = "tab_over", width = 82, height = 24 },
					Box { id = "map_close", width = 26, height = 26 },
				},
				Box { id = "map_canvas", width = "100%", flex = 1 },
				Box { id = "map_hint", width = "100%", height = 16 },
			},
		},
	}

	local ready <const> = S.memo(function()
		return vm().ready and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
