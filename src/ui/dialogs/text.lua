-- Warm Parchment Scroll Reader (Board 10): renders NetHack opening lore scrolls, help/cmdhelp
-- files, tutorial docs, and endgame disclosures on warm parchment with protruding wooden/gold
-- rollers, sepia ink, crimson tag pill, vermilion seal stamp, and full ZH/JP/EN localization.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_match <const> = string.match
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box

local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local MAX_ROWS <const> = 40
local SPEC <const> = {
	max_w = 600,
	max_h = 380,
	row_h = 22,
	compact_row_h = 20,
	extra_top = 22,
	body_pad = "8 18 8 18",
	body_pad_x = 36,
	body_pad_y = 16,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do ROW_IDS[i] = "row_" .. i end

local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, lines = nil, total = 0 }
local EMPTY_DOC <const> = { lines = nil, is_enc = false, is_topten = false }

local function wrapped_line_height(_ctx, _ui_font, _fs, min_row_h, entry, _tw)
	return (entry and entry.h) or min_row_h
end

local TextDialog <const> = {
	HINT_KEY = "hud.hint.modal_text",
}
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
	if pt_in(x, y, r.hdr_close) or pt_in(x, y, r.cancel) then
		session:send_key(32)
		return true
	end
	local btn <const> = self._close_btn()
	if btn.show_skip and pt_in(x, y, r.skip_btn) then
		session:skip_endgame_disclosure()
		return true
	end
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	return pt_in(x, y, r.modal)
end

function TextDialog:draw(batch, ctx, hover_x, hover_y, _mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then return end
	local m <const> = self._m
	local shared <const> = self._shared
	local rm <const> = r.modal

	-- Warm parchment scroll frame with protruding wooden/gold rollers & vermilion seal bottom-left (Mockup 6B)
	batch:add(matquad.quad(m.vw(), m.vh(), pui.BACKDROP), 0, 0)
	pui.parchment_scroll(batch, ctx, ui_font, rm, lang.t("hud.parchment_seal"), false)

	-- Header inside parchment: crimson tag pill + sepia title + geometrically centered close 'x'
	-- Uses exact Yoga rects (modal_pad clears top/bottom rollers) so draw == hit_test pixel-for-pixel!
	local rh <const> = r.header
	local rt <const> = r.title
	local tag_lbl <const> = lang.t("hud.parchment_tag")
	local tag_w <const> = math_max(38, ctx:ui_text_width(tag_lbl, 10) + 12)
	pui.badge(batch, ctx, ui_font, 10, rt.x, rt.y + ((rt.h - 18) // 2), tag_w, 18, tag_lbl, pui.SEAL, pui.GOLD, pui.PRI_TXT)
	batch:add(matclip.rect(math_max(20, rt.w - tag_w - 8), rt.h), rt.x + tag_w + 8, rt.y)
	batch:add(ctx:make_text(ui_font, m.title_fs(), pui.PARCH_INK, ALIGN_LV, self._title(), math_max(20, rt.w - tag_w - 8), rt.h), rt.x + tag_w + 8, rt.y)
	batch:add(matclip.rect())
	if r.hdr_close and r.hdr_close.w > 0 then
		pui.icon_close(batch, r.hdr_close, pt_in(hover_x, hover_y, r.hdr_close), true)
	end
	batch:add(matquad.quad(rh.w - 24, 1, pui.PARCH_RIM), rh.x + 12, rh.y + rh.h)

	-- Sepia ink prose body
	local p <const> = self._page()
	local lines <const> = p.lines
	local r_body <const> = r.body
	local fs <const> = m.fs()

	batch:add(matclip.rect(r_body.w - 10, r_body.h), r_body.x, r_body.y)
	if lines and p.count > 0 then
		for i = 1, p.count do
			local entry <const> = lines[p.scroll + i]
			if not entry then break end
			local text <const> = entry.text or ""
			if text ~= "" then
				local rr <const> = r[ROW_IDS[i]]
				batch:add(ctx:make_text(ui_font, fs, pui.PARCH_INK, ALIGN_LT, text, rr.w, rr.h), rr.x, rr.y + 1)
			end
		end
	end
	batch:add(matclip.rect())

	local btn <const> = self._close_btn()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, self._scroll_ui.has_scroll(), self._scroll_ui.scroll_info(), ui_font, p, true)
	if btn.show_skip and r.skip_btn and r.skip_btn.w > 0 then
		pui.btn(batch, ctx, ui_font, m.bfs(), r.skip_btn, btn.skip_lbl, false, pt_in(hover_x, hover_y, r.skip_btn))
	end
	pui.btn(batch, ctx, ui_font, m.bfs(), r.cancel, btn.label, true, pt_in(hover_x, hover_y, r.cancel))
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, shared, is_active)
	local self <const> = setmetatable(table_create(0, 9), TextDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._set_scroll = set_scroll
	self._shared = shared

	local m <const> = shared.make_frame_metrics(layout, SPEC)

	local last_lines, last_win = nil, -1
	S.effect(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "text" then
			last_lines, last_win = nil, -1
			return
		end
		if ps.lines ~= last_lines or ps.win ~= last_win then
			last_lines, last_win = ps.lines, ps.win
			set_scroll(0)
		end
	end)

	local disp_file_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		return snap and snap.display_file or nil
	end)
	local role_code_sig <const> = S.memo(function()
		return session:role_code()
	end)
	local endgame_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		return snap ~= nil and snap.in_endgame == true
	end)
	local outrip_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		return snap and snap.outrip or nil
	end)

	-- Single-pass scroll localization + classification (avoids double encyclopedia scan and unrelated snap_sig churn).
	local doc_vm <const> = S.memo(function()
		if not is_active() then return EMPTY_DOC end
		local ps <const> = prompt.state_sig()
		local raw <const> = ps and ps.lines
		if not raw or #raw == 0 then return EMPTY_DOC end
		local _ <const> = lang.current()
		local hero_name <const> = session:hero_display_name()
		if ps.is_prevmsg then
			-- Reuse session.history_sig() and per-entry L.message(..., custom_names) directly
			-- so #prevmsg matches Chronicle bit-for-bit across renames, duplicates, and language switches.
			local hist <const> = session.history_sig()
			local touch <const> = m.touch_ui()
			local is_tut <const> = session:is_tutorial()
			local rc <const> = role_code_sig()
			if hist and #hist > 0 then
				local hn <const> = #hist
				local out <const> = table_create(hn, 0)
				for i = 1, hn do
					local entry <const> = hist[i]
					out[i] = {
						attr = 0,
						text = L.message(entry.text or "", touch, is_tut, rc, hero_name, false, entry.custom_names or ""),
					}
				end
				return { lines = out, is_enc = false, is_topten = false }
			end
			local rn <const> = #raw
			local out <const> = table_create(rn, 0)
			for i = 1, rn do
				local entry <const> = raw[i]
				out[i] = {
					attr = (entry and entry.attr) or 0,
					text = L.message((entry and entry.text) or "", touch, is_tut, rc, hero_name, false, ""),
				}
			end
			return { lines = out, is_enc = false, is_topten = false }
		end
		local is_topten = false
		for i = 1, math_min(4, #raw) do
			if raw[i] and raw[i].text and string_match(raw[i].text, "No%s+Points") then
				is_topten = true
				break
			end
		end
		local rip <const> = outrip_sig()
		local rip_ctx <const> = rip and {
			rip = rip,
			hero_name = hero_name,
		} or nil
		local lines <const>, is_enc <const> = L.scroll_lines(raw, disp_file_sig(), role_code_sig(), m.touch_ui(), rip_ctx, hero_name)
		return { lines = lines, is_enc = is_enc == true, is_topten = is_topten }
	end)

	-- Expand paragraphs into native visual lines using Soluna's mattext.block layout so
	-- long encyclopedia/lore entries paginate smoothly line-by-line on every viewport (incl. 320x240).
	local wrapped_lines <const> = S.memo(function()
		if not is_active() then return nil end
		local lines <const> = doc_vm().lines
		local n <const> = lines and #lines or 0
		if n == 0 then return nil end
		local ui_font <const> = ctx.ui_font()
		if ui_font <= 0 then return nil end
		local fs <const> = m.fs()
		local min_row_h <const> = m.row_h()
		local tw <const> = m.list_w()
		local blank_h <const> = math_floor(min_row_h * 0.65)
		local out <const> = table_create(n * 2, 0)
		local on = 0
		for i = 1, n do
			local entry <const> = lines[i]
			local text <const> = (entry and entry.text) or ""
			if text == "" then
				on = on + 1
				out[on] = { text = "", h = blank_h }
			else
				local segs <const>, lh <const> = ctx:wrap_lines(ui_font, fs, text, tw)
				if segs then
					local sn <const> = #segs
					for k = 1, sn do
						on = on + 1
						out[on] = { text = segs[k], h = (k == sn) and (lh + 3) or lh }
					end
				else
					on = on + 1
					out[on] = { text = text, h = math_max(min_row_h, lh + 2) }
				end
			end
		end
		return out
	end)

	local page <const> = S.memo(function()
		if not is_active() then return EMPTY_PAGE end
		local lines <const> = wrapped_lines()
		local total <const> = lines and #lines or 0
		if total == 0 then return EMPTY_PAGE end
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, m.body_h(), row_hs, lines,
			wrapped_line_height, ctx, 0, m.fs(), m.row_h(), m.list_w())
		return {
			scroll = sc,
			count = math_min(MAX_ROWS, cnt_raw),
			max_scroll = max_sc,
			row_hs = row_hs,
			lines = lines,
			total = total,
		}
	end)

	local title <const> = S.memo(function()
		local _ <const> = lang.current()
		local d <const> = doc_vm()
		if d.is_topten then
			return lang.t("end.topten_title")
		end
		if d.is_enc then
			return lang.t("nh.scroll.encyclopedia_title")
		end
		return lang.t("modal.default_title")
	end)

	local close_btn <const> = S.memo(function()
		local _ <const> = lang.current()
		local endgame <const> = endgame_sig()
		local bfs <const> = m.bfs()
		local lbl <const> = lang.t(endgame and "end.next" or "hud.scroll_close")
		local w <const> = math_max(68, ctx:ui_text_width(lbl, bfs) + 20)
		local skip_lbl, skip_w = nil, 0
		if endgame then
			skip_lbl = lang.t("end.skip_tomb")
			skip_w = math_max(84, ctx:ui_text_width(skip_lbl, bfs) + 16)
		end
		return {
			label = lbl,
			w = w,
			show_skip = endgame,
			skip_lbl = skip_lbl,
			skip_w = skip_w,
			total_w = w + (endgame and (skip_w + 6) or 0),
		}
	end)
	local right_w <const> = S.memo(function() return close_btn().total_w end)
	local scroll_ui <const> = shared.make_scroll_state(m, ctx, page, right_w)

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
		Box {
			id = "skip_btn",
			width = S.memo(function() return close_btn().skip_w end),
			height = m.btn_h,
			display = S.memo(function() return close_btn().show_skip and "flex" or "none" end),
		},
		Box { id = "cancel", width = S.memo(function() return close_btn().w end), height = m.btn_h },
	}
	local ready <const> = S.memo(function()
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, nil, SPEC.body_pad, "12 0 10 0", true)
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
