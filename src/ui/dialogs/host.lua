-- Independent modal dialog host (sibling to ui.hud and world.renderer).
-- Single registry for all dialogs; owns shared backdrop, frame, scroll bar, and generic
-- hit-test list with ONE opaque row id. Replacing or adding a dialog never touches main,
-- app, screens/play, hud, or nh/prompt.
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

local menu_dlg <const> = require "ui.dialogs.menu"
local text_dlg <const> = require "ui.dialogs.text"
local extcmd_dlg <const> = require "ui.dialogs.extcmd"
local debug_dlg <const> = require "ui.dialogs.debug"
local exited_dlg <const> = require "ui.dialogs.exited"

global <const> none

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in
local draw_border <const> = draw_mod.border

local Host <const> = {}
Host.__index = Host

function Host:active_kind(prompt)
	if self._debug.open then
		return "debug"
	end
	local k <const> = prompt and prompt.kind or nil
	if k and self._registry[k] then
		return k
	end
	return nil
end

function Host:active(prompt)
	local k <const> = self:active_kind(prompt)
	return k and self._registry[k] or nil, k
end

function Host:is_open(prompt)
	return self:active_kind(prompt) ~= nil
end

function Host:toggle_debug(prompt, session, inp, layout)
	self._debug:toggle(prompt, session, inp, layout:visible_modal_rows("debug"))
end

function Host:sync(prompt, session, layout, changed)
	if prompt.kind == "exited" then
		self._debug:close()
	end
	local dlg <const>, kind <const> = self:active(prompt)
	if dlg and dlg.sync then
		dlg:sync(prompt, session, layout:visible_modal_rows(kind), changed)
	end
end

function Host:on_resize(layout, prompt, session)
	local dlg <const>, kind <const> = self:active(prompt)
	if dlg and dlg.on_resize then
		dlg:on_resize(layout:visible_modal_rows(kind), prompt, session)
	end
end

function Host:on_scroll(delta, prompt, session)
	local dlg <const> = self:active(prompt)
	if dlg and dlg.on_scroll then
		dlg:on_scroll(delta, prompt, session)
	end
end

function Host:on_key(keycode, prompt, session, on_quit)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false, nil
	end
	if dlg.on_key then
		return dlg:on_key(keycode, prompt, session, on_quit)
	end
	return true, nil
end

function Host:on_char(codepoint, ch, prompt, session, on_cycle_tod)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false
	end
	if dlg.on_char then
		return dlg:on_char(codepoint, ch, prompt, session, on_cycle_tod)
	end
	return true
end

function Host:push_action(id, x, y, w, h)
	local idx <const> = self.action_count + 1
	self.action_count = idx
	local pool <const> = self.actions
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 5)
		pool[idx] = rect
	end
	rect.id, rect.x, rect.y, rect.w, rect.h = id, x, y, w, h
	return rect
end

function Host:push_row(x, y, w, h, id, selectable)
	local idx <const> = self.row_count + 1
	self.row_count = idx
	local pool <const> = self.rows
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 6)
		pool[idx] = rect
	end
	rect.x, rect.y, rect.w, rect.h, rect.id, rect.selectable = x, y, w, h, id, selectable
	return rect
end

function Host:handle_click(x, y, prompt, session, on_cycle_tod)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false
	end
	local acts <const> = self.actions
	for i = 1, self.action_count do
		local act <const> = acts[i]
		if pt_in(x, y, act) then
			if dlg.on_action then
				dlg:on_action(act.id, prompt, session)
			end
			return true
		end
	end
	local rows <const> = self.rows
	for i = 1, self.row_count do
		local row <const> = rows[i]
		if pt_in(x, y, row) then
			if dlg.on_row then
				dlg:on_row(row, prompt, session, on_cycle_tod)
			end
			return true
		end
	end
	return false
end

function Host:_scroll_text(top, bottom, total)
	local lc <const> = lang.current()
	if self._sc_top ~= top or self._sc_bot ~= bottom or self._sc_tot ~= total or self._sc_lang ~= lc then
		self._sc_top = top
		self._sc_bot = bottom
		self._sc_tot = total
		self._sc_lang = lc
		self._sc_str = lang.t("modal.scroll_info", { top = top, bottom = bottom, total = total })
	end
	return self._sc_str
end

function Host:draw_frame(batch, ctx, w, h, m, title, ui_font)
	batch:add(matquad.quad(w, h, UI.modal_dim), 0, 0)
	batch:add(matquad.quad(m.w, m.h, UI.modal_bg), m.x, m.y)
	draw_border(batch, m.x, m.y, m.w, m.h, UI.accent)

	batch:add(matquad.quad(m.w - 2, m.header_h, UI.panel), m.x + 1, m.y + 1)
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, m.y + m.header_h)

	local t_blk <const> = ctx:block(ui_font, m.h < 260 and 14 or 16, UI.accent, ALIGN_LV)
	batch:add(matclip.rect(m.w - 24, m.header_h), m.x + 12, m.y)
	batch:add(t_blk(ctx:esc(title), m.w - 24, m.header_h), m.x + 12, m.y)
	batch:add(matclip.rect())
end

function Host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy)
	if total <= vis_rows then
		return
	end
	local compact <const> = m.compact
	local pbtn_w <const> = compact and 26 or 30
	local lx = m.x + 8
	local up_rect <const> = self:push_action("page_up", lx, btn_y, pbtn_w, btn_h)
	ctx:button(batch, up_rect, "▲", hover_x, hover_y, ui_font, 11)
	lx = lx + pbtn_w + 4
	local dn_rect <const> = self:push_action("page_down", lx, btn_y, pbtn_w, btn_h)
	ctx:button(batch, dn_rect, "▼", hover_x, hover_y, ui_font, 11)
	lx = lx + pbtn_w + 6

	local info <const> = self:_scroll_text(scroll + 1, math_min(total, scroll + vis_rows), total)
	local s_blk <const> = ctx:block(ui_font, 11, UI.text_dim, ALIGN_LV)
	batch:add(s_blk(ctx:esc(info), 110, m.footer_h), lx, fy)
end

function Host:clear_hits()
	self.action_count = 0
	self.row_count = 0
end

function Host:draw(batch, ctx, layout, hover_x, hover_y, prompt, session, clock, mono_font, ui_font)
	self.action_count = 0
	self.row_count = 0
	local dlg <const> = self:active(prompt)
	if not dlg then return end
	dlg:draw(self, batch, ctx, layout, hover_x, hover_y, prompt, session, clock, mono_font, ui_font)
end

local host_mod <const> = {}

function host_mod.new()
	local self <const> = setmetatable(table_create(0, 14), Host)
	local dbg <const> = debug_dlg.new()
	self._debug = dbg
	self._registry = {
		debug  = dbg,
		menu   = menu_dlg.new(),
		text   = text_dlg.new(),
		extcmd = extcmd_dlg.new(),
		exited = exited_dlg,
	}
	self.actions = table_create(6, 0)
	self.action_count = 0
	self.rows = table_create(40, 0)
	self.row_count = 0
	self._sc_top = -1
	self._sc_bot = -1
	self._sc_tot = -1
	self._sc_lang = nil
	self._sc_str = ""
	return self
end

return host_mod
