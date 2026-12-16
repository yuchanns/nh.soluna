-- Persistent HUD coordinator (sibling to ui.dialogs.host, ui.screens, and world.renderer).
-- Composes topbar, promptbar, and statusbar with zero knowledge of modal dialog internals.
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local topbar <const> = require "ui.topbar"
local promptbar_mod <const> = require "ui.promptbar"
local statusbar_mod <const> = require "ui.statusbar"

global <const> none

local UI <const> = theme
local pt_in <const> = draw_mod.pt_in

local Hud <const> = {}
Hud.__index = Hud

function Hud:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
end

function Hud:set_msg_rect(x, y, w, h)
	local r <const> = self._msg_rect
	r.x, r.y, r.w, r.h = x, y, w, h
	self._msg_visible = true
end

function Hud:is_over_chrome(layout, x, y)
	if pt_in(x, y, layout.top_rect) or pt_in(x, y, layout.bot_rect) then
		return true
	end
	if self._msg_visible and pt_in(x, y, self._msg_rect) then
		return true
	end
	return false
end

function Hud:push_button(id, x, y, w, h)
	local idx <const> = self.button_count + 1
	self.button_count = idx
	local pool <const> = self.buttons
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 5)
		pool[idx] = rect
	end
	rect.id, rect.x, rect.y, rect.w, rect.h = id, x, y, w, h
	return rect
end

function Hud:push_prompt_btn(action, byte_val, x, y, w, h)
	local idx <const> = self.prompt_btn_count + 1
	self.prompt_btn_count = idx
	local pool <const> = self.prompt_btns
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 6)
		pool[idx] = rect
	end
	rect.action, rect.byte, rect.x, rect.y, rect.w, rect.h = action, byte_val, x, y, w, h
	return rect
end

function Hud:hit_test_overlay_buttons(x, y)
	local hit <const> = self._hit_result
	hit.id, hit.action, hit.byte = nil, nil, nil
	local btns <const> = self.buttons
	for i = 1, self.button_count do
		local btn <const> = btns[i]
		if (btn.id == "lang" or btn.id == "debug") and pt_in(x, y, btn) then
			hit.kind = "button"
			hit.id = btn.id
			return hit
		end
	end
	return nil
end

function Hud:hit_test(layout, x, y)
	local hit <const> = self._hit_result
	hit.id, hit.action, hit.byte = nil, nil, nil

	local pbtns <const> = self.prompt_btns
	for i = 1, self.prompt_btn_count do
		local pb <const> = pbtns[i]
		if pt_in(x, y, pb) then
			hit.kind = "prompt_btn"
			hit.action = pb.action
			hit.byte = pb.byte
			return hit
		end
	end

	local btns <const> = self.buttons
	for i = 1, self.button_count do
		local btn <const> = btns[i]
		if pt_in(x, y, btn) then
			hit.kind = "button"
			hit.id = btn.id
			return hit
		end
	end

	if self:is_over_chrome(layout, x, y) then
		hit.kind = "consume"
		return hit
	end
	return nil
end

function Hud:clear_hits()
	self.button_count = 0
	self.prompt_btn_count = 0
	self._msg_visible = false
end

function Hud:draw(batch, ctx, layout, snap, session, prompt, modal_kind, clock, lang_loading, world_drawn, mono_font, ui_font)
	if not world_drawn then
		batch:add(matquad.quad(layout.w, layout.h, UI.bg), 0, 0)
	end
	self.button_count = 0
	self.prompt_btn_count = 0
	self._msg_visible = false

	topbar.draw(batch, ctx, self, layout, session, prompt, modal_kind, lang_loading, mono_font, ui_font)
	self.promptbar:draw(batch, ctx, self, layout, snap, prompt, clock, mono_font, ui_font)
	self.statusbar:draw(batch, ctx, layout, snap, session, prompt, modal_kind, mono_font, ui_font)
end

local hud_mod <const> = {}

function hud_mod.new()
	local self <const> = setmetatable(table_create(0, 12), Hud)
	self.promptbar = promptbar_mod.new()
	self.statusbar = statusbar_mod.new()
	self.hover_x = -1
	self.hover_y = -1
	self.buttons = table_create(8, 0)
	self.button_count = 0
	self.prompt_btns = table_create(16, 0)
	self.prompt_btn_count = 0
	self._msg_visible = false
	self._msg_rect = { x = 0, y = 0, w = 0, h = 0 }
	self._hit_result = table_create(0, 4)
	return self
end

return hud_mod
