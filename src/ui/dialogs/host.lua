-- Independent reactive modal dialog host (sibling to ui.hud and world.renderer).
-- Single S.root mounting all 5 dialogs via ui.signal + ui.view (Yoga) with shared frame/scroll
-- primitives and direct cached-rect hit-testing (zero per-frame hit tables or manual sync).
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
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

local menu_dlg <const> = require "ui.dialogs.menu"
local text_dlg <const> = require "ui.dialogs.text"
local extcmd_dlg <const> = require "ui.dialogs.extcmd"
local debug_dlg <const> = require "ui.dialogs.debug"
local exited_dlg <const> = require "ui.dialogs.exited"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in
local draw_border <const> = draw_mod.border

local shared <const> = {}

function shared.make_frame_metrics(layout, spec)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact <const> = layout.compact
	local modal_w <const> = S.memo(function()
		local pad <const> = compact() and 16 or 48
		return math_max(200, math_min(spec.max_w, vw() - pad))
	end)
	local modal_h <const> = S.memo(function()
		local pad <const> = compact() and 24 or 64
		return math_max(160, math_min(spec.max_h, vh() - pad))
	end)
	local hdr_h <const> = S.memo(function() return compact() and 28 or 34 end)
	local ftr_h <const> = S.memo(function() return compact() and 34 or 40 end)
	local btn_h <const> = S.memo(function() return compact() and 24 or 28 end)
	local bfs <const> = S.memo(function() return compact() and 11 or 12 end)
	local fs <const> = S.memo(function() return compact() and 12 or 14 end)
	local row_h <const> = S.memo(function() return compact() and spec.compact_row_h or spec.row_h end)
	local pbtn_w <const> = S.memo(function() return compact() and 24 or 30 end)
	local extra_top <const> = spec.extra_top or 0
	local pad_x <const> = spec.body_pad_x or 24
	local pad_y <const> = spec.body_pad_y or 12
	local body_h <const> = S.memo(function()
		return math_max(row_h(), modal_h() - hdr_h() - ftr_h() - extra_top - pad_y)
	end)
	local list_w <const> = S.memo(function()
		return math_max(60, modal_w() - pad_x)
	end)
	local title_fs <const> = S.memo(function() return modal_h() < 260 and 14 or 16 end)
	return {
		vw = vw,
		vh = vh,
		compact = compact,
		touch_ui = layout.touch_ui,
		modal_w = modal_w,
		modal_h = modal_h,
		hdr_h = hdr_h,
		ftr_h = ftr_h,
		btn_h = btn_h,
		bfs = bfs,
		fs = fs,
		row_h = row_h,
		pbtn_w = pbtn_w,
		body_h = body_h,
		list_w = list_w,
		title_fs = title_fs,
	}
end

function shared.make_single_close_btn(m, ctx, full_key, short_key, has_scroll)
	return S.memo(function()
		local bfs <const> = m.bfs()
		local full <const> = lang.t(full_key)
		local full_w <const> = math_max(72, ctx:ui_text_width(full, bfs) + 14)
		local use_short <const> = m.touch_ui() or (has_scroll() and (full_w > m.modal_w() - (m.compact() and 130 or 190)))
		local lbl <const> = use_short and lang.t(short_key) or full
		local w <const> = math_max(use_short and 56 or 72, ctx:ui_text_width(lbl, bfs) + 14)
		return { label = lbl, w = w }
	end)
end

function shared.make_scroll_state(m, ctx, page_memo, right_w_memo)
	local has_scroll <const> = S.memo(function()
		local p <const> = page_memo()
		return p.total > 0 and (p.scroll > 0 or p.count < p.total)
	end)
	local scroll_disp <const> = S.memo(function()
		return has_scroll() and "flex" or "none"
	end)
	local scroll_info <const> = S.memo(function()
		if not has_scroll() then
			return nil
		end
		local p <const> = page_memo()
		local avail_w <const> = m.modal_w() - 16 - (m.pbtn_w() * 2 + 12) - right_w_memo() - 10
		if avail_w < 34 then
			return nil
		end
		local top <const> = math_min(p.total, p.scroll + 1)
		local bot <const> = math_min(p.total, p.scroll + math_max(1, p.count))
		local args <const> = { top = top, bottom = bot, total = p.total }
		local full <const> = lang.t("modal.scroll_info", args)
		if ctx:ui_text_width(full, 11) <= avail_w then
			return full
		end
		return lang.t("modal.scroll_info_s", args)
	end)
	return {
		has_scroll = has_scroll,
		scroll_disp = scroll_disp,
		scroll_info = scroll_info,
	}
end

function shared.build_modal_view(m, body_children, footer_right, scroll_disp, extra_top_node, body_pad)
	local body_props <const> = {
		id = "body",
		width = "100%",
		flex = 1,
		padding = body_pad or "6 12 6 12",
		overflow = "hidden",
	}
	for i = 1, #body_children do
		body_props[i] = body_children[i]
	end

	local footer_props <const> = {
		id = "footer",
		width = "100%",
		height = m.ftr_h,
		padding = "0 8 0 8",
		alignItems = "center",
		gap = 4,
		Box { id = "page_up", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
		Box { id = "page_down", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
		Box { id = "scroll_info", flex = 1, height = m.ftr_h, padding = "0 4 0 2" },
	}
	for i = 1, #footer_right do
		footer_props[#footer_props + 1] = footer_right[i]
	end

	local modal_props <const> = {
		id = "modal",
		width = m.modal_w,
		height = m.modal_h,
		Row {
			id = "header",
			width = "100%",
			height = m.hdr_h,
			padding = "0 12 0 12",
			alignItems = "center",
			Box { id = "title", flex = 1, height = m.hdr_h },
		},
	}
	if extra_top_node then
		modal_props[#modal_props + 1] = extra_top_node
	end
	modal_props[#modal_props + 1] = Column(body_props)
	modal_props[#modal_props + 1] = Row(footer_props)

	return Column {
		width = m.vw,
		height = m.vh,
		justify = "center",
		alignItems = "center",
		Column(modal_props),
	}
end

function shared.draw_frame(batch, ctx, vw, vh, r, title, title_fs, ui_font)
	local rm <const> = r.modal
	local rh <const> = r.header
	local rt <const> = r.title
	batch:add(matquad.quad(vw, vh, UI.modal_dim), 0, 0)
	batch:add(matquad.quad(rm.w, rm.h, UI.modal_bg), rm.x, rm.y)
	draw_border(batch, rm.x, rm.y, rm.w, rm.h, UI.accent)

	batch:add(matquad.quad(rh.w - 2, rh.h, UI.panel), rh.x + 1, rh.y + 1)
	batch:add(matquad.quad(rh.w - 2, 1, UI.panel_border), rh.x + 1, rh.y + rh.h)

	batch:add(matclip.rect(rt.w, rt.h), rt.x, rt.y)
	batch:add(ctx:make_text(ui_font, title_fs, UI.accent, ALIGN_LV, title, rt.w, rt.h), rt.x, rt.y)
	batch:add(matclip.rect())
end

function shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, has_scroll, scroll_info, mono_font, ui_font)
	local rf <const> = r.footer
	batch:add(matquad.quad(rf.w - 2, 1, UI.panel_border), rf.x + 1, rf.y)
	if not has_scroll then
		return
	end
	ctx:button(batch, r.page_up, "▲", hover_x, hover_y, mono_font, 11)
	ctx:button(batch, r.page_down, "▼", hover_x, hover_y, mono_font, 11)
	if scroll_info then
		local rs <const> = r.scroll_info
		if rs and rs.w >= 34 then
			local s_blk <const> = ctx:block(ui_font, 11, UI.text_dim, ALIGN_LV)
			batch:add(matclip.rect(rs.w, rs.h), rs.x, rs.y)
			batch:add(s_blk(ctx:esc(scroll_info), rs.w, rs.h), rs.x, rs.y)
			batch:add(matclip.rect())
		end
	end
end

function shared.hit_scroll(x, y, r, has_scroll)
	if not has_scroll then
		return nil
	end
	if pt_in(x, y, r.page_up) then
		return "page_up"
	end
	if pt_in(x, y, r.page_down) then
		return "page_down"
	end
	return nil
end

local Host <const> = {}
Host.__index = Host

function Host:active_kind()
	return self.active_kind_sig()
end

function Host:active()
	local k <const> = self.active_kind_sig()
	return k and self._registry[k] or nil, k
end

function Host:is_open()
	return self.active_kind_sig() ~= nil
end

function Host:toggle_debug(prompt, session, inp)
	local mk <const> = self.active_kind_sig()
	if mk ~= nil and mk ~= "debug" then
		return
	end
	self._debug:toggle(prompt, session, inp)
end

function Host:on_scroll(delta)
	local dlg <const> = self:active()
	if dlg and dlg.on_scroll then
		dlg:on_scroll(delta)
	end
end

function Host:reset_touch_drag()
	self._drag_accum = 0
	local dlg <const> = self:active()
	if dlg and dlg.reset_touch_drag then
		dlg:reset_touch_drag()
	end
end

function Host:on_touch_drag(dy_px)
	local dlg <const> = self:active()
	if dlg and dlg.on_touch_drag then
		dlg:on_touch_drag(dy_px)
	elseif dlg and dlg.on_scroll and dy_px then
		-- Fallback vertical drag scroll for Menu/ExtCmd dialogs
		local acc = (self._drag_accum or 0) + dy_px
		while acc <= -22 do
			acc = acc + 22
			dlg:on_scroll(1)
		end
		while acc >= 22 do
			acc = acc - 22
			dlg:on_scroll(-1)
		end
		self._drag_accum = acc
	end
end

function Host:on_key(keycode, prompt, session, on_return_to_create, is_repeat)
	local dlg <const> = self:active()
	if not dlg then
		return false, nil
	end
	if dlg.on_key then
		return dlg:on_key(keycode, prompt, session, on_return_to_create, is_repeat)
	end
	return true, nil
end

function Host:on_char(codepoint, ch, prompt, session, on_cycle_tod, is_repeat)
	local dlg <const> = self:active()
	if not dlg then
		return false
	end
	if dlg.on_char then
		return dlg:on_char(codepoint, ch, prompt, session, on_cycle_tod, is_repeat)
	end
	return true
end

function Host:handle_click(x, y, prompt, session, on_cycle_tod, on_return_to_create)
	local dlg <const> = self:active()
	if not dlg then
		return false
	end
	if dlg.handle_click then
		return dlg:handle_click(x, y, prompt, session, on_cycle_tod, on_return_to_create)
	end
	return false
end

function Host:reset()
	self._debug:close()
	self._extcmd:reset()
end

function Host:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local dlg <const> = self:active()
	if not dlg then
		return
	end
	dlg:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
end

local MODAL_KINDS <const> = {
	menu = true,
	text = true,
	extcmd = true,
	exited = true,
}

local host_mod <const> = {}

function host_mod.new(ui_layout, draw_ctx, session, prompt, blink_sig)
	local self <const> = setmetatable(table_create(0, 6), Host)
	S.root(function()
		local registry <const> = {}
		local dbg_open_sig <const>, set_dbg_open <const> = S.signal(false)
		local active_kind_sig <const> = S.memo(function()
			local ps <const> = prompt.state_sig()
			if ps and ps.kind == "exited" then
				return "exited"
			end
			if dbg_open_sig() then
				return "debug"
			end
			local k <const> = ps and ps.kind or nil
			return (k and MODAL_KINDS[k]) and k or nil
		end)

		local is_debug <const> = S.memo(function() return active_kind_sig() == "debug" end)
		local is_menu <const> = S.memo(function() return active_kind_sig() == "menu" end)
		local is_text <const> = S.memo(function() return active_kind_sig() == "text" end)
		local is_extcmd <const> = S.memo(function() return active_kind_sig() == "extcmd" end)
		local is_exited <const> = S.memo(function() return active_kind_sig() == "exited" end)

		local dbg <const> = debug_dlg.new(ui_layout, draw_ctx, prompt, shared, dbg_open_sig, set_dbg_open, is_debug)
		local menu <const> = menu_dlg.new(ui_layout, draw_ctx, prompt, shared, is_menu)
		local text <const> = text_dlg.new(ui_layout, draw_ctx, prompt, shared, is_text)
		local extcmd <const> = extcmd_dlg.new(ui_layout, draw_ctx, session, prompt, blink_sig, shared, is_extcmd)
		local exited <const> = exited_dlg.new(ui_layout, draw_ctx, is_exited)

		registry.debug = dbg
		registry.menu = menu
		registry.text = text
		registry.extcmd = extcmd
		registry.exited = exited

		-- Reset fallback drag accumulator whenever the active modal dialog switches or closes.
		S.effect(function()
			local _ <const> = active_kind_sig()
			self._drag_accum = 0
		end)

		-- Ensure debug overlay closes cleanly when session exits or enters a NetHack modal/targeting prompt.
		S.effect(function()
			local ps <const> = prompt.state_sig()
			if ps and (MODAL_KINDS[ps.kind] or ps.targeting) then
				dbg:close()
			end
		end)

		self._debug = dbg
		self._extcmd = extcmd
		self._registry = registry
		self.active_kind_sig = active_kind_sig
	end)
	return self
end

return host_mod
