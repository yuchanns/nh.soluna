-- NetHack menu dialog (PICK_NONE / PICK_ONE / PICK_ANY).
-- Self-contained owner of selection state, scroll, keyboard/char/mouse/touch rules, and rendering.
local math_floor <const> = math.floor
local math_max <const> = math.max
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
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local MenuDialog <const> = {}
MenuDialog.__index = MenuDialog

function MenuDialog:_clamp_scroll(total)
	local max_scroll <const> = math_max(0, total - self.visible_rows)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end
end

function MenuDialog:sync(prompt, _session, vis_rows, changed)
	self.visible_rows = math_max(1, vis_rows or 1)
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
	self:_clamp_scroll(total)
end

function MenuDialog:on_resize(vis_rows, prompt)
	self.visible_rows = math_max(1, vis_rows or 1)
	local items <const> = prompt.items
	self:_clamp_scroll(items and #items or 0)
end

function MenuDialog:on_scroll(delta, prompt)
	self.scroll = self.scroll + delta
	local items <const> = prompt.items
	self:_clamp_scroll(items and #items or 0)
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

function MenuDialog:on_action(id, prompt, session)
	if id == "page_up" then
		self:on_scroll(-math_max(1, self.visible_rows - 1), prompt)
	elseif id == "page_down" then
		self:on_scroll(math_max(1, self.visible_rows - 1), prompt)
	elseif id == "confirm" then
		self:_confirm(prompt, session)
	elseif id == "cancel" or id == "close" then
		session:send_menu(nil)
	end
end

function MenuDialog:on_row(row, prompt, session)
	self:_choose(row.id, row.selectable, prompt, session)
end

function MenuDialog:on_key(keycode, prompt, session)
	if keycode == input_mod.K_ESCAPE then
		session:send_menu(nil)
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		self:_confirm(prompt, session)
	elseif keycode == input_mod.K_SPACE then
		if prompt.how == PICK_ONE then
			local total <const> = prompt.items and #prompt.items or 0
			local max_scroll <const> = math_max(0, total - self.visible_rows)
			if self.scroll < max_scroll then
				self:on_scroll(math_max(1, self.visible_rows - 2), prompt)
			else
				self:_confirm(prompt, session)
			end
		else
			self:_confirm(prompt, session)
		end
		return true, 32
	elseif keycode == input_mod.K_UP then
		self:on_scroll(-1, prompt)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, prompt)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-math_max(1, self.visible_rows - 2), prompt)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(math_max(1, self.visible_rows - 2), prompt)
	end
	return true, nil
end

function MenuDialog:on_char(_codepoint, ch, prompt, session)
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

function MenuDialog:_confirm_text(count)
	local lc <const> = lang.current()
	if self._cf_cnt ~= count or self._cf_lang ~= lc then
		self._cf_cnt = count
		self._cf_lang = lc
		self._cf_str = lang.t("modal.multi_confirm", { count = count })
	end
	return self._cf_str
end

function MenuDialog:draw(host, batch, ctx, layout, hover_x, hover_y, prompt, _session, _clock, mono_font, ui_font)
	local m <const> = layout:modal("menu")
	local items <const> = prompt.items
	local total <const> = items and #items or 0
	local how <const> = prompt.how
	local title <const> = (prompt.query ~= "") and prompt.query or lang.t("modal.default_title")
	host:draw_frame(batch, ctx, layout.w, layout.h, m, title, ui_font)

	local scroll <const> = self.scroll
	local vis_rows <const> = m.vis_rows
	local sel_map <const> = self.selected
	local list_x <const> = m.x + 10
	local list_w <const> = m.w - 20
	local fs <const> = m.compact and 12 or 14

	batch:add(matclip.rect(list_w, m.body_h), list_x, m.body_y)
	if items then
		for i = 1, vis_rows do
			local item <const> = items[scroll + i]
			if not item then break end
			local ry <const> = m.body_y + (i - 1) * m.row_h
			local rect <const> = host:push_row(list_x, ry, list_w, m.row_h, item.index, item.selectable)
			local hovered <const> = item.selectable and pt_in(hover_x, hover_y, rect)
			local is_sel <const> = sel_map[item.index] == true

			if is_sel then
				batch:add(matquad.quad(list_w, m.row_h - 1, UI.row_selected), list_x, ry)
			elseif hovered then
				batch:add(matquad.quad(list_w, m.row_h - 1, UI.row_hover), list_x, ry)
			end

			local fg = UI.text
			if item.is_header then
				fg = UI.accent
			elseif not item.selectable then
				fg = UI.text_dim
			elseif is_sel then
				fg = UI.cursor_frame
			end

			local text_x = list_x + 8
			if item.selectable and item.ch and item.ch ~= "" then
				local k_blk <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LV)
				batch:add(k_blk(ctx:menu_prefix(item.ch, is_sel), 38, m.row_h), text_x, ry)
				text_x = text_x + 36
			end

			local r_blk <const> = ctx:block(mono_font, fs, fg, ALIGN_LV)
			batch:add(r_blk(ctx:esc(item.text or ""), list_w - (text_x - list_x) - 6, m.row_h), text_x, ry)
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy)

	local rx = m.x + m.w - 8
	if how == PICK_ANY then
		local cw <const> = m.compact and 104 or 190
		local c_rect <const> = host:push_action("confirm", rx - cw, btn_y, cw, btn_h)
		ctx:button(batch, c_rect, self:_confirm_text(self.selected_count), hover_x, hover_y, ui_font, m.compact and 11 or 12, UI.live_bg, UI.live_fg)
		rx = rx - cw - 6
	end
	local close_w <const> = m.compact and 72 or 112
	local close_key <const> = (how == PICK_NONE) and "modal.close" or "modal.cancel"
	local x_rect <const> = host:push_action("cancel", rx - close_w, btn_y, close_w, btn_h)
	ctx:button(batch, x_rect, lang.t(close_key), hover_x, hover_y, ui_font, m.compact and 11 or 12)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 8), MenuDialog)
	self.scroll = 0
	self.visible_rows = 12
	self.selected = {}
	self.selected_count = 0
	self._cf_cnt = -1
	self._cf_lang = nil
	self._cf_str = ""
	return self
end

return mod
