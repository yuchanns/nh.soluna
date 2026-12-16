-- Scrollable NetHack text / lore / help dialog (self-contained scroll, input, and view).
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
local ALIGN_LV <const> = draw_mod.ALIGN_LV

local TextDialog <const> = {}
TextDialog.__index = TextDialog

function TextDialog:_clamp_scroll(total)
	local max_scroll <const> = math_max(0, total - self.visible_rows)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end
end

function TextDialog:sync(prompt, _session, vis_rows, changed)
	self.visible_rows = math_max(1, vis_rows or 1)
	if changed then
		self.scroll = 0
	end
	local lines <const> = prompt.lines
	self:_clamp_scroll(lines and #lines or 0)
end

function TextDialog:on_resize(vis_rows, prompt)
	self.visible_rows = math_max(1, vis_rows or 1)
	local lines <const> = prompt.lines
	self:_clamp_scroll(lines and #lines or 0)
end

function TextDialog:on_scroll(delta, prompt)
	self.scroll = self.scroll + delta
	local lines <const> = prompt.lines
	self:_clamp_scroll(lines and #lines or 0)
end

function TextDialog:on_action(id, prompt, session)
	if id == "page_up" then
		self:on_scroll(-math_max(1, self.visible_rows - 1), prompt)
	elseif id == "page_down" then
		self:on_scroll(math_max(1, self.visible_rows - 1), prompt)
	elseif id == "close" or id == "cancel" then
		session:send_key(32)
	end
end

function TextDialog:on_key(keycode, prompt, session)
	if keycode == input_mod.K_SPACE or keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_ESCAPE then
		session:send_key(32)
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	elseif keycode == input_mod.K_UP then
		self:on_scroll(-1, prompt)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1, prompt)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-math_max(1, self.visible_rows - 2), prompt)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(math_max(1, self.visible_rows - 2), prompt)
	end
	return true, nil
end

function TextDialog:on_char(_codepoint, ch, prompt, session)
	if ch == "q" or ch == "Q" or ch == " " then
		session:send_key(32)
	elseif ch == "j" then
		self:on_scroll(1, prompt)
	elseif ch == "k" then
		self:on_scroll(-1, prompt)
	end
	return true
end

function TextDialog:draw(host, batch, ctx, layout, hover_x, hover_y, prompt, _session, _clock, mono_font, ui_font)
	local m <const> = layout:modal("text")
	local lines <const> = prompt.lines
	local total <const> = lines and #lines or 0
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("modal.default_title"), ui_font)

	local scroll <const> = self.scroll
	local vis_rows <const> = m.vis_rows
	local tx <const> = m.x + 12
	local tw <const> = m.w - 24
	local blk <const> = ctx:block(mono_font, m.compact and 12 or 14, UI.text, ALIGN_LV)
	batch:add(matclip.rect(tw, m.body_h), tx, m.body_y)
	if lines then
		for i = 1, vis_rows do
			local entry <const> = lines[scroll + i]
			if not entry then break end
			batch:add(blk(ctx:esc(entry.text or ""), tw, m.row_h), tx, m.body_y + (i - 1) * m.row_h)
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy)

	local close_w <const> = m.compact and 78 or 120
	local c_rect <const> = host:push_action("close", m.x + m.w - close_w - 8, btn_y, close_w, btn_h)
	ctx:button(batch, c_rect, lang.t("modal.close"), hover_x, hover_y, ui_font, m.compact and 11 or 12)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 3), TextDialog)
	self.scroll = 0
	self.visible_rows = 12
	return self
end

return mod
