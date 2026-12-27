-- Persistent reactive Plan A HUD coordinator (sibling to ui.dialogs.host, screens, and world.renderer).
-- Composes HeroCard (top-left + urgent banner), TopRightHud (shichen/floor/menu/minimap),
-- ActionDock (bottom-center), WorldInteract (context bubble + 8-dir isometric compass),
-- PromptOverlay (inline prompts + portrait-less NPC dialogue + targeting ribbon),
-- and WorldFeedback (zero-ticker floating text + NPC overhead bubbles + ambient subtitle) under one S.root.
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local theme <const> = require "ui.theme"
local S <const> = require "ui.signal"
local feedback_mod <const> = require "ui.world_feedback"
local hero_card_mod <const> = require "ui.hero_card"
local top_right_mod <const> = require "ui.top_right_hud"
local action_dock_mod <const> = require "ui.action_dock"
local interact_mod <const> = require "ui.world_interact"
local prompt_overlay_mod <const> = require "ui.prompt_overlay"

global <const> none

local UI <const> = theme

local Hud <const> = {}
Hud.__index = Hud

function Hud:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
end

function Hud:sync_snapshot(snap)
	self.feedback:sync_snapshot(snap)
	self.interact:sync_snapshot(snap)
end

function Hud:update(dt)
	self.feedback:update(dt)
end

function Hud:is_animating()
	return self.feedback:is_animating()
end

function Hud:reset()
	self.feedback:reset()
	self.interact:close()
	self.top_right:close_overlays()
	self.top_right:reset_cache()
end

function Hud:is_overlay_open()
	return self.top_right:is_menu_open() or self.top_right:is_map_open()
end

function Hud:close_overlays()
	local closed <const> = self.top_right:close_overlays()
	local bclosed <const> = self.interact:close()
	return closed or bclosed
end

function Hud:is_over_chrome(x, y)
	return self.top_right:is_over(x, y)
		or self.hero_card:is_over(x, y)
		or self.action_dock:is_over(x, y)
		or self.prompt_overlay:is_over(x, y)
		or self.interact:is_over(x, y)
		or self.feedback:hit_test_npc_box(x, y)
end

function Hud:hit_test_overlay_buttons(x, y)
	local id <const> = self.top_right:hit_test_overlay(x, y)
	if id then
		local hit <const> = self._hit_result
		hit.kind, hit.id, hit.action, hit.byte, hit.tx, hit.ty, hit.step_act = "button", id, nil, nil, nil, nil, nil
		return hit
	end
	return nil
end

function Hud:hit_test(x, y)
	-- Strictly pure & side-effect free (PlayScreen queries hit_test before dispatching).
	local hit <const> = self._hit_result
	hit.id, hit.action, hit.byte, hit.tx, hit.ty, hit.step_act = nil, nil, nil, nil, nil, nil

	-- 1. Open top-right overlays (Expanded Floor Map / System Menu Popover) intercept first
	if self.top_right:is_map_open() or self.top_right:is_menu_open() then
		local id <const>, tx <const>, ty <const> = self.top_right:hit_test(x, y)
		if id == "consume" then
			hit.kind = "consume"
		elseif id then
			hit.kind, hit.id, hit.tx, hit.ty = "button", id, tx, ty
		else
			hit.kind = "consume"
		end
		return hit
	end

	-- 2. Inline prompt / targeting ribbon buttons
	local action <const>, byte_val <const> = self.prompt_overlay:hit_test_button(x, y)
	if action then
		hit.kind, hit.action, hit.byte = "prompt_btn", action, byte_val
		return hit
	end

	-- 3. World-anchored context bubble & 8-direction isometric targeting compass
	local ikind <const>, ipayload <const>, itx <const>, ity <const>, istep <const> = self.interact:hit_test(x, y)
	if ikind then
		if ikind == "bubble_act" then
			hit.kind, hit.id, hit.tx, hit.ty, hit.step_act = "bubble_act", ipayload, itx, ity, istep
		elseif ikind == "bubble_dismiss" then
			hit.kind = "bubble_dismiss"
		elseif ikind == "compass_dir" then
			hit.kind, hit.byte = "compass_dir", ipayload
		else
			hit.kind = "consume"
		end
		return hit
	end

	-- 4. Top-Right controls & minimap
	local tr_id <const>, tr_tx <const>, tr_ty <const> = self.top_right:hit_test(x, y)
	if tr_id then
		if tr_id == "consume" then
			hit.kind = "consume"
		else
			hit.kind, hit.id, hit.tx, hit.ty = "button", tr_id, tr_tx, tr_ty
		end
		return hit
	end

	-- 5. Top-Left Hero Card, badges & urgent banner
	local hc_id <const> = self.hero_card:hit_test(x, y)
	if hc_id then
		hit.kind, hit.id = "button", hc_id
		return hit
	end

	-- 6. Bottom-Center Plan A Action Dock
	local dk_id <const> = self.action_dock:hit_test(x, y)
	if dk_id then
		if dk_id == "consume" then
			hit.kind = "consume"
		else
			hit.kind, hit.id = "button", dk_id
		end
		return hit
	end

	-- 7. Non-blocking Portrait-less NPC Monologue Box (tap to dismiss)
	if self.feedback:hit_test_npc_box(x, y) then
		hit.kind = "dismiss_npc_box"
		return hit
	end

	if self:is_over_chrome(x, y) then
		hit.kind = "consume"
		return hit
	end
	return nil
end

function Hud:draw(batch, ctx, world_drawn, mono_font, ui_font)
	local vw <const>, vh <const> = self._vw(), self._vh()
	if not world_drawn then
		batch:add(matquad.quad(vw, vh, UI.bg), 0, 0)
	end
	local hx <const>, hy <const> = self.hover_x, self.hover_y
	local hide_sub <const> = (self._modal_kind() ~= nil)
		or self.top_right:is_map_open()
		or self.prompt_overlay._vm().visible

	-- In-world floating text + NPC overhead bubbles + ambient subtitle behind corner plaques.
	-- Paint order matches Hud:hit_test z-order: corner chrome -> action dock -> world interact
	-- (context bubble & 8-dir compass) -> inline prompt / targeting ribbon -> topmost overlays.
	self.feedback:draw(batch, ctx, self._world, vw, vh, self.action_dock:top_y(), hide_sub, ui_font)
	self.hero_card:draw(batch, ctx, hx, hy, ui_font)
	self.top_right:draw(batch, ctx, hx, hy, ui_font)
	self.action_dock:draw(batch, ctx, hx, hy, ui_font)
	self.interact:draw(batch, ctx, hx, hy, ui_font)
	self.prompt_overlay:draw(batch, ctx, hx, hy, mono_font, ui_font)
	self.top_right:draw_overlays(batch, ctx, hx, hy, ui_font)
end

local hud_mod <const> = {}

function hud_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig, blink_sig)
	local self <const> = setmetatable(table_create(0, 16), Hud)
	self.hover_x = -1
	self.hover_y = -1
	self._hit_result = table_create(0, 8)
	self._vw = ui_layout.vw_sig
	self._vh = ui_layout.vh_sig
	self._world = world
	self._modal_kind = modal_kind_sig

	S.root(function()
		local fb <const> = feedback_mod.new(ui_layout)
		local tr <const> = top_right_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig)
		local hc <const> = hero_card_mod.new(ui_layout, draw_ctx, session, world, fb, tr.obstacles_sig, prompt)
		local dk <const> = action_dock_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, tr.map_open_sig)
		local po <const> = prompt_overlay_mod.new(ui_layout, draw_ctx, prompt, blink_sig, modal_kind_sig, hc.top_center_layout_sig, fb.npc_speech_sig)
		local wi <const> = interact_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig, tr.map_open_sig, hc.top_center_layout_sig, po)
		local hide_sub_sig <const> = S.memo(function()
			return modal_kind_sig() ~= nil or tr.map_open_sig() or po.visible_sig()
		end)
		fb:mount_npc_box(ui_layout, draw_ctx, dk.top_y_sig, hide_sub_sig)
		self.feedback = fb
		self.hero_card = hc
		self.top_right = tr
		self.action_dock = dk
		self.interact = wi
		self.prompt_overlay = po
	end)
	return self
end

return hud_mod
