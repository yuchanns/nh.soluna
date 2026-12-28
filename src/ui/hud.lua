-- Persistent reactive Plan A HUD coordinator (sibling to ui.dialogs.host, screens, and world.renderer).
-- Composes HeroCard (top-left + urgent banner), TopRightHud (shichen/floor/menu/minimap),
-- ActionDock (bottom-center), WorldInteract (context bubble + 8-dir isometric compass),
-- PromptOverlay (inline prompts + portrait-less NPC dialogue + targeting ribbon),
-- and WorldFeedback (zero-ticker floating text + NPC overhead bubbles + ambient subtitle) under one S.root.
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local S <const> = require "ui.signal"
local feedback_mod <const> = require "ui.world_feedback"
local hero_card_mod <const> = require "ui.hero_card"
local top_right_mod <const> = require "ui.top_right_hud"
local action_dock_mod <const> = require "ui.action_dock"
local quickbar_mod <const> = require "ui.quickbar"
local inv_drawer_mod <const> = require "ui.inventory_drawer"
local spell_panel_mod <const> = require "ui.spell_panel"
local char_sheet_mod <const> = require "ui.char_sheet"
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
	self.quickbar:sync_snapshot(snap)
	local p <const> = snap and snap.prompt or nil
	if p and (p.kind ~= "poskey" or p.targeting or p.dir) then
		-- Auto-close non-blocking Stage 3 panels whenever NetHack opens a prompt, targeting, or compass.
		self.inv_drawer:close()
		self.spell_panel:close()
		self.char_sheet:close()
	end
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
	self.inv_drawer:reset()
	self.spell_panel:reset()
	self.char_sheet:reset()
	self.quickbar:reset()
end

function Hud:is_overlay_open()
	return self.top_right:is_menu_open()
		or self.top_right:is_map_open()
		or self.inv_drawer:is_open()
		or self.spell_panel:is_open()
		or self.char_sheet:is_open()
end

function Hud:close_overlays()
	local c1 <const> = self.top_right:close_overlays()
	local c2 <const> = self.interact:close()
	local c3 <const> = self.inv_drawer:close()
	local c4 <const> = self.spell_panel:close()
	local c5 <const> = self.char_sheet:close()
	self.quickbar:close_edit()
	return c1 or c2 or c3 or c4 or c5
end

function Hud:open_inv_drawer(cat_id, sel_letter)
	self.top_right:close_overlays()
	self.interact:close()
	self.spell_panel:close()
	self.char_sheet:close()
	self.quickbar:close_edit()
	self.inv_drawer:open(cat_id, sel_letter)
end

function Hud:toggle_inv_drawer()
	if self.inv_drawer:is_open() then
		self.inv_drawer:close()
	else
		self:open_inv_drawer()
	end
end

function Hud:toggle_spell_panel()
	if self.spell_panel:is_open() then
		self.spell_panel:close()
	else
		self.top_right:close_overlays()
		self.interact:close()
		self.inv_drawer:close()
		self.char_sheet:close()
		self.quickbar:close_edit()
		self.spell_panel:open()
	end
end

function Hud:toggle_char_sheet(tab_idx)
	if self.char_sheet:is_open() then
		self.char_sheet:close()
	else
		self.top_right:close_overlays()
		self.interact:close()
		self.inv_drawer:close()
		self.spell_panel:close()
		self.quickbar:close_edit()
		self.char_sheet:open(tab_idx)
	end
end

function Hud:on_scroll(delta)
	if self.char_sheet:is_open() then
		self.char_sheet:scroll_by(delta)
	elseif self.spell_panel:is_open() then
		self.spell_panel:scroll_by(delta)
	elseif self.inv_drawer:is_open() then
		self.inv_drawer:scroll_by(delta)
	end
end

function Hud:reset_touch_drag()
	if self.char_sheet:is_open() then
		self.char_sheet:reset_touch_drag()
	elseif self.spell_panel:is_open() then
		self.spell_panel:reset_touch_drag()
	elseif self.inv_drawer:is_open() then
		self.inv_drawer:reset_touch_drag()
	end
end

function Hud:on_touch_drag(dy)
	if self.char_sheet:is_open() then
		self.char_sheet:on_touch_drag(dy)
	elseif self.spell_panel:is_open() then
		self.spell_panel:on_touch_drag(dy)
	elseif self.inv_drawer:is_open() then
		self.inv_drawer:on_touch_drag(dy)
	end
end

function Hud:on_overlay_key(keycode, was_down)
	if not was_down and keycode == input_mod.K_ESCAPE then
		self:close_overlays()
		return true
	end
	if self.char_sheet:is_open() then
		if keycode == input_mod.K_UP then self.char_sheet:scroll_by(-1); return true
		elseif keycode == input_mod.K_DOWN then self.char_sheet:scroll_by(1); return true
		elseif keycode == input_mod.K_PAGE_UP then self.char_sheet:scroll_by(-5); return true
		elseif keycode == input_mod.K_PAGE_DOWN then self.char_sheet:scroll_by(5); return true
		elseif not was_down and keycode == input_mod.K_LEFT then
			local cur <const> = self.char_sheet._vm().tab
			self.char_sheet:set_tab(cur > 1 and (cur - 1) or 3)
			return true
		elseif not was_down and (keycode == input_mod.K_RIGHT or keycode == input_mod.K_TAB) then
			local cur <const> = self.char_sheet._vm().tab
			self.char_sheet:set_tab(cur < 3 and (cur + 1) or 1)
			return true
		end
	elseif self.spell_panel:is_open() then
		if keycode == input_mod.K_UP then self.spell_panel:scroll_by(-1); return true
		elseif keycode == input_mod.K_DOWN then self.spell_panel:scroll_by(1); return true
		elseif keycode == input_mod.K_PAGE_UP then self.spell_panel:scroll_by(-5); return true
		elseif keycode == input_mod.K_PAGE_DOWN then self.spell_panel:scroll_by(5); return true
		end
	elseif self.inv_drawer:is_open() then
		if keycode == input_mod.K_UP then self.inv_drawer:select_step(-1); return true
		elseif keycode == input_mod.K_DOWN then self.inv_drawer:select_step(1); return true
		elseif keycode == input_mod.K_PAGE_UP then self.inv_drawer:scroll_by(-5); return true
		elseif keycode == input_mod.K_PAGE_DOWN then self.inv_drawer:scroll_by(5); return true
		end
	end
	return true
end

function Hud:on_overlay_char(ch)
	if self.char_sheet:is_open() then
		if ch == "1" then self.char_sheet:set_tab(1)
		elseif ch == "2" then self.char_sheet:set_tab(2)
		elseif ch == "3" then self.char_sheet:set_tab(3)
		end
		return nil
	elseif self.spell_panel:is_open() then
		if ch == "Z" then
			self.spell_panel:close()
			return nil
		end
		return self.spell_panel:handle_char(ch)
	elseif self.inv_drawer:is_open() then
		if ch == "i" then
			self.inv_drawer:close()
			return nil
		end
		return self.inv_drawer:handle_char(ch)
	end
	return nil
end

function Hud:is_over_chrome(x, y)
	return self.top_right:is_over(x, y)
		or self.hero_card:is_over(x, y)
		or self.action_dock:is_over(x, y)
		or self.quickbar:is_over(x, y)
		or self.inv_drawer:is_over(x, y)
		or self.spell_panel:is_over(x, y)
		or self.char_sheet:is_over(x, y)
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
	hit.id, hit.action, hit.byte, hit.tx, hit.ty, hit.step_act, hit.sub = nil, nil, nil, nil, nil, nil, nil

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

	-- 2. Open Stage 3 non-blocking panels (Character Sheet / Spellbook / Inventory Drawer)
	if self.char_sheet:is_open() then
		hit.kind, hit.sub = "sheet_hit", self.char_sheet:hit_test(x, y)
		return hit
	end
	if self.spell_panel:is_open() then
		hit.kind, hit.sub = "spell_hit", self.spell_panel:hit_test(x, y)
		return hit
	end
	if self.inv_drawer:is_open() then
		hit.kind, hit.sub = "inv_hit", self.inv_drawer:hit_test(x, y)
		return hit
	end

	-- 3. Inline prompt / targeting ribbon buttons
	local action <const>, byte_val <const> = self.prompt_overlay:hit_test_button(x, y)
	if action then
		hit.kind, hit.action, hit.byte = "prompt_btn", action, byte_val
		return hit
	end

	-- 4. World-anchored context bubble & 8-direction isometric targeting compass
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

	-- 5. Top-Right controls & minimap
	local tr_id <const>, tr_tx <const>, tr_ty <const> = self.top_right:hit_test(x, y)
	if tr_id then
		if tr_id == "consume" then
			hit.kind = "consume"
		else
			hit.kind, hit.id, hit.tx, hit.ty = "button", tr_id, tr_tx, tr_ty
		end
		return hit
	end

	-- 6. Top-Left Hero Card, badges & urgent banner
	local hc_id <const> = self.hero_card:hit_test(x, y)
	if hc_id then
		hit.kind, hit.id = "button", hc_id
		return hit
	end

	-- 7. Bottom Customizable Quickbar
	local qb_sub <const> = self.quickbar:hit_test(x, y)
	if qb_sub then
		hit.kind, hit.sub = "qb_hit", qb_sub
		return hit
	end

	-- 8. Bottom-Center Plan A Action Dock
	local dk_id <const> = self.action_dock:hit_test(x, y)
	if dk_id then
		if dk_id == "consume" then
			hit.kind = "consume"
		else
			hit.kind, hit.id = "button", dk_id
		end
		return hit
	end

	-- 9. Non-blocking Portrait-less NPC Monologue Box (tap to dismiss)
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
		or self.inv_drawer:is_open()
		or self.spell_panel:is_open()
		or self.char_sheet:is_open()
		or self.prompt_overlay._vm().visible

	-- In-world floating text + NPC overhead bubbles + ambient subtitle behind corner plaques.
	-- Paint order matches Hud:hit_test z-order: corner chrome -> action dock & quickbar ->
	-- world interact (context bubble & 8-dir compass) -> inline prompt / targeting ribbon ->
	-- Stage 3 panels (Inventory Drawer / Spellbook / CharSheet) -> topmost system overlays.
	self.feedback:draw(batch, ctx, self._world, vw, vh, self._bottom_top_y_sig(), hide_sub, ui_font)
	self.hero_card:draw(batch, ctx, hx, hy, ui_font)
	self.top_right:draw(batch, ctx, hx, hy, ui_font)
	self.action_dock:draw(batch, ctx, hx, hy, ui_font)
	self.quickbar:draw(batch, ctx, hx, hy, ui_font)
	self.interact:draw(batch, ctx, hx, hy, ui_font)
	self.prompt_overlay:draw(batch, ctx, hx, hy, mono_font, ui_font)
	self.inv_drawer:draw(batch, ctx, hx, hy, ui_font)
	self.spell_panel:draw(batch, ctx, hx, hy, ui_font)
	self.char_sheet:draw(batch, ctx, hx, hy, ui_font)
	self.top_right:draw_overlays(batch, ctx, hx, hy, ui_font)
end

local hud_mod <const> = {}

function hud_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig, blink_sig)
	local self <const> = setmetatable(table_create(0, 22), Hud)
	self.hover_x = -1
	self.hover_y = -1
	self._hit_result = table_create(0, 9)
	self._vw = ui_layout.vw_sig
	self._vh = ui_layout.vh_sig
	self._world = world
	self._modal_kind = modal_kind_sig

	S.root(function()
		local fb <const> = feedback_mod.new(ui_layout)
		local tr <const> = top_right_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig)
		local hc <const> = hero_card_mod.new(ui_layout, draw_ctx, session, world, fb, tr.obstacles_sig, prompt)
		local inv_open_sig <const>, set_inv_open <const> = S.signal(false)
		local hide_bottom_sig <const> = S.memo(function()
			return tr.map_open_sig() or (inv_open_sig() and ui_layout.vh_sig() < 560)
		end)
		local dk <const> = action_dock_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, hide_bottom_sig)
		local qb <const> = quickbar_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, hide_bottom_sig, dk.top_y_sig)
		local bottom_top_y_sig <const> = S.memo(function()
			local qy <const> = qb.top_y_sig()
			local dy <const> = dk.top_y_sig()
			if qy and dy then
				return qy < dy and qy or dy
			end
			return qy or dy
		end)
		local inv <const> = inv_drawer_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, qb, inv_open_sig, set_inv_open, bottom_top_y_sig)
		local sp <const> = spell_panel_mod.new(ui_layout, draw_ctx, session, prompt, modal_kind_sig, qb)
		local cs <const> = char_sheet_mod.new(ui_layout, draw_ctx, session, world, modal_kind_sig)
		local po <const> = prompt_overlay_mod.new(ui_layout, draw_ctx, prompt, blink_sig, modal_kind_sig, hc.top_center_layout_sig, fb.npc_speech_sig)
		local wi <const> = interact_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig, tr.map_open_sig, hc.top_center_layout_sig, po)
		local hide_sub_sig <const> = S.memo(function()
			return modal_kind_sig() ~= nil or tr.map_open_sig() or inv.open_sig() or sp.open_sig() or cs.open_sig() or po.visible_sig()
		end)
		fb:mount_npc_box(ui_layout, draw_ctx, bottom_top_y_sig, hide_sub_sig)
		self.feedback = fb
		self.hero_card = hc
		self.top_right = tr
		self.action_dock = dk
		self.quickbar = qb
		self.inv_drawer = inv
		self.spell_panel = sp
		self.char_sheet = cs
		self.interact = wi
		self.prompt_overlay = po
		self._bottom_top_y_sig = bottom_top_y_sig
	end)
	return self
end

return hud_mod
