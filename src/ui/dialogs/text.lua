-- Scrollable NetHack text / lore / help dialog with exact wrapped-line measurement.
-- Declarative reactive Yoga tree (ui.view + ui.signal) driven directly by prompt.state_sig.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local pt_in <const> = draw_mod.pt_in

local MAX_ROWS <const> = 40
local SPEC <const> = {
	max_w = 720,
	max_h = 560,
	row_h = 22,
	compact_row_h = 18,
	extra_top = 0,
	body_pad = "6 12 6 12",
	body_pad_x = 24,
	body_pad_y = 12,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "row_" .. i
end

local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, lines = nil, total = 0 }

local function line_height(ctx, mono_font, fs, min_row_h, entry, tw)
	local text <const> = (entry and entry.text) or ""
	if text == "" then
		return math_floor(min_row_h * 0.75)
	end
	local h <const> = ctx:measure_height(mono_font, fs, text, tw, 240)
	return math_max(min_row_h, h + 3)
end

local TextDialog <const> = {}
TextDialog.__index = TextDialog

function TextDialog:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function TextDialog:on_key(keycode, _prompt, session, _on_quit, is_repeat)
	local p <const> = self._page()
	local step <const> = math_max(1, p.count - 1)
	if keycode == input_mod.K_UP then
		self:on_scroll(-1)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step)
	elseif keycode == input_mod.K_SPACE or keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_ESCAPE then
		if not is_repeat then
			session:send_key(32)
		end
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	return true, nil
end

function TextDialog:on_char(_codepoint, ch, _prompt, session, _on_cycle_tod, is_repeat)
	if ch == "j" then
		self:on_scroll(1)
	elseif ch == "k" then
		self:on_scroll(-1)
	elseif not is_repeat and (ch == "q" or ch == "Q" or ch == " ") then
		session:send_key(32)
	end
	return true
end

function TextDialog:handle_click(x, y, _prompt, session)
	local r <const> = self._rects
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	if pt_in(x, y, r.cancel) then
		session:send_key(32)
		return true
	end
	return false
end

function TextDialog:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then
		return
	end
	local m <const> = self._m
	local shared <const> = self._shared
	shared.draw_frame(batch, ctx, m.vw(), m.vh(), r, self._title(), m.title_fs(), ui_font)

	local p <const> = self._page()
	local lines <const> = p.lines
	local r_body <const> = r.body
	local fs <const> = m.fs()

	batch:add(matclip.rect(r_body.w, r_body.h), r_body.x, r_body.y)
	if lines and p.count > 0 then
		for i = 1, p.count do
			local entry <const> = lines[p.scroll + i]
			if not entry then break end
			local text <const> = entry.text or ""
			if text ~= "" then
				local rr <const> = r[ROW_IDS[i]]
				batch:add(ctx:make_text(mono_font, fs, UI.text, ALIGN_LT, text, rr.w, rr.h), rr.x, rr.y + 1)
			end
		end
	end
	batch:add(matclip.rect())

	local btn <const> = self._close_btn()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, self._scroll_ui.has_scroll(), self._scroll_ui.scroll_info(), mono_font, ui_font)
	ctx:button(batch, r.cancel, btn.label, hover_x, hover_y, ui_font, m.bfs())
end

local mod <const> = {}

function mod.new(layout, ctx, prompt, shared, is_active)
	local self <const> = setmetatable(table_create(0, 8), TextDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._set_scroll = set_scroll
	self._shared = shared

	local m <const> = shared.make_frame_metrics(layout, SPEC)

	local last_lines = nil
	local last_win = -1
	S.effect(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "text" then
			last_lines = nil
			last_win = -1
			return
		end
		if ps.lines ~= last_lines or ps.win ~= last_win then
			last_lines = ps.lines
			last_win = ps.win
			set_scroll(0)
		end
	end)

	local page <const> = S.memo(function()
		if not is_active() then
			return EMPTY_PAGE
		end
		local ps <const> = prompt.state_sig()
		local raw_lines <const> = ps and ps.lines or nil
		local raw_total <const> = raw_lines and #raw_lines or 0
		if raw_total == 0 then
			return EMPTY_PAGE
		end
		-- On touch UI, replace NetHack's one-time keyboard farlook tip (dat/nhcore.lua:110)
		-- with touch-oriented targeting guidance (without touching lore/help/history).
		local lines = raw_lines
		if m.touch_ui() and raw_lines[1] and raw_lines[1].text == "Tip: Farlooking or selecting a map location" then
			lines = { { text = lang.t("hud.touch.farlook_tip") } }
		end
		local total <const> = #lines
		local mono_font <const> = ctx.mono_font()
		if mono_font <= 0 then
			return EMPTY_PAGE
		end
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, m.body_h(), row_hs, lines,
			line_height, ctx, mono_font, m.fs(), m.row_h(), m.list_w())
		local cnt <const> = math_min(MAX_ROWS, cnt_raw)
		return {
			scroll = sc,
			count = cnt,
			max_scroll = max_sc,
			row_hs = row_hs,
			lines = lines,
			total = total,
		}
	end)

	local title <const> = S.memo(function() return lang.t("modal.default_title") end)
	local has_scroll <const> = S.memo(function()
		local p <const> = page()
		return p.total > 0 and (p.scroll > 0 or p.count < p.total)
	end)
	local close_btn <const> = shared.make_single_close_btn(m, ctx, "modal.close", "modal.close_s", has_scroll)
	local close_w <const> = S.memo(function() return close_btn().w end)
	local scroll_ui <const> = shared.make_scroll_state(m, ctx, page, close_w)

	local body_children <const> = table_create(MAX_ROWS, 0)
	for i = 1, MAX_ROWS do
		local idx <const> = i
		body_children[i] = Box {
			id = ROW_IDS[i],
			width = "100%",
			height = S.memo(function()
				local p <const> = page()
				return idx <= p.count and (p.row_hs[idx] or m.row_h()) or 0
			end),
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
		}
	end

	local footer_right <const> = {
		Box { id = "cancel", width = close_w, height = m.btn_h },
	}
	local ready <const> = S.memo(function()
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0 and ctx.mono_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, nil, SPEC.body_pad)
	local tree <const> = V.mount(view, { ready = ready })

	self._m = m
	self._page = page
	self._title = title
	self._close_btn = close_btn
	self._scroll_ui = scroll_ui
	self._rects = tree.rects
	return self
end

return mod
