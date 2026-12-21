-- Independent modal dialog host (sibling to ui.hud and world.renderer).
-- Single registry for all dialogs; owns shared backdrop, frame, non-overlapping scroll footer,
-- and generic hit-test list with ONE opaque row id. Replacing or adding a dialog never touches
-- main, app, screens/play, ui/layout, ui/statusbar, ui/hud, or nh/prompt.
local math_max <const> = math.max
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

function Host:active_hint_key(prompt)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return nil
	end
	return dlg.HINT_KEY or (dlg.SPEC and dlg.SPEC.hint_key) or nil
end

function Host:toggle_debug(prompt, session, inp, layout, draw_ctx)
	self._debug:toggle(prompt, session, inp, layout:modal_rect(self._debug.SPEC), draw_ctx)
end

function Host:sync(prompt, session, layout, draw_ctx, changed)
	if prompt.kind == "exited" then
		self._debug:close()
	end
	local dlg <const> = self:active(prompt)
	if dlg and dlg.sync then
		local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
		dlg:sync(prompt, session, m, draw_ctx, changed)
	end
end

function Host:on_resize(layout, draw_ctx, prompt, session)
	local dlg <const> = self:active(prompt)
	if dlg and dlg.on_resize then
		local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
		dlg:on_resize(m, draw_ctx, prompt, session)
	end
end

function Host:on_scroll(delta, layout, draw_ctx, prompt, session)
	local dlg <const> = self:active(prompt)
	if dlg and dlg.on_scroll then
		local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
		dlg:on_scroll(delta, m, draw_ctx, prompt, session)
	end
end

function Host:on_key(keycode, layout, draw_ctx, prompt, session, on_return_to_create, is_repeat)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false, nil
	end
	if dlg.on_key then
		local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
		return dlg:on_key(keycode, m, draw_ctx, prompt, session, on_return_to_create, is_repeat)
	end
	return true, nil
end

function Host:on_char(codepoint, ch, layout, draw_ctx, prompt, session, on_cycle_tod, is_repeat)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false
	end
	if dlg.on_char then
		local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
		return dlg:on_char(codepoint, ch, m, draw_ctx, prompt, session, on_cycle_tod, is_repeat)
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

function Host:handle_click(x, y, layout, draw_ctx, prompt, session, on_cycle_tod, on_return_to_create)
	local dlg <const> = self:active(prompt)
	if not dlg then
		return false
	end
	if dlg.handle_click then
		return dlg:handle_click(x, y, on_return_to_create)
	end
	local acts <const> = self.actions
	for i = 1, self.action_count do
		local act <const> = acts[i]
		if pt_in(x, y, act) then
			if dlg.on_action then
				local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
				dlg:on_action(act.id, m, draw_ctx, prompt, session, on_return_to_create)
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

function Host:button_width(ctx, ui_font, bfs, label, min_w)
	return math_max(min_w or 48, ctx:measure_width(ui_font, bfs, label) + 14)
end

function Host:_scroll_text(top, bottom, total, short)
	local lc <const> = lang.current()
	if self._sc_top ~= top or self._sc_bot ~= bottom or self._sc_tot ~= total or self._sc_lang ~= lc then
		self._sc_top = top
		self._sc_bot = bottom
		self._sc_tot = total
		self._sc_lang = lc
		self._sc_long = nil
		self._sc_short = nil
	end
	if short then
		local s = self._sc_short
		if not s then
			local args <const> = self._sc_args
			args.top, args.bottom, args.total = top, bottom, total
			s = lang.t("modal.scroll_info_s", args)
			self._sc_short = s
		end
		return s
	end
	local s = self._sc_long
	if not s then
		local args <const> = self._sc_args
		args.top, args.bottom, args.total = top, bottom, total
		s = lang.t("modal.scroll_info", args)
		self._sc_long = s
	end
	return s
end

function Host:draw_frame(batch, ctx, w, h, m, title, ui_font)
	batch:add(matquad.quad(w, h, UI.modal_dim), 0, 0)
	batch:add(matquad.quad(m.w, m.h, UI.modal_bg), m.x, m.y)
	draw_border(batch, m.x, m.y, m.w, m.h, UI.accent)

	batch:add(matquad.quad(m.w - 2, m.header_h, UI.panel), m.x + 1, m.y + 1)
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, m.y + m.header_h)

	local title_fs <const> = m.h < 260 and 14 or 16
	batch:add(matclip.rect(m.w - 24, m.header_h), m.x + 12, m.y)
	batch:add(ctx:make_text(ui_font, title_fs, UI.accent, ALIGN_LV, title, m.w - 24, m.header_h), m.x + 12, m.y)
	batch:add(matclip.rect())
end

-- Draws [▲] [▼] and page indicator strictly inside [m.x + 8, right_limit_x - 6] so footer
-- controls NEVER collide with right-aligned buttons on 320px / 540px viewports.
function Host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_count, total, ui_font, btn_y, btn_h, fy, right_limit_x)
	if total <= 0 or (scroll <= 0 and vis_count >= total) then
		return
	end
	local compact <const> = m.compact
	local pbtn_w <const> = compact and 24 or 30
	-- All three bundled Fusion Pixel 12px subsets include U+25B2/U+25BC scroll arrows.
	local sym_font <const> = lang.mono_font_id()
	local lx = m.x + 8
	local up_rect <const> = self:push_action("page_up", lx, btn_y, pbtn_w, btn_h)
	ctx:button(batch, up_rect, "▲", hover_x, hover_y, sym_font, 11)
	lx = lx + pbtn_w + 4
	local dn_rect <const> = self:push_action("page_down", lx, btn_y, pbtn_w, btn_h)
	ctx:button(batch, dn_rect, "▼", hover_x, hover_y, sym_font, 11)
	lx = lx + pbtn_w + 6

	local limit_x <const> = right_limit_x or (m.x + m.w - 8)
	local avail_w <const> = limit_x - lx - 6
	if avail_w < 34 then
		return
	end
	local top <const> = math_min(total, scroll + 1)
	local bot <const> = math_min(total, scroll + math_max(1, vis_count))
	local full_info <const> = self:_scroll_text(top, bot, total, false)
	local info = full_info
	if ctx:measure_width(ui_font, 11, full_info) > avail_w then
		info = self:_scroll_text(top, bot, total, true)
	end
	local s_blk <const> = ctx:block(ui_font, 11, UI.text_dim, ALIGN_LV)
	batch:add(matclip.rect(avail_w, m.footer_h), lx, fy)
	batch:add(s_blk(ctx:esc(info), avail_w, m.footer_h), lx, fy)
	batch:add(matclip.rect())
end

function Host:clear_hits()
	self.action_count = 0
	self.row_count = 0
end

function Host:reset()
	self._debug:close()
	self:clear_hits()
end

function Host:draw(batch, ctx, layout, hover_x, hover_y, prompt, session, clock, mono_font, ui_font)
	self.action_count = 0
	self.row_count = 0
	local dlg <const> = self:active(prompt)
	if not dlg then return end
	local m <const> = dlg.SPEC and layout:modal_rect(dlg.SPEC) or nil
	dlg:draw(self, batch, ctx, layout, m, hover_x, hover_y, prompt, session, clock, mono_font, ui_font)
end

function Host:dispose()
	local ex <const> = self._registry and self._registry.exited
	if ex and ex.dispose then
		ex:dispose()
	end
end

local host_mod <const> = {}

function host_mod.new(ui_layout, draw_ctx)
	local self <const> = setmetatable(table_create(0, 15), Host)
	local dbg <const> = debug_dlg.new()
	self._debug = dbg
	self._registry = {
		debug  = dbg,
		menu   = menu_dlg.new(),
		text   = text_dlg.new(),
		extcmd = extcmd_dlg.new(),
		exited = exited_dlg.new(ui_layout, draw_ctx),
	}
	self.actions = table_create(6, 0)
	self.action_count = 0
	self.rows = table_create(40, 0)
	self.row_count = 0
	self._sc_top = -1
	self._sc_bot = -1
	self._sc_tot = -1
	self._sc_lang = nil
	self._sc_long = nil
	self._sc_short = nil
	self._sc_args = { top = 0, bottom = 0, total = 0 }
	return self
end

return host_mod
