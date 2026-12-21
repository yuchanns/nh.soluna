-- Save List modal overlay (Style C: indigo-gold pixel-art ornate frame over live mountain-gate stage).
-- Enforces uniform front-facing portraits (dir = 1), unified indigo Resume plaques across all rows,
-- crimson reserved strictly for inline delete confirmation, and zero steady-frame allocations.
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
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"

global <const> none

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local C_DIM          <const> = 0xb4070b16
local C_CARD_BG      <const> = 0xe8131a36
local C_CARD_SEL     <const> = 0xf41e2854
local C_CARD_RIM     <const> = 0xf03d4d7c
local C_CARD_DEL_BG  <const> = 0xf42c141c
local C_CARD_DEL_RIM <const> = 0xffe04850
local C_PORT_BG      <const> = 0xff0d1328
local C_PORT_PLINTH  <const> = 0xff283458
local C_PORT_PLINTH_HI <const> = 0xff465684
local C_HEART        <const> = 0xffe44854
local C_HEART_HI     <const> = 0xffff9ca4
local C_TUT_BG       <const> = 0xff163a48
local C_TUT_RIM      <const> = 0xff4cc4d4
local C_TUT_TXT      <const> = 0xffaef4ff
local C_DEL_TXT      <const> = 0xffff9898
local C_TRASH        <const> = 0xff7e8cb8
local C_TRASH_HOV    <const> = 0xffff6c74
local C_SCROLL_TRK   <const> = 0xd00a0e1e
local C_SCROLL_RIM   <const> = 0xf03d4d7c

local ROLE_KEY <const> = {
	Arc = "cc.role.Arc", Bar = "cc.role.Bar", Cav = "cc.role.Cav",
	Hea = "cc.role.Hea", Kni = "cc.role.Kni", Mon = "cc.role.Mon",
	Pri = "cc.role.Pri", Rog = "cc.role.Rog", Ran = "cc.role.Ran",
	Sam = "cc.role.Sam", Tou = "cc.role.Tou", Val = "cc.role.Val",
	Wiz = "cc.role.Wiz",
}
local RACE_KEY <const> = {
	Hum = "cc.race.Hum", Elf = "cc.race.Elf", Dwa = "cc.race.Dwa",
	Gno = "cc.race.Gno", Orc = "cc.race.Orc",
}
local ALIGN_KEY <const> = {
	Law = "cc.align.Law", Neu = "cc.align.Neu", Cha = "cc.align.Cha",
}

local HEART_PTS <const> = {
	1, 0, 2, 0, 4, 0, 5, 0,
	0, 1, 1, 1, 2, 1, 3, 1, 4, 1, 5, 1, 6, 1,
	0, 2, 1, 2, 2, 2, 3, 2, 4, 2, 5, 2, 6, 2,
	1, 3, 2, 3, 3, 3, 4, 3, 5, 3,
	2, 4, 3, 4, 4, 4,
	3, 5,
}
local HEART_N <const> = #HEART_PTS

local TRASH_PTS <const> = {
	2, 0, 3, 0, 4, 0, 5, 0,
	0, 1, 1, 1, 2, 1, 3, 1, 4, 1, 5, 1, 6, 1, 7, 1,
	1, 2, 6, 2,
	1, 3, 3, 3, 4, 3, 6, 3,
	1, 4, 3, 4, 4, 4, 6, 4,
	1, 5, 3, 5, 4, 5, 6, 5,
	1, 6, 3, 6, 4, 6, 6, 6,
	1, 7, 2, 7, 3, 7, 4, 7, 5, 7, 6, 7,
}
local TRASH_N <const> = #TRASH_PTS

local CLOSE_PTS <const> = {
	0, 0, 1, 0, 5, 0, 6, 0,
	1, 1, 2, 1, 4, 1, 5, 1,
	2, 2, 3, 2, 4, 2,
	3, 3,
	2, 4, 3, 4, 4, 4,
	1, 5, 2, 5, 4, 5, 5, 5,
	0, 6, 1, 6, 5, 6, 6, 6,
}
local CLOSE_N <const> = #CLOSE_PTS

local function rect_fill(batch, x, y, w, h, col)
	if w > 0 and h > 0 then
		batch:add(quad(w, h, col), x, y)
	end
end

local function rect_outline(batch, x, y, w, h, col)
	if w <= 0 or h <= 0 then return end
	batch:add(quad(w, 1, col), x, y)
	batch:add(quad(w, 1, col), x, y + h - 1)
	batch:add(quad(1, h, col), x, y)
	batch:add(quad(1, h, col), x + w - 1, y)
end

local function draw_pts(batch, x, y, pts, n, col)
	for i = 1, n, 2 do
		batch:add(quad(1, 1, col), x + pts[i], y + pts[i + 1])
	end
end

local function draw_stairs_icon(batch, x, y)
	-- Crisp 7x6 golden descending dungeon stairs
	rect_fill(batch, x, y, 3, 2, pui.GOLD_HI)
	rect_fill(batch, x + 2, y + 2, 3, 2, pui.GOLD)
	rect_fill(batch, x + 4, y + 4, 3, 2, pui.GOLD_DK)
	rect_fill(batch, x, y + 2, 2, 4, pui.GOLD_DK)
	rect_fill(batch, x + 2, y + 4, 2, 2, pui.GOLD_DK)
end

local function draw_heart_icon(batch, x, y)
	draw_pts(batch, x, y, HEART_PTS, HEART_N, C_HEART)
	batch:add(quad(1, 1, C_HEART_HI), x + 1, y + 1)
end

local function draw_diamond_cursor(batch, cx, cy)
	for dy = -3, 3 do
		local sp <const> = 3 - (dy < 0 and -dy or dy)
		batch:add(quad(sp * 2 + 3, 1, pui.INK), cx - sp - 1, cy + dy)
		batch:add(quad(sp * 2 + 1, 1, (dy <= 0) and pui.GOLD_HI or pui.GOLD), cx - sp, cy + dy)
	end
end

local function draw_corner_ticks(batch, x, y, w, h, col)
	batch:add(quad(3, 1, col), x + 2, y + 2)
	batch:add(quad(1, 3, col), x + 2, y + 2)
	batch:add(quad(3, 1, col), x + w - 5, y + 2)
	batch:add(quad(1, 3, col), x + w - 3, y + 2)
	batch:add(quad(3, 1, col), x + 2, y + h - 3)
	batch:add(quad(1, 3, col), x + 2, y + h - 5)
	batch:add(quad(3, 1, col), x + w - 5, y + h - 3)
	batch:add(quad(1, 3, col), x + w - 3, y + h - 5)
end

local function draw_portrait(batch, world, x, y, size, selected, deleting)
	rect_fill(batch, x - 1, y - 1, size + 2, size + 2, pui.INK)
	rect_fill(batch, x, y, size, size, C_PORT_BG)
	local rim <const> = deleting and C_CARD_DEL_RIM or (selected and pui.GOLD_HI or pui.TRIM)
	rect_outline(batch, x, y, size, size, rim)
	-- Recessed stone plinth inside the portrait frame
	local ph <const> = 7
	local py_plinth <const> = y + size - 1 - ph
	rect_fill(batch, x + 1, py_plinth, size - 2, ph, C_PORT_PLINTH)
	batch:add(quad(size - 2, 1, C_PORT_PLINTH_HI), x + 1, py_plinth)

	-- Uniform front-facing (dir = 1) 1:1 pixel hero bust portrait, clipped cleanly.
	local sheets <const> = world and world._sheets
	if sheets and sheets.base and sheets.base.idle then
		local dir <const> = 1
		local sx <const> = x + (size // 2)
		local sy <const> = y + size + 17
		batch:add(matclip.rect(size - 2, size - 2), x + 1, y + 1)
		local back <const> = sheets.back and sheets.back.idle
		if back then
			for i = 1, #back do
				local d <const> = back[i] and back[i][dir]
				if d and d[1] and d[1][1] then
					batch:add(d[1][1], sx, sy)
				end
			end
		end
		local base_d <const> = sheets.base.idle[dir]
		if base_d and base_d[1] and base_d[1][1] then
			batch:add(base_d[1][1], sx, sy)
		end
		local front <const> = sheets.front and sheets.front.idle
		if front then
			for i = 1, #front do
				local d <const> = front[i] and front[i][dir]
				if d and d[1] and d[1][1] then
					batch:add(d[1][1], sx, sy)
				end
			end
		end
		batch:add(matclip.rect())
	end
end

local function format_timestamp(saved_at, today_yday, today_year, yest_yday, yest_year)
	if not saved_at or saved_at <= 0 then
		return ""
	end
	local t <const> = os_date("*t", saved_at)
	if not t then
		return ""
	end
	local hm <const> = string_format("%02d:%02d", t.hour, t.min)
	if t.year == today_year and t.yday == today_yday then
		return lang.t("sl.today") .. " " .. hm
	end
	if t.year == yest_year and t.yday == yest_yday then
		return lang.t("sl.yesterday") .. " " .. hm
	end
	return string_format("%02d-%02d %s", t.month, t.day, hm)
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
		c.name = s.name or "Player"
		c.role = lang.t(ROLE_KEY[s.role] or "cc.role.Wiz")
		fmt_n.n = s.dlvl or 1
		c.dlvl = lang.t("sl.dlvl", fmt_n)
		c.hp = string_format("%d/%d", s.hp or 1, s.hpmax or 1)
		fmt_n.n = s.turns or 0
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
	else
		self._tut_w = 28
		self._title_w = 40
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
	-- Keep keyboard selection strictly inside the visible window.
	if self.selected < first_vis then
		self.selected = first_vis
	elseif self.selected > last_vis then
		self.selected = last_vis
	end
	-- Cancel inline delete confirmation if its row scrolled out of view.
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

function SaveList:_scroll_by(step)
	local prev <const> = self.scroll
	self.scroll = prev + step
	self:_clamp_scroll()
	if self.scroll ~= prev then
		self._press_kind = nil
		self._press_arg = nil
		self._press_slot_id = nil
		self:_hit_clear()
	end
end

function SaveList:_ensure_selected_visible()
	local vis <const> = math_max(1, self._vis_n)
	local prev <const> = self.scroll
	if self.selected < self.scroll + 1 then
		self.scroll = self.selected - 1
	elseif self.selected > self.scroll + vis then
		self.scroll = self.selected - vis
	end
	self:_clamp_scroll()
	if self.scroll ~= prev then
		self:_hit_clear()
	end
end

function SaveList:sync_saves(list)
	self.saves = list or {}
	self._cache_dirty = true
	self:_clear_press()
	self:_hit_clear()
	if #self.saves == 0 then
		self.open = false
		self.confirm_id = nil
		self.selected = 1
		self.scroll = 0
		return
	end
	if self.confirm_id then
		local found = false
		for i = 1, #self.saves do
			if self.saves[i].id == self.confirm_id then
				found = true
				break
			end
		end
		if not found then
			self.confirm_id = nil
		end
	end
	self:_clamp_scroll()
end

function SaveList:open_modal(list)
	if list then
		self:sync_saves(list)
	end
	if #self.saves == 0 then
		return false
	end
	self.open = true
	self.selected = 1
	self.scroll = 0
	self.confirm_id = nil
	self._cache_dirty = true
	self:_clear_press()
	self:_hit_clear()
	return true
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
	if self._drag_y0 and ly then
		local dy <const> = ly - self._drag_y0
		if math_abs(dy) >= 24 then
			self._drag_y0 = ly
			self._drag_moved = true
			self._press_kind = nil
			self._press_arg = nil
			self._press_slot_id = nil
			self:_scroll_by(dy > 0 and -1 or 1)
		end
	end
end

function SaveList:on_mouse_scroll(dy)
	if not self.open or not dy or dy == 0 then
		return
	end
	self:_scroll_by(dy > 0 and -1 or 1)
end

function SaveList:on_pointer_down(lx, ly)
	if not self.open then
		return
	end
	self.hover_x = lx
	self.hover_y = ly
	self:_clear_press()
	self._drag_y0 = ly

	local h <const> = self:_hit_find(lx, ly)
	if not h then
		-- Click outside modal panel closes Save List
		if lx < self._mx or lx >= self._mx + self._mw or ly < self._my or ly >= self._my + self._mh then
			self:close()
		end
		return
	end

	local kind <const> = h.kind
	if kind == "scroll_up" then
		self:_scroll_by(-1)
	elseif kind == "scroll_down" then
		self:_scroll_by(1)
	else
		-- Defer card/button activation until release on the same target & slot ID so
		-- touch/mouse drags scroll cleanly and focus loss never triggers destructive actions.
		local slot <const> = h.arg and self.saves[h.arg] or nil
		if kind == "load" and slot then
			self.selected = h.arg
			self.confirm_id = nil
		end
		self._press_kind = kind
		self._press_arg = h.arg
		self._press_slot_id = slot and slot.id or nil
	end
end

function SaveList:on_pointer_up(cancelled)
	local pkind <const> = self._press_kind
	local parg <const> = self._press_arg
	local pslot_id <const> = self._press_slot_id
	local moved <const> = self._drag_moved
	self:_clear_press()
	if cancelled or moved or not self.open or not pkind then
		return
	end
	local h <const> = self:_hit_find(self.hover_x, self.hover_y)
	if not h or h.kind ~= pkind or h.arg ~= parg then
		return
	end
	if pkind == "close" then
		self:close()
		return
	end
	local slot <const> = parg and self.saves[parg] or nil
	if not slot or slot.id ~= pslot_id then
		return
	end
	if pkind == "trash" then
		self.selected = parg
		self.confirm_id = slot.id
	elseif pkind == "del_ok" then
		self.confirm_id = nil
		self:_hit_clear()
		if self.on_delete then
			self.on_delete(slot)
		end
	elseif pkind == "del_cancel" then
		self.confirm_id = nil
	elseif pkind == "load" then
		self.selected = parg
		self.confirm_id = nil
		self:_hit_clear()
		if self.on_resume then
			self.on_resume(slot)
		end
	end
end

function SaveList:on_key_down(keycode, was_down)
	if not self.open then
		return false
	end
	local n <const> = #self.saves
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
	if n == 0 then
		return true
	end
	if keycode == input_mod.K_UP then
		self.confirm_id = nil
		self.selected = (self.selected > 1) and (self.selected - 1) or n
		self:_ensure_selected_visible()
		return true
	elseif keycode == input_mod.K_DOWN then
		self.confirm_id = nil
		self.selected = (self.selected < n) and (self.selected + 1) or 1
		self:_ensure_selected_visible()
		return true
	elseif keycode == input_mod.K_PAGE_UP then
		self.confirm_id = nil
		self.selected = math_max(1, self.selected - math_max(1, self._vis_n))
		self:_ensure_selected_visible()
		return true
	elseif keycode == input_mod.K_PAGE_DOWN then
		self.confirm_id = nil
		self.selected = math_min(n, self.selected + math_max(1, self._vis_n))
		self:_ensure_selected_visible()
		return true
	elseif keycode == input_mod.K_HOME then
		self.confirm_id = nil
		self.selected = 1
		self:_ensure_selected_visible()
		return true
	elseif keycode == input_mod.K_END then
		self.confirm_id = nil
		self.selected = n
		self:_ensure_selected_visible()
		return true
	end
	if was_down then
		return true
	end
	if keycode == input_mod.K_DELETE or keycode == input_mod.K_BACKSPACE then
		self:_clamp_scroll()
		local slot <const> = self.saves[self.selected]
		if slot and self.selected >= self.scroll + 1 and self.selected <= self.scroll + self._vis_n then
			self.confirm_id = slot.id
		end
		return true
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		self:_clamp_scroll()
		local slot <const> = self.saves[self.selected]
		if slot and self.selected >= self.scroll + 1 and self.selected <= self.scroll + self._vis_n then
			if self.confirm_id == slot.id then
				self.confirm_id = nil
				self:_hit_clear()
				if self.on_delete then
					self.on_delete(slot)
				end
			else
				self.confirm_id = nil
				self:_hit_clear()
				if self.on_resume then
					self.on_resume(slot)
				end
			end
		end
		return true
	end
	return true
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

	-- Refresh localized/measured card cache strictly on modal open, data, lang, or font change.
	if self._cache_dirty
		or self._cache_lang ~= lang.current()
		or self._cache_fver ~= lang.font_version()
		or self._cache_font ~= ui_font then
		self:_rebuild_cache(ui_font, ctx)
	end

	self:_hit_clear()

	local desktop <const> = (vw >= 480)
	local short_v <const> = (vh < 260)
	local mw <const> = desktop and math_min(468, vw - 24) or math_min(352, vw - 12)
	local card_h <const> = short_v and 46 or 54
	local card_gap <const> = desktop and 6 or 5
	local hdr_h <const> = short_v and 24 or 28
	local pad_x <const> = desktop and 12 or 8
	local pad_y <const> = short_v and 6 or 9

	local max_mh <const> = vh - (short_v and 12 or 28)
	local list_budget <const> = math_max(card_h, max_mh - hdr_h - pad_y * 2)
	local max_vis <const> = math_max(1, (list_budget + card_gap) // (card_h + card_gap))
	local vis_n <const> = math_min(max_vis, n)
	self._vis_n = vis_n
	self:_clamp_scroll()

	local list_h <const> = vis_n * card_h + (vis_n - 1) * card_gap
	local mh <const> = hdr_h + pad_y * 2 + list_h
	local mx <const> = (vw - mw) // 2
	local my <const> = (vh - mh) // 2
	self._mx, self._my, self._mw, self._mh = mx, my, mw, mh

	local hx <const>, hy <const> = self.hover_x, self.hover_y

	-- 1. Full-viewport dark dimming backdrop over live mountain-gate stage
	rect_fill(batch, 0, 0, vw, vh, C_DIM)

	-- 2. Ornate indigo-gold outer frame
	pui.indigo_panel(batch, mx, my, mw, mh, true, false)

	-- 3. Header: title + save count + crisp pixel close button + golden diamond divider
	local title_x <const> = mx + pad_x + 2
	local title_txt <const> = lang.t("sl.title")
	pui.shadow_text(batch, ctx, ui_font, 14, title_txt, title_x, my + 2, mw - 96, hdr_h - 4, pui.GOLD_HI, pui.INK, ALIGN_LV)
	local cnt_x <const> = title_x + self._title_w + 8
	if cnt_x < mx + mw - 40 then
		pui.shadow_text(batch, ctx, ui_font, 10, self._hdr_count, cnt_x, my + 3, mx + mw - 32 - cnt_x, hdr_h - 4, pui.SUB, pui.INK, ALIGN_LV)
	end

	local cbs <const> = 16
	local cbx <const> = mx + mw - pad_x - cbs
	local cby <const> = my + (hdr_h - cbs) // 2
	local c_hit <const> = self:_hit_add("close", cbx - 2, cby - 2, cbs + 4, cbs + 4)
	local c_hov <const> = pt_in(hx, hy, c_hit)
	pui.indigo_panel(batch, cbx, cby, cbs, cbs, false, c_hov)
	draw_pts(batch, cbx + 4, cby + 4, CLOSE_PTS, CLOSE_N, c_hov and pui.GOLD_HI or pui.TXT)

	pui.divider_h(batch, mx + 8, mx + mw - 8, my + hdr_h)

	-- 4. Save cards
	local has_scroll <const> = (n > vis_n)
	local sb_w <const> = has_scroll and 8 or 0
	local card_x <const> = mx + pad_x
	local card_w <const> = mw - pad_x * 2 - (has_scroll and (sb_w + 4) or 0)
	local list_y <const> = my + hdr_h + pad_y
	local resume_lbl <const> = lang.t("cc.resume")
	local tut_lbl <const> = lang.t("cc.tutorial")
	local del_warn <const> = lang.t("sl.del_warn")
	local del_ok <const> = lang.t("sl.del_ok")
	local del_cancel <const> = lang.t("sl.del_cancel")
	local show_meta <const> = (card_w >= 370)

	for row = 1, vis_n do
		local idx <const> = self.scroll + row
		local slot <const> = list[idx]
		local card <const> = self._cards[idx]
		if slot and card then
			local ry <const> = list_y + (row - 1) * (card_h + card_gap)
			local is_del <const> = (self.confirm_id == slot.id)
			local is_kb <const> = (idx == self.selected)
			local row_hov <const> = (hx ~= nil and hy ~= nil and hx >= card_x and hx < card_x + card_w and hy >= ry and hy < ry + card_h)
			local is_sel <const> = is_kb or row_hov

			-- Outer ink shadow + card fill + rim
			rect_fill(batch, card_x - 1, ry - 1, card_w + 2, card_h + 2, pui.INK)
			local bg <const> = is_del and C_CARD_DEL_BG or (is_sel and C_CARD_SEL or C_CARD_BG)
			local rim <const> = is_del and C_CARD_DEL_RIM or (is_sel and pui.GOLD_HI or C_CARD_RIM)
			rect_fill(batch, card_x, ry, card_w, card_h, bg)
			rect_outline(batch, card_x, ry, card_w, card_h, rim)
			if is_del then
				draw_corner_ticks(batch, card_x, ry, card_w, card_h, C_CARD_DEL_RIM)
			elseif is_sel then
				draw_corner_ticks(batch, card_x, ry, card_w, card_h, pui.GOLD)
				if is_kb then
					draw_diamond_cursor(batch, card_x - 2, ry + (card_h // 2))
				end
			end

			-- Uniform front-facing 1:1 pixel hero bust portrait on stone plinth
			local psize <const> = card_h - 12
			local px <const> = card_x + 7
			local py <const> = ry + 6
			draw_portrait(batch, self.world, px, py, psize, is_sel, is_del)

			local tx <const> = px + psize + 8

			if is_del then
				-- Inline delete confirmation: crimson Confirm Delete + indigo Cancel
				local btn_h <const> = 20
				local btn_y <const> = ry + (card_h - btn_h) // 2
				local cancel_w <const> = show_meta and 52 or 46
				local ok_w <const> = show_meta and 60 or 54
				local cancel_x <const> = card_x + card_w - 8 - cancel_w
				local ok_x <const> = cancel_x - 6 - ok_w

				local info_w <const> = math_max(20, ok_x - tx - 6)
				batch:add(matclip.rect(info_w, card_h - 8), tx, ry + 4)
				pui.shadow_text(batch, ctx, ui_font, 12, card.name, tx, ry + 7, card.name_w + 4, 16, pui.TXT, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, card.role, tx + card.name_w + 6, ry + 9, card.role_w + 4, 14, pui.GOLD, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 10, del_warn, tx, ry + card_h - 21, info_w, 14, C_DEL_TXT, pui.INK, ALIGN_LV)
				batch:add(matclip.rect())

				local ok_hit <const> = self:_hit_add("del_ok", ok_x, btn_y, ok_w, btn_h, idx)
				local ca_hit <const> = self:_hit_add("del_cancel", cancel_x, btn_y, cancel_w, btn_h, idx)
				pui.hex_plaque(batch, ctx, ui_font, 10, ok_x, btn_y, ok_w, btn_h, del_ok, true, pt_in(hx, hy, ok_hit))
				pui.hex_plaque(batch, ctx, ui_font, 10, cancel_x, btn_y, cancel_w, btn_h, del_cancel, false, pt_in(hx, hy, ca_hit))
			else
				-- Normal save card: clicking body or Resume plaque loads slot; trash opens inline confirm
				local btn_w <const> = show_meta and 60 or 52
				local btn_h <const> = 20
				local btn_x <const> = card_x + card_w - 8 - btn_w
				local btn_y <const> = ry + card_h - 6 - btn_h

				local tr_x <const> = card_x + card_w - 17
				local tr_y <const> = ry + 7
				local time_w <const> = card.time_w + 2
				local time_x <const> = tr_x - 6 - time_w

				-- Register full card hit first, then trash hit on top so trash takes priority cleanly
				self:_hit_add("load", card_x, ry, card_w, card_h, idx)
				local tr_hit <const> = self:_hit_add("trash", tr_x - 5, ry + 2, 18, 18, idx)
				local tr_hov <const> = pt_in(hx, hy, tr_hit)
				local btn_hov <const> = (hx ~= nil and hy ~= nil and hx >= btn_x and hx < btn_x + btn_w and hy >= btn_y and hy < btn_y + btn_h)

				-- Top row (clipped strictly before timestamp): Name + Role + optional Tutorial pill
				local top_max_w <const> = math_max(20, time_x - tx - 4)
				local top_y <const> = ry + 6
				batch:add(matclip.rect(top_max_w, 18), tx, top_y)
				pui.shadow_text(batch, ctx, ui_font, 12, card.name, tx, top_y, card.name_w + 4, 16, is_sel and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)
				local rx_role <const> = tx + card.name_w + 6
				pui.shadow_text(batch, ctx, ui_font, 10, card.role, rx_role, top_y + 2, card.role_w + 4, 14, pui.GOLD, pui.INK, ALIGN_LV)
				if slot.tutorial then
					local bx <const> = rx_role + card.role_w + 5
					local bw <const> = self._tut_w
					if bx + bw <= tx + top_max_w then
						rect_fill(batch, bx, top_y + 2, bw, 12, C_TUT_BG)
						rect_outline(batch, bx, top_y + 2, bw, 12, C_TUT_RIM)
						pui.shadow_text(batch, ctx, ui_font, 10, tut_lbl, bx, top_y + 1, bw, 13, C_TUT_TXT, pui.INK, ALIGN_CV)
					end
				end
				batch:add(matclip.rect())

				-- Top-right timestamp + pixel trash icon
				pui.shadow_text(batch, ctx, ui_font, 10, card.time, time_x, top_y + 1, time_w, 14, pui.SUB, pui.INK, ALIGN_RV)
				draw_pts(batch, tr_x, tr_y, TRASH_PTS, TRASH_N, tr_hov and C_TRASH_HOV or C_TRASH)

				-- Bottom row (clipped strictly before Resume plaque): Stairs+Dlvl, Heart+HP, Turns, Desktop Meta
				local bot_max_w <const> = math_max(20, btn_x - tx - 6)
				local bot_y <const> = ry + card_h - 20
				batch:add(matclip.rect(bot_max_w, 16), tx, bot_y)
				local cx = tx
				draw_stairs_icon(batch, cx, bot_y + 4)
				cx = cx + 9
				pui.shadow_text(batch, ctx, ui_font, 10, card.dlvl, cx, bot_y, card.dlvl_w + 4, 14, pui.GOLD_HI, pui.INK, ALIGN_LV)
				cx = cx + card.dlvl_w + 7
				draw_heart_icon(batch, cx, bot_y + 4)
				cx = cx + 9
				pui.shadow_text(batch, ctx, ui_font, 10, card.hp, cx, bot_y, card.hp_w + 4, 14, pui.TXT, pui.INK, ALIGN_LV)
				cx = cx + card.hp_w + 7
				pui.shadow_text(batch, ctx, ui_font, 10, card.turns, cx, bot_y, card.turns_w + 4, 14, pui.SUB, pui.INK, ALIGN_LV)
				if show_meta then
					cx = cx + card.turns_w + 8
					if cx < tx + bot_max_w - 16 then
						pui.shadow_text(batch, ctx, ui_font, 10, card.meta, cx, bot_y, (tx + bot_max_w) - cx, 14, pui.SUB, pui.INK, ALIGN_LV)
					end
				end
				batch:add(matclip.rect())

				-- Unified indigo Resume hex plaque on ALL rows (gold rim highlight on select/hover)
				pui.hex_plaque(batch, ctx, ui_font, 10, btn_x, btn_y, btn_w, btn_h, resume_lbl, false, btn_hov or is_sel)
			end
		end
	end

	-- 5. Scrollbar (when #saves > visible rows)
	if has_scroll then
		local sbx <const> = mx + mw - pad_x - sb_w
		local sby <const> = list_y
		local sbh <const> = list_h
		rect_fill(batch, sbx, sby, sb_w, sbh, C_SCROLL_TRK)
		rect_outline(batch, sbx, sby, sb_w, sbh, C_SCROLL_RIM)
		local inner_h <const> = math_max(8, sbh - 4)
		local thumb_h <const> = math_max(14, math_floor(inner_h * (vis_n / n)))
		local max_sc <const> = math_max(1, n - vis_n)
		local thumb_y <const> = sby + 2 + math_floor((inner_h - thumb_h) * (self.scroll / max_sc))
		rect_fill(batch, sbx + 2, thumb_y, sb_w - 4, thumb_h, pui.GOLD)
		batch:add(quad(sb_w - 4, 1, pui.GOLD_HI), sbx + 2, thumb_y)
		-- Click upper/lower scrollbar half to page up/down
		local mid_y <const> = sby + (sbh // 2)
		self:_hit_add("scroll_up", sbx - 2, sby, sb_w + 4, mid_y - sby)
		self:_hit_add("scroll_down", sbx - 2, mid_y, sb_w + 4, sby + sbh - mid_y)
	end
end

local savelist_mod <const> = {}

function savelist_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 28), SaveList)
	self.world = opts.world
	self.on_resume = opts.on_resume
	self.on_delete = opts.on_delete
	self.open = false
	self.saves = {}
	self.selected = 1
	self.scroll = 0
	self.confirm_id = nil
	self.hover_x = -1
	self.hover_y = -1
	self._vis_n = 4
	self._mx, self._my, self._mw, self._mh = 0, 0, 0, 0
	self._drag_y0 = nil
	self._drag_moved = false
	self._press_kind = nil
	self._press_arg = nil
	self._press_slot_id = nil
	self._hits = table_create(32, 0)
	self._hit_n = 0
	self._cards = table_create(8, 0)
	self._cache_dirty = true
	self._cache_lang = nil
	self._cache_fver = -1
	self._cache_font = 0
	self._hdr_count = ""
	self._tut_w = 28
	self._title_w = 40
	self._fmt_count = { n = 0 }
	self._fmt_n = { n = 0 }
	return self
end

return savelist_mod
