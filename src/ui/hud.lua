-- Persistent reactive HUD coordinator (sibling to ui.dialogs.host, screens, and world.renderer).
-- Single S.root composing TopBar, PromptBar, and StatusBar via ui.signal + ui.view (Yoga)
-- with direct cached-rect hit-testing (zero per-frame hit tables or manual layout math).
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local theme <const> = require "ui.theme"
local S <const> = require "ui.signal"
local topbar_mod <const> = require "ui.topbar"
local promptbar_mod <const> = require "ui.promptbar"
local statusbar_mod <const> = require "ui.statusbar"

global <const> none

local UI <const> = theme

local Hud <const> = {}
Hud.__index = Hud

function Hud:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
end

function Hud:is_over_chrome(x, y)
	return self.topbar:is_over(x, y)
		or self.statusbar:is_over(x, y)
		or self.promptbar:is_over(x, y)
end

function Hud:hit_test_overlay_buttons(x, y)
	local id <const> = self.topbar:hit_test_overlay(x, y)
	if id then
		local hit <const> = self._hit_result
		hit.kind, hit.id, hit.action, hit.byte = "button", id, nil, nil
		return hit
	end
	return nil
end

function Hud:hit_test(x, y)
	local hit <const> = self._hit_result
	hit.id, hit.action, hit.byte = nil, nil, nil

	local action <const>, byte_val <const> = self.promptbar:hit_test_button(x, y)
	if action then
		hit.kind, hit.action, hit.byte = "prompt_btn", action, byte_val
		return hit
	end

	local btn_id <const> = self.topbar:hit_test(x, y)
	if btn_id then
		hit.kind, hit.id = "button", btn_id
		return hit
	end

	if self:is_over_chrome(x, y) then
		hit.kind = "consume"
		return hit
	end
	return nil
end

function Hud:draw(batch, ctx, world_drawn, mono_font, ui_font)
	if not world_drawn then
		batch:add(matquad.quad(self._vw(), self._vh(), UI.bg), 0, 0)
	end
	self.topbar:draw(batch, ctx, self.hover_x, self.hover_y, mono_font, ui_font)
	self.promptbar:draw(batch, ctx, self.hover_x, self.hover_y, mono_font, ui_font)
	self.statusbar:draw(batch, ctx, mono_font, ui_font)
end

local hud_mod <const> = {}

function hud_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, hint_key_sig, lang_busy_sig, blink_sig)
	local self <const> = setmetatable(table_create(0, 8), Hud)
	self.hover_x = -1
	self.hover_y = -1
	self._hit_result = table_create(0, 4)
	self._vw = ui_layout.vw_sig
	self._vh = ui_layout.vh_sig

	S.root(function()
		local tb <const> = topbar_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, lang_busy_sig)
		local sb <const> = statusbar_mod.new(ui_layout, draw_ctx, session, hint_key_sig)
		local pb <const> = promptbar_mod.new(ui_layout, draw_ctx, session, prompt, blink_sig, tb.h_sig, sb.h_sig)
		self.topbar = tb
		self.statusbar = sb
		self.promptbar = pb
	end)
	return self
end

return hud_mod
