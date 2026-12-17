-- Floating message log & inline prompt card.
-- Pure view & hit-target layout consuming pre-parsed inline options from nh.prompt
-- (zero bracket/regex parsing here) with cached native mattext heights.
local math_floor <const> = math.floor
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

global <const> none

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local draw_border <const> = draw_mod.border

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

function PromptBar:_layout_buttons(ctx, prompt, x0, y0, max_w, compact, ui_font, bfs)
	local n <const> = prompt.option_count or 0
	if n == 0 then
		return 0, 0
	end
	local opts <const> = prompt.options
	local rects <const> = self._btn_layout
	local btn_h <const> = compact and 24 or 26
	local gap <const> = compact and 4 or 6

	local cx = x0
	local cy = y0
	for i = 1, n do
		local opt <const> = opts[i]
		local lbl <const> = opt.label or (opt.label_key and lang.t(opt.label_key)) or ""
		local min_w <const> = (opt.kind == "dir") and (compact and 28 or 34)
			or (opt.kind == "char") and (compact and 30 or 36)
			or (opt.kind == "wide") and (compact and 56 or 72)
			or (compact and 42 or 54)
		local bw <const> = math_min(max_w, math_max(min_w, ctx:measure_width(ui_font, bfs, lbl) + 12))
		if cx > x0 and (cx + bw) > (x0 + max_w) then
			cx = x0
			cy = cy + btn_h + gap
		end
		local r = rects[i]
		if not r then
			r = table_create(0, 7)
			rects[i] = r
		end
		r.label = lbl
		r.action = opt.action
		r.byte = opt.byte
		r.primary = opt.primary
		r.x = cx
		r.y = cy
		r.w = bw
		r.h = btn_h
		cx = cx + bw + gap
	end
	return n, (cy - y0) + btn_h
end

function PromptBar:draw(batch, ctx, hud, layout, snap, prompt, clock, mono_font, ui_font)
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h
	local pkind <const> = prompt.kind
	local is_inline <const> = prompt:is_inline()
	local msgs <const> = snap.messages
	local mcount <const> = msgs and #msgs or 0
	if not is_inline and mcount == 0 then
		return false
	end

	local margin <const> = compact_w and 6 or 12
	local box_w <const> = layout.w - margin * 2
	local text_w <const> = box_w - 16
	local fs <const> = compact_w and 12 or 14
	local bfs <const> = (compact_w or compact_h) and 11 or 12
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
	if pkind == "yn" or pkind == "msgmenu" then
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
		pbtn_n, pbtn_h = self:_layout_buttons(ctx, prompt, margin + 8, layout.top_rect.h + 6 + btn_y_rel, text_w, compact_w or compact_h, ui_font, bfs)
	end

	local content_h <const> = btn_y_rel + (pbtn_h > 0 and (pbtn_h + 6) or 4)
	if content_h > max_box_h and is_inline and mn > 0 then
		msg_h = 0
		mn = 0
		start_idx = mcount + 1
		local y_rel2 <const> = 6 + (prompt_h > 0 and (prompt_h + 4) or 0)
		pbtn_n, pbtn_h = self:_layout_buttons(ctx, prompt, margin + 8, layout.top_rect.h + 6 + y_rel2, text_w, compact_w or compact_h, ui_font, bfs)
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
		local rects <const> = self._btn_layout
		for i = 1, pbtn_n do
			local r <const> = rects[i]
			local hit_rect <const> = hud:push_prompt_btn(r.action, r.byte, r.x, r.y, r.w, r.h)
			if r.primary then
				ctx:button(batch, hit_rect, r.label, hud.hover_x, hud.hover_y, ui_font, bfs, UI.btn_prim_bg, UI.btn_prim_fg)
			else
				ctx:button(batch, hit_rect, r.label, hud.hover_x, hud.hover_y, ui_font, bfs)
			end
		end
	end
	return true
end

local promptbar_mod <const> = {}

function promptbar_mod.new()
	local self <const> = setmetatable(table_create(0, 6), PromptBar)
	self._msg_hs = table_create(4, 0)
	self._btn_layout = table_create(16, 0)
	self._lp_q = nil
	self._lp_buf = nil
	self._lp_b = nil
	self._lp_str = ""
	return self
end

return promptbar_mod
