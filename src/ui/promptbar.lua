-- Floating message log & inline prompt card (yn, direction pad, ?/* menu, line, key).
-- Uses Soluna's native mattext layout engine for exact wrapped heights and zero hot-path allocs.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local draw_border <const> = draw_mod.border

local KEY_PAD <const> = {
	{ label = "NW", byte = string_byte("y") },
	{ label = "N",  byte = string_byte("k") },
	{ label = "NE", byte = string_byte("u") },
	{ label = "W",  byte = string_byte("h") },
	{ label = ".",  byte = string_byte(".") },
	{ label = "E",  byte = string_byte("l") },
	{ label = "SW", byte = string_byte("b") },
	{ label = "S",  byte = string_byte("j") },
	{ label = "SE", byte = string_byte("n") },
}

local function push_spec(out, n, label, action, byte_val, bw, primary)
	local idx <const> = n + 1
	local s = out[idx]
	if not s then
		s = table_create(0, 7)
		out[idx] = s
	end
	s.label, s.action, s.byte, s.w, s.primary = label, action, byte_val, bw, primary
	return idx
end

local PromptBar <const> = {}
PromptBar.__index = PromptBar

function PromptBar:_line_text(query, line_buf, blink)
	if self._lp_q ~= query or self._lp_buf ~= line_buf or self._lp_b ~= blink then
		self._lp_q = query
		self._lp_buf = line_buf
		self._lp_b = blink
		self._lp_str = query .. " " .. line_buf .. (blink and "_" or " ")
	end
	return self._lp_str
end

function PromptBar:_sync_yn(prompt)
	local q <const> = prompt.query or ""
	local resp_in <const> = prompt.resp or ""
	local def_in <const> = prompt.def or ""
	if self._yn_q == q and self._yn_resp_in == resp_in and self._yn_def_in == def_in then
		return
	end
	self._yn_q = q
	self._yn_resp_in = resp_in
	self._yn_def_in = def_in

	local resp = resp_in
	local def = def_in
	if #resp == 0 and #q > 0 then
		resp = string_match(q, "%[([A-Za-z0-9]+)%]%s*$")
			or string_match(q, "%[([A-Za-z0-9]+)%]%s*%([A-Za-z0-9]%)")
			or ""
		if #def == 0 then
			def = string_match(q, "%(([A-Za-z0-9])%)%s*$") or ""
		end
	end
	self._yn_def = def
	self._yn_is_dir = (#resp == 0 and #q > 0 and string_find(string_lower(q), "direction", 1, true) ~= nil)
	self._yn_has_star = (#resp == 0 and #q > 0 and string_find(q, "?*", 1, true) ~= nil)

	local chars <const> = self._yn_chars
	local cn = 0
	if #resp > 0 then
		local seen <const> = table_create(0, #resp)
		for i = 1, #resp do
			local b <const> = string_byte(resp, i)
			if b >= 33 and b <= 126 and not seen[b] then
				seen[b] = true
				local ch <const> = string_sub(resp, i, i)
				cn = cn + 1
				local item = chars[cn]
				if not item then
					item = table_create(0, 3)
					chars[cn] = item
				end
				item.ch = ch
				item.byte = b
				item.primary = (ch == def or (#def == 0 and i == 1))
			end
		end
	end
	self._yn_char_count = cn
end

function PromptBar:_layout_buttons(pkind, prompt, x0, y0, max_w, compact)
	local out <const> = self._specs
	local n = 0
	local btn_h <const> = compact and 24 or 26
	local gap <const> = compact and 4 or 6

	if pkind == "yn" then
		self:_sync_yn(prompt)
		local cn <const> = self._yn_char_count
		if cn > 0 then
			local chars <const> = self._yn_chars
			local cw <const> = compact and 30 or 36
			for i = 1, cn do
				local c <const> = chars[i]
				n = push_spec(out, n, c.ch, "key", c.byte, cw, c.primary)
			end
		elseif self._yn_is_dir then
			local dw <const> = compact and 28 or 34
			for i = 1, #KEY_PAD do
				local d <const> = KEY_PAD[i]
				n = push_spec(out, n, d.label, "key", d.byte, dw, false)
			end
		elseif self._yn_has_star then
			local cw <const> = compact and 32 or 38
			n = push_spec(out, n, "?", "key", string_byte("?"), cw, true)
			n = push_spec(out, n, "*", "key", string_byte("*"), cw, false)
		else
			local def <const> = self._yn_def
			if #def > 0 then
				n = push_spec(out, n, def, "key", string_byte(def, 1), compact and 34 or 42, true)
			end
			n = push_spec(out, n, lang.t("prompt.ok"), "key", 13, compact and 42 or 54, #def == 0)
		end
		n = push_spec(out, n, lang.t("prompt.cancel"), "key", 27, compact and 40 or 54, false)
	elseif pkind == "key" then
		local dw <const> = compact and 28 or 34
		for i = 1, #KEY_PAD do
			local d <const> = KEY_PAD[i]
			n = push_spec(out, n, d.label, "key", d.byte, dw, false)
		end
		n = push_spec(out, n, lang.t("prompt.continue"), "key", 32, compact and 64 or 80, true)
		n = push_spec(out, n, lang.t("prompt.cancel"), "key", 27, compact and 40 or 50, false)
	elseif pkind == "line" then
		n = push_spec(out, n, lang.t("prompt.ok"), "line_ok", nil, compact and 50 or 64, true)
		n = push_spec(out, n, lang.t("prompt.cancel"), "line_cancel", nil, compact and 50 or 64, false)
	end

	if n == 0 then
		return 0, 0
	end

	local cx = x0
	local cy = y0
	for i = 1, n do
		local s <const> = out[i]
		if cx > x0 and (cx + s.w) > (x0 + max_w) then
			cx = x0
			cy = cy + btn_h + gap
		end
		s.x = cx
		s.y = cy
		s.h = btn_h
		cx = cx + s.w + gap
	end
	return n, (cy - y0) + btn_h
end

function PromptBar:draw(batch, ctx, hud, layout, snap, prompt, clock, mono_font, ui_font)
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h
	local pkind <const> = prompt.kind
	local is_inline <const> = (pkind == "yn" or pkind == "line" or pkind == "key")
	local msgs <const> = snap.messages
	local mcount <const> = msgs and #msgs or 0
	if not is_inline and mcount == 0 then
		return false
	end

	local margin <const> = compact_w and 6 or 12
	local box_w <const> = layout.w - margin * 2
	local text_w <const> = box_w - 16
	local fs <const> = compact_w and 12 or 14
	local max_msgs <const> = is_inline and (compact_h and 1 or 2) or (compact_h and 1 or (compact_w and 2 or 3))
	local show_msgs <const> = math_min(mcount, max_msgs)
	local start_idx = math_max(1, mcount - show_msgs + 1)
	local max_box_h <const> = math_max(44, layout.bot_rect.y - layout.top_rect.h - 12)

	local msg_h = 0
	local msg_hs <const> = self._msg_hs
	local mn = 0
	for i = start_idx, mcount do
		mn = mn + 1
		local h <const> = ctx:measure_height(mono_font, fs, msgs[i], text_w, 120)
		msg_hs[mn] = h
		msg_h = msg_h + h + 2
	end

	local prompt_text = nil
	local prompt_h = 0
	if pkind == "yn" then
		prompt_text = prompt.query
	elseif pkind == "line" then
		prompt_text = self:_line_text(prompt.query, prompt.line_buf, (math_floor(clock * 2) % 2 == 0))
	end
	if prompt_text and prompt_text ~= "" then
		prompt_h = ctx:measure_height(mono_font, fs, prompt_text, text_w - 4, 140) + 6
	end

	local btn_y_rel <const> = 6 + msg_h + (prompt_h > 0 and (prompt_h + 4) or 0)
	local pbtn_n, pbtn_h = 0, 0
	if is_inline then
		pbtn_n, pbtn_h = self:_layout_buttons(pkind, prompt, margin + 8, layout.top_rect.h + 6 + btn_y_rel, text_w, compact_w or compact_h)
	end

	local content_h <const> = btn_y_rel + (pbtn_h > 0 and (pbtn_h + 6) or 4)
	if content_h > max_box_h and is_inline and mn > 0 then
		msg_h = 0
		mn = 0
		start_idx = mcount + 1
		local y_rel2 <const> = 6 + (prompt_h > 0 and (prompt_h + 4) or 0)
		pbtn_n, pbtn_h = self:_layout_buttons(pkind, prompt, margin + 8, layout.top_rect.h + 6 + y_rel2, text_w, compact_w or compact_h)
	end

	local box_h <const> = math_min(max_box_h, (6 + msg_h + (prompt_h > 0 and (prompt_h + 4) or 0) + (pbtn_h > 0 and (pbtn_h + 6) or 4)))
	local box_y <const> = layout.top_rect.h + 6
	hud:set_msg_rect(margin, box_y, box_w, box_h)

	batch:add(matquad.quad(box_w, box_h, UI.hud_panel_bg), margin, box_y)
	draw_border(batch, margin, box_y, box_w, box_h, is_inline and UI.accent or UI.hud_border)

	local y = box_y + 5
	batch:add(matclip.rect(box_w - 12, box_h - 8), margin + 6, box_y + 4)
	for i = 1, mn do
		local line <const> = msgs[start_idx + i - 1]
		local lh <const> = msg_hs[i]
		local is_last <const> = (i == mn) and not is_inline
		local blk <const> = ctx:block(mono_font, fs, is_last and UI.text or UI.text_dim, ALIGN_LT)
		batch:add(blk(ctx:esc(line), text_w, lh + 4), margin + 8, y)
		y = y + lh + 2
	end

	if prompt_h > 0 then
		batch:add(matquad.quad(box_w - 10, prompt_h, UI.prompt_bg), margin + 5, y)
		local blk <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LT)
		batch:add(blk(ctx:esc(prompt_text), text_w - 4, prompt_h), margin + 9, y + 3)
	end
	batch:add(matclip.rect())

	if pbtn_n > 0 then
		local specs <const> = self._specs
		local bfs <const> = (compact_w or compact_h) and 11 or 12
		for i = 1, pbtn_n do
			local s <const> = specs[i]
			local rect <const> = hud:push_prompt_btn(s.action, s.byte, s.x, s.y, s.w, s.h)
			if s.primary then
				ctx:button(batch, rect, s.label, hud.hover_x, hud.hover_y, ui_font, bfs, UI.btn_prim_bg, UI.btn_prim_fg)
			else
				ctx:button(batch, rect, s.label, hud.hover_x, hud.hover_y, ui_font, bfs)
			end
		end
	end
	return true
end

local promptbar_mod <const> = {}

function promptbar_mod.new()
	local self <const> = setmetatable(table_create(0, 14), PromptBar)
	self._msg_hs = table_create(4, 0)
	self._specs = table_create(16, 0)
	self._lp_q = nil
	self._lp_buf = nil
	self._lp_b = nil
	self._lp_str = ""
	self._yn_q = nil
	self._yn_resp_in = nil
	self._yn_def_in = nil
	self._yn_def = ""
	self._yn_is_dir = false
	self._yn_has_star = false
	self._yn_chars = table_create(8, 0)
	self._yn_char_count = 0
	return self
end

return promptbar_mod
