-- Wizard (-D) debug action dialog.
-- Self-contained owner of debug UI entries, shortcuts, local TOD action, and nh protocol triggers.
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

local SPEC <const> = {
	max_w = 500,
	max_h = 440,
	row_h = 26,
	compact_row_h = 22,
	extra_top = 0,
	hint_key = "hud.hint.modal_debug",
}

local ACTIONS <const> = {
	{ ch = "a", key_label = "a -", label_key = "debug.wizmap",       ctrl_byte = 6  }, -- ^F
	{ ch = "b", key_label = "b -", label_key = "debug.wizlevelport", ctrl_byte = 22 }, -- ^V
	{ ch = "c", key_label = "c -", label_key = "debug.wizwish",      ctrl_byte = 23 }, -- ^W
	{ ch = "d", key_label = "d -", label_key = "debug.wizgenesis",   ctrl_byte = 7  }, -- ^G
	{ ch = "e", key_label = "e -", label_key = "debug.wizidentify",  ctrl_byte = 9  }, -- ^I
	{ ch = "f", key_label = "f -", label_key = "debug.wizdetect",    ctrl_byte = 5  }, -- ^E
	{ ch = "g", key_label = "g -", label_key = "debug.wizmakemap",   ext_name = "wizmakemap" },
	{ ch = "h", key_label = "h -", label_key = "debug.wizkill",      ext_name = "wizkill" },
	{ ch = "t", key_label = "t -", label_key = "debug.cycle_tod",    cycle_tod = true },
}

local DebugDialog <const> = {}
DebugDialog.__index = DebugDialog
DebugDialog.SPEC = SPEC

function DebugDialog:_clamp_scroll(vis_rows)
	self.visible_rows = math_max(1, vis_rows or self.visible_rows)
	local max_scroll <const> = math_max(0, #ACTIONS - self.visible_rows)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end
end

function DebugDialog:_execute(act, session, on_cycle_tod)
	if not act then return end
	if act.cycle_tod then
		if on_cycle_tod then on_cycle_tod() end
		return
	end
	if not session:is_command() then
		return
	end
	if act.ctrl_byte then
		session:send_key(act.ctrl_byte)
	elseif act.ext_name then
		session:request_ext_cmd(act.ext_name)
	end
end

function DebugDialog:toggle(prompt, session, inp, m)
	if not session.debug or not session.started then
		return
	end
	if self.open then
		self.open = false
		self.scroll = 0
	elseif prompt.command then
		self.open = true
		self.scroll = 0
		session:reset_idle()
		if inp then inp:clear_hold() end
		self:_clamp_scroll(m.vis_rows)
	end
end

function DebugDialog:close()
	self.open = false
	self.scroll = 0
end

function DebugDialog:on_resize(m)
	self:_clamp_scroll(m.vis_rows)
end

function DebugDialog:on_scroll(delta, m)
	self.scroll = self.scroll + delta
	self:_clamp_scroll(m.vis_rows)
end

function DebugDialog:on_action(id, m)
	local step <const> = math_max(1, self.visible_rows - 1)
	if id == "page_up" then
		self:on_scroll(-step, m)
	elseif id == "page_down" then
		self:on_scroll(step, m)
	elseif id == "cancel" or id == "close" then
		self:close()
	end
end

function DebugDialog:on_row(row, _prompt, session, on_cycle_tod)
	if row.id then
		self:close()
		self:_execute(ACTIONS[row.id], session, on_cycle_tod)
	end
end

function DebugDialog:on_key(keycode, m, _ctx, _prompt, _session, _on_quit, is_repeat)
	local step <const> = math_max(1, self.visible_rows - 2)
	if keycode == input_mod.K_UP then
		self:on_scroll(-1, m)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, m)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step, m)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step, m)
	elseif not is_repeat and keycode == input_mod.K_ESCAPE then
		self:close()
	end
	return true, nil
end

function DebugDialog:on_char(_codepoint, ch, _m, _ctx, _prompt, session, on_cycle_tod, is_repeat)
	if is_repeat then
		return true
	end
	for i = 1, #ACTIONS do
		if ACTIONS[i].ch == ch then
			self:close()
			self:_execute(ACTIONS[i], session, on_cycle_tod)
			return true
		end
	end
	return true
end

function DebugDialog:draw(host, batch, ctx, layout, m, hover_x, hover_y, _prompt, _session, _clock, mono_font, ui_font)
	local total <const> = #ACTIONS
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("modal.debug_title"), ui_font)

	local scroll <const> = self.scroll
	local vis_rows <const> = m.vis_rows
	local list_x <const> = m.x + 12
	local list_w <const> = m.w - 24
	local fs <const> = m.compact and 12 or 14

	batch:add(matclip.rect(list_w, m.body_h), list_x, m.body_y)
	for i = 1, vis_rows do
		local idx <const> = scroll + i
		local act <const> = ACTIONS[idx]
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
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	local bfs <const> = m.compact and 11 or 12

	local cancel_full <const> = lang.t("modal.cancel")
	local cancel_short <const> = lang.t("modal.cancel_s")
	local full_w <const> = host:button_width(ctx, ui_font, bfs, cancel_full, 72)
	local use_short <const> = (full_w > m.w - (m.compact and 130 or 190))
	local cancel_lbl <const> = use_short and cancel_short or cancel_full
	local cancel_w <const> = host:button_width(ctx, ui_font, bfs, cancel_lbl, 56)
	local right_limit_x <const> = m.x + m.w - cancel_w - 8
	local c_rect <const> = host:push_action("cancel", right_limit_x, btn_y, cancel_w, btn_h)
	ctx:button(batch, c_rect, cancel_lbl, hover_x, hover_y, ui_font, bfs)

	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy, right_limit_x)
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
