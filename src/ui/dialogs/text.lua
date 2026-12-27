-- Style C Ancient Scroll / Engraving / Tombstone / Encyclopedia / Codex / History Reader.
-- Declarative reactive Yoga tree (ui.view + ui.signal) driven directly by prompt.state_sig,
-- with touch drag-to-scroll and auto-scroll-to-bottom on ^P message history.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local quad <const> = matquad.quad
local Box <const> = V.Box

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local COL_SCROLL_WELL <const> = 0xeb10162c
local COL_SCROLL_INK  <const> = 0xfff4ecd8
local COL_STONE_WELL  <const> = 0xf4161b28
local COL_STONE_RIM   <const> = 0xff8c96ae
local COL_STONE_INK   <const> = 0xffdce4f4

local MAX_ROWS <const> = 40
local SPEC <const> = {
	max_w = 720,
	max_h = 560,
	row_h = 22,
	compact_row_h = 18,
	extra_top = 0,
	body_pad = "8 14 8 14",
	body_pad_x = 28,
	body_pad_y = 16,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "row_" .. i
end

local EMPTY_PAGE <const> = {
	scroll = 0,
	count = 0,
	max_scroll = 0,
	row_hs = {},
	lines = nil,
	total = 0,
	center_x = 0,
	art_w = 0,
	is_tomb = false,
}

local function detect_reader_mode(ps, raw_lines)
	local tk <const> = ps and ps.text_kind or nil
	local tag <const> = ps and ps.text_tag or ""
	if tk == "tombstone" then
		return "tombstone", "hud.reader.tombstone"
	elseif tk == "history" then
		return "history", "hud.reader.history"
	elseif tk == "help" then
		return "help", "hud.reader.help"
	elseif tk == "encyclopedia" then
		return "scroll", "hud.reader.encyclopedia"
	end
	local n <const> = raw_lines and #raw_lines or 0
	local scan <const> = math_min(n, 16)
	local has_rip_top, has_rip_word = false, false
	local has_engr = false
	local has_ency = false
	for i = 1, scan do
		local t <const> = raw_lines[i] and raw_lines[i].text or ""
		if t ~= "" then
			local low <const> = string_lower(t)
			if string_find(t, "----------", 1, true) then
				has_rip_top = true
			end
			if string_find(t, "REST", 1, true) or string_find(t, "PEACE", 1, true) then
				has_rip_word = true
			end
			if i <= 3 and (string_find(low, "engraving", 1, true)
				or string_find(low, "written in the dust", 1, true)
				or string_find(low, "burned into the floor", 1, true)
				or string_find(low, "etched into", 1, true)) then
				has_engr = true
			end
			if i <= 4 and (string_find(low, "encyclopedia", 1, true)
				or string_find(low, "from the ", 1, true)) then
				has_ency = true
			end
		end
	end
	if has_rip_top and has_rip_word then
		return "tombstone", "hud.reader.tombstone"
	end
	if has_engr then
		return "scroll", "hud.reader.engraving"
	end
	if has_ency or tag == "data" then
		return "scroll", "hud.reader.encyclopedia"
	end
	if tk == "scroll" or n >= 4 then
		return "scroll", "hud.reader.scroll"
	end
	return "default", "modal.default_title"
end

local function is_heading_line(entry)
	if not entry then
		return false
	end
	if (entry.attr or 0) ~= 0 then
		return true
	end
	local t <const> = entry.text or ""
	return string_match(t, "^%s*[=%-%*][=%-%*][=%-%*]+") ~= nil
end

local function draw_scroll_rod(batch, x, y, w, vw)
	local rx <const> = math_max(2, x - 6)
	local rw <const> = math_min(vw - rx - 2, w + 12)
	if rw < 24 then
		return
	end
	-- Outer dark ink silhouette
	batch:add(quad(rw + 2, 7, pui.INK), rx - 1, y - 1)
	-- Antique gold turned wooden/brass roller rod
	batch:add(quad(rw, 1, pui.GOLD_HI), rx, y)
	batch:add(quad(rw, 2, pui.GOLD), rx, y + 1)
	batch:add(quad(rw, 2, pui.GOLD_DK), rx, y + 3)
	-- Turned end-knobs extending 1px taller top & bottom like genuine scroll spindles
	batch:add(quad(5, 9, pui.INK), rx - 2, y - 2)
	batch:add(quad(3, 7, pui.GOLD), rx - 1, y - 1)
	batch:add(quad(2, 1, pui.GOLD_HI), rx - 1, y)
	batch:add(quad(5, 9, pui.INK), rx + rw - 3, y - 2)
	batch:add(quad(3, 7, pui.GOLD), rx + rw - 2, y - 1)
	batch:add(quad(2, 1, pui.GOLD_HI), rx + rw - 1, y)
end

local function line_height(ctx, mono_font, fs, min_row_h, entry, tw)
	local text <const> = (entry and entry.text) or ""
	if text == "" then
		return math_floor(min_row_h * 0.72)
	end
	local h <const> = ctx:measure_height(mono_font, fs, text, tw, 240)
	return math_max(min_row_h, h + 3)
end

local function tomb_line_height(ctx, mono_font, fs, min_row_h, entry, tw)
	if entry and entry.is_art then
		return min_row_h
	end
	return line_height(ctx, mono_font, fs, min_row_h, entry, tw)
end

-- Split NetHack outrip() + end.c summary lines into centered fixed-pitch monument art
-- (trimming shared leading margin so it fits cleanly on 320px viewports) and wrapped prose.
local function prepare_tombstone_lines(ctx, mono_font, fs, raw_lines, list_w)
	local total <const> = #raw_lines
	local scan <const> = math_min(total, 24)
	local art_end = 0
	for i = 1, scan do
		local t <const> = raw_lines[i] and raw_lines[i].text or ""
		if string_find(t, "_)/", 1, true) or string_find(t, "|_)", 1, true) then
			art_end = i
		end
	end
	if art_end == 0 then
		for i = 1, scan do
			local t <const> = raw_lines[i] and raw_lines[i].text or ""
			if string_find(t, "----------", 1, true) or string_match(t, "^%s*[|/\\]") then
				art_end = i
			end
		end
	end
	local min_indent = 1000
	for i = 1, art_end do
		local t <const> = raw_lines[i] and raw_lines[i].text or ""
		if t ~= "" then
			local lead <const> = string_match(t, "^( *)")
			if lead and #lead < min_indent then
				min_indent = #lead
			end
		end
	end
	if min_indent == 1000 then
		min_indent = 0
	end
	local out <const> = table_create(total, 0)
	local max_art_w = 0
	for i = 1, total do
		local raw <const> = raw_lines[i]
		local text <const> = raw and raw.text or ""
		if i <= art_end then
			local trimmed <const> = (min_indent > 0 and #text >= min_indent) and string_sub(text, min_indent + 1) or text
			if trimmed ~= "" then
				local lw <const> = ctx:measure_width(mono_font, fs, trimmed)
				if lw > max_art_w then
					max_art_w = lw
				end
			end
			out[i] = { text = trimmed, attr = raw and raw.attr or 0, is_art = true }
		else
			out[i] = { text = text, attr = raw and raw.attr or 0, is_art = false }
		end
	end
	local center_x <const> = math_max(0, (list_w - max_art_w) // 2)
	return out, center_x, max_art_w
end

local TextDialog <const> = {}
TextDialog.__index = TextDialog

function TextDialog:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function TextDialog:reset_touch_drag()
	self._drag_accum = 0
end

function TextDialog:on_touch_drag(dy_px)
	if not dy_px or dy_px == 0 then
		return
	end
	local step_px <const> = math_max(14, self._m.row_h())
	local acc = (self._drag_accum or 0) + dy_px
	-- Dragging finger upward (dy < 0) scrolls content downward (+delta).
	while acc <= -step_px do
		acc = acc + step_px
		self:on_scroll(1)
	end
	while acc >= step_px do
		acc = acc - step_px
		self:on_scroll(-1)
	end
	self._drag_accum = acc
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
	local rm <const> = r.modal
	local rh <const> = r.header
	local rt <const> = r.title
	local rf <const> = r.footer
	local r_body <const> = r.body
	local mode_info <const> = self._mode()
	local mode <const> = mode_info.mode
	local vw <const>, vh <const> = m.vw(), m.vh()

	-- Style C Modal Frame tailored to Scroll / Tombstone / Chronicle / Codex
	batch:add(quad(vw, vh, UI.modal_dim), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	if mode == "scroll" then
		draw_scroll_rod(batch, rm.x, rm.y - 3, rm.w, vw)
		draw_scroll_rod(batch, rm.x, rm.y + rm.h - 3, rm.w, vw)
		batch:add(quad(r_body.w - 8, r_body.h - 4, COL_SCROLL_WELL), r_body.x + 4, r_body.y + 2)
		pui.outline_rect(batch, r_body.x + 4, r_body.y + 2, r_body.w - 8, r_body.h - 4, pui.GOLD_DK)
	elseif mode == "tombstone" then
		batch:add(quad(r_body.w - 8, r_body.h - 4, COL_STONE_WELL), r_body.x + 4, r_body.y + 2)
		pui.outline_rect(batch, r_body.x + 4, r_body.y + 2, r_body.w - 8, r_body.h - 4, COL_STONE_RIM)
	else
		-- Uniform deep indigo reading well for History / Help / Codex (no mid-body seam)
		batch:add(quad(r_body.w - 8, r_body.h - 4, COL_SCROLL_WELL), r_body.x + 4, r_body.y + 2)
		pui.outline_rect(batch, r_body.x + 4, r_body.y + 2, r_body.w - 8, r_body.h - 4, pui.TRIM)
	end

	-- Ornate header separator + title
	batch:add(quad(rh.w - 16, 1, pui.GOLD_DK), rh.x + 8, rh.y + rh.h - 1)
	batch:add(matclip.rect(rt.w, rt.h), rt.x, rt.y)
	pui.shadow_text(batch, ctx, ui_font, m.title_fs(), self._title(), rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	batch:add(matclip.rect())

	local p <const> = self._page()
	local lines <const> = p.lines
	local fs <const> = p.is_tomb and math_min(m.fs(), 12) or m.fs()
	local base_col <const> = (mode == "scroll") and COL_SCROLL_INK
		or (mode == "tombstone") and COL_STONE_INK
		or UI.text

	batch:add(matclip.rect(r_body.w, r_body.h), r_body.x, r_body.y)
	if lines and p.count > 0 then
		for i = 1, p.count do
			local entry <const> = lines[p.scroll + i]
			if not entry then break end
			local text <const> = entry.text or ""
			if text ~= "" then
				local rr <const> = r[ROW_IDS[i]]
				local is_art <const> = p.is_tomb and entry.is_art == true
				local col <const> = (not p.is_tomb and is_heading_line(entry)) and pui.GOLD_HI or base_col
				local rx <const> = is_art and (rr.x + p.center_x) or rr.x
				local rw <const> = is_art and math_max(rr.w, p.art_w + 4) or rr.w
				batch:add(ctx:make_text(mono_font, fs, col, ALIGN_LT, text, rw, rr.h), rx, rr.y + 1)
			end
		end
	end
	batch:add(matclip.rect())

	-- Style C footer divider + controls
	batch:add(quad(rf.w - 16, 1, pui.GOLD_DK), rf.x + 8, rf.y)
	local has_sc <const> = self._scroll_ui.has_scroll()
	if has_sc then
		pui.btn(batch, ctx, r.page_up, "▲", hover_x, hover_y, mono_font, 11, "indigo", true, nil)
		pui.btn(batch, ctx, r.page_down, "▼", hover_x, hover_y, mono_font, 11, "indigo", true, nil)
		local sc_info <const> = self._scroll_ui.scroll_info()
		if sc_info then
			local rs <const> = r.scroll_info
			if rs and rs.w >= 34 then
				batch:add(matclip.rect(rs.w, rs.h), rs.x, rs.y)
				pui.shadow_text(batch, ctx, ui_font, 11, sc_info, rs.x, rs.y, rs.w, rs.h, pui.SUB, pui.INK, ALIGN_LV)
				batch:add(matclip.rect())
			end
		end
	end
	local btn <const> = self._close_btn()
	pui.btn(batch, ctx, r.cancel, btn.label, hover_x, hover_y, ui_font, m.bfs(), "primary", true, nil)
end

local mod <const> = {}

function mod.new(layout, ctx, prompt, shared, is_active)
	local self <const> = setmetatable(table_create(0, 10), TextDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._set_scroll = set_scroll
	self._shared = shared
	self._drag_accum = 0

	local m <const> = shared.make_frame_metrics(layout, SPEC)

	local last_lines = nil
	local last_win = -1
	S.effect(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "text" then
			last_lines = nil
			last_win = -1
			self._drag_accum = 0
			return
		end
		if ps.lines ~= last_lines or ps.win ~= last_win then
			last_lines = ps.lines
			last_win = ps.win
			self._drag_accum = 0
			-- Auto-scroll to bottom when opening ^P message history so latest entries show immediately.
			set_scroll(ps.text_kind == "history" and -1 or 0)
		end
	end)

	local mode_memo <const> = S.memo(function()
		if not is_active() then
			return { mode = "default", title_key = "modal.default_title" }
		end
		local ps <const> = prompt.state_sig()
		local raw_lines <const> = ps and ps.lines or nil
		local mode <const>, title_key <const> = detect_reader_mode(ps, raw_lines)
		return { mode = mode, title_key = title_key }
	end)

	local tomb_raw, tomb_font, tomb_fs, tomb_w = nil, 0, 0, 0
	local tomb_lines, tomb_cx, tomb_aw = nil, 0, 0

	local page <const> = S.memo(function()
		if not is_active() then
			tomb_raw, tomb_lines = nil, nil
			return EMPTY_PAGE
		end
		local ps <const> = prompt.state_sig()
		local raw_lines <const> = ps and ps.lines or nil
		local raw_total <const> = raw_lines and #raw_lines or 0
		if raw_total == 0 then
			tomb_raw, tomb_lines = nil, nil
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
		local mode <const> = mode_memo().mode
		local is_tomb <const> = (mode == "tombstone")
		local fs <const> = is_tomb and math_min(m.fs(), 12) or m.fs()
		local rh_min <const> = is_tomb and math_min(m.row_h(), 16) or m.row_h()
		local list_w <const> = m.list_w()
		local center_x, art_w = 0, 0
		if is_tomb then
			if tomb_raw ~= lines or tomb_font ~= mono_font or tomb_fs ~= fs or tomb_w ~= list_w then
				tomb_raw, tomb_font, tomb_fs, tomb_w = lines, mono_font, fs, list_w
				tomb_lines, tomb_cx, tomb_aw = prepare_tombstone_lines(ctx, mono_font, fs, lines, list_w)
			end
			lines, center_x, art_w = tomb_lines, tomb_cx, tomb_aw
		else
			tomb_raw, tomb_lines = nil, nil
		end

		local req_sc <const> = scroll_sig()
		local eff_sc <const> = (req_sc < 0) and total or req_sc
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			eff_sc, total, m.body_h(), row_hs, lines,
			is_tomb and tomb_line_height or line_height,
			ctx, mono_font, fs, rh_min, list_w)
		local cnt <const> = math_min(MAX_ROWS, cnt_raw)
		return {
			scroll = sc,
			count = cnt,
			max_scroll = max_sc,
			row_hs = row_hs,
			lines = lines,
			total = total,
			center_x = center_x,
			art_w = art_w,
			is_tomb = is_tomb,
		}
	end)

	local title <const> = S.memo(function() return lang.t(mode_memo().title_key) end)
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
	self._mode = mode_memo
	self._page = page
	self._title = title
	self._close_btn = close_btn
	self._scroll_ui = scroll_ui
	self._rects = tree.rects
	return self
end

return mod
