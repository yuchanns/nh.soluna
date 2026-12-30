-- Stage 3 Persistent Reactive HUD & Drawer Coordinator.
-- Composes HeroCard, TopRightHud, ActionDock, Quickbar, WorldFeedback, WorldInteract,
-- PromptOverlay, PixelCursor, and the 5 Stage 3 Drawers (InventoryDrawer, SpellPanel,
-- CharSheet, ActionsDrawer, OptionsDrawer) under one S.root with zero steady-frame allocs.
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"
local quickbar_mod <const> = require "ui.quickbar"
local hero_card_mod <const> = require "ui.hero_card"
local top_right_mod <const> = require "ui.top_right_hud"
local action_dock_mod <const> = require "ui.action_dock"
local feedback_mod <const> = require "ui.world_feedback"
local interact_mod <const> = require "ui.world_interact"
local cursor_mod <const> = require "ui.pixel_cursor"
local prompt_ov_mod <const> = require "ui.prompt_overlay"
local inv_mod <const> = require "ui.inventory_drawer"
local spell_mod <const> = require "ui.spell_panel"
local sheet_mod <const> = require "ui.char_sheet"
local actions_mod <const> = require "ui.actions_drawer"
local options_mod <const> = require "ui.options_drawer"

global <const> none

local Hud <const> = {}
Hud.__index = Hud

function Hud:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
end

function Hud:reset()
	self:close_overlays()
	self.quickbar:reset()
	self.feedback:reset()
	self.interact:close()
	self.prompt_ov:clear_ime()
	self.hero_card:clear_tooltip()
end

function Hud:close_overlays()
	S.begin_batch()
	self._set_drawer(nil)
	self.top_right:close_popovers()
	self.interact:close()
	self.hero_card:clear_tooltip()
	S.end_batch()
end

function Hud:open_drawer(kind, arg)
	local cur <const> = self.active_drawer_sig()
	if cur == kind and not arg then
		self._set_drawer(nil)
		return
	end
	S.begin_batch()
	self.top_right:close_popovers()
	self.interact:close()
	self.hero_card:clear_tooltip()
	self._set_drawer(kind)
	if kind == "bag" then
		self.inv_drawer:open(arg or "all")
	elseif kind == "spells" then
		self.spell_panel:open()
	elseif kind == "sheet" then
		self.char_sheet:open(arg or "attr")
	elseif kind == "actions" then
		self.actions_drawer:open()
	elseif kind == "options" then
		self.options_drawer:open()
	end
	S.end_batch()
end

function Hud:has_overlay_open()
	return self.active_drawer_sig() ~= nil or self.top_right:is_modal_open()
end

function Hud:has_dismissible()
	return self._dismiss.has_active()
end

function Hud:dismiss_top()
	return self._dismiss:dismiss_top()
end

function Hud:sync_snapshot(snap)
	self.feedback:sync(snap, self._layout.touch_ui(), self._ctx, self._session:role_code(snap), self._session:hero_display_name())
	self.interact:validate(self._session)
end

function Hud:update(dt)
	self.feedback:update(dt)
end

function Hud:is_animating()
	return self.feedback:is_animating()
end

function Hud:on_scroll(delta)
	local d <const> = self.active_drawer_sig()
	if d == "bag" then self.inv_drawer:on_scroll(delta); return true end
	if d == "spells" then self.spell_panel:on_scroll(delta); return true end
	if d == "sheet" then self.char_sheet:on_scroll(delta); return true end
	if d == "options" then self.options_drawer:on_scroll(delta); return true end
	if not d and self.prompt_ov:is_active() then
		return self.prompt_ov:on_scroll(delta)
	end
	return false
end

function Hud:on_touch_drag(dy)
	local d <const> = self.active_drawer_sig()
	if d == "bag" then self.inv_drawer:on_touch_drag(dy); return true end
	if d == "spells" then self.spell_panel:on_touch_drag(dy); return true end
	if d == "sheet" then self.char_sheet:on_touch_drag(dy); return true end
	if d == "options" then self.options_drawer:on_touch_drag(dy); return true end
	if not d and self.prompt_ov:is_active() then
		return self.prompt_ov:on_touch_drag(dy)
	end
	return false
end

function Hud:reset_drag()
	self.inv_drawer:reset_drag()
	self.spell_panel:reset_drag()
	self.char_sheet:reset_drag()
	self.options_drawer:reset_drag()
	self.prompt_ov:reset_drag()
end

function Hud:is_over_chrome(x, y, prompt)
	if self:has_overlay_open() then return true end
	if self.top_right:is_over(x, y) then return true end
	if self.hero_card:is_over(x, y) then return true end
	if self.action_dock:is_over(x, y) then return true end
	if self.prompt_ov:is_over(x, y) then return true end
	if self.interact:is_over(x, y, prompt) then return true end
	return false
end

function Hud:hit_test(x, y, prompt, session, inp)
	local hit <const> = self._hit_result
	hit.id, hit.a, hit.b = nil, nil, nil

	-- 0. Unified click-outside dismissal for topmost active drawer / map / popover / tooltip / tile menu
	if self._dismiss:handle_outside(x, y) then
		hit.kind = "consume"
		return hit
	end

	-- 1. Open Stage 3 Drawers (highest HUD layer)
	local d <const> = self.active_drawer_sig()
	if d then
		if d == "bag" then
			self.inv_drawer:handle_click(x, y, session, self.quickbar, self._open_disc_fn, self._toast_fn)
		elseif d == "spells" then
			self.spell_panel:handle_click(x, y, session, self.quickbar, self._open_bk_fn, self._toast_fn)
		elseif d == "sheet" then
			self.char_sheet:handle_click(x, y, session)
		elseif d == "actions" then
			self.actions_drawer:handle_click(x, y, session)
		elseif d == "options" then
			self.options_drawer:handle_click(x, y, session)
		end
		hit.kind = "consume"
		return hit
	end

	-- 2. Expanded Floor Map or System Menu Popover or Top-Right Bar
	local tr_act, tr_a, tr_b = self.top_right:hit_test(x, y, self._world)
	if tr_act then
		self.interact:close()
		hit.kind = (tr_act == "consume") and "consume" or "action"
		hit.id, hit.a, hit.b = tr_act, tr_a, tr_b
		return hit
	end

	-- 3. Active Inline Prompt Overlay (getpos / yn / getlin / paranoid)
	local po_act <const> = self.prompt_ov:hit_test(x, y, prompt, session)
	if po_act then
		hit.kind = "consume"
		return hit
	end

	-- 4. WorldInteract (drawn above HeroCard/ActionDock; strictly hits compass or inside wi_box)
	local wi_act <const> = self.interact:hit_test_inside(x, y, prompt, session, inp)
	if wi_act then
		hit.kind = "consume"
		return hit
	end

	-- 5. HeroCard + Condition Badges + Time/Interrupt Badge
	local hc_act <const> = self.hero_card:hit_test(x, y)
	if hc_act then
		self.interact:close()
		hit.kind = (hc_act == "consume") and "consume" or "action"
		hit.id = hc_act
		return hit
	end

	-- 6. Bottom ActionDock
	local ad_act, ad_a = self.action_dock:hit_test(x, y)
	if ad_act then
		self.interact:close()
		hit.kind = (ad_act == "consume") and "consume" or "action"
		hit.id, hit.a = ad_act, ad_a
		return hit
	end

	-- 7. Dismissable bottom RPG dialogue / parchment engraving banner
	local fb_act <const> = self.feedback:hit_test(x, y)
	if fb_act then
		hit.kind = "consume"
		return hit
	end

	return nil
end

function Hud:draw(batch, ctx, world, session, prompt, inp, world_drawn, mono_font, ui_font, hover_tx, hover_ty, modal_open)
	local vw <const>, vh <const> = self._vw(), self._vh()
	if not world_drawn then
		batch:add(matquad.quad(vw, vh, 0xff0a0d1c), 0, 0)
	end

	local hx <const>, hy <const> = self.hover_x, self.hover_y
	local dock_h <const> = self.action_dock:dock_height()
	local overlay_open <const> = self:has_overlay_open() or modal_open
	local suppress_fb <const> = overlay_open or self.prompt_ov:has_bottom_card()

	-- World-space feedback (floating popups, speech bubbles, subtitles, engraving, RPG dialogue)
	if world_drawn then
		self.feedback:draw(batch, ctx, world, vw, vh, dock_h, ui_font, suppress_fb)
	end

	-- Persistent Stage 3 HUD chrome (below WorldInteract/PromptOverlay/TopRight in exact hit_test reverse order)
	self.hero_card:draw(batch, ctx, world, hx, hy, ui_font)
	self.action_dock:draw(batch, ctx, hx, hy, ui_font)
	if world_drawn and not overlay_open then
		self.interact:draw(batch, ctx, world, session, prompt, inp, vw, vh, hx, hy, ui_font)
	end
	self.prompt_ov:draw(batch, ctx, hx, hy, ui_font, mono_font)
	self.top_right:draw(batch, ctx, world, hx, hy, ui_font)

	-- Active Stage 3 Drawer
	local d <const> = self.active_drawer_sig()
	if d == "bag" then
		self.inv_drawer:draw(batch, ctx, hx, hy, ui_font, self.quickbar)
	elseif d == "spells" then
		self.spell_panel:draw(batch, ctx, hx, hy, ui_font, self.quickbar)
	elseif d == "sheet" then
		self.char_sheet:draw(batch, ctx, world, hx, hy, ui_font)
	elseif d == "actions" then
		self.actions_drawer:draw(batch, ctx, hx, hy, ui_font)
	elseif d == "options" then
		self.options_drawer:draw(batch, ctx, hx, hy, ui_font)
	end

	-- Transient UI toast (renders above drawers so quickbar-full feedback is always visible)
	self.feedback:draw_toast(batch, ctx, vw, vh, ui_font)

	-- Desktop pixel context cursor (strictly when over bare map & no modal/drawer/HUD chrome)
	if not overlay_open and not self:is_over_chrome(hx, hy, prompt) then
		cursor_mod.draw(batch, hx, hy, hover_tx, hover_ty, session, prompt, self._layout.touch_ui())
	end
end

local hud_mod <const> = {}

function hud_mod.new(ui_layout, draw_ctx, session, prompt, world, modal_kind_sig, blink_sig)
	local self <const> = setmetatable(table_create(0, 18), Hud)
	self.hover_x = -1
	self.hover_y = -1
	self._hit_result = table_create(0, 4)
	self._layout = ui_layout
	self._ctx = draw_ctx
	self._session = session
	self._world = world
	self._vw = ui_layout.vw_sig
	self._vh = ui_layout.vh_sig

	S.root(function()
		local active_drawer_sig <const>, set_drawer <const> = S.signal(nil)
		self.active_drawer_sig = active_drawer_sig
		self._set_drawer = set_drawer

		local qb <const> = quickbar_mod.new(session, ui_layout)
		self.quickbar = qb

		local hc <const> = hero_card_mod.new(ui_layout, draw_ctx, session)
		local tr <const> = top_right_mod.new(ui_layout, draw_ctx, session, world)
		local ad <const> = action_dock_mod.new(ui_layout, draw_ctx, session, qb, active_drawer_sig)
		local fb <const> = feedback_mod.new()
		local function rect_top_safe(c_left, card_w)
			local vw <const> = ui_layout.vw_sig()
			local compact <const> = ui_layout.compact()
			local edge <const> = compact and 8 or 12
			local c_right <const> = c_left + card_w
			local safe = hc:top_safe_for_span(c_left, c_right)
			if c_right > vw - edge - tr.box_w_sig() - 4 then
				local tb <const> = tr.bottom_sig() + 4
				if tb > safe then safe = tb end
			end
			return safe
		end
		local function top_safe_fn(card_w)
			local vw <const> = ui_layout.vw_sig()
			return rect_top_safe((vw - card_w) // 2, card_w)
		end
		local function top_ver_fn()
			local hv <const> = hc._layout_ver and hc._layout_ver() or 0
			return hv * 65536 + tr.bottom_sig() * 256 + tr.box_w_sig()
		end
		local wi <const> = interact_mod.new(ui_layout, draw_ctx, rect_top_safe, ad.dock_h_sig, top_ver_fn)
		local po <const> = prompt_ov_mod.new(ui_layout, draw_ctx, session, prompt, blink_sig, hc.fatal_h_sig, ad.dock_h_sig, top_safe_fn)

		local is_bag <const> = S.memo(function() return active_drawer_sig() == "bag" end)
		local is_spells <const> = S.memo(function() return active_drawer_sig() == "spells" end)
		local is_sheet <const> = S.memo(function() return active_drawer_sig() == "sheet" end)
		local is_actions <const> = S.memo(function() return active_drawer_sig() == "actions" end)
		local is_options <const> = S.memo(function() return active_drawer_sig() == "options" end)

		local function make_setter(name)
			return function(on)
				if on then set_drawer(name) elseif active_drawer_sig() == name then set_drawer(nil) end
			end
		end

		self.hero_card = hc
		self.top_right = tr
		self.action_dock = ad
		self.feedback = fb
		self.interact = wi
		self.prompt_ov = po
		self._open_disc_fn = function() self:open_drawer("sheet", "disc") end
		self._open_bk_fn = function() self:open_drawer("bag", "bk") end
		self._toast_fn = function(msg) fb:push_toast(msg) end
		self.inv_drawer = inv_mod.new(ui_layout, draw_ctx, session, qb, is_bag, make_setter("bag"))
		self.spell_panel = spell_mod.new(ui_layout, draw_ctx, session, is_spells, make_setter("spells"))
		self.char_sheet = sheet_mod.new(ui_layout, draw_ctx, session, is_sheet, make_setter("sheet"))
		self.actions_drawer = actions_mod.new(ui_layout, draw_ctx, is_actions, make_setter("actions"))
		self.options_drawer = options_mod.new(ui_layout, draw_ctx, session, is_options, make_setter("options"))

		local dismiss <const> = V.dismiss_scope()
		dismiss:register {
			priority = 50,
			active = is_bag,
			refs = { self.inv_drawer._rects.modal },
			on_dismiss = function() self.inv_drawer:close() end,
		}
		dismiss:register {
			priority = 50,
			active = is_spells,
			refs = { self.spell_panel._rects.modal },
			on_dismiss = function() self.spell_panel:close() end,
		}
		dismiss:register {
			priority = 50,
			active = is_sheet,
			refs = { self.char_sheet._rects.modal },
			on_dismiss = function() self.char_sheet:close() end,
		}
		dismiss:register {
			priority = 50,
			active = is_actions,
			refs = { self.actions_drawer._rects.modal },
			on_dismiss = function() self.actions_drawer:close() end,
		}
		dismiss:register {
			priority = 50,
			active = is_options,
			refs = { self.options_drawer._rects.modal },
			on_dismiss = function() self.options_drawer:close() end,
		}
		dismiss:register {
			priority = 40,
			active = tr.map_open_sig,
			refs = { tr._tree:ref("map_modal") },
			on_dismiss = function() tr:close_popovers() end,
		}
		dismiss:register {
			priority = 30,
			active = tr.sys_open_sig,
			refs = { tr._tree:ref("sys_pop") },
			on_dismiss = function() tr:close_popovers() end,
		}
		dismiss:register {
			priority = 20,
			active = hc.tip_open_sig,
			refs = hc.tip_refs,
			on_dismiss = function() hc:clear_tooltip() end,
		}
		dismiss:register {
			priority = 10,
			active = wi.menu_open_sig,
			refs = { wi._tree:ref("wi_box") },
			on_dismiss = function() wi:close() end,
		}
		self._dismiss = dismiss

		-- Automatically close Stage 3 drawers when NetHack pops a modal dialog or enters targeting.
		S.effect(function()
			local mk <const> = modal_kind_sig()
			local ps <const> = prompt.state_sig()
			if mk ~= nil or (ps and (ps.targeting or ps.is_inline)) then
				set_drawer(nil)
				tr:close_popovers()
				wi:close()
			end
		end)
	end)
	return self
end

return hud_mod
