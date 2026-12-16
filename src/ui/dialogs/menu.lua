-- NetHack menu dialog (PICK_NONE / PICK_ONE / PICK_ANY).
-- Self-contained owner of layout spec, menu prefix cache, wrapped row heights, selection
-- state, scroll, keyboard/char/mouse/touch rules, and non-overlapping footer buttons.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local palette <const> = require "nh.palette"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local PICK_NONE <const> = palette.PICK_NONE
local PICK_ONE <const> = palette.PICK_ONE
local PICK_ANY <const> = palette.PICK_ANY
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local pt_in <const> = draw_mod.pt_in

local SPEC <const> = {
	max_w = 720,
	max_h = 560,
	row_h = 26,
	compact_row_h = 22,
	extra_top = 0,
	hint_key = "hud.hint.modal_menu",
}

local MenuDialog <const> = {}
MenuDialog.__index = MenuDialog
MenuDialog.SPEC = SPEC

function MenuDialog:_prefix(ch, selected)
	local tbl <const> = selected and self._pfx_sel or self._pfx_def
	local s = tbl[ch]
	if not s then
		s = selected and (ch .. " + ") or (ch .. " - ")
		tbl[ch] = s
	end
	return s
end

function MenuDialog:_item_height(ctx, mono_font, fs, m, item, list_w)
	local has_pfx <const> = item.selectable and item.ch and item.ch ~= ""
	local text_w <const> = list_w - (has_pfx and 50 or 14)
	local h <const> = ctx:measure_height(mono_font, fs, item.text or "", text_w, 120)
	return math_max(m.row_h, h + 4)
end

-- Computes exact variable-height page fit for current scroll & max_scroll (shared by scroll & draw).
function MenuDialog:_measure_page(m, ctx, items)
	local total <const> = items and #items or 0
	if total == 0 then
		self._page_count = 0
		self._max_scroll = 0
		return 0, 0
	end
	local mono_font <const> = lang.mono_font_id()
	local fs <const> = m.compact and 12 or 14
	local list_w <const> = m.w - 20
	local body_h <const> = m.body_h

	-- Compute max_scroll: earliest index from the tail whose items fit inside body_h
	local tail_h = 0
	local tail_start = total
	for i = total, 1, -1 do
		local rh <const> = self:_item_height(ctx, mono_font, fs, m, items[i], list_w)
		if tail_h > 0 and tail_h + rh > body_h then
			break
		end
		tail_h = tail_h + rh
		tail_start = i
	end
	local max_scroll <const> = math_max(0, tail_start - 1)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end

	local row_hs <const> = self._row_hs
	local used = 0
	local count = 0
	for i = self.scroll + 1, total do
		local rh <const> = self:_item_height(ctx, mono_font, fs, m, items[i], list_w)
		if count > 0 and used + rh > body_h then
			break
		end
		count = count + 1
		row_hs[count] = rh
		used = used + rh
	end
	self._page_count = count
	self._max_scroll = max_scroll
	return count, max_scroll
end

function MenuDialog:sync(prompt, _session, m, ctx, changed)
	local items <const> = prompt.items
	local total <const> = items and #items or 0
	if changed then
		self.scroll = 0
		self.selected = {}
		local cnt = 0
		if items then
			local sel <const> = self.selected
			for i = 1, total do
				local item <const> = items[i]
				if item.selected then
					sel[item.index] = true
					cnt = cnt + 1
				end
			end
		end
		self.selected_count = cnt
	end
	self:_measure_page(m, ctx, items)
end

function MenuDialog:on_resize(m, ctx, prompt)
	self:_measure_page(m, ctx, prompt.items)
end

function MenuDialog:on_scroll(delta, m, ctx, prompt)
	self.scroll = self.scroll + delta
	self:_measure_page(m, ctx, prompt.items)
end

function MenuDialog:_first_selected(items)
	if not items then return nil end
	local sel <const> = self.selected
	for i = 1, #items do
		local item <const> = items[i]
		if item.selectable and sel[item.index] then
			return item.index
		end
	end
	return nil
end

function MenuDialog:_toggle_item(id)
	local sel <const> = self.selected
	if sel[id] then
		sel[id] = nil
		self.selected_count = math_max(0, self.selected_count - 1)
	else
		sel[id] = true
		self.selected_count = self.selected_count + 1
	end
end

function MenuDialog:_choose(id, selectable, prompt, session)
	if not selectable then
		return
	end
	local how <const> = prompt.how
	if how == PICK_ONE then
		session:send_menu({ id })
	elseif how == PICK_ANY then
		self:_toggle_item(id)
	elseif how == PICK_NONE then
		session:send_menu(nil)
	end
end

function MenuDialog:_confirm(prompt, session)
	local how <const> = prompt.how
	if how == PICK_ANY then
		local items <const> = prompt.items
		local chosen <const> = table_create(self.selected_count, 0)
		if items then
			local sel <const> = self.selected
			for i = 1, #items do
				local item <const> = items[i]
				if sel[item.index] then
					chosen[#chosen + 1] = item.index
				end
			end
		end
		session:send_menu(chosen)
	elseif how == PICK_ONE then
		local sel <const> = self:_first_selected(prompt.items)
		if sel then
			session:send_menu({ sel })
		end
	elseif how == PICK_NONE then
		session:send_menu(nil)
	end
end

function MenuDialog:on_action(id, m, ctx, prompt, session)
	local step <const> = math_max(1, self._page_count - 1)
	if id == "page_up" then
		self:on_scroll(-step, m, ctx, prompt)
	elseif id == "page_down" then
		self:on_scroll(step, m, ctx, prompt)
	elseif id == "confirm" then
		self:_confirm(prompt, session)
	elseif id == "cancel" or id == "close" then
		session:send_menu(nil)
	end
end

function MenuDialog:on_row(row, prompt, session)
	self:_choose(row.id, row.selectable, prompt, session)
end

function MenuDialog:on_key(keycode, m, ctx, prompt, session)
	local step <const> = math_max(1, self._page_count - 1)
	if keycode == input_mod.K_ESCAPE then
		session:send_menu(nil)
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		self:_confirm(prompt, session)
	elseif keycode == input_mod.K_SPACE then
		if prompt.how == PICK_ONE then
			if self.scroll < self._max_scroll then
				self:on_scroll(step, m, ctx, prompt)
			else
				self:_confirm(prompt, session)
			end
		else
			self:_confirm(prompt, session)
		end
		return true, 32
	elseif keycode == input_mod.K_UP then
		self:on_scroll(-1, m, ctx, prompt)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, m, ctx, prompt)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step, m, ctx, prompt)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step, m, ctx, prompt)
	end
	return true, nil
end

function MenuDialog:on_char(_codepoint, ch, _m, _ctx, prompt, session)
	if prompt.how == PICK_NONE then
		session:send_menu(nil)
		return true
	end
	local items <const> = prompt.items
	if items then
		for i = 1, #items do
			local item <const> = items[i]
			if item.selectable and item.ch == ch then
				self:_choose(item.index, true, prompt, session)
				return true
			end
		end
	end
	return true
end

function MenuDialog:_confirm_text(count, short)
	local lc <const> = lang.current()
	if self._cf_cnt ~= count or self._cf_lang ~= lc or self._cf_short ~= short then
		self._cf_cnt = count
		self._cf_lang = lc
		self._cf_short = short
		local key <const> = short and "modal.multi_confirm_s" or "modal.multi_confirm"
		self._cf_str = lang.t(key, { count = count })
	end
	return self._cf_str
end

function MenuDialog:draw(host, batch, ctx, layout, m, hover_x, hover_y, prompt, _session, _clock, mono_font, ui_font)
	local items <const> = prompt.items
	local total <const> = items and #items or 0
	local how <const> = prompt.how
	local title <const> = (prompt.query ~= "") and prompt.query or lang.t("modal.default_title")
	host:draw_frame(batch, ctx, layout.w, layout.h, m, title, ui_font)

	local vis_count <const> = self._page_count
	local row_hs <const> = self._row_hs
	local scroll <const> = self.scroll
	local sel_map <const> = self.selected
	local list_x <const> = m.x + 10
	local list_w <const> = m.w - 20
	local fs <const> = m.compact and 12 or 14

	batch:add(matclip.rect(list_w, m.body_h), list_x, m.body_y)
	if items and vis_count > 0 then
		local ry = m.body_y
		for i = 1, vis_count do
			local item <const> = items[scroll + i]
			if not item then break end
			local rh <const> = row_hs[i] or m.row_h
			local rect <const> = host:push_row(list_x, ry, list_w, rh, item.index, item.selectable)
			local hovered <const> = item.selectable and pt_in(hover_x, hover_y, rect)
			local is_sel <const> = sel_map[item.index] == true

			if is_sel then
				batch:add(matquad.quad(list_w, rh - 1, UI.row_selected), list_x, ry)
			elseif hovered then
				batch:add(matquad.quad(list_w, rh - 1, UI.row_hover), list_x, ry)
			end

			local fg = UI.text
			if not item.selectable then
				fg = UI.accent
			elseif is_sel then
				fg = UI.cursor_frame
			end

			local text_x = list_x + 8
			local ty <const> = ry + 3
			if item.selectable and item.ch and item.ch ~= "" then
				local k_blk <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LT)
				batch:add(k_blk(self:_prefix(item.ch, is_sel), 38, rh), text_x, ty)
				text_x = text_x + 36
			end

			local r_blk <const> = ctx:block(mono_font, fs, fg, ALIGN_LT)
			batch:add(r_blk(ctx:esc(item.text or ""), list_w - (text_x - list_x) - 6, rh), text_x, ty)
			ry = ry + rh
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	local bfs <const> = m.compact and 11 or 12

	-- Lay out right-aligned buttons first using exact measured widths; switch to short labels
	-- whenever full labels would crowd scroll controls (zero wrapping or overlap at 320px/540px).
	local has_scroll <const> = (total > 0 and (scroll > 0 or vis_count < total))
	local scroll_reserve <const> = has_scroll and (m.compact and 112 or 175) or 16
	local avail_btn_w <const> = m.w - scroll_reserve - 16

	local close_full <const> = lang.t((how == PICK_NONE) and "modal.close" or "modal.cancel")
	local close_short <const> = lang.t((how == PICK_NONE) and "modal.close_s" or "modal.cancel_s")
	local cf_full <const> = (how == PICK_ANY) and self:_confirm_text(self.selected_count, false) or nil
	local full_need <const> = host:button_width(ctx, ui_font, bfs, close_full, 68)
		+ (cf_full and (host:button_width(ctx, ui_font, bfs, cf_full, 90) + 6) or 0)
	local use_short <const> = (full_need > avail_btn_w)

	local rx = m.x + m.w - 8
	if how == PICK_ANY then
		local cf_lbl <const> = use_short and self:_confirm_text(self.selected_count, true) or cf_full
		local cw <const> = host:button_width(ctx, ui_font, bfs, cf_lbl, 60)
		local c_rect <const> = host:push_action("confirm", rx - cw, btn_y, cw, btn_h)
		ctx:button(batch, c_rect, cf_lbl, hover_x, hover_y, ui_font, bfs, UI.live_bg, UI.live_fg)
		rx = rx - cw - 6
	end
	local close_lbl <const> = use_short and close_short or close_full
	local close_w <const> = host:button_width(ctx, ui_font, bfs, close_lbl, 52)
	local x_rect <const> = host:push_action("cancel", rx - close_w, btn_y, close_w, btn_h)
	ctx:button(batch, x_rect, close_lbl, hover_x, hover_y, ui_font, bfs)
	local right_limit_x <const> = rx - close_w

	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_count, total, ui_font, btn_y, btn_h, fy, right_limit_x)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 14), MenuDialog)
	self.scroll = 0
	self._page_count = 0
	self._max_scroll = 0
	self._row_hs = table_create(32, 0)
	self.selected = {}
	self.selected_count = 0
	self._pfx_sel = table_create(0, 64)
	self._pfx_def = table_create(0, 64)
	self._cf_cnt = -1
	self._cf_lang = nil
	self._cf_short = nil
	self._cf_str = ""
	return self
end

return mod
