-- Style C indigo-gold Save List modal over the live mountain-gate stage.
-- Built as a declarative reactive Yoga component tree (ui.view + ui.signal) with cached
-- integer rects for every row and in-row field, signal-derived card view models, one-time
-- portrait sprite caching on world ready, and shared draw/hit coordinates.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local os_date <const> = os.date
local os_time <const> = os.time
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local roles_mod <const> = require "nh.roles"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"
local stage_mod <const> = require "world.stage"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local quad <const> = matquad.quad
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local draw_border <const> = draw_mod.border
local pt_in <const> = draw_mod.pt_in

local ROLE_KEY <const> = roles_mod.ROLE_KEY
local RACE_KEY <const> = roles_mod.RACE_KEY
local ALIGN_KEY <const> = roles_mod.ALIGN_KEY

local MAX_VIS_ROWS <const> = 14
local ROW_IDS <const> = table_create(MAX_VIS_ROWS, 0)
local R_PT <const> = table_create(MAX_VIS_ROWS, 0)
local R_INFO <const> = table_create(MAX_VIS_ROWS, 0)
local R_NAME <const> = table_create(MAX_VIS_ROWS, 0)
local R_ROLE <const> = table_create(MAX_VIS_ROWS, 0)
local R_STATS <const> = table_create(MAX_VIS_ROWS, 0)
local R_DLVL <const> = table_create(MAX_VIS_ROWS, 0)
local R_HP <const> = table_create(MAX_VIS_ROWS, 0)
local R_TURNS <const> = table_create(MAX_VIS_ROWS, 0)
local R_META <const> = table_create(MAX_VIS_ROWS, 0)
local R_TIME <const> = table_create(MAX_VIS_ROWS, 0)
local R_DEP <const> = table_create(MAX_VIS_ROWS, 0)
local R_TRASH <const> = table_create(MAX_VIS_ROWS, 0)
local R_DMSG <const> = table_create(MAX_VIS_ROWS, 0)
local R_DWARN <const> = table_create(MAX_VIS_ROWS, 0)
local R_DNAME <const> = table_create(MAX_VIS_ROWS, 0)
local R_DROLE <const> = table_create(MAX_VIS_ROWS, 0)
local R_DOK <const> = table_create(MAX_VIS_ROWS, 0)
local R_DCAN <const> = table_create(MAX_VIS_ROWS, 0)

for i = 1, MAX_VIS_ROWS do
	local p <const> = "r" .. i .. "_"
	ROW_IDS[i] = "row_" .. i
	R_PT[i] = p .. "pt"
	R_INFO[i] = p .. "info"
	R_NAME[i] = p .. "name"
	R_ROLE[i] = p .. "role"
	R_STATS[i] = p .. "stats"
	R_DLVL[i] = p .. "dlvl"
	R_HP[i] = p .. "hp"
	R_TURNS[i] = p .. "turns"
	R_META[i] = p .. "meta"
	R_TIME[i] = p .. "time"
	R_DEP[i] = p .. "dep"
	R_TRASH[i] = p .. "trash"
	R_DMSG[i] = p .. "dmsg"
	R_DWARN[i] = p .. "dwarn"
	R_DNAME[i] = p .. "dname"
	R_DROLE[i] = p .. "drole"
	R_DOK[i] = p .. "dok"
	R_DCAN[i] = p .. "dcan"
end

local EMPTY_SAVES <const> = {}
local EMPTY_CARDS <const> = { cards = {}, time_col_w = 0 }
local EMPTY_PORTRAIT <const> = { sprites = {}, n = 0 }

local C_SCRIM         <const> = 0x99060916
local C_CARD_BG       <const> = 0xe8101730
local C_CARD_SEL      <const> = 0xf21c2752
local C_CARD_HOV      <const> = 0xec162044
local C_CARD_RIM      <const> = 0xd84c5c8c
local C_CARD_SEL_RIM  <const> = 0xfff4ca5c
local C_PORTRAIT_BG   <const> = 0xff0c1228
local C_PORTRAIT_RIM  <const> = 0xff9c7226
local C_DEL_BG        <const> = 0xec28101c
local C_DEL_RIM       <const> = 0xffd04452
local C_DEL_TXT       <const> = 0xffffd8dc
local C_TRASH_BG      <const> = 0xd8182040
local C_TRASH_HOV_BG  <const> = 0xe8481826
local C_TRASH_HOV_RIM <const> = 0xffe05462
local C_STAT          <const> = 0xffd6e2ff
local C_TIME          <const> = 0xff8ea2d0
local C_SCROLL_TRACK  <const> = 0x900a0e1e
local C_SCROLL_THUMB  <const> = 0xd8f4ca5c
local C_SCROLL_HOV    <const> = 0xffffeca2

-- Crisp 9x9 hand-pixelled trash bin icon
local TRASH_PTS <const> = {
	3, 0, 4, 0, 5, 0,
	1, 1, 2, 1, 3, 1, 4, 1, 5, 1, 6, 1, 7, 1,
	2, 2, 2, 3, 2, 4, 2, 5, 2, 6, 2, 7, 2, 8,
	6, 2, 6, 3, 6, 4, 6, 5, 6, 6, 6, 7, 6, 8,
	3, 8, 4, 8, 5, 8,
	4, 3, 4, 4, 4, 5, 4, 6,
}
local TRASH_N <const> = #TRASH_PTS

-- Crisp 7x7 pixel close 'X'
local CLOSE_PTS <const> = {
	0, 0, 6, 0, 1, 1, 5, 1, 2, 2, 4, 2, 3, 3,
	2, 4, 4, 4, 1, 5, 5, 5, 0, 6, 6, 6,
}
local CLOSE_N <const> = #CLOSE_PTS

local function draw_pts(batch, ox, oy, pts, n, col)
	for i = 1, n, 2 do
		batch:add(quad(1, 1, col), ox + pts[i], oy + pts[i + 1])
	end
end

local function format_timestamp(ts, today_yday, today_year, yest_yday, yest_year)
	if not ts or ts <= 0 then
		return ""
	end
	local t <const> = os_date("*t", ts)
	if not t then
		return ""
	end
	if t.year == today_year and t.yday == today_yday then
		return string_format("%s %02d:%02d", lang.t("sl.today"), t.hour, t.min)
	end
	if t.year == yest_year and t.yday == yest_yday then
		return string_format("%s %02d:%02d", lang.t("sl.yesterday"), t.hour, t.min)
	end
	return string_format("%02d-%02d %02d:%02d", t.month, t.day, t.hour, t.min)
end

-- Declarative per-row Yoga layout: both normal card and inline delete confirmation
-- lay out every field via Yoga so draw() and hit-testing share the exact same rects.
local function RowNode(i, m, r)
	return Box {
		id = ROW_IDS[i],
		width = "100%",
		height = m.row_h,
		display = r.disp,
		Row {
			position = "absolute",
			left = 0,
			top = 0,
			right = 0,
			bottom = 0,
			padding = "0 7 0 7",
			alignItems = "center",
			gap = 8,
			display = r.card_disp,
			Box { id = R_PT[i], width = m.portrait_sz, height = m.portrait_sz },
			Column {
				id = R_INFO[i],
				flex = 1,
				height = m.row_h,
				justify = "center",
				gap = m.info_gap,
				overflow = "hidden",
				Row {
					width = "100%",
					height = m.line_h,
					alignItems = "center",
					gap = 8,
					Box { id = R_NAME[i], width = r.name_w, maxWidth = "100%", flex = "0 1 auto", height = m.line_h },
					Box { id = R_ROLE[i], flex = 1, height = m.line_h },
				},
				Row {
					width = "100%",
					height = m.line_h,
					alignItems = "center",
					gap = 6,
					Row {
						id = R_STATS[i],
						flex = 1,
						height = m.line_h,
						alignItems = "center",
						gap = 8,
						overflow = "hidden",
						Box { id = R_DLVL[i], width = r.dlvl_w, height = m.line_h },
						Box { id = R_HP[i], width = r.hp_w, height = m.line_h },
						Box { id = R_TURNS[i], width = r.turns_w, height = m.line_h },
						Box { id = R_META[i], flex = 1, height = m.line_h, display = m.meta_disp },
					},
					Box { id = R_TIME[i], width = m.time_col_w, height = m.line_h },
				},
			},
			Row {
				alignItems = "center",
				gap = 5,
				Box { id = R_DEP[i], width = m.depart_w, height = m.btn_h },
				Box { id = R_TRASH[i], width = m.btn_h, height = m.btn_h },
			},
		},
		Row {
			position = "absolute",
			left = 0,
			top = 0,
			right = 0,
			bottom = 0,
			padding = "0 8 0 10",
			alignItems = "center",
			gap = 8,
			display = r.conf_disp,
			Column {
				id = R_DMSG[i],
				flex = 1,
				height = m.row_h,
				justify = "center",
				overflow = "hidden",
				Box { id = R_DWARN[i], width = "100%", height = m.del_line_h },
				Row {
					width = "100%",
					height = m.del_line_h,
					alignItems = "center",
					gap = 8,
					Box { id = R_DNAME[i], width = r.del_name_w, maxWidth = "100%", flex = "0 1 auto", height = m.del_line_h },
					Box { id = R_DROLE[i], flex = 1, height = m.del_line_h },
				},
			},
			Row {
				alignItems = "center",
				gap = 6,
				Box { id = R_DOK[i], width = m.del_ok_w, height = m.btn_h },
				Box { id = R_DCAN[i], width = m.del_can_w, height = m.btn_h },
			},
		},
	}
end

local function SaveListView(vw, vh, m, row_m)
	local list_spec <const> = {
		id = "list",
		flex = 1,
		gap = m.row_gap,
	}
	for i = 1, MAX_VIS_ROWS do
		list_spec[i] = RowNode(i, m, row_m[i])
	end

	return Column {
		width = vw,
		height = vh,
		justify = "center",
		alignItems = "center",
		Column {
			id = "panel",
			width = m.panel_w,
			padding = m.panel_pad,
			Row {
				id = "header",
				width = "100%",
				height = m.hdr_h,
				alignItems = "center",
				gap = 8,
				Row {
					flex = 1,
					height = m.hdr_h,
					alignItems = "center",
					gap = 10,
					Box { id = "hdr_title", width = m.title_w, height = m.hdr_h },
					Box { id = "hdr_count", flex = 1, height = m.hdr_h },
				},
				Box { id = "close_btn", width = m.close_sz, height = m.close_sz },
			},
			Box { id = "hdr_div", width = "100%", height = 1 },
			Row {
				id = "body",
				width = "100%",
				margin = m.body_margin,
				gap = m.sb_gap,
				Column(list_spec),
				Box { id = "scrollbar", width = 6, display = m.sb_display },
			},
		},
	}
end

local SaveList <const> = {}
SaveList.__index = SaveList

function SaveList:_hit_test(lx, ly)
	local r <const> = self._rects
	local r_panel <const> = r and r.panel
	if not lx or not ly or not r_panel or r_panel.w <= 0 then
		return nil, nil
	end
	if not pt_in(lx, ly, r_panel) then
		return nil, nil
	end
	if pt_in(lx, ly, r.close_btn) then
		return "close", nil
	end
	local vis_n <const> = self._vis_sig()
	if vis_n > 0 then
		local list <const> = self._saves_sig()
		local sc <const> = self._scroll_sig()
		local cid <const> = self._confirm_sig()
		for row = 1, vis_n do
			local idx <const> = sc + row
			local slot <const> = list[idx]
			local r_row <const> = r[ROW_IDS[row]]
			if slot and r_row and pt_in(lx, ly, r_row) then
				if cid == slot.id then
					if pt_in(lx, ly, r[R_DOK[row]]) then
						return "del_ok", idx
					elseif pt_in(lx, ly, r[R_DCAN[row]]) then
						return "del_cancel", idx
					end
				else
					if pt_in(lx, ly, r[R_DEP[row]]) then
						return "load", idx
					elseif pt_in(lx, ly, r[R_TRASH[row]]) then
						return "trash", idx
					end
				end
				return "row", idx
			end
		end
	end
	return "panel", nil
end

function SaveList:_clear_press()
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
end

function SaveList:_apply_scroll(raw_sc, raw_sel, list_override)
	local list <const> = list_override or self._saves_sig()
	local n <const> = #list
	if n == 0 then
		S.begin_batch()
		self._set_selected(1)
		self._set_scroll(0)
		self._set_confirm(nil)
		S.end_batch()
		return
	end
	local vis <const> = math_max(1, self._vis_sig())
	local max_sc <const> = math_max(0, n - vis)
	local sc = raw_sc
	if sc > max_sc then
		sc = max_sc
	elseif sc < 0 then
		sc = 0
	end
	local first_vis <const> = sc + 1
	local last_vis <const> = math_min(n, sc + vis)
	local sel = raw_sel ~= nil and raw_sel or self.selected_sig()
	if sel < first_vis then
		sel = first_vis
	elseif sel > last_vis then
		sel = last_vis
	end
	local cid = self._confirm_sig()
	if cid then
		local visible = false
		for i = first_vis, last_vis do
			local s <const> = list[i]
			if s and s.id == cid then
				visible = true
				break
			end
		end
		if not visible then
			cid = nil
		end
	end
	S.begin_batch()
	self._set_selected(sel)
	self._set_scroll(sc)
	self._set_confirm(cid)
	S.end_batch()
end

function SaveList:_select_and_reveal(next_sel, clear_confirm)
	local vis <const> = math_max(1, self._vis_sig())
	local sc = self._scroll_sig()
	if next_sel < sc + 1 then
		sc = next_sel - 1
	elseif next_sel > sc + vis then
		sc = next_sel - vis
	end
	S.begin_batch()
	if clear_confirm then
		self._set_confirm(nil)
	end
	self:_apply_scroll(sc, next_sel)
	S.end_batch()
end

function SaveList:sync_saves(list)
	local n <const> = list and #list or 0
	local copy <const> = table_create(n, 0)
	for i = 1, n do
		copy[i] = list[i]
	end
	if n == 0 then
		self:_clear_press()
		S.begin_batch()
		self._set_saves(copy)
		self._set_is_open(false)
		self._set_selected(1)
		self._set_confirm(nil)
		self._set_scroll(0)
		S.end_batch()
		return
	end
	-- Reactive scroll/selection clamp effect runs once on saves_sig update when open.
	self._set_saves(copy)
end

function SaveList:open_modal()
	if #self._saves_sig() == 0 then
		return
	end
	self:_clear_press()
	S.begin_batch()
	self._set_selected(1)
	self._set_scroll(0)
	self._set_confirm(nil)
	self._set_is_open(true)
	S.end_batch()
end

function SaveList:close()
	S.begin_batch()
	self._set_is_open(false)
	self._set_confirm(nil)
	S.end_batch()
	self:_clear_press()
end

function SaveList:on_mouse_move(lx, ly)
	self.hover_x = lx
	self.hover_y = ly
	local step <const> = self._row_step_sig()
	if self._drag_y0 and step > 0 then
		local dy <const> = ly - self._drag_y0
		if math_abs(dy) >= 12 then
			self._drag_moved = true
		end
		if math_abs(dy) >= step then
			local delta <const> = (dy > 0) and -1 or 1
			self:_apply_scroll(self._scroll_sig() + delta)
			self._drag_y0 = ly
		end
	end
end

function SaveList:on_mouse_scroll(dy)
	if not self.is_open_sig() or dy == 0 then
		return
	end
	local delta <const> = dy > 0 and -1 or 1
	self:_apply_scroll(self._scroll_sig() + delta)
end

function SaveList:_slot_id_for_arg(arg)
	if not arg then
		return nil
	end
	local s <const> = self._saves_sig()[arg]
	return s and s.id or nil
end

function SaveList:_activate_hit(kind, arg)
	local list <const> = self._saves_sig()
	if kind == "close" then
		self:close()
	elseif kind == "load" then
		local slot <const> = list[arg]
		if slot and self.on_resume then
			self._set_confirm(nil)
			self.on_resume(slot)
		end
	elseif kind == "trash" then
		local slot <const> = list[arg]
		if slot then
			S.begin_batch()
			self._set_selected(arg)
			self._set_confirm(slot.id)
			S.end_batch()
		end
	elseif kind == "del_ok" then
		local slot <const> = list[arg]
		if slot and self._confirm_sig() == slot.id and self.on_delete then
			self._set_confirm(nil)
			self.on_delete(slot)
		end
	elseif kind == "del_cancel" then
		self._set_confirm(nil)
	elseif kind == "row" then
		local cid <const> = self._confirm_sig()
		S.begin_batch()
		if cid and list[arg] and list[arg].id ~= cid then
			self._set_confirm(nil)
		end
		self._set_selected(arg)
		S.end_batch()
	end
end

function SaveList:on_pointer_down(lx, ly)
	if not self.is_open_sig() then
		return
	end
	if lx and ly then
		self.hover_x = lx
		self.hover_y = ly
	end
	local kind <const>, arg <const> = self:_hit_test(self.hover_x, self.hover_y)
	if not kind then
		self._press_kind = "outside"
		self._press_arg = nil
		self._press_slot_id = nil
		self._drag_y0 = nil
		self._drag_moved = false
		return
	end
	self._press_kind = kind
	self._press_arg = arg
	self._press_slot_id = self:_slot_id_for_arg(arg)
	self._drag_y0 = self.hover_y
	self._drag_moved = false
end

function SaveList:on_pointer_up(cancelled)
	if not self.is_open_sig() then
		self:_clear_press()
		return
	end
	local pkind <const> = self._press_kind
	local parg <const> = self._press_arg
	local pslot_id <const> = self._press_slot_id
	local moved <const> = self._drag_moved
	self:_clear_press()
	if cancelled or moved or not pkind then
		return
	end
	local kind <const>, arg <const> = self:_hit_test(self.hover_x, self.hover_y)
	if pkind == "outside" then
		if not kind then
			self:close()
		end
		return
	end
	if kind ~= pkind or arg ~= parg then
		return
	end
	if pslot_id ~= nil and self:_slot_id_for_arg(arg) ~= pslot_id then
		return
	end
	self:_activate_hit(kind, arg)
end

function SaveList:on_key_down(keycode, was_down)
	if not self.is_open_sig() then
		return false
	end
	local list <const> = self._saves_sig()
	local n <const> = #list
	if n == 0 then
		self:close()
		return true
	end
	local cid <const> = self._confirm_sig()
	local sel <const> = self.selected_sig()
	if keycode == input_mod.K_ESCAPE then
		if not was_down then
			if cid then
				self._set_confirm(nil)
			else
				self:close()
			end
		end
		return true
	end
	if keycode == input_mod.K_UP then
		if sel > 1 then
			self:_select_and_reveal(sel - 1, true)
		end
		return true
	end
	if keycode == input_mod.K_DOWN then
		if sel < n then
			self:_select_and_reveal(sel + 1, true)
		end
		return true
	end
	if keycode == input_mod.K_PAGE_UP then
		local vis <const> = math_max(1, self._vis_sig())
		self:_select_and_reveal(math_max(1, sel - vis), true)
		return true
	end
	if keycode == input_mod.K_PAGE_DOWN then
		local vis <const> = math_max(1, self._vis_sig())
		self:_select_and_reveal(math_min(n, sel + vis), true)
		return true
	end
	if keycode == input_mod.K_HOME then
		if not was_down then
			self:_select_and_reveal(1, true)
		end
		return true
	end
	if keycode == input_mod.K_END then
		if not was_down then
			self:_select_and_reveal(n, true)
		end
		return true
	end
	if keycode == input_mod.K_DELETE or keycode == input_mod.K_BACKSPACE then
		if not was_down then
			local slot <const> = list[sel]
			if slot then
				if cid == slot.id then
					self._set_confirm(nil)
				else
					self._set_confirm(slot.id)
				end
			end
		end
		return true
	end
	if keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_SPACE then
		if not was_down then
			local slot <const> = list[sel]
			if slot then
				if cid == slot.id then
					self._set_confirm(nil)
					if self.on_delete then
						self.on_delete(slot)
					end
				elseif self.on_resume then
					self._set_confirm(nil)
					self.on_resume(slot)
				end
			end
		end
		return true
	end
	return true
end

-- Uniform front-facing (dir=1) cached hero bust portrait inside a crisp clipped frame.
local function draw_portrait(batch, x, y, size, portrait)
	batch:add(quad(size, size, C_PORTRAIT_BG), x, y)
	draw_border(batch, x, y, size, size, C_PORTRAIT_RIM)
	local ln <const> = portrait.n
	if ln == 0 then
		return
	end
	local sprs <const> = portrait.sprites
	local sc <const> = portrait.scale or 1.0
	local cx <const> = x + (size // 2)
	local foot_y <const> = y + (size >= 34 and 59 or 57)
	batch:add(matclip.rect(size - 2, size - 2), x + 1, y + 1)
	batch:depth(1.0)
	batch:layer(sc, cx, foot_y)
	for i = 1, ln do
		batch:add(sprs[i], 0, 0)
	end
	batch:layer()
	batch:depth()
	batch:add(matclip.rect())
end

local function setup_reactive_ui(self)
	local w0 <const> = self.world
	local ctx <const> = self._draw_ctx
	S.root(function()
		local vw <const> = w0.vw_sig
		local vh <const> = w0.vh_sig
		local ui_font <const> = ctx.ui_font
		local saves_sig <const>, set_saves <const> = S.signal(EMPTY_SAVES)
		local is_open <const>, set_is_open <const> = S.signal(false)
		local selected_sig <const>, set_selected <const> = S.signal(1)
		local scroll_sig <const>, set_scroll <const> = S.signal(0)
		local confirm_sig <const>, set_confirm <const> = S.signal(nil)

		local save_count <const> = S.memo(function() return #saves_sig() end)
		local is_desktop <const> = S.memo(function() return vw() >= 520 end)
		local compact <const> = S.memo(function() return vh() < 300 end)
		local hdr_h <const> = S.memo(function() return compact() and 28 or 34 end)
		local row_h <const> = S.memo(function() return compact() and 44 or (is_desktop() and 52 or 54) end)
		local row_gap <const> = S.memo(function() return compact() and 5 or 6 end)
		local row_step <const> = S.memo(function() return row_h() + row_gap() end)
		local list_top_pad <const> = S.memo(function() return compact() and 6 or 10 end)
		local list_bot_pad <const> = S.memo(function() return compact() and 8 or 10 end)
		local vis_n <const> = S.memo(function()
			local n <const> = save_count()
			if n <= 0 then
				return 0
			end
			local pad_y <const> = compact() and 8 or (is_desktop() and 16 or 12)
			local max_mh <const> = vh() - pad_y * 2
			local rh <const> = row_h()
			local rg <const> = row_gap()
			local max_body <const> = math_max(rh, max_mh - hdr_h() - 1 - list_top_pad() - list_bot_pad())
			local max_vis <const> = math_min(MAX_VIS_ROWS, math_max(1, (max_body + rg) // (rh + rg)))
			return math_min(n, max_vis)
		end)
		local has_scroll <const> = S.memo(function() return save_count() > vis_n() end)
		local ready <const> = S.memo(function()
			return vw() > 0 and vh() > 0 and ui_font() > 0
		end)

		local function measure_w(text, size, pad, min_w)
			local tw <const> = ctx:ui_text_width(text, size)
			return tw > 0 and math_max(min_w, tw + pad) or min_w
		end

		-- Cache front-facing hero bust sprites ONCE when world assets finish loading.
		local portrait_sig <const> = S.memo(function()
			if not w0.ready_sig() or not w0._sheets then
				return EMPTY_PORTRAIT
			end
			local pairs_buf <const> = table_create(12, 0)
			local ln <const> = stage_mod.collect_char_layers(w0._sheets, 1, 1, pairs_buf)
			local sprs <const> = table_create(ln, 0)
			for i = 1, ln do
				sprs[i] = pairs_buf[i][1]
			end
			return { sprites = sprs, n = ln, scale = w0._sheets.scale or 1.0 }
		end)

		local copy_sig <const> = S.memo(function()
			return {
				title = lang.t("sl.title"),
				hdr_count = lang.t("sl.count", { n = save_count() }),
				depart = lang.t("sl.depart"),
				del_warn = lang.t("sl.del_warn"),
				del_ok = lang.t("sl.del_ok"),
				del_cancel = lang.t("sl.del_cancel"),
			}
		end)

		-- Pure derived card view models + timestamp column width.
		-- Re-runs naturally when is_open toggles false -> true (refreshing Today/Yesterday),
		-- saves_sig updates, language switches, or loaded font set changes.
		local cards_view <const> = S.memo(function()
			if not is_open() then
				return EMPTY_CARDS
			end
			local list <const> = saves_sig()
			local n <const> = #list
			if n == 0 then
				return EMPTY_CARDS
			end
			local now <const> = os_time()
			local td <const> = os_date("*t", now)
			local yd <const> = os_date("*t", now - 86400)
			local today_yday <const> = td and td.yday or 0
			local today_year <const> = td and td.year or 0
			local yest_yday <const> = yd and yd.yday or 0
			local yest_year <const> = yd and yd.year or 0

			local cards <const> = table_create(n, 0)
			local fmt_n <const> = { n = 0 }
			local max_time_w = 0
			for i = 1, n do
				local s <const> = list[i]
				local name <const> = s.name
				local role <const> = lang.t(ROLE_KEY[s.role] or "cc.role.Wiz")
				fmt_n.n = s.dlvl
				local dlvl <const> = lang.t("sl.dlvl", fmt_n)
				local hp <const> = string_format("%d/%d", s.hp, s.hpmax)
				fmt_n.n = s.turns
				local turns <const> = lang.t("sl.turns", fmt_n)
				local race_s <const> = lang.t(RACE_KEY[s.race] or "cc.race.Hum")
				local gend_s <const> = lang.t(s.gend == 2 and "cc.gender.Fem" or "cc.gender.Mal")
				local align_s <const> = lang.t(ALIGN_KEY[s.align] or "cc.align.Neu")
				local time_s <const> = format_timestamp(s.saved_at, today_yday, today_year, yest_yday, yest_year)
				local time_w <const> = (time_s ~= "") and ctx:ui_text_width(time_s, 10) or 0
				if time_w > max_time_w then
					max_time_w = time_w
				end
				cards[i] = {
					id = s.id,
					name = name,
					role = role,
					dlvl = dlvl,
					hp = hp,
					turns = turns,
					meta = race_s .. "/" .. gend_s .. "/" .. align_s,
					time = time_s,
					name_w = ctx:ui_text_width(name, 12),
					del_name_w = ctx:ui_text_width(name, 10),
					dlvl_w = ctx:ui_text_width(dlvl, 10),
					hp_w = ctx:ui_text_width(hp, 10),
					turns_w = ctx:ui_text_width(turns, 10),
				}
			end
			return {
				cards = cards,
				time_col_w = max_time_w > 0 and (max_time_w + 4) or 0,
			}
		end)

		local time_col_w <const> = S.memo(function() return cards_view().time_col_w end)

		local row_m <const> = table_create(MAX_VIS_ROWS, 0)
		for i = 1, MAX_VIS_ROWS do
			local card_i <const> = S.memo(function()
				if i > vis_n() then
					return nil
				end
				return cards_view().cards[scroll_sig() + i]
			end)
			local is_conf <const> = S.memo(function()
				local c <const> = card_i()
				local cid <const> = confirm_sig()
				return c ~= nil and cid ~= nil and c.id == cid
			end)
			row_m[i] = {
				disp = S.memo(function() return i <= vis_n() and "flex" or "none" end),
				card_disp = S.memo(function() return (card_i() ~= nil and not is_conf()) and "flex" or "none" end),
				conf_disp = S.memo(function() return is_conf() and "flex" or "none" end),
				name_w = S.memo(function()
					local c <const> = card_i()
					return c and math_max(20, c.name_w + 4) or 20
				end),
				del_name_w = S.memo(function()
					local c <const> = card_i()
					return c and math_max(16, c.del_name_w + 4) or 16
				end),
				dlvl_w = S.memo(function()
					local c <const> = card_i()
					return c and (c.dlvl_w + 4) or 24
				end),
				hp_w = S.memo(function()
					local c <const> = card_i()
					return c and (c.hp_w + 4) or 24
				end),
				turns_w = S.memo(function()
					local c <const> = card_i()
					return c and (c.turns_w + 4) or 24
				end),
			}
		end

		local m <const> = {
			panel_w = S.memo(function()
				local w <const> = vw()
				local pad_x <const> = is_desktop() and 16 or 8
				return math_max(160, math_min(is_desktop() and 476 or (w - 12), w - pad_x * 2))
			end),
			panel_pad = S.memo(function()
				if is_desktop() then
					return compact() and "0 12 8 12" or "0 12 10 12"
				end
				return compact() and "0 8 8 8" or "0 8 10 8"
			end),
			hdr_h = hdr_h,
			title_w = S.memo(function()
				local fs <const> = compact() and 12 or 14
				return measure_w(copy_sig().title, fs, 4, 36)
			end),
			close_sz = S.memo(function() return compact() and 16 or 18 end),
			body_margin = S.memo(function() return compact() and "6 0 0 0" or "10 0 0 0" end),
			sb_gap = S.memo(function() return has_scroll() and 6 or 0 end),
			sb_display = S.memo(function() return has_scroll() and "flex" or "none" end),
			row_h = row_h,
			row_gap = row_gap,
			portrait_sz = S.memo(function() return compact() and 32 or 38 end),
			info_gap = S.memo(function() return compact() and 2 or 3 end),
			line_h = S.memo(function() return compact() and 16 or 18 end),
			meta_disp = S.memo(function() return is_desktop() and "flex" or "none" end),
			time_col_w = time_col_w,
			btn_h = S.memo(function() return compact() and 22 or 24 end),
			depart_w = S.memo(function()
				return measure_w(copy_sig().depart, 10, 26, is_desktop() and 60 or 54)
			end),
			del_line_h = S.memo(function() return (row_h() - 8) // 2 end),
			del_ok_w = S.memo(function()
				return measure_w(copy_sig().del_ok, 10, 26, is_desktop() and 66 or 56)
			end),
			del_can_w = S.memo(function()
				return measure_w(copy_sig().del_cancel, 10, 24, is_desktop() and 50 or 44)
			end),
		}

		local tree <const> = V.mount(SaveListView(vw, vh, m, row_m), { ready = ready })
		self._rects = tree.rects
		self._saves_sig = saves_sig
		self._set_saves = set_saves
		self.is_open_sig = is_open
		self._set_is_open = set_is_open
		self.selected_sig = selected_sig
		self._set_selected = set_selected
		self._scroll_sig = scroll_sig
		self._set_scroll = set_scroll
		self._confirm_sig = confirm_sig
		self._set_confirm = set_confirm
		self._vis_sig = vis_n
		self._row_step_sig = row_step
		self._is_desktop = is_desktop
		self._compact = compact
		self._has_scroll = has_scroll
		self._copy_sig = copy_sig
		self._cards_view = cards_view
		self._portrait_sig = portrait_sig

		-- Clamp scroll/selection/confirm strictly when open state, save list, or visible count changes
		-- (untracking confirm_sig/scroll_sig/selected_sig so Delete/Esc never re-run scroll clamping).
		S.effect(function()
			local open_now <const> = is_open()
			local list <const> = saves_sig()
			local _v <const> = vis_n()
			if open_now then
				S.untrack(function()
					self:_apply_scroll(scroll_sig(), selected_sig(), list)
				end)
			end
		end)
	end)
end

function SaveList:draw(batch, ctx, vw, vh, ui_font)
	if not self.is_open_sig() then
		return
	end
	local list <const> = self._saves_sig()
	local n <const> = #list
	if n == 0 then
		return
	end

	local r <const> = self._rects
	local r_panel <const> = r.panel
	if not r_panel or r_panel.w <= 0 then
		return
	end

	local vis_n <const> = self._vis_sig()
	if vis_n <= 0 then
		return
	end

	local mx <const>, my <const> = self.hover_x, self.hover_y
	local is_desktop <const> = self._is_desktop()
	local compact <const> = self._compact()
	local copy <const> = self._copy_sig()
	local cards <const> = self._cards_view().cards
	local portrait <const> = self._portrait_sig()
	local sc <const> = self._scroll_sig()
	local sel <const> = self.selected_sig()
	local cid <const> = self._confirm_sig()

	-- Scrim dims the live mountain-gate stage behind the modal
	batch:add(quad(vw, vh, C_SCRIM), 0, 0)

	-- Panel frame
	pui.indigo_panel(batch, r_panel.x, r_panel.y, r_panel.w, r_panel.h, true, false)

	-- Header bar
	local r_title <const> = r.hdr_title
	local r_count <const> = r.hdr_count
	local r_close <const> = r.close_btn
	local r_div <const> = r.hdr_div
	pui.shadow_text(batch, ctx, ui_font, compact and 12 or 14, copy.title, r_title.x, r_title.y, r_title.w, r_title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	if r_count.w >= 40 then
		pui.shadow_text(batch, ctx, ui_font, 10, copy.hdr_count, r_count.x, r_count.y, r_count.w, r_count.h, pui.SUB, pui.INK, ALIGN_LV)
	end

	local chov <const> = pt_in(mx, my, r_close)
	pui.indigo_panel(batch, r_close.x, r_close.y, r_close.w, r_close.h, false, chov)
	draw_pts(batch, r_close.x + (r_close.w - 7) // 2, r_close.y + (r_close.h - 7) // 2, CLOSE_PTS, CLOSE_N, chov and pui.GOLD_HI or pui.TXT)
	pui.divider_h(batch, r_panel.x + 8, r_panel.x + r_panel.w - 8, r_div.y)

	for row = 1, vis_n do
		local idx <const> = sc + row
		local card <const> = cards[idx]
		local r_row <const> = r[ROW_IDS[row]]
		if card and r_row then
			local is_sel <const> = (idx == sel)
			local is_hov <const> = pt_in(mx, my, r_row)
			local confirming <const> = (cid == card.id)

			if confirming then
				batch:add(quad(r_row.w, r_row.h, C_DEL_BG), r_row.x, r_row.y)
				draw_border(batch, r_row.x, r_row.y, r_row.w, r_row.h, C_DEL_RIM)

				local r_dmsg <const> = r[R_DMSG[row]]
				local r_dwarn <const> = r[R_DWARN[row]]
				local r_dname <const> = r[R_DNAME[row]]
				local r_drole <const> = r[R_DROLE[row]]
				local r_dok <const> = r[R_DOK[row]]
				local r_dcan <const> = r[R_DCAN[row]]

				batch:add(matclip.rect(r_dmsg.w, r_row.h - 4), r_dmsg.x, r_row.y + 2)
				pui.shadow_text(batch, ctx, ui_font, 11, copy.del_warn, r_dwarn.x, r_dwarn.y, r_dwarn.w, r_dwarn.h, C_DEL_TXT, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, card.name, r_dname.x, r_dname.y, r_dname.w, r_dname.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				if r_drole.w >= 16 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, r_drole.x, r_drole.y, r_drole.w, r_drole.h, pui.SUB, pui.INK, ALIGN_LV)
				end
				batch:add(matclip.rect())

				pui.hex_plaque(batch, ctx, ui_font, 10, r_dok.x, r_dok.y, r_dok.w, r_dok.h, copy.del_ok, true, is_hov and pt_in(mx, my, r_dok))
				pui.hex_plaque(batch, ctx, ui_font, 10, r_dcan.x, r_dcan.y, r_dcan.w, r_dcan.h, copy.del_cancel, false, is_hov and pt_in(mx, my, r_dcan))
			else
				local bg <const> = is_sel and C_CARD_SEL or (is_hov and C_CARD_HOV or C_CARD_BG)
				local rim <const> = is_sel and C_CARD_SEL_RIM or (is_hov and pui.GOLD_DK or C_CARD_RIM)
				batch:add(quad(r_row.w, r_row.h, bg), r_row.x, r_row.y)
				draw_border(batch, r_row.x, r_row.y, r_row.w, r_row.h, rim)
				if is_sel then
					batch:add(quad(2, r_row.h - 4, pui.GOLD_HI), r_row.x + 2, r_row.y + 2)
				end

				local r_pt <const> = r[R_PT[row]]
				local r_info <const> = r[R_INFO[row]]
				local r_name <const> = r[R_NAME[row]]
				local r_role <const> = r[R_ROLE[row]]
				local r_stats <const> = r[R_STATS[row]]
				local r_dlvl <const> = r[R_DLVL[row]]
				local r_hp <const> = r[R_HP[row]]
				local r_turns <const> = r[R_TURNS[row]]
				local r_meta <const> = r[R_META[row]]
				local r_time <const> = r[R_TIME[row]]
				local r_dep <const> = r[R_DEP[row]]
				local r_trash <const> = r[R_TRASH[row]]

				draw_portrait(batch, r_pt.x, r_pt.y, r_pt.w, portrait)

				pui.hex_plaque(batch, ctx, ui_font, 10, r_dep.x, r_dep.y, r_dep.w, r_dep.h, copy.depart, false, is_hov and pt_in(mx, my, r_dep))

				local thov <const> = is_hov and pt_in(mx, my, r_trash)
				batch:add(quad(r_trash.w, r_trash.h, thov and C_TRASH_HOV_BG or C_TRASH_BG), r_trash.x, r_trash.y)
				draw_border(batch, r_trash.x, r_trash.y, r_trash.w, r_trash.h, thov and C_TRASH_HOV_RIM or pui.TRIM)
				draw_pts(batch, r_trash.x + (r_trash.w - 9) // 2, r_trash.y + (r_trash.h - 9) // 2, TRASH_PTS, TRASH_N, thov and C_DEL_TXT or pui.SUB)

				batch:add(matclip.rect(r_info.w, r_row.h - 6), r_info.x, r_row.y + 3)
				pui.shadow_text(batch, ctx, ui_font, 12, card.name, r_name.x, r_name.y, r_name.w, r_name.h, is_sel and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)
				if r_role.w >= 16 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, r_role.x, r_role.y + 1, r_role.w, r_role.h, pui.SUB, pui.INK, ALIGN_LV)
				end

				local s_end <const> = r_stats.x + r_stats.w
				pui.shadow_text(batch, ctx, ui_font, 10, card.dlvl, r_dlvl.x, r_dlvl.y, math_min(r_dlvl.w, r_stats.w), r_dlvl.h, C_STAT, pui.INK, ALIGN_LV)
				if r_hp.x + r_hp.w <= s_end + 2 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.hp, r_hp.x, r_hp.y, r_hp.w, r_hp.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				end
				if r_turns.x + r_turns.w <= s_end + 2 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.turns, r_turns.x, r_turns.y, r_turns.w, r_turns.h, C_STAT, pui.INK, ALIGN_LV)
				end
				if is_desktop and r_meta.w >= 30 and r_meta.x + 30 <= s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.meta, r_meta.x, r_meta.y, math_min(r_meta.w, s_end - r_meta.x), r_meta.h, pui.SUB, pui.INK, ALIGN_LV)
				end
				if card.time ~= "" and r_time.w > 0 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.time, r_time.x, r_time.y, r_time.w, r_time.h, C_TIME, pui.INK, ALIGN_RV)
				end
				batch:add(matclip.rect())
			end
		end
	end

	-- Scrollbar (exact Yoga rect alongside list)
	if self._has_scroll() then
		local r_sb <const> = r.scrollbar
		if r_sb and r_sb.w > 0 and r_sb.h > 0 then
			batch:add(quad(r_sb.w, r_sb.h, C_SCROLL_TRACK), r_sb.x, r_sb.y)
			draw_border(batch, r_sb.x, r_sb.y, r_sb.w, r_sb.h, pui.TRIM)
			local thumb_h <const> = math_max(18, math_floor(r_sb.h * (vis_n / n)))
			local max_sc <const> = math_max(1, n - vis_n)
			local thumb_y <const> = r_sb.y + math_floor((r_sb.h - thumb_h) * (sc / max_sc))
			local sb_hov <const> = pt_in(mx, my, r_sb)
			batch:add(quad(r_sb.w - 2, thumb_h - 2, sb_hov and C_SCROLL_HOV or C_SCROLL_THUMB), r_sb.x + 1, thumb_y + 1)
		end
	end
end

local savelist_mod <const> = {}

function savelist_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 32), SaveList)
	self.world = opts.world
	self._draw_ctx = opts.draw_ctx
	self.on_resume = opts.on_resume
	self.on_delete = opts.on_delete
	self.hover_x = -1
	self.hover_y = -1
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
	setup_reactive_ui(self)
	return self
end

return savelist_mod
