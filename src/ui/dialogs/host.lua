-- Independent reactive modal dialog host (Style C indigo-gold & warm parchment scrolls).
-- Single S.root mounting all 5 engine-driven dialogs (menu, text, extcmd, debug, exited)
-- via ui.signal + ui.view (Yoga) with shared Style C frames, geometrically centered close 'x',
-- imperial-gold scrollbars, and smooth vertical touch drag scrolling.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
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

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local shared <const> = {}

function shared.make_frame_metrics(layout, spec, ctx, title_memo)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact <const> = layout.compact
	local touch_ui <const> = layout.touch_ui
	local modal_w <const> = S.memo(function()
		local pad <const> = compact() and 14 or 48
		return math_max(200, math_min(spec.max_w, vw() - pad))
	end)
	local modal_h <const> = S.memo(function()
		local pad <const> = compact() and 22 or 60
		return math_max(160, math_min(spec.max_h, vh() - pad))
	end)
	local title_fs <const> = S.memo(function()
		return (compact() or modal_h() < 260) and 13 or 15
	end)
	local hdr_h <const> = S.memo(function()
		local base <const> = compact() and 30 or 36
		if not ctx or not title_memo then
			return base
		end
		local ui_font <const> = ctx.ui_font()
		if ui_font <= 0 then
			return base
		end
		local t <const> = title_memo()
		if not t or t == "" then
			return base
		end
		local title_w <const> = math_max(80, modal_w() - 52)
		local th <const> = ctx:measure_height(ui_font, title_fs(), t, title_w, 60)
		return math_max(base, math_min(64, th + 8))
	end)
	local ftr_h <const> = S.memo(function() return compact() and 36 or 42 end)
	local btn_h <const> = S.memo(function() return compact() and 26 or 28 end)
	local bfs <const> = S.memo(function() return compact() and 11 or 12 end)
	local fs <const> = S.memo(function() return compact() and 12 or 13 end)
	local row_h <const> = S.memo(function() return compact() and spec.compact_row_h or spec.row_h end)
	local pbtn_w <const> = S.memo(function() return compact() and 26 or 28 end)
	local extra_top <const> = spec.extra_top or 0
	local pad_x <const> = (spec.body_pad_x or 24) + 10
	local pad_y <const> = spec.body_pad_y or 12
	local body_h <const> = S.memo(function()
		return math_max(row_h(), modal_h() - hdr_h() - ftr_h() - extra_top - pad_y)
	end)
	local list_w <const> = S.memo(function()
		return math_max(60, modal_w() - pad_x)
	end)
	return {
		vw = vw,
		vh = vh,
		compact = compact,
		touch_ui = touch_ui,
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
		local full_w <const> = math_max(68, ctx:ui_text_width(full, bfs) + 18)
		local use_short <const> = has_scroll() and (full_w > m.modal_w() - (m.compact() and 130 or 190))
		local lbl <const> = use_short and lang.t(short_key) or full
		local w <const> = math_max(use_short and 54 or 68, ctx:ui_text_width(lbl, bfs) + 18)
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
		if ctx:ui_text_width(full, 10) <= avail_w then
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

function shared.build_modal_view(m, body_children, footer_right, scroll_disp, extra_top_node, body_pad, modal_pad, parchment_footer)
	local body_props <const> = {
		id = "body",
		width = "100%",
		flex = 1,
		padding = body_pad or "6 14 6 12",
		overflow = "hidden",
	}
	for i = 1, #body_children do
		body_props[i] = body_children[i]
	end

	local footer_props
	if parchment_footer then
		-- Mockup 6B: vermilion seal bottom-left + page info, pagination [▲][▼] + CTA buttons bottom-right
		footer_props = {
			id = "footer",
			width = "100%",
			height = m.ftr_h,
			padding = "0 12 0 12",
			alignItems = "center",
			gap = 6,
			Box {
				id = "seal_slot",
				width = S.memo(function() return (m.modal_w() >= 320 and m.modal_h() >= 170) and 58 or 0 end),
				height = 18,
				display = S.memo(function() return (m.modal_w() >= 320 and m.modal_h() >= 170) and "flex" or "none" end),
			},
			Box { id = "scroll_info", flex = 1, height = m.ftr_h, padding = "0 4 0 2" },
			Box { id = "page_up", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
			Box { id = "page_down", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
		}
	else
		footer_props = {
			id = "footer",
			width = "100%",
			height = m.ftr_h,
			padding = "0 10 0 10",
			alignItems = "center",
			gap = 6,
			Box { id = "page_up", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
			Box { id = "page_down", width = m.pbtn_w, height = m.btn_h, display = scroll_disp },
			Box { id = "scroll_info", flex = 1, height = m.ftr_h, padding = "0 4 0 2" },
		}
	end
	for i = 1, #footer_right do
		footer_props[#footer_props + 1] = footer_right[i]
	end

	local modal_props <const> = {
		id = "modal",
		width = m.modal_w,
		height = m.modal_h,
		padding = modal_pad,
		Row {
			id = "header",
			width = "100%",
			height = m.hdr_h,
			padding = "0 8 0 12",
			gap = 6,
			alignItems = "center",
			Box { id = "title", flex = 1, height = m.hdr_h },
			Box { id = "hdr_close", width = 26, height = 26 },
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

function shared.draw_frame(batch, ctx, vw, vh, r, title, title_fs, ui_font, hover_x, hover_y)
	local rm <const> = r.modal
	local rh <const> = r.header
	local rt <const> = r.title
	batch:add(matquad.quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	batch:add(matquad.quad(rh.w - 4, 1, pui.GOLD_DK), rh.x + 2, rh.y + rh.h)

	batch:add(matclip.rect(rt.w, rt.h), rt.x, rt.y)
	pui.shadow_text(batch, ctx, ui_font, title_fs, title, rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	batch:add(matclip.rect())

	if r.hdr_close and r.hdr_close.w > 0 then
		pui.icon_close(batch, r.hdr_close, pt_in(hover_x or -1, hover_y or -1, r.hdr_close), false)
	end
end

function shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, has_scroll, scroll_info, ui_font, page, on_parchment)
	local rf <const> = r.footer
	batch:add(matquad.quad(rf.w - 4, 1, on_parchment and pui.PARCH_RIM or pui.TRIM), rf.x + 2, rf.y)
	if page and r.body and page.total > page.count then
		pui.scrollbar(batch, r.body.x + r.body.w - 7, r.body.y + 2, 6, r.body.h - 4, page.scroll, page.count, page.total)
	end
	if not has_scroll then
		return
	end
	pui.icon_btn(batch, r.page_up, "tri_up", true, pt_in(hover_x, hover_y, r.page_up))
	pui.icon_btn(batch, r.page_down, "tri_down", true, pt_in(hover_x, hover_y, r.page_down))
	if scroll_info then
		local rs <const> = r.scroll_info
		if rs and rs.w >= 34 then
			batch:add(matclip.rect(rs.w, rs.h), rs.x, rs.y)
			local col <const> = on_parchment and pui.PARCH_SUB or pui.SUB
			local sh = pui.INK
			if on_parchment then sh = nil end
			pui.shadow_text(batch, ctx, ui_font, 10, scroll_info, rs.x, rs.y, rs.w, rs.h, col, sh, ALIGN_LV)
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

function Host:on_touch_drag(dy)
	local dlg <const> = self:active()
	if dlg and dlg.on_scroll then
		local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 24)
		self._drag_acc = acc
		if steps ~= 0 then
			dlg:on_scroll(steps)
		end
	end
end

function Host:reset_drag()
	self._drag_acc = 0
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
	if self._dismiss:handle_outside(x, y) then
		return true
	end
	if dlg.handle_click then
		return dlg:handle_click(x, y, prompt, session, on_cycle_tod, on_return_to_create)
	end
	return false
end

function Host:reset()
	self._debug:close()
	self._extcmd:reset()
	self._drag_acc = 0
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
	local self <const> = setmetatable(table_create(0, 7), Host)
	self._drag_acc = 0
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
		local menu <const> = menu_dlg.new(ui_layout, draw_ctx, session, prompt, shared, is_menu)
		local text <const> = text_dlg.new(ui_layout, draw_ctx, session, prompt, shared, is_text)
		local extcmd <const> = extcmd_dlg.new(ui_layout, draw_ctx, session, prompt, blink_sig, shared, is_extcmd)
		local exited <const> = exited_dlg.new(ui_layout, draw_ctx, session, is_exited)

		registry.debug = dbg
		registry.menu = menu
		registry.text = text
		registry.extcmd = extcmd
		registry.exited = exited

		S.effect(function()
			local ps <const> = prompt.state_sig()
			if ps and (MODAL_KINDS[ps.kind] or ps.targeting) then
				dbg:close()
			end
		end)

		local active_hint_key_sig <const> = S.memo(function()
			local k <const> = active_kind_sig()
			local dlg <const> = k and registry[k] or nil
			return dlg and dlg.HINT_KEY or nil
		end)

		local dismiss <const> = V.dismiss_scope()
		dismiss:register {
			priority = 100,
			active = is_debug,
			refs = { dbg._rects.modal },
			on_dismiss = function() dbg:close() end,
		}
		dismiss:register {
			priority = 100,
			active = is_extcmd,
			refs = { extcmd._rects.modal },
			on_dismiss = function() session:send_ext_cmd(-1) end,
		}
		dismiss:register {
			priority = 100,
			active = is_text,
			refs = { text._rects.modal },
			on_dismiss = function() session:send_key(32) end,
		}
		dismiss:register {
			priority = 100,
			active = is_menu,
			refs = { menu._rects.modal },
			on_dismiss = function() session:send_menu(nil) end,
		}

		self._debug = dbg
		self._extcmd = extcmd
		self._registry = registry
		self._dismiss = dismiss
		self.active_kind_sig = active_kind_sig
		self.active_hint_key_sig = active_hint_key_sig
	end)
	return self
end

return host_mod
