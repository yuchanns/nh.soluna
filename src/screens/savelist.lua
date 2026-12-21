-- Style C indigo-gold Save List modal over the live mountain-gate stage.
-- Uniform front-facing cached hero bust portraits, indigo `下山` (`sl.depart`) action plaques,
-- crimson reserved strictly for inline delete confirmation, zero steady-frame allocations.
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
local stage_mod <const> = require "world.stage"

global <const> none

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local ROLE_KEY <const> = roles_mod.ROLE_KEY
local RACE_KEY <const> = roles_mod.RACE_KEY
local ALIGN_KEY <const> = roles_mod.ALIGN_KEY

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
local C_TUT_BG        <const> = 0xd820325e
local C_TUT_RIM       <const> = 0xff7fa0dc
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

local function draw_outline(batch, x, y, w, h, col)
	batch:add(quad(w, 1, col), x, y)
	batch:add(quad(w, 1, col), x, y + h - 1)
	batch:add(quad(1, h, col), x, y)
	batch:add(quad(1, h, col), x + w - 1, y)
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

local SaveList <const> = {}
SaveList.__index = SaveList

function SaveList:_hit_clear()
	self._hit_n = 0
end

function SaveList:_hit_add(kind, x, y, w, h, arg)
	local n <const> = self._hit_n + 1
	self._hit_n = n
	local r = self._hits[n]
	if not r then
		r = table_create(0, 6)
		self._hits[n] = r
	end
	r.kind = kind
	r.x = x
	r.y = y
	r.w = w
	r.h = h
	r.arg = arg
	return r
end

function SaveList:_hit_find(lx, ly)
	if not lx or not ly then
		return nil
	end
	for i = self._hit_n, 1, -1 do
		local r <const> = self._hits[i]
		if pt_in(lx, ly, r) then
			return r
		end
	end
	return nil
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
		if ctx and ui_font and ui_font > 0 then
			c.name_w = ctx:measure_width(ui_font, 12, c.name)
			c.role_w = ctx:measure_width(ui_font, 10, c.role)
			c.dlvl_w = ctx:measure_width(ui_font, 10, c.dlvl)
			c.hp_w = ctx:measure_width(ui_font, 10, c.hp)
			c.turns_w = ctx:measure_width(ui_font, 10, c.turns)
			c.time_w = ctx:measure_width(ui_font, 10, c.time)
		else
			c.name_w, c.role_w, c.dlvl_w, c.hp_w, c.turns_w, c.time_w = 48, 36, 34, 34, 38, 60
		end
	end
	for i = n + 1, #cache do
		cache[i] = nil
	end
	if ctx and ui_font and ui_font > 0 then
		self._tut_w = ctx:measure_width(ui_font, 10, lang.t("cc.tutorial")) + 8
		self._title_w = ctx:measure_width(ui_font, 14, lang.t("sl.title"))
		self._del_ok_w = ctx:measure_width(ui_font, 10, lang.t("sl.del_ok")) + 26
		self._del_can_w = ctx:measure_width(ui_font, 10, lang.t("sl.del_cancel")) + 24
	else
		self._tut_w = 28
		self._title_w = 40
		self._del_ok_w = 70
		self._del_can_w = 50
	end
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

function SaveList:sync_saves(list)
	self.saves = list or {}
	self._cache_dirty = true
	local n <const> = #self.saves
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
	self:_hit_clear()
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

function SaveList:_execute_action(kind, arg)
	if kind == "close" or kind == "backdrop" then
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
	elseif kind == "del_cancel" then
		self.confirm_id = nil
	elseif kind == "del_ok" then
		local slot <const> = self.saves[arg]
		self.confirm_id = nil
		if slot and self.on_delete then
			self.on_delete(slot)
		end
	elseif kind == "row" then
		if arg and arg >= 1 and arg <= #self.saves then
			self.selected = arg
			if self.confirm_id and self.saves[arg].id ~= self.confirm_id then
				self.confirm_id = nil
			end
		end
	end
end

function SaveList:on_pointer_down(lx, ly)
	if not self.open then
		return
	end
	self.hover_x = lx
	self.hover_y = ly
	local h <const> = self:_hit_find(lx, ly)
	if not h then
		self:close()
		return
	end
	local k <const> = h.kind
	if k == "close" or k == "load" or k == "trash" or k == "del_ok" or k == "del_cancel" then
		self._press_kind = k
		self._press_arg = h.arg
		self._press_slot_id = (h.arg and self.saves[h.arg]) and self.saves[h.arg].id or nil
		self._drag_y0 = ly
		self._drag_moved = false
		return
	end
	if k == "row" then
		self._press_kind = "row"
		self._press_arg = h.arg
		self._press_slot_id = (h.arg and self.saves[h.arg]) and self.saves[h.arg].id or nil
		self._drag_y0 = ly
		self._drag_moved = false
		return
	end
	if k == "scroll_track" then
		local n <const> = #self.saves
		local vis <const> = math_max(1, self._vis_n)
		local max_sc <const> = math_max(0, n - vis)
		if max_sc > 0 and h.h > 0 then
			local frac <const> = math_max(0, math_min(1, (ly - h.y) / h.h))
			self.scroll = math_floor(frac * max_sc + 0.5)
			self:_clamp_scroll()
		end
		return
	end
	if k == "panel" then
		self._drag_y0 = ly
		self._drag_moved = false
	end
end

function SaveList:on_pointer_up(cancelled)
	local pkind <const> = self._press_kind
	local parg <const> = self._press_arg
	local pslot_id <const> = self._press_slot_id
	local moved <const> = self._drag_moved
	self:_clear_press()
	if not cancelled and pkind and not moved and self.open then
		local h <const> = self:_hit_find(self.hover_x, self.hover_y)
		if h and h.kind == pkind and h.arg == parg then
			if pslot_id then
				local cur <const> = parg and self.saves[parg] or nil
				if not cur or cur.id ~= pslot_id then
					return
				end
			end
			self:_execute_action(pkind, parg)
		end
	end
end

function SaveList:on_key_down(keycode, was_down)
	if not self.open then
		return
	end
	local n <const> = #self.saves
	if n == 0 then
		self:close()
		return
	end
	if keycode == input_mod.K_ESCAPE then
		if not was_down then
			if self.confirm_id then
				self.confirm_id = nil
			else
				self:close()
			end
		end
		return
	end
	if keycode == input_mod.K_UP then
		self.confirm_id = nil
		self.selected = (self.selected > 1) and (self.selected - 1) or n
		self:_ensure_selected_visible()
		return
	elseif keycode == input_mod.K_DOWN then
		self.confirm_id = nil
		self.selected = (self.selected < n) and (self.selected + 1) or 1
		self:_ensure_selected_visible()
		return
	elseif keycode == input_mod.K_PAGE_UP then
		self.confirm_id = nil
		self.selected = math_max(1, self.selected - math_max(1, self._vis_n))
		self:_ensure_selected_visible()
		return
	elseif keycode == input_mod.K_PAGE_DOWN then
		self.confirm_id = nil
		self.selected = math_min(n, self.selected + math_max(1, self._vis_n))
		self:_ensure_selected_visible()
		return
	elseif keycode == input_mod.K_HOME then
		self.confirm_id = nil
		self.selected = 1
		self:_ensure_selected_visible()
		return
	elseif keycode == input_mod.K_END then
		self.confirm_id = nil
		self.selected = n
		self:_ensure_selected_visible()
		return
	end
	if was_down then
		return
	end
	if keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		local slot <const> = self.saves[self.selected]
		if not slot then
			return
		end
		if self.confirm_id == slot.id then
			self.confirm_id = nil
			if self.on_delete then
				self.on_delete(slot)
			end
		elseif self.on_resume then
			self.confirm_id = nil
			self.on_resume(slot)
		end
	elseif keycode == input_mod.K_BACKSPACE or keycode == 261 then -- Backspace or Delete (GLFW/Sokol 261)
		local slot <const> = self.saves[self.selected]
		if slot then
			self.confirm_id = (self.confirm_id == slot.id) and nil or slot.id
		end
	end
end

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
	draw_outline(batch, x, y, size, size, C_PORTRAIT_RIM)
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

	if self._cache_dirty
		or self._cache_lang ~= lang.current()
		or self._cache_fver ~= lang.font_version()
		or self._cache_font ~= ui_font then
		self:_rebuild_cache(ui_font, ctx)
	end

	self:_hit_clear()
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local is_desktop <const> = vw >= 520
	local compact <const> = vh < 300

	-- Scrim dims the live mountain-gate stage behind the modal
	batch:add(quad(vw, vh, C_SCRIM), 0, 0)

	local pad_x <const> = is_desktop and 16 or 8
	local pad_y <const> = compact and 8 or (is_desktop and 16 or 12)
	local mw <const> = math_min(is_desktop and 476 or (vw - 12), vw - pad_x * 2)
	local hdr_h <const> = compact and 28 or 34
	local row_h <const> = compact and 44 or (is_desktop and 52 or 54)
	local row_gap <const> = compact and 5 or 6
	local list_pad <const> = is_desktop and 12 or 8
	local list_top_pad <const> = compact and 6 or 10
	local list_bot_pad <const> = compact and 8 or 10
	local step <const> = row_h + row_gap
	self._row_step = step

	local max_mh <const> = vh - pad_y * 2
	local max_body_h <const> = math_max(row_h, max_mh - hdr_h - list_top_pad - list_bot_pad)
	local max_vis <const> = math_max(1, (max_body_h + row_gap) // step)
	local vis_n <const> = math_min(n, max_vis)
	self._vis_n = vis_n
	self:_clamp_scroll()

	local body_h <const> = vis_n * row_h + (vis_n - 1) * row_gap
	local mh <const> = hdr_h + list_top_pad + body_h + list_bot_pad
	local px <const> = (vw - mw) // 2
	local py <const> = (vh - mh) // 2

	-- Register panel hit rect (clicks outside panel close modal)
	self:_hit_add("panel", px, py, mw, mh)
	pui.indigo_panel(batch, px, py, mw, mh, true, false)

	-- Header bar
	local title_txt <const> = lang.t("sl.title")
	local title_fs <const> = compact and 12 or 14
	local tx <const> = px + list_pad + 2
	pui.shadow_text(batch, ctx, ui_font, title_fs, title_txt, tx, py + 2, mw - 120, hdr_h - 4, pui.GOLD_HI, pui.INK, ALIGN_LV)

	local count_x <const> = tx + (compact and (self._title_w - 4) or self._title_w) + 10
	local close_sz <const> = compact and 16 or 18
	local close_x <const> = px + mw - list_pad - close_sz
	local close_y <const> = py + (hdr_h - close_sz) // 2
	local count_w <const> = math_max(0, close_x - count_x - 8)
	if count_w >= 40 then
		pui.shadow_text(batch, ctx, ui_font, 10, self._hdr_count, count_x, py + 2, count_w, hdr_h - 4, pui.SUB, pui.INK, ALIGN_LV)
	end

	local chit <const> = self:_hit_add("close", close_x, close_y, close_sz, close_sz)
	local chov <const> = pt_in(mx, my, chit)
	pui.indigo_panel(batch, close_x, close_y, close_sz, close_sz, false, chov)
	draw_pts(batch, close_x + (close_sz - 7) // 2, close_y + (close_sz - 7) // 2, CLOSE_PTS, CLOSE_N, chov and pui.GOLD_HI or pui.TXT)

	-- Gold header divider
	pui.divider_h(batch, px + 8, px + mw - 8, py + hdr_h)

	-- Scrollbar metrics when saves overflow visible rows
	local has_scroll <const> = n > vis_n
	local sb_w <const> = has_scroll and 6 or 0
	local sb_gap <const> = has_scroll and 6 or 0
	local list_x <const> = px + list_pad
	local list_y <const> = py + hdr_h + list_top_pad
	local card_w <const> = mw - list_pad * 2 - sb_w - sb_gap

	local depart_lbl <const> = lang.t("sl.depart")
	local tut_lbl <const> = lang.t("cc.tutorial")
	local del_warn <const> = lang.t("sl.del_warn")
	local del_ok_lbl <const> = lang.t("sl.del_ok")
	local del_cancel_lbl <const> = lang.t("sl.del_cancel")

	local portrait_sz <const> = compact and 32 or 38
	local btn_h <const> = compact and 22 or 24
	local btn_w <const> = is_desktop and 60 or 54
	local trash_sz <const> = btn_h

	for row = 0, vis_n - 1 do
		local idx <const> = self.scroll + 1 + row
		local slot <const> = list[idx]
		local card <const> = self._cards[idx]
		if slot and card then
			local cy <const> = list_y + row * step
			local rhit <const> = self:_hit_add("row", list_x, cy, card_w, row_h, idx)
			local is_sel <const> = (idx == self.selected)
			local is_hov <const> = pt_in(mx, my, rhit)
			local confirming <const> = (self.confirm_id == slot.id)

			if confirming then
				batch:add(quad(card_w, row_h, C_DEL_BG), list_x, cy)
				draw_outline(batch, list_x, cy, card_w, row_h, C_DEL_RIM)

				local ok_w <const> = math_max(is_desktop and 66 or 56, self._del_ok_w or 66)
				local can_w <const> = math_max(is_desktop and 50 or 44, self._del_can_w or 50)
				local by <const> = cy + (row_h - btn_h) // 2
				local can_x <const> = list_x + card_w - 8 - can_w
				local ok_x <const> = can_x - 6 - ok_w

				local msg_x <const> = list_x + 10
				local msg_w <const> = math_max(40, ok_x - msg_x - 8)
				local line_h <const> = (row_h - 8) // 2
				batch:add(matclip.rect(msg_w, row_h - 4), msg_x, cy + 2)
				pui.shadow_text(batch, ctx, ui_font, 11, del_warn, msg_x, cy + 4, msg_w, line_h, C_DEL_TXT, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, card.name, msg_x, cy + 4 + line_h, math_min(msg_w, card.name_w + 4), line_h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				local rx <const> = msg_x + card.name_w + 8
				if rx + 16 < msg_x + msg_w then
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, rx, cy + 4 + line_h, msg_x + msg_w - rx, line_h, pui.SUB, pui.INK, ALIGN_LV)
				end
				batch:add(matclip.rect())

				local ok_hit <const> = self:_hit_add("del_ok", ok_x, by, ok_w, btn_h, idx)
				local can_hit <const> = self:_hit_add("del_cancel", can_x, by, can_w, btn_h, idx)
				pui.hex_plaque(batch, ctx, ui_font, 10, ok_x, by, ok_w, btn_h, del_ok_lbl, true, pt_in(mx, my, ok_hit))
				pui.hex_plaque(batch, ctx, ui_font, 10, can_x, by, can_w, btn_h, del_cancel_lbl, false, pt_in(mx, my, can_hit))
			else
				local bg <const> = is_sel and C_CARD_SEL or (is_hov and C_CARD_HOV or C_CARD_BG)
				local rim <const> = is_sel and C_CARD_SEL_RIM or (is_hov and pui.GOLD_DK or C_CARD_RIM)
				batch:add(quad(card_w, row_h, bg), list_x, cy)
				draw_outline(batch, list_x, cy, card_w, row_h, rim)
				if is_sel then
					batch:add(quad(2, row_h - 4, pui.GOLD_HI), list_x + 2, cy + 2)
				end

				-- Left: front-facing cached hero bust portrait
				local ptx <const> = list_x + 7
				local pty <const> = cy + (row_h - portrait_sz) // 2
				self:_draw_portrait(batch, ptx, pty, portrait_sz)

				-- Right: unified indigo `下山` (`sl.depart`) hex plaque + trash button
				local by <const> = cy + (row_h - btn_h) // 2
				local trash_x <const> = list_x + card_w - 7 - trash_sz
				local dep_x <const> = trash_x - 5 - btn_w

				local lhit <const> = self:_hit_add("load", dep_x, by, btn_w, btn_h, idx)
				local lhov <const> = pt_in(mx, my, lhit)
				pui.hex_plaque(batch, ctx, ui_font, 10, dep_x, by, btn_w, btn_h, depart_lbl, false, lhov)

				local thit <const> = self:_hit_add("trash", trash_x, by, trash_sz, trash_sz, idx)
				local thov <const> = pt_in(mx, my, thit)
				batch:add(quad(trash_sz, trash_sz, thov and C_TRASH_HOV_BG or C_TRASH_BG), trash_x, by)
				draw_outline(batch, trash_x, by, trash_sz, trash_sz, thov and C_TRASH_HOV_RIM or pui.TRIM)
				draw_pts(batch, trash_x + (trash_sz - 9) // 2, by + (trash_sz - 9) // 2, TRASH_PTS, TRASH_N, thov and C_DEL_TXT or pui.SUB)

				-- Middle: character identity, stats, and relative timestamp
				local info_x <const> = ptx + portrait_sz + 8
				local info_w <const> = math_max(40, dep_x - info_x - 8)
				local top_y <const> = cy + (compact and 4 or 6)
				local top_h <const> = compact and 16 or 18
				local bot_y <const> = top_y + top_h + (compact and 2 or 3)
				local bot_h <const> = compact and 16 or 18

				batch:add(matclip.rect(info_w, row_h - 6), info_x, cy + 3)
				-- Row 1: Name + Role + optional Tutorial pill + right-aligned timestamp (desktop)
				local time_reserve <const> = (is_desktop and card.time ~= "") and (card.time_w + 8) or 0
				local id_limit <const> = info_x + info_w - time_reserve
				local nx <const> = info_x
				local nw <const> = math_min(card.name_w + 4, math_max(20, id_limit - nx))
				pui.shadow_text(batch, ctx, ui_font, 12, card.name, nx, top_y, nw, top_h, is_sel and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)

				local rx <const> = nx + card.name_w + 8
				if rx + 16 < id_limit then
					local rw <const> = math_min(card.role_w + 4, id_limit - rx)
					pui.shadow_text(batch, ctx, ui_font, 10, card.role, rx, top_y + 1, rw, top_h, pui.SUB, pui.INK, ALIGN_LV)
					if slot.tutorial then
						local bx <const> = rx + card.role_w + 6
						local bw <const> = self._tut_w
						if bx + bw <= id_limit then
							batch:add(quad(bw, 13, C_TUT_BG), bx, top_y + (top_h - 13) // 2)
							draw_outline(batch, bx, top_y + (top_h - 13) // 2, bw, 13, C_TUT_RIM)
							pui.shadow_text(batch, ctx, ui_font, 10, tut_lbl, bx, top_y + (top_h - 13) // 2, bw, 13, pui.GOLD_HI, pui.INK, ALIGN_CV)
						end
					end
				end

				if is_desktop and card.time ~= "" then
					pui.shadow_text(batch, ctx, ui_font, 10, card.time, info_x, top_y + 1, info_w, top_h, C_TIME, pui.INK, ALIGN_RV)
				end

				-- Row 2: Dlvl + HP + Turns + Race/Gender/Align (desktop) or Timestamp (mobile)
				local sx = info_x
				local s_end <const> = info_x + info_w
				pui.shadow_text(batch, ctx, ui_font, 10, card.dlvl, sx, bot_y, card.dlvl_w + 4, bot_h, C_STAT, pui.INK, ALIGN_LV)
				sx = sx + card.dlvl_w + 8
				if sx + card.hp_w <= s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.hp, sx, bot_y, card.hp_w + 4, bot_h, pui.GOLD_HI, pui.INK, ALIGN_LV)
					sx = sx + card.hp_w + 8
				end
				if sx + card.turns_w <= s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.turns, sx, bot_y, card.turns_w + 4, bot_h, C_STAT, pui.INK, ALIGN_LV)
					sx = sx + card.turns_w + 10
				end
				if is_desktop and sx + 30 < s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.meta, sx, bot_y, s_end - sx, bot_h, pui.SUB, pui.INK, ALIGN_LV)
				elseif not is_desktop and card.time ~= "" and sx + 24 < s_end then
					pui.shadow_text(batch, ctx, ui_font, 10, card.time, sx, bot_y, s_end - sx, bot_h, C_TIME, pui.INK, ALIGN_RV)
				end
				batch:add(matclip.rect())
			end
		end
	end

	-- Scrollbar
	if has_scroll then
		local sb_x <const> = list_x + card_w + sb_gap
		local sbhit <const> = self:_hit_add("scroll_track", sb_x - 3, list_y, sb_w + 6, body_h)
		local sbhov <const> = pt_in(mx, my, sbhit)
		batch:add(quad(sb_w, body_h, C_SCROLL_TRACK), sb_x, list_y)
		local thumb_h <const> = math_max(18, (body_h * vis_n) // n)
		local max_sc <const> = n - vis_n
		local thumb_y <const> = list_y + ((body_h - thumb_h) * self.scroll) // max_sc
		batch:add(quad(sb_w, thumb_h, sbhov and C_SCROLL_HOV or C_SCROLL_THUMB), sb_x, thumb_y)
	end
end

local savelist_mod <const> = {}

function savelist_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 28), SaveList)
	self.world = opts.world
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
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
	self._hits = table_create(32, 0)
	self._hit_n = 0
	self._cards = table_create(8, 0)
	self._portrait_sheets = nil
	self._portrait_sprites = table_create(12, 0)
	self._portrait_n = 0
	self._cache_dirty = true
	self._cache_lang = nil
	self._cache_fver = -1
	self._cache_font = 0
	self._hdr_count = ""
	self._tut_w = 28
	self._title_w = 40
	self._del_ok_w = 70
	self._del_can_w = 50
	self._fmt_count = { n = 0 }
	self._fmt_n = { n = 0 }
	return self
end

return savelist_mod
