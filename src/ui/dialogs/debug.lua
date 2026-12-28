-- Wizard (-D) debug action dialog.
-- Declarative reactive Yoga tree (ui.view + ui.signal) with cached integer rects and direct hit-testing.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_gsub <const> = string.gsub
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local COL_DBG_HOV <const> = 0xd82a1c4c
local COL_DBG_ALT <const> = 0x38162042

local SPEC <const> = {
	max_w = 500,
	max_h = 440,
	row_h = 26,
	compact_row_h = 22,
	extra_top = 0,
	body_pad = "8 14 8 14",
	body_pad_x = 28,
	body_pad_y = 16,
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
local TOTAL <const> = #ACTIONS

local ROW_IDS <const> = table_create(TOTAL, 0)
local KEY_IDS <const> = table_create(TOTAL, 0)
local LBL_IDS <const> = table_create(TOTAL, 0)
for i = 1, TOTAL do
	ROW_IDS[i] = "row_" .. i
	KEY_IDS[i] = "r" .. i .. "_key"
	LBL_IDS[i] = "r" .. i .. "_lbl"
end

local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, total = TOTAL }

local DebugDialog <const> = {}
DebugDialog.__index = DebugDialog

function DebugDialog:_execute(act, session, on_cycle_tod)
	if not act then return end
	if act.cycle_tod then
		if on_cycle_tod then on_cycle_tod() end
		return
	end
	if not session:is_command() then
		return
	end
	self:close()
	if act.ctrl_byte then
		session:send_key(act.ctrl_byte)
	elseif act.ext_name then
		session:request_ext_cmd(act.ext_name)
	end
end

function DebugDialog:toggle(prompt, session, inp)
	if not session.debug or not session.started then
		return
	end
	if self.open_sig() then
		self:close()
	elseif prompt.command or (session.paused and prompt.kind ~= "exited" and not prompt.targeting) then
		S.begin_batch()
		self._set_scroll(0)
		self._set_open(true)
		S.end_batch()
		session:reset_idle()
		if inp then inp:clear_hold() end
	end
end

function DebugDialog:close()
	if self.open_sig() then
		S.begin_batch()
		self._set_open(false)
		self._set_scroll(0)
		S.end_batch()
	end
end

function DebugDialog:on_scroll(delta)
	local p <const> = self._page()
	local nxt <const> = math_max(0, math_min(p.max_scroll, p.scroll + delta))
	if nxt == p.scroll then
		return false
	end
	self._set_scroll(nxt)
	return true
end

function DebugDialog:on_key(keycode, _prompt, _session, _on_quit, is_repeat)
	local p <const> = self._page()
	local step <const> = math_max(1, p.count - 2)
	if keycode == input_mod.K_UP then
		self:on_scroll(-1)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step)
	elseif not is_repeat and keycode == input_mod.K_ESCAPE then
		self:close()
	end
	return true, nil
end

function DebugDialog:on_char(_codepoint, ch, _prompt, session, on_cycle_tod, is_repeat)
	if is_repeat then
		return true
	end
	for i = 1, TOTAL do
		if ACTIONS[i].ch == ch then
			self:_execute(ACTIONS[i], session, on_cycle_tod)
			return true
		end
	end
	return true
end

function DebugDialog:handle_click(x, y, _prompt, session, on_cycle_tod)
	local r <const> = self._rects
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	if pt_in(x, y, r.cancel) then
		self:close()
		return true
	end
	local p <const> = self._page()
	for i = 1, p.count do
		local rr <const> = r[ROW_IDS[i]]
		if pt_in(x, y, rr) then
			self:_execute(ACTIONS[p.scroll + i], session, on_cycle_tod)
			return true
		end
	end
	return pt_in(x, y, r.modal)
end

function DebugDialog:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then
		return
	end
	local m <const> = self._m
	local copy <const> = self._copy()
	local shared <const> = self._shared
	shared.draw_frame(batch, ctx, m.vw(), m.vh(), r, copy.title, m.title_fs(), ui_font, pui.VIOLET)

	local p <const> = self._page()
	local r_body <const> = r.body
	local fs <const> = m.fs()
	local wiz_ok <const> = self._can_wiz()
	local labels <const> = copy.labels
	local has_sc <const> = self._scroll_ui.has_scroll()

	shared.draw_body_trough(batch, r_body, pui.VIOLET_RIM, nil, has_sc and p or nil)

	batch:add(matclip.rect(math_max(0, r_body.w - 20), math_max(0, r_body.h - 8)), r_body.x + 10, r_body.y + 4)
	local show_keys <const> = not m.touch_ui()
	for i = 1, p.count do
		local idx <const> = p.scroll + i
		local act <const> = ACTIONS[idx]
		if not act then break end
		local rr <const> = r[ROW_IDS[i]]
		local rk <const> = r[KEY_IDS[i]]
		local rl <const> = r[LBL_IDS[i]]
		local enabled <const> = act.cycle_tod == true or wiz_ok
		local hovered <const> = enabled and pt_in(hover_x, hover_y, rr)
		if hovered then
			pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, COL_DBG_HOV)
			pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.VIOLET_RIM)
		elseif (i % 2) == 0 then
			pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, COL_DBG_ALT)
		end
		if show_keys and rk and rk.w > 0 then
			pui.shadow_text(batch, ctx, mono_font, fs, act.key_label, rk.x, rk.y, rk.w, rk.h, enabled and pui.VIOLET or pui.MUTED, enabled and pui.INK or nil, ALIGN_LV)
		end
		pui.shadow_text(batch, ctx, ui_font, fs, labels[idx], rl.x, rl.y, rl.w, rl.h, enabled and (hovered and pui.GOLD_HI or pui.TXT) or pui.MUTED, enabled and pui.INK or nil, ALIGN_LV)
	end
	batch:add(matclip.rect())

	local btn <const> = self._cancel_btn()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, has_sc, self._scroll_ui.scroll_info(), mono_font, ui_font, p.scroll > 0, p.scroll < p.max_scroll)
	pui.btn(batch, ctx, r.cancel, btn.label, hover_x, hover_y, ui_font, m.bfs(), "subtle", true, nil)
end

local mod <const> = {}

function mod.new(layout, ctx, prompt, shared, open_sig, set_open, is_active_fn)
	local self <const> = setmetatable(table_create(0, 10), DebugDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self.open_sig = open_sig
	self._set_open = set_open
	self._set_scroll = set_scroll
	self._shared = shared

	local is_active <const> = is_active_fn or open_sig
	local can_wiz <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		return ps ~= nil and ps.command == true
	end)
	local m <const> = shared.make_frame_metrics(layout, SPEC)
	local page <const> = S.memo(function()
		if not is_active() then
			return EMPTY_PAGE
		end
		local vis <const> = math_max(1, math_floor(m.body_h() / m.row_h()))
		local max_sc <const> = math_max(0, TOTAL - vis)
		local sc <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local cnt <const> = math_min(vis, TOTAL - sc)
		return { scroll = sc, count = cnt, max_scroll = max_sc, total = TOTAL }
	end)

	local copy <const> = S.memo(function()
		local touch <const> = m.touch_ui()
		local labels <const> = table_create(TOTAL, 0)
		for i = 1, TOTAL do
			local lbl = lang.t(ACTIONS[i].label_key)
			if touch then
				lbl = string_gsub(lbl, "%s*[%[(][^%]%)]*[%])]$", "")
			end
			labels[i] = lbl
		end
		return {
			title = lang.t("modal.debug_title"),
			labels = labels,
		}
	end)

	local has_scroll <const> = S.memo(function()
		local p <const> = page()
		return p.total > 0 and (p.scroll > 0 or p.count < p.total)
	end)
	local cancel_btn <const> = shared.make_single_close_btn(m, ctx, "modal.cancel", "modal.cancel_s", has_scroll)
	local cancel_w <const> = S.memo(function() return cancel_btn().w end)
	local scroll_ui <const> = shared.make_scroll_state(m, ctx, page, cancel_w)

	local key_col_w <const> = S.memo(function()
		if m.touch_ui() then
			return 0
		end
		return math_max(28, ctx:mono_text_width("w -", m.fs()) + 8)
	end)

	local body_children <const> = table_create(TOTAL, 0)
	for i = 1, TOTAL do
		local idx <const> = i
		body_children[i] = Row {
			id = ROW_IDS[i],
			width = "100%",
			height = m.row_h,
			padding = "0 6 0 8",
			alignItems = "center",
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
			Box {
				id = KEY_IDS[i],
				width = key_col_w,
				height = "100%",
				display = S.memo(function() return m.touch_ui() and "none" or "flex" end),
			},
			Box { id = LBL_IDS[i], flex = 1, height = "100%" },
		}
	end

	local footer_right <const> = {
		Box { id = "cancel", width = cancel_w, height = m.btn_h },
	}
	local ready <const> = S.memo(function()
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0 and ctx.mono_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, nil, SPEC.body_pad)
	local tree <const> = V.mount(view, { ready = ready })

	self._m = m
	self._page = page
	self._can_wiz = can_wiz
	self._copy = copy
	self._cancel_btn = cancel_btn
	self._scroll_ui = scroll_ui
	self._rects = tree.rects
	return self
end

return mod
