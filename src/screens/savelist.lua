-- Style C indigo-gold Save List modal over the live mountain-gate stage.
-- Built as a declarative reactive Yoga component tree (ui.view + ui.signal) with cached
-- integer rects, uniform front-facing cached hero bust portraits, indigo `下山` (`sl.depart`)
-- action plaques, crimson reserved strictly for inline delete confirmation, and a fixed
-- cross-viewport card standard (Row 1: identity, Row 2: stats left + timestamp bottom-right).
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
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local draw_border <const> = draw_mod.border
local pt_in <const> = draw_mod.pt_in

local ROLE_KEY <const> = roles_mod.ROLE_KEY
local RACE_KEY <const> = roles_mod.RACE_KEY
local ALIGN_KEY <const> = roles_mod.ALIGN_KEY

local MAX_VIS_ROWS <const> = 14
local ROW_IDS <const> = table_create(MAX_VIS_ROWS, 0)
for i = 1, MAX_VIS_ROWS do
	ROW_IDS[i] = "row_" .. i
end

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

-- Declarative reactive Yoga tree shared across desktop and mobile viewports.
-- Row 1 inside `list` also hosts the two row-inner templates (normal card & inline delete confirm)
-- positioned absolutely over the row bounds so every visible slot reuses exact Yoga-computed offsets.
local function CardTemplate(m)
	return Row {
		position = "absolute",
		left = 0,
		top = 0,
		right = 0,
		bottom = 0,
		padding = "0 7 0 7",
		alignItems = "center",
		gap = 8,
		Box { id = "card_portrait", width = m.portrait_sz, height = m.portrait_sz },
		Column {
			id = "card_info",
			flex = 1,
			height = m.row_h,
			justify = "center",
			gap = m.info_gap,
			Box { id = "card_r1", width = "100%", height = m.line_h },
			Row {
				id = "card_r2",
				width = "100%",
				height = m.line_h,
				alignItems = "center",
				gap = 6,
				Box { id = "card_stats", flex = 1, height = m.line_h },
				Box { id = "card_time", width = m.time_col_w, height = m.line_h },
			},
		},
		Row {
			alignItems = "center",
			gap = 5,
			Box { id = "card_depart", width = m.depart_w, height = m.btn_h },
			Box { id = "card_trash", width = m.btn_h, height = m.btn_h },
		},
	}
end

local function ConfirmTemplate(m)
	return Row {
		position = "absolute",
		left = 0,
		top = 0,
		right = 0,
		bottom = 0,
		padding = "0 8 0 10",
		alignItems = "center",
		gap = 8,
		Column {
			id = "del_msg",
			flex = 1,
			height = m.row_h,
			justify = "center",
			Box { id = "del_warn", width = "100%", height = m.del_line_h },
			Box { id = "del_who", width = "100%", height = m.del_line_h },
		},
		Row {
			alignItems = "center",
			gap = 6,
			Box { id = "del_ok", width = m.del_ok_w, height = m.btn_h },
			Box { id = "del_cancel", width = m.del_can_w, height = m.btn_h },
		},
	}
end

local function SaveListView(vw, vh, m)
	local list_spec <const> = {
		id = "list",
		flex = 1,
		gap = m.row_gap,
	}
	list_spec[1] = Box {
		id = ROW_IDS[1],
		width = "100%",
		height = m.row_h,
		display = m.row_disp[1],
		CardTemplate(m),
		ConfirmTemplate(m),
	}
	for i = 2, MAX_VIS_ROWS do
		list_spec[i] = Box {
			id = ROW_IDS[i],
			width = "100%",
			height = m.row_h,
			display = m.row_disp[i],
		}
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
	local r1_base <const> = r[ROW_IDS[1]]
	if vis_n > 0 and r1_base then
		local list <const> = self.saves
		for row = 1, vis_n do
			local idx <const> = self.scroll + row
			local slot <const> = list[idx]
			local r_row <const> = r[ROW_IDS[row]]
			if slot and r_row and pt_in(lx, ly, r_row) then
				local ry <const> = ly - (r_row.y - r1_base.y)
				if self.confirm_id == slot.id then
					if pt_in(lx, ry, r.del_ok) then
						return "del_ok", idx
					elseif pt_in(lx, ry, r.del_cancel) then
						return "del_cancel", idx
					end
				else
					if pt_in(lx, ry, r.card_depart) then
						return "load", idx
					elseif pt_in(lx, ry, r.card_trash) then
						return "trash", idx
					end
				end
				return "row", idx
			end
		end
	end
	return "panel", nil
end

function SaveList:_rebuild_cache(ui_font, ctx)
	local list <const> = self.saves
	local n <const> = #list
	local now <const> = os_time()
	local td <const> = os_date("*t", now)
	local yd <const> = os_date("*t", now - 86400)
	local today_yday <const> = td and td.yday or 0
	local today_year <const> = td and td.year or 0
	local yest_yday <const> = yd and yd.yday or 0
	local yest_year <const> = yd and yd.year or 0

	self._cache_lang = lang.current()
	self._cache_fver = lang.font_version()
	self._cache_font = ui_font
	self._cache_dirty = false

	self._fmt_count.n = n
	self._hdr_count = lang.t("sl.count", self._fmt_count)

	local cache <const> = self._cards
	local fmt_n <const> = self._fmt_n
	local max_time_w = 0
	local can_measure <const> = ctx ~= nil and ui_font ~= nil and ui_font > 0
	for i = 1, n do
		local s <const> = list[i]
		local c = cache[i]
		if not c then
			c = table_create(0, 13)
			cache[i] = c
		end
		c.name = s.name
		c.role = lang.t(ROLE_KEY[s.role] or "cc.role.Wiz")
		fmt_n.n = s.dlvl
		c.dlvl = lang.t("sl.dlvl", fmt_n)
		c.hp = string_format("%d/%d", s.hp, s.hpmax)
		fmt_n.n = s.turns
		c.turns = lang.t("sl.turns", fmt_n)
		local race_s <const> = lang.t(RACE_KEY[s.race] or "cc.race.Hum")
		local gend_s <const> = lang.t(s.gend == 2 and "cc.gender.Fem" or "cc.gender.Mal")
		local align_s <const> = lang.t(ALIGN_KEY[s.align] or "cc.align.Neu")
		c.meta = race_s .. "/" .. gend_s .. "/" .. align_s
		c.time = format_timestamp(s.saved_at, today_yday, today_year, yest_yday, yest_year)
		if can_measure then
			c.name_w = ctx:measure_width(ui_font, 12, c.name)
			c.role_w = ctx:measure_width(ui_font, 10, c.role)
			c.dlvl_w = ctx:measure_width(ui_font, 10, c.dlvl)
			c.hp_w = ctx:measure_width(ui_font, 10, c.hp)
			c.turns_w = ctx:measure_width(ui_font, 10, c.turns)
			c.time_w = (c.time ~= "") and ctx:measure_width(ui_font, 10, c.time) or 0
		else
			c.name_w, c.role_w, c.dlvl_w, c.hp_w, c.turns_w = 48, 36, 34, 34, 38
			c.time_w = (c.time ~= "") and 54 or 0
		end
		if c.time_w > max_time_w then
			max_time_w = c.time_w
		end
	end
	for i = n + 1, #cache do
		cache[i] = nil
	end
	self._set_time_col_w(max_time_w > 0 and (max_time_w + 4) or 0)
end

function SaveList:_clear_press()
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
end

function SaveList:_clamp_scroll()
	local n <const> = #self.saves
	if n == 0 then
		self.selected = 1
		self.scroll = 0
		self.confirm_id = nil
		return
	end
	local vis <const> = math_max(1, self._vis_n)
	local max_sc <const> = math_max(0, n - vis)
	if self.scroll > max_sc then
		self.scroll = max_sc
	elseif self.scroll < 0 then
		self.scroll = 0
	end
	local first_vis <const> = self.scroll + 1
	local last_vis <const> = math_min(n, self.scroll + vis)
	if self.selected < first_vis then
		self.selected = first_vis
	elseif self.selected > last_vis then
		self.selected = last_vis
	end
	if self.confirm_id then
		local visible = false
		for i = first_vis, last_vis do
			local s <const> = self.saves[i]
			if s and s.id == self.confirm_id then
				visible = true
				break
			end
		end
		if not visible then
			self.confirm_id = nil
		end
	end
end

function SaveList:_ensure_selected_visible()
	local vis <const> = math_max(1, self._vis_n)
	if self.selected < self.scroll + 1 then
		self.scroll = self.selected - 1
	elseif self.selected > self.scroll + vis then
		self.scroll = self.selected - vis
	end
	self:_clamp_scroll()
end

function SaveList:on_resize()
	local w <const> = self.world
	if not w then
		return
	end
	S.begin_batch()
	self._set_vw(w.vw or 0)
	self._set_vh(w.vh or 0)
	S.end_batch()
end

function SaveList:on_lang_changed(ui_font)
	S.begin_batch()
	self._set_lang_id(lang.current())
	self._set_font_ver(lang.font_version())
	if ui_font and ui_font ~= 0 then
		self._set_ui_font(ui_font)
	end
	S.end_batch()
end

function SaveList:dispose()
	if self._dispose then
		self._dispose()
		self._dispose = nil
	end
end

function SaveList:sync_saves(list)
	self.saves = list or {}
	self._cache_dirty = true
	local n <const> = #self.saves
	self._set_save_count(n)
	if n == 0 then
		self.open = false
		self.confirm_id = nil
		self.selected = 1
		self.scroll = 0
		self:_clear_press()
		return
	end
	if self.selected > n then
		self.selected = n
	elseif self.selected < 1 then
		self.selected = 1
	end
	self:_clamp_scroll()
end

function SaveList:open_modal()
	if #self.saves == 0 then
		return
	end
	self.open = true
	self.selected = 1
	self.scroll = 0
	self.confirm_id = nil
	self:_clear_press()
	self._cache_dirty = true
end

function SaveList:close()
	self.open = false
	self.confirm_id = nil
	self:_clear_press()
end

function SaveList:on_mouse_move(lx, ly)
	self.hover_x = lx
	self.hover_y = ly
	if self._drag_y0 and self._row_step > 0 then
		local dy <const> = ly - self._drag_y0
		if math_abs(dy) >= 12 then
			self._drag_moved = true
		end
		if math_abs(dy) >= self._row_step then
			local steps <const> = (dy > 0) and -1 or 1
			self.scroll = self.scroll + steps
			self:_clamp_scroll()
			self._drag_y0 = ly
		end
	end
end

function SaveList:on_mouse_scroll(dy)
	if not self.open or dy == 0 then
		return
	end
	local step <const> = dy > 0 and -1 or 1
	self.scroll = self.scroll + step
	self:_clamp_scroll()
end

function SaveList:_slot_id_for_arg(arg)
	if not arg then
		return nil
	end
	local s <const> = self.saves[arg]
	return s and s.id or nil
end

function SaveList:_activate_hit(kind, arg)
	if kind == "close" then
		self:close()
	elseif kind == "load" then
		local slot <const> = self.saves[arg]
		if slot and self.on_resume then
			self.confirm_id = nil
			self.on_resume(slot)
		end
	elseif kind == "trash" then
		local slot <const> = self.saves[arg]
		if slot then
			self.selected = arg
			self.confirm_id = slot.id
		end
	elseif kind == "del_ok" then
		local slot <const> = self.saves[arg]
		if slot and self.confirm_id == slot.id and self.on_delete then
			self.confirm_id = nil
			self.on_delete(slot)
		end
	elseif kind == "del_cancel" then
		self.confirm_id = nil
	elseif kind == "row" then
		if self.confirm_id and self.saves[arg] and self.saves[arg].id ~= self.confirm_id then
			self.confirm_id = nil
		end
		self.selected = arg
	end
end

function SaveList:on_pointer_down(lx, ly)
	if not self.open then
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
	if not self.open then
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
	if not self.open then
		return false
	end
	local n <const> = #self.saves
	if n == 0 then
		self:close()
		return true
	end
	if keycode == input_mod.K_ESCAPE then
		if not was_down then
			if self.confirm_id then
				self.confirm_id = nil
			else
				self:close()
			end
		end
		return true
	end
	if keycode == input_mod.K_UP then
		if self.selected > 1 then
			self.confirm_id = nil
			self.selected = self.selected - 1
			self:_ensure_selected_visible()
		end
		return true
	end
	if keycode == input_mod.K_DOWN then
		if self.selected < n then
			self.confirm_id = nil
			self.selected = self.selected + 1
			self:_ensure_selected_visible()
		end
		return true
	end
	if keycode == input_mod.K_PAGEUP then
		local vis <const> = math_max(1, self._vis_n)
		self.confirm_id = nil
		self.selected = math_max(1, self.selected - vis)
		self:_ensure_selected_visible()
		return true
	end
	if keycode == input_mod.K_PAGEDOWN then
		local vis <const> = math_max(1, self._vis_n)
		self.confirm_id = nil
		self.selected = math_min(n, self.selected + vis)
		self:_ensure_selected_visible()
		return true
	end
	if keycode == input_mod.K_HOME then
		if not was_down then
			self.confirm_id = nil
			self.selected = 1
			self:_ensure_selected_visible()
		end
		return true
	end
	if keycode == input_mod.K_END then
		if not was_down then
			self.confirm_id = nil
			self.selected = n
			self:_ensure_selected_visible()
		end
		return true
	end
	if keycode == input_mod.K_DELETE or keycode == input_mod.K_BACKSPACE then
		if not was_down then
			local slot <const> = self.saves[self.selected]
			if slot then
				if self.confirm_id == slot.id then
					self.confirm_id = nil
				else
					self.confirm_id = slot.id
				end
			end
		end
		return true
	end
	if keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_SPACE then
		if not was_down then
			local slot <const> = self.saves[self.selected]
			if slot then
				if self.confirm_id == slot.id then
					self.confirm_id = nil
					if self.on_delete then
						self.on_delete(slot)
					end
				elseif self.on_resume then
					self.confirm_id = nil
					self.on_resume(slot)
				end
			end
		end
		return true
	end
	return true
end

-- Cache flat front-facing (dir=1, frame=1) hero bust sprite handles once per sheet set.
function SaveList:_ensure_portrait_sprites()
	local sheets <const> = self.world and self.world._sheets or nil
	if sheets == self._portrait_sheets then
		return self._portrait_n
	end
	self._portrait_sheets = sheets
	local sprs <const> = self._portrait_sprites
	if not sheets then
		self._portrait_n = 0
		return 0
	end
	local pairs_buf <const> = table_create(12, 0)
	local ln <const> = stage_mod.collect_char_layers(sheets, 1, 1, pairs_buf)
	for i = 1, ln do
		sprs[i] = pairs_buf[i][1]
	end
	for i = ln + 1, #sprs do
		sprs[i] = nil
	end
	self._portrait_n = ln
	return ln
end

-- Uniform front-facing (dir=1) cached hero bust portrait inside a crisp clipped frame.
function SaveList:_draw_portrait(batch, x, y, size)
	batch:add(quad(size, size, C_PORTRAIT_BG), x, y)
	draw_border(batch, x, y, size, size, C_PORTRAIT_RIM)
	local ln <const> = self:_ensure_portrait_sprites()
	if ln == 0 then
		return
	end
	local sprs <const> = self._portrait_sprites
	local cx <const> = x + (size // 2)
	local foot_y <const> = y + size + (size >= 34 and 12 or 14)
	batch:add(matclip.rect(size - 2, size - 2), x + 1, y + 1)
	for i = 1, ln do
		batch:add(sprs[i], cx, foot_y)
	end
	batch:add(matclip.rect())
end

local function setup_reactive_ui(self)
	local w0 <const> = self.world
	local dispose <const> = S.root(function()
		local vw <const>, set_vw <const> = S.signal(w0 and w0.vw or 0)
		local vh <const>, set_vh <const> = S.signal(w0 and w0.vh or 0)
		local save_count <const>, set_save_count <const> = S.signal(0)
		local lang_id <const>, set_lang_id <const> = S.signal(lang.current())
		local font_ver <const>, set_font_ver <const> = S.signal(lang.font_version())
		local ui_font <const>, set_ui_font <const> = S.signal(0)
		local time_col_w <const>, set_time_col_w <const> = S.signal(0)

		local is_desktop <const> = S.memo(function() return vw() >= 520 end)
		local compact <const> = S.memo(function() return vh() < 300 end)
		local hdr_h <const> = S.memo(function() return compact() and 28 or 34 end)
		local row_h <const> = S.memo(function() return compact() and 44 or (is_desktop() and 52 or 54) end)
		local row_gap <const> = S.memo(function() return compact() and 5 or 6 end)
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
			local w <const> = vw()
			local h <const> = vh()
			local f <const> = ui_font()
			return w > 0 and h > 0 and f > 0
		end)

		local function measure_w(text, size, pad, min_w)
			local _ <const> = lang_id()
			local _fv <const> = font_ver()
			local fid <const> = ui_font()
			local ctx <const> = self._draw_ctx
			if not ctx or fid == 0 then
				return min_w
			end
			return math_max(min_w, ctx:measure_width(fid, size, text) + pad)
		end

		local row_disp <const> = table_create(MAX_VIS_ROWS, 0)
		for i = 1, MAX_VIS_ROWS do
			row_disp[i] = S.memo(function()
				return i <= vis_n() and "flex" or "none"
			end)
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
				return measure_w(lang.t("sl.title"), fs, 4, 36)
			end),
			close_sz = S.memo(function() return compact() and 16 or 18 end),
			body_margin = S.memo(function() return compact() and "6 0 0 0" or "10 0 0 0" end),
			sb_gap = S.memo(function() return has_scroll() and 6 or 0 end),
			sb_display = S.memo(function() return has_scroll() and "flex" or "none" end),
			row_h = row_h,
			row_gap = row_gap,
			row_disp = row_disp,
			portrait_sz = S.memo(function() return compact() and 32 or 38 end),
			info_gap = S.memo(function() return compact() and 2 or 3 end),
			line_h = S.memo(function() return compact() and 16 or 18 end),
			time_col_w = time_col_w,
			btn_h = S.memo(function() return compact() and 22 or 24 end),
			depart_w = S.memo(function()
				return measure_w(lang.t("sl.depart"), 10, 26, is_desktop() and 60 or 54)
			end),
			del_line_h = S.memo(function() return (row_h() - 8) // 2 end),
			del_ok_w = S.memo(function()
				return measure_w(lang.t("sl.del_ok"), 10, 26, is_desktop() and 66 or 56)
			end),
			del_can_w = S.memo(function()
				return measure_w(lang.t("sl.del_cancel"), 10, 24, is_desktop() and 50 or 44)
			end),
		}

		S.effect(function()
			self._vis_n = math_max(1, vis_n())
			self._row_step = row_h() + row_gap()
			self._is_desktop = is_desktop()
			self._compact = compact()
			self._has_scroll = has_scroll()
			self:_clamp_scroll()
		end)

		local tree <const> = V.mount(SaveListView(vw, vh, m), { ready = ready })
		self._rects = tree.rects
		self._vw = vw
		self._vh = vh
		self._set_vw = set_vw
		self._set_vh = set_vh
		self._set_save_count = set_save_count
		self._set_lang_id = set_lang_id
		self._set_font_ver = set_font_ver
		self._set_ui_font = set_ui_font
		self._set_time_col_w = set_time_col_w
		self._vis_sig = vis_n
	end)
	self._dispose = dispose
end

function SaveList:draw(batch, ctx, vw, vh, ui_font)
	if not self.open then
		return
	end
	local list <const> = self.saves
	local n <const> = #list
	if n == 0 then
		self:close()
		return
	end

	self._draw_ctx = ctx
	local cur_lang <const> = lang.current()
	local cur_fver <const> = lang.font_version()
	local need_cache <const> = self._cache_dirty
		or self._cache_lang ~= cur_lang
		or self._cache_fver ~= cur_fver
		or self._cache_font ~= ui_font
	local need_sync <const> = need_cache
		or self._vw() ~= vw
		or self._vh() ~= vh
		or self._last_font ~= ui_font
	if need_sync then
		self._last_font = ui_font
		S.begin_batch()
		self._set_vw(vw)
		self._set_vh(vh)
		self._set_lang_id(cur_lang)
		self._set_font_ver(cur_fver)
		self._set_ui_font(ui_font)
		if need_cache then
			self:_rebuild_cache(ui_font, ctx)
		end
		S.end_batch()
	end

	local r <const> = self._rects
	local r_panel <const> = r.panel
	if not r_panel or r_panel.w <= 0 then
		return
	end

	local mx <const>, my <const> = self.hover_x, self.hover_y
	local is_desktop <const> = self._is_desktop
	local compact <const> = self._compact
	local vis_n <const> = self._vis_sig()
	if vis_n <= 0 then
		return
	end

	-- Scrim dims the live mountain-gate stage behind the modal
	batch:add(quad(vw, vh, C_SCRIM), 0, 0)

	-- Panel frame (clicks outside panel close modal)
	pui.indigo_panel(batch, r_panel.x, r_panel.y, r_panel.w, r_panel.h, true, false)

	-- Header bar (Yoga-laid-out title, count, close button, and divider)
	local r_title <const> = r.hdr_title
	local r_count <const> = r.hdr_count
	local r_close <const> = r.close_btn
	local r_div <const> = r.hdr_div
	pui.shadow_text(batch, ctx, ui_font, compact and 12 or 14, lang.t("sl.title"), r_title.x, r_title.y, r_title.w, r_title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	if r_count.w >= 40 then
		pui.shadow_text(batch, ctx, ui_font, 10, self._hdr_count, r_count.x, r_count.y, r_count.w, r_count.h, pui.SUB, pui.INK, ALIGN_LV)
	end

	local chov <const> = pt_in(mx, my, r_close)
	pui.indigo_panel(batch, r_close.x, r_close.y, r_close.w, r_close.h, false, chov)
	draw_pts(batch, r_close.x + (r_close.w - 7) // 2, r_close.y + (r_close.h - 7) // 2, CLOSE_PTS, CLOSE_N, chov and pui.GOLD_HI or pui.TXT)
	pui.divider_h(batch, r_panel.x + 8, r_panel.x + r_panel.w - 8, r_div.y)

	local depart_lbl <const> = lang.t("sl.depart")
	local del_warn <const> = lang.t("sl.del_warn")
	local del_ok_lbl <const> = lang.t("sl.del_ok")
	local del_cancel_lbl <const> = lang.t("sl.del_cancel")

	-- Row template rects (relative to row_1.y; shifted by dy for each visible row)
	local r1_base <const> = r[ROW_IDS[1]]
	local r_pt <const> = r.card_portrait
	local r_info <const> = r.card_info
	local r_cr1 <const> = r.card_r1
	local r_stats <const> = r.card_stats
	local r_time <const> = r.card_time
	local r_dep <const> = r.card_depart
	local r_trash <const> = r.card_trash
	local r_dmsg <const> = r.del_msg
	local r_dwarn <const> = r.del_warn
	local r_dwho <const> = r.del_who
	local r_dok <const> = r.del_ok
	local r_dcan <const> = r.del_cancel

	for row = 1, vis_n do
		local idx <const> = self.scroll + row
		local slot <const> = list[idx]
		local card <const> = self._cards[idx]
		local r_row <const> = r[ROW_IDS[row]]
		if slot and card and r_row then
			local dy <const> = r_row.y - r1_base.y
			local is_sel <const> = (idx == self.selected)
			local is_hov <const> = pt_in(mx, my, r_row)
			local ry_hov <const> = my - dy
			local confirming <const> = (self.confirm_id == slot.id)

			if confirming then
				batch:add(quad(r_row.w, r_row.h, C_DEL_BG), r_row.x, r_row.y)
				draw_border(batch, r_row.x, r_row.y, r_row.w, r_row.h, C_DEL_RIM)

				batch:add(matclip.rect(r_dmsg.w, r_row.h - 4), r_dmsg.x, r_row.y + 2)
				pui.shadow_text(batch, ctx, ui_font, 11, del_warn, r_dwarn.x, r_dwarn.y + dy, r_dwarn.w, r_dwarn.h, C_DEL_TXT, pui.INK, ALIGN_LV)
				local who_y <const> = r_dwho.y + dy
				pui.shadow_text(batch, ctx, ui_font, 10, card.name, r_dwho.x, who_y, math_min(r_dwho.w, card.name_w + 4), r_dwho.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				local rx <const> = r_dwho.x + card.name_w + 8
				if rx + 16 < r_dwho.x + r_dwho.w then
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, rx, who_y, r_dwho.x + r_dwho.w - rx, r_dwho.h, pui.SUB, pui.INK, ALIGN_LV)
				end
				batch:add(matclip.rect())

				pui.hex_plaque(batch, ctx, ui_font, 10, r_dok.x, r_dok.y + dy, r_dok.w, r_dok.h, del_ok_lbl, true, is_hov and pt_in(mx, ry_hov, r_dok))
				pui.hex_plaque(batch, ctx, ui_font, 10, r_dcan.x, r_dcan.y + dy, r_dcan.w, r_dcan.h, del_cancel_lbl, false, is_hov and pt_in(mx, ry_hov, r_dcan))
			else
				local bg <const> = is_sel and C_CARD_SEL or (is_hov and C_CARD_HOV or C_CARD_BG)
				local rim <const> = is_sel and C_CARD_SEL_RIM or (is_hov and pui.GOLD_DK or C_CARD_RIM)
				batch:add(quad(r_row.w, r_row.h, bg), r_row.x, r_row.y)
				draw_border(batch, r_row.x, r_row.y, r_row.w, r_row.h, rim)
				if is_sel then
					batch:add(quad(2, r_row.h - 4, pui.GOLD_HI), r_row.x + 2, r_row.y + 2)
				end

				-- Left: front-facing cached hero bust portrait
				self:_draw_portrait(batch, r_pt.x, r_pt.y + dy, r_pt.w)

				-- Right: unified indigo `下山` (`sl.depart`) hex plaque + trash icon button
				local dep_y <const> = r_dep.y + dy
				pui.hex_plaque(batch, ctx, ui_font, 10, r_dep.x, dep_y, r_dep.w, r_dep.h, depart_lbl, false, is_hov and pt_in(mx, ry_hov, r_dep))

				local trash_y <const> = r_trash.y + dy
				local thov <const> = is_hov and pt_in(mx, ry_hov, r_trash)
				batch:add(quad(r_trash.w, r_trash.h, thov and C_TRASH_HOV_BG or C_TRASH_BG), r_trash.x, trash_y)
				draw_border(batch, r_trash.x, trash_y, r_trash.w, r_trash.h, thov and C_TRASH_HOV_RIM or pui.TRIM)
				draw_pts(batch, r_trash.x + (r_trash.w - 9) // 2, trash_y + (r_trash.h - 9) // 2, TRASH_PTS, TRASH_N, thov and C_DEL_TXT or pui.SUB)

				-- Middle: fixed cross-viewport standard
				-- Row 1: character identity (Name + Role)
				-- Row 2: stats left (Dlvl + HP + Turns + desktop Meta) + timestamp fixed bottom-right
				batch:add(matclip.rect(r_info.w, r_row.h - 6), r_info.x, r_row.y + 3)

				local r1_y <const> = r_cr1.y + dy
				local r1_end <const> = r_cr1.x + r_cr1.w
				local nw <const> = math_min(card.name_w + 4, math_max(20, r_cr1.w))
				pui.shadow_text(batch, ctx, ui_font, 12, card.name, r_cr1.x, r1_y, nw, r_cr1.h, is_sel and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)

				local rx <const> = r_cr1.x + card.name_w + 8
				if rx + 16 < r1_end then
					local rw <const> = math_min(card.role_w + 4, r1_end - rx)
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, rx, r1_y + 1, rw, r_cr1.h, pui.SUB, pui.INK, ALIGN_LV)
				end

				local r2_y <const> = r_stats.y + dy
				local sx = r_stats.x
				local s_end <const> = r_stats.x + r_stats.w
				pui.shadow_text(batch, ctx, ui_font, 10, card.dlvl, sx, r2_y, math_min(card.dlvl_w + 4, r_stats.w), r_stats.h, C_STAT, pui.INK, ALIGN_LV)
				sx = sx + card.dlvl_w + 8
				if sx + card.hp_w <= s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.hp, sx, r2_y, card.hp_w + 4, r_stats.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
					sx = sx + card.hp_w + 8
				end
				if sx + card.turns_w <= s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.turns, sx, r2_y, card.turns_w + 4, r_stats.h, C_STAT, pui.INK, ALIGN_LV)
					sx = sx + card.turns_w + 10
				end
				if is_desktop and sx + 30 < s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.meta, sx, r2_y, s_end - sx, r_stats.h, pui.SUB, pui.INK, ALIGN_LV)
				end
				if card.time ~= "" and r_time.w > 0 then
					pui.shadow_text(batch, ctx, ui_font, 10, card.time, r_time.x, r_time.y + dy, r_time.w, r_time.h, C_TIME, pui.INK, ALIGN_RV)
				end
				batch:add(matclip.rect())
			end
		end
	end

	-- Scrollbar (exact Yoga rect alongside list)
	if self._has_scroll then
		local r_sb <const> = r.scrollbar
		if r_sb and r_sb.w > 0 and r_sb.h > 0 then
			batch:add(quad(r_sb.w, r_sb.h, C_SCROLL_TRACK), r_sb.x, r_sb.y)
			draw_border(batch, r_sb.x, r_sb.y, r_sb.w, r_sb.h, pui.TRIM)
			local thumb_h <const> = math_max(18, math_floor(r_sb.h * (vis_n / n)))
			local max_sc <const> = math_max(1, n - vis_n)
			local thumb_y <const> = r_sb.y + math_floor((r_sb.h - thumb_h) * (self.scroll / max_sc))
			local sb_hov <const> = pt_in(mx, my, r_sb)
			batch:add(quad(r_sb.w - 2, thumb_h - 2, sb_hov and C_SCROLL_HOV or C_SCROLL_THUMB), r_sb.x + 1, thumb_y + 1)
		end
	end
end

local savelist_mod <const> = {}

function savelist_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 36), SaveList)
	self.world = opts.world
	self._draw_ctx = opts.draw_ctx
	self.on_resume = opts.on_resume
	self.on_delete = opts.on_delete
	self.saves = {}
	self.open = false
	self.selected = 1
	self.scroll = 0
	self.confirm_id = nil
	self.hover_x = -1
	self.hover_y = -1
	self._vis_n = 1
	self._row_step = 58
	self._is_desktop = true
	self._compact = false
	self._has_scroll = false
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
	self._cards = table_create(8, 0)
	self._portrait_sheets = nil
	self._portrait_sprites = table_create(12, 0)
	self._portrait_n = 0
	self._cache_dirty = true
	self._cache_lang = nil
	self._cache_fver = -1
	self._cache_font = 0
	self._last_font = -1
	self._hdr_count = ""
	self._fmt_count = { n = 0 }
	self._fmt_n = { n = 0 }
	setup_reactive_ui(self)
	return self
end

return savelist_mod
