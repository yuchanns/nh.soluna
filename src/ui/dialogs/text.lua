-- Scrollable NetHack text / lore / help dialog with exact wrapped-line measurement.
-- Measures every line via Soluna's native mattext.block so wrapped lines never collide at 320x240.
local math_floor <const> = math.floor
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT

local SPEC <const> = {
	max_w = 720,
	max_h = 560,
	row_h = 22,
	compact_row_h = 18,
	extra_top = 0,
	hint_key = "hud.hint.modal_text",
}

local TextDialog <const> = {}
TextDialog.__index = TextDialog
TextDialog.SPEC = SPEC

function TextDialog:_line_height(ctx, mono_font, fs, m, entry, tw)
	local text <const> = (entry and entry.text) or ""
	if text == "" then
		return math_floor(m.row_h * 0.75)
	end
	local h <const> = ctx:measure_height(mono_font, fs, text, tw, 240)
	return math_max(m.row_h, h + 3)
end

function TextDialog:_measure_page(m, ctx, lines)
	local total <const> = lines and #lines or 0
	if total == 0 then
		self._page_count = 0
		self._max_scroll = 0
		return 0, 0
	end
	local mono_font <const> = lang.mono_font_id()
	local fs <const> = m.compact and 12 or 14
	local tw <const> = m.w - 24
	local body_h <const> = m.body_h

	local tail_h = 0
	local tail_start = total
	for i = total, 1, -1 do
		local lh <const> = self:_line_height(ctx, mono_font, fs, m, lines[i], tw)
		if tail_h > 0 and tail_h + lh > body_h then
			break
		end
		tail_h = tail_h + lh
		tail_start = i
	end
	local max_scroll <const> = math_max(0, tail_start - 1)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end

	local row_hs <const> = self._row_hs
	local used = 0
	local count = 0
	for i = self.scroll + 1, total do
		local lh <const> = self:_line_height(ctx, mono_font, fs, m, lines[i], tw)
		if count > 0 and used + lh > body_h then
			break
		end
		count = count + 1
		row_hs[count] = lh
		used = used + lh
	end
	self._page_count = count
	self._max_scroll = max_scroll
	return count, max_scroll
end

function TextDialog:sync(prompt, _session, m, ctx, changed)
	if changed then
		self.scroll = 0
	end
	self:_measure_page(m, ctx, prompt.lines)
end

function TextDialog:on_resize(m, ctx, prompt)
	self:_measure_page(m, ctx, prompt.lines)
end

function TextDialog:on_scroll(delta, m, ctx, prompt)
	self.scroll = self.scroll + delta
	self:_measure_page(m, ctx, prompt.lines)
end

function TextDialog:on_action(id, m, ctx, prompt, session)
	local step <const> = math_max(1, self._page_count - 1)
	if id == "page_up" then
		self:on_scroll(-step, m, ctx, prompt)
	elseif id == "page_down" then
		self:on_scroll(step, m, ctx, prompt)
	elseif id == "close" or id == "cancel" then
		session:send_key(32)
	end
end

function TextDialog:on_key(keycode, m, ctx, prompt, session)
	local step <const> = math_max(1, self._page_count - 1)
	if keycode == input_mod.K_SPACE or keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_ESCAPE then
		session:send_key(32)
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	elseif keycode == input_mod.K_UP then
		self:on_scroll(-1, m, ctx, prompt)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, m, ctx, prompt)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step, m, ctx, prompt)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step, m, ctx, prompt)
	end
	return true, nil
end

function TextDialog:on_char(_codepoint, ch, m, ctx, prompt, session)
	if ch == "q" or ch == "Q" or ch == " " then
		session:send_key(32)
	elseif ch == "j" then
		self:on_scroll(1, m, ctx, prompt)
	elseif ch == "k" then
		self:on_scroll(-1, m, ctx, prompt)
	end
	return true
end

function TextDialog:draw(host, batch, ctx, layout, m, hover_x, hover_y, prompt, _session, _clock, mono_font, ui_font)
	local lines <const> = prompt.lines
	local total <const> = lines and #lines or 0
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("modal.default_title"), ui_font)

	local vis_count <const> = self._page_count
	local row_hs <const> = self._row_hs
	local scroll <const> = self.scroll
	local tx <const> = m.x + 12
	local tw <const> = m.w - 24
	local blk <const> = ctx:block(mono_font, m.compact and 12 or 14, UI.text, ALIGN_LT)
	batch:add(matclip.rect(tw, m.body_h), tx, m.body_y)
	if lines and vis_count > 0 then
		local ry = m.body_y
		for i = 1, vis_count do
			local entry <const> = lines[scroll + i]
			if not entry then break end
			local lh <const> = row_hs[i] or m.row_h
			local text <const> = entry.text or ""
			if text ~= "" then
				batch:add(blk(ctx:esc(text), tw, lh), tx, ry + 1)
			end
			ry = ry + lh
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	local bfs <const> = m.compact and 11 or 12

	local close_full <const> = lang.t("modal.close")
	local close_short <const> = lang.t("modal.close_s")
	local full_w <const> = host:button_width(ctx, ui_font, bfs, close_full, 72)
	local use_short <const> = (full_w > m.w - (m.compact and 130 or 190))
	local close_lbl <const> = use_short and close_short or close_full
	local close_w <const> = host:button_width(ctx, ui_font, bfs, close_lbl, 56)
	local right_limit_x <const> = m.x + m.w - close_w - 8
	local c_rect <const> = host:push_action("close", right_limit_x, btn_y, close_w, btn_h)
	ctx:button(batch, c_rect, close_lbl, hover_x, hover_y, ui_font, bfs)

	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_count, total, ui_font, btn_y, btn_h, fy, right_limit_x)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 5), TextDialog)
	self.scroll = 0
	self._page_count = 0
	self._max_scroll = 0
	self._row_hs = table_create(32, 0)
	return self
end

return mod
