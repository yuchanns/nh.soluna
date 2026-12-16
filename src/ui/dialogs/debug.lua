-- Wizard (-D) debug action dialog (self-contained open state, scroll, shortcuts, and view).
local math_floor <const> = math.floor
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local DebugDialog <const> = {}
DebugDialog.__index = DebugDialog

function DebugDialog:_clamp_scroll(session)
	local total <const> = session and session.debug_actions and #session.debug_actions or 0
	local max_scroll <const> = math_max(0, total - self.visible_rows)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end
end

function DebugDialog:toggle(prompt, session, inp, vis_rows)
	if not session.debug or not session.started then
		return
	end
	if self.open then
		self.open = false
		self.scroll = 0
	elseif prompt.kind == "poskey" then
		self.open = true
		self.scroll = 0
		self.visible_rows = math_max(1, vis_rows or 1)
		session:reset_idle()
		if inp then inp:clear_hold() end
		self:_clamp_scroll(session)
	end
end

function DebugDialog:close()
	self.open = false
	self.scroll = 0
end

function DebugDialog:on_resize(vis_rows, _prompt, session)
	self.visible_rows = math_max(1, vis_rows or 1)
	self:_clamp_scroll(session)
end

function DebugDialog:on_scroll(delta, _prompt, session)
	self.scroll = self.scroll + delta
	self:_clamp_scroll(session)
end

function DebugDialog:on_action(id, _prompt, session)
	if id == "page_up" then
		self:on_scroll(-math_max(1, self.visible_rows - 1), nil, session)
	elseif id == "page_down" then
		self:on_scroll(math_max(1, self.visible_rows - 1), nil, session)
	elseif id == "cancel" or id == "close" then
		self:close()
	end
end

function DebugDialog:on_row(row, _prompt, session, on_cycle_tod)
	if row.id then
		self:close()
		session:run_debug_action(session.debug_actions[row.id], on_cycle_tod)
	end
end

function DebugDialog:on_key(keycode, _prompt, session)
	if keycode == input_mod.K_ESCAPE then
		self:close()
	elseif keycode == input_mod.K_UP then
		self:on_scroll(-1, nil, session)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, nil, session)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-math_max(1, self.visible_rows - 2), nil, session)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(math_max(1, self.visible_rows - 2), nil, session)
	end
	return true, nil
end

function DebugDialog:on_char(_codepoint, ch, _prompt, session, on_cycle_tod)
	local acts <const> = session.debug_actions
	if acts then
		for i = 1, #acts do
			if acts[i].ch == ch then
				self:close()
				session:run_debug_action(acts[i], on_cycle_tod)
				return true
			end
		end
	end
	return true
end

function DebugDialog:draw(host, batch, ctx, layout, hover_x, hover_y, _prompt, session, _clock, mono_font, ui_font)
	local m <const> = layout:modal("debug")
	local actions <const> = session.debug_actions
	local total <const> = actions and #actions or 0
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("modal.debug_title"), ui_font)

	local scroll <const> = self.scroll
	local vis_rows <const> = m.vis_rows
	local list_x <const> = m.x + 12
	local list_w <const> = m.w - 24
	local fs <const> = m.compact and 12 or 14

	batch:add(matclip.rect(list_w, m.body_h), list_x, m.body_y)
	if actions then
		for i = 1, vis_rows do
			local idx <const> = scroll + i
			local act <const> = actions[idx]
			if not act then break end
			local ry <const> = m.body_y + (i - 1) * m.row_h
			local rect <const> = host:push_row(list_x, ry, list_w, m.row_h, idx, true)
			if pt_in(hover_x, hover_y, rect) then
				batch:add(matquad.quad(list_w, m.row_h - 1, UI.row_hover), list_x, ry)
			end
			local k_blk <const> = ctx:block(mono_font, fs, UI.debug_fg, ALIGN_LV)
			local l_blk <const> = ctx:block(ui_font, fs, UI.text, ALIGN_LV)
			batch:add(k_blk(act.key_label, 38, m.row_h), list_x + 8, ry)
			batch:add(l_blk(ctx:esc(lang.t(act.label_key)), list_w - 50, m.row_h), list_x + 44, ry)
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy)

	local c_rect <const> = host:push_action("cancel", m.x + m.w - 94, btn_y, 86, btn_h)
	ctx:button(batch, c_rect, lang.t("modal.cancel"), hover_x, hover_y, ui_font, m.compact and 11 or 12)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 4), DebugDialog)
	self.open = false
	self.scroll = 0
	self.visible_rows = 12
	return self
end

return mod
