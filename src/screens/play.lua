-- Play screen: composes sibling 2.5D world, Stage 3 reactive HUD + drawers, and reactive
-- modal dialog host, routing pointer, touch drag/long-press, and keyboard input cleanly by layer.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local table_create <const> = table.create
local utf8_char <const> = utf8.char

local ltask <const> = require "ltask"
local input_mod <const> = require "nh.input"
local prompt_mod <const> = require "nh.prompt"
local S <const> = require "ui.signal"
local hud_mod <const> = require "ui.hud"
local dialogs_mod <const> = require "ui.dialogs.host"

global <const> none

local POINTER_DRAG_SLOP <const> = 12
local POINTER_TAP_MAX_SEC <const> = 0.42
local POINTER_LONG_PRESS_SEC <const> = 0.45
local ORBIT_DRAG_SENS <const> = 0.008
local ORBIT_KEY_SPEED <const> = 1.8

local PlayScreen <const> = {}
PlayScreen.__index = PlayScreen

local function send_poskey_move(self, keycode, byte_val, arm)
	if arm then
		local hero_rem <const>, hero_tx <const>, hero_ty <const> = self.world:hero_nav_state()
		local keep_mom <const> = hero_rem > 0.01 or self.inp.held_steps >= 2
		self.inp:start_hold(keycode, byte_val, hero_tx, hero_ty, keep_mom)
	end
	if not self.session:send_key(byte_val) and arm then
		self.inp:clear_hold()
	end
end

function PlayScreen:sync_snapshot(snap)
	if snap and snap.dir_serial then
		self.inp:sync_dirs(snap.dir_serial, snap.dir_walk, snap.dir_run)
	end
	self.prompt:sync(snap, self.inp)
	self.world:sync_world(snap)
	if snap and snap.world and snap.world.ready then
		self.world:sync_calendar_tod(snap.world.cal_hour, snap.world.cal_min)
	end
	if self.hud then
		self.hud:sync_snapshot(snap)
	end
end

function PlayScreen:toggle_debug()
	if self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	self.hud:close_overlays()
	self.dialogs:toggle_debug(self.prompt, self.session, self.inp)
end

function PlayScreen:cycle_tod()
	self.world:cycle_tod()
end

function PlayScreen:_clear_pointer_state()
	self._orbit_drag = false
	self._orbit_x = nil
	self._map_ptr = nil
	self._map_down_x = nil
	self._map_down_y = nil
	self._map_last_x = nil
	self._map_down_t = 0
	self._map_dragging = false
	self._map_long_fired = false
	self._touch_ui = false
	self._touch_dlg = nil
	self._touch_hud_layer = nil
	self._touch_x = nil
	self._touch_y = nil
	self._touch_last_y = nil
	self._touch_moved = false
	self._hover_tx = nil
	self._hover_ty = nil
	if self.world then self.world:set_hover_tile(nil, nil) end
end

function PlayScreen:_begin_map_pointer(source, x, y)
	self._map_ptr = source
	self._map_down_x = x
	self._map_down_y = y
	self._map_last_x = x
	self._map_down_t = ltask.counter()
	self._map_dragging = false
	self._map_long_fired = false
end

function PlayScreen:_move_map_pointer(source, x, y)
	if self._map_ptr ~= source then return end
	if self.dialogs:is_open() or self.hud:has_overlay_open() then
		self._map_ptr = nil
		self._map_dragging = false
		return
	end
	if not self._map_dragging then
		if x and y and self._map_down_x and self._map_down_y then
			local total_dx <const> = x - self._map_down_x
			local total_dy <const> = y - self._map_down_y
			if math_abs(total_dx) > POINTER_DRAG_SLOP or math_abs(total_dy) > POINTER_DRAG_SLOP then
				self._map_dragging = true
				self._map_last_x = x
				local excess_dx = 0
				if total_dx > POINTER_DRAG_SLOP then
					excess_dx = total_dx - POINTER_DRAG_SLOP
				elseif total_dx < -POINTER_DRAG_SLOP then
					excess_dx = total_dx + POINTER_DRAG_SLOP
				end
				if excess_dx ~= 0 then
					self.world:rotate_camera(-excess_dx * ORBIT_DRAG_SENS)
				end
			end
		end
	elseif x and self._map_last_x then
		local dx <const> = x - self._map_last_x
		self._map_last_x = x
		if dx ~= 0 then
			self.world:rotate_camera(-dx * ORBIT_DRAG_SENS)
		end
	end
end

function PlayScreen:_end_map_pointer(source, x, y)
	if self._map_ptr ~= source then return end
	if x and y then
		self:_move_map_pointer(source, x, y)
		if self._map_ptr ~= source then return end
	end
	local was_drag <const> = self._map_dragging
	local was_long <const> = self._map_long_fired
	local elapsed <const> = ltask.counter() - self._map_down_t
	local tx <const> = x or self._map_down_x
	local ty <const> = y or self._map_down_y
	self._map_ptr = nil
	self._map_dragging = false
	self._map_long_fired = false
	if not was_drag and not was_long and tx and ty then
		self:_click_map_tile(tx, ty, elapsed >= POINTER_LONG_PRESS_SEC)
	end
end

function PlayScreen:_update_hover_tile(x, y)
	if self.ui_layout.touch_ui() or self.dialogs:is_open() or self.hud:is_over_chrome(x, y, self.prompt) then
		self._hover_tx, self._hover_ty = nil, nil
		self.world:set_hover_tile(nil, nil)
		return
	end
	local tx, ty = self.world:screen_to_tile(x, y)
	self._hover_tx, self._hover_ty = tx, ty
	self.world:set_hover_tile(tx, ty)
end

function PlayScreen:on_mouse_move(x, y)
	if self._orbit_drag and self._orbit_x ~= nil and not self.dialogs:is_open() and not self.hud:has_overlay_open() then
		local dx <const> = x - self._orbit_x
		self._orbit_x = x
		if dx ~= 0 then
			self.world:rotate_camera(-dx * ORBIT_DRAG_SENS)
		end
	else
		self:_move_map_pointer("mouse", x, y)
	end
	self.hud:set_mouse(x, y)
	self:_update_hover_tile(x, y)
end

function PlayScreen:on_mouse_button(btn, pressed)
	if btn == 0 then
		local mx <const>, my <const> = self.hud.hover_x, self.hud.hover_y
		if pressed == 1 then
			if self.dialogs:is_open() or self.hud:has_dismissible() or self.hud:is_over_chrome(mx, my, self.prompt) then
				self:on_pointer_down(mx, my)
			else
				self:_begin_map_pointer("mouse", mx, my)
			end
		else
			self:_end_map_pointer("mouse", mx, my)
		end
	elseif btn == 1 then
		if pressed == 1 and not self.dialogs:is_open() and not self.hud:has_overlay_open() then
			self._orbit_drag = true
			self._orbit_x = self.hud.hover_x
		else
			self._orbit_drag = false
			self._orbit_x = nil
		end
	elseif btn == 2 and pressed == 1 and not self.dialogs:is_open() and not self.hud:has_overlay_open() then
		self.world:reset_camera_angle()
	end
end

function PlayScreen:on_mouse_scroll(dy)
	local step <const> = dy > 0 and -3 or (dy < 0 and 3 or 0)
	if self.dialogs:is_open() then
		if step ~= 0 then self.dialogs:on_scroll(step) end
		return
	end
	if self.hud:has_overlay_open() then
		if step ~= 0 then self.hud:on_scroll(step) end
		return
	end
	if step ~= 0 and self.hud:on_scroll(step) then
		return
	end
	if dy and dy ~= 0 then
		self.world:adjust_zoom(dy)
	end
end

function PlayScreen:on_touch_begin(x, y)
	self.ui_layout:set_touch_mode(true)
	self._hover_tx, self._hover_ty = nil, nil
	self.world:set_hover_tile(nil, nil)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	local dlg_kind <const> = self.dialogs.active_kind_sig()
	local hud_layer <const> = (dlg_kind == nil) and self.hud:top_dismissible() or nil
	if dlg_kind ~= nil or hud_layer ~= nil or (x and y and self.hud:is_over_chrome(x, y, self.prompt)) then
		self._touch_ui = true
		self._touch_dlg = dlg_kind
		self._touch_hud_layer = hud_layer
		self._touch_x = x
		self._touch_y = y
		self._touch_last_y = y
		self._touch_moved = false
		self.dialogs:reset_drag()
		self.hud:reset_drag()
	else
		self._touch_ui = false
		self._touch_dlg = nil
		self._touch_hud_layer = nil
		self:_begin_map_pointer("touch", x, y)
	end
end

function PlayScreen:on_touch_moved(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	if self._touch_ui then
		if x and y and self._touch_x and self._touch_y then
			if not self._touch_moved and (math_abs(x - self._touch_x) > POINTER_DRAG_SLOP or math_abs(y - self._touch_y) > POINTER_DRAG_SLOP) then
				self._touch_moved = true
			end
			if self._touch_moved and self._touch_last_y then
				local dy <const> = y - self._touch_last_y
				self._touch_last_y = y
				if self.dialogs:is_open() then
					self.dialogs:on_touch_drag(dy)
				else
					self.hud:on_touch_drag(dy)
				end
			end
		end
	else
		self:_move_map_pointer("touch", x, y)
	end
end

function PlayScreen:on_touch_end(x, y)
	if self._touch_ui then
		local down_x <const>, down_y <const> = self._touch_x, self._touch_y
		local touch_dlg <const> = self._touch_dlg
		local touch_layer <const> = self._touch_hud_layer
		local tx <const> = x or down_x
		local ty <const> = y or down_y
		local moved_far <const> = tx and ty and down_x and down_y
			and (math_abs(tx - down_x) > POINTER_DRAG_SLOP or math_abs(ty - down_y) > POINTER_DRAG_SLOP)
		local should_tap <const> = not self._touch_moved and not moved_far
		self._touch_ui = false
		self._touch_dlg = nil
		self._touch_hud_layer = nil
		self._touch_moved = false
		self._touch_last_y = nil
		if should_tap and tx and ty then
			local cur_dlg <const> = self.dialogs.active_kind_sig()
			if touch_dlg ~= nil then
				if cur_dlg ~= touch_dlg then return end
			elseif touch_layer ~= nil then
				if cur_dlg ~= nil or self.hud:top_dismissible() ~= touch_layer then return end
			else
				if cur_dlg ~= nil or self.hud:top_dismissible() ~= nil then return end
			end
			self:on_pointer_down(tx, ty)
		end
		return
	end
	self:_end_map_pointer("touch", x, y)
end

function PlayScreen:on_touch_cancelled()
	self._map_ptr = nil
	self._map_dragging = false
	self._map_long_fired = false
	self._touch_ui = false
	self._touch_dlg = nil
	self._touch_hud_layer = nil
	self._touch_moved = false
	self._touch_last_y = nil
end

function PlayScreen:_handle_hud_action(id, a, b)
	if id == "toggle_lang" then
		self.on_toggle_lang()
	elseif id == "toggle_debug" then
		self:toggle_debug()
	elseif id == "toggle_pause" then
		self.session:toggle_pause(self.inp)
	elseif id == "interrupt_occ" then
		self.session:interrupt_occupation()
	elseif id == "reset_north" then
		self.world:reset_camera_angle()
	elseif id == "center_hero" then
		self.world:reset_camera_center()
	elseif id == "travel_tile" and a and b then
		self.inp:clear_hold()
		self.session:do_tile_action(a, b, 21, 0) -- NHRT_TACT_TRAVEL
	elseif id == "open_bag" then
		self.hud:open_drawer("bag", "all")
	elseif id == "open_spells" then
		self.hud:open_drawer("spells")
	elseif id == "open_actions" then
		self.hud:open_drawer("actions")
	elseif id == "open_sheet" then
		self.hud:open_drawer("sheet", "attr")
	elseif id == "open_chronicle" then
		self.hud:open_drawer("sheet", "log")
	elseif id == "open_discoveries" then
		self.hud:open_drawer("sheet", "disc")
	elseif id == "open_options" then
		self.hud:open_drawer("options")
	elseif id == "open_overview" then
		self.hud:close_overlays()
		if self.prompt.command then self.session:send_key(15) end -- ^O
	elseif id == "open_help" then
		self.hud:close_overlays()
		if self.prompt.kind == "none" then self.session:refresh(false) end
		if self.prompt.command or self.prompt.targeting then
			self.session:send_key(string_byte("?"))
		end
	elseif id == "save_exit" then
		self.hud:close_overlays()
		if self.prompt.kind == "none" then self.session:refresh(false) end
		if self.prompt.command then self.session:send_key(string_byte("S")) end
	elseif id == "quit_run" then
		self.hud:close_overlays()
		if self.prompt.kind == "none" then self.session:refresh(false) end
		if self.prompt.command then self.session:request_ext_cmd("quit") end
	elseif id == "exit_tutorial" then
		self.hud:close_overlays()
		if self.on_return_to_create then self.on_return_to_create() end
	elseif id == "swap_weapon" then
		if self.prompt.command then self.session:send_key(string_byte("x")) end
	elseif id == "wait_turn" then
		if self.prompt.command then self.session:send_key(string_byte(".")) end
	elseif id == "search_area" then
		if self.prompt.command then self.session:send_key(string_byte("s")) end
	elseif id == "toggle_qedit" then
		self.hud.quickbar:toggle_edit()
	elseif id == "quickslot" and a then
		local qres <const> = self.hud.quickbar:on_slot_click(a, self.session)
		if qres == "pick_slot" then
			local inv <const> = self.session.inv_sig()
			local sp <const> = self.session.spells_sig()
			if inv and #inv > 0 then
				self.hud:open_drawer("bag", "all")
			elseif sp and #sp > 0 then
				self.hud:open_drawer("spells")
			else
				self.hud:open_drawer("bag", "all")
			end
		end
	elseif id == "primary_action" then
		if self.prompt.kind == "none" then self.session:refresh(false) end
		if not self.prompt.command then return end
		if a == "pickup" then self.session:send_key(string_byte(","))
		elseif a == "down" then self.session:send_key(string_byte(">"))
		elseif a == "up" then self.session:send_key(string_byte("<"))
		elseif a == "loot" then self.session:request_ext_cmd("loot")
		elseif a == "drink" then self.session:send_key(string_byte("q"))
		elseif a == "pray" then self.session:request_ext_cmd("pray")
		elseif a == "pay" then self.session:send_key(string_byte("p"))
		elseif a == "sit" then self.session:request_ext_cmd("sit")
		else self.session:send_key(string_byte(";")) end
	end
end

function PlayScreen:_click_map_tile(mx, my, force_menu)
	if self.dialogs:is_open() or self.hud:is_over_chrome(mx, my, self.prompt) then
		return
	end
	if self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	if self.prompt.kind == "poskey" then
		local tx <const>, ty <const> = self.world:screen_to_tile(mx, my)
		if tx and ty then
			self.inp:clear_hold()
			if self.prompt.command and not self.prompt.targeting then
				if self.hud.interact:try_open_tile(tx, ty, self.session, self.world, force_menu == true) then
					return
				end
			end
			self.session:send_pos(tx, ty, 1)
		end
	elseif self.prompt.is_dir then
		-- Direct click on any world tile during 8-dir compass picks that direction!
		local tx <const>, ty <const> = self.world:screen_to_tile(mx, my)
		local snap <const> = self.session.snap
		local hero <const> = snap and snap.world and snap.world.hero
		if tx and ty and hero and hero.x and hero.y then
			local dx <const> = tx - hero.x
			local dy <const> = ty - hero.y
			local sdx <const> = dx > 0 and 1 or (dx < 0 and -1 or 0)
			local sdy <const> = dy > 0 and 1 or (dy < 0 and -1 or 0)
			local slot = 0
			if sdx == -1 and sdy == 0 then slot = 1
			elseif sdx == -1 and sdy == -1 then slot = 2
			elseif sdx == 0 and sdy == -1 then slot = 3
			elseif sdx == 1 and sdy == -1 then slot = 4
			elseif sdx == 1 and sdy == 0 then slot = 5
			elseif sdx == 1 and sdy == 1 then slot = 6
			elseif sdx == 0 and sdy == 1 then slot = 7
			elseif sdx == -1 and sdy == 1 then slot = 8 end
			self.session:send_key(self.inp:dir_slot_byte(slot, false))
		end
	end
end

function PlayScreen:on_pointer_down(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	local mx <const>, my <const> = self.hud.hover_x, self.hud.hover_y

	-- Layer 1: Engine modal dialog host
	if self.dialogs:is_open() then
		self.dialogs:handle_click(mx, my, self.prompt, self.session, self._cycle_tod, self.on_return_to_create)
		return
	end

	-- Layer 2: Stage 3 HUD, Drawers, PromptOverlay & WorldInteract (UI-only entry point)
	local hit <const> = self.hud:hit_test(mx, my, self.prompt, self.session, self.inp)
	if hit and hit.kind == "action" then
		self:_handle_hud_action(hit.id, hit.a, hit.b)
	end
end

function PlayScreen:track_key_down(keycode)
	if self.inp:update_modifier(keycode, true) then
		return false, true
	end
	if not self.ui_layout.compact() then
		self.ui_layout:set_touch_mode(false)
	end
	self._suppress_char = nil
	return self.inp:key_down(keycode), false
end

function PlayScreen:on_key_up(keycode)
	if self.inp:update_modifier(keycode, false) then
		return
	end
	if keycode == self.inp.last_key then
		self._suppress_char = nil
	end
	self.inp:key_up(keycode)
end

function PlayScreen:on_key_down(keycode, was_down)
	if not was_down and self.prompt.kind == "none" then
		self.session:refresh(false)
	end

	-- Layer 1: Active engine modal dialog
	local m_handled <const>, m_sup <const> = self.dialogs:on_key(keycode, self.prompt, self.session, self.on_return_to_create, was_down)
	if m_handled then
		self._suppress_char = m_sup
		return
	end

	-- Layer 1b: Stage 3 Dismissible Overlays / Drawers / Map / Popovers Escape & Scroll
	if keycode == input_mod.K_ESCAPE and not was_down and self.hud:has_dismissible() then
		self.hud:dismiss_top()
		return
	end
	if self.hud:has_overlay_open() then
		if keycode == input_mod.K_UP then
			self.hud:on_scroll(-1); return
		elseif keycode == input_mod.K_DOWN then
			self.hud:on_scroll(1); return
		elseif keycode == input_mod.K_PAGE_UP then
			self.hud:on_scroll(-5); return
		elseif keycode == input_mod.K_PAGE_DOWN then
			self.hud:on_scroll(5); return
		end
		local ctrl_b <const> = self.inp:ctrl_byte(keycode)
		if ctrl_b and not was_down then
			if (ctrl_b == 16 or ctrl_b == 24) and self.hud.active_drawer_sig() == "sheet" then
				self._suppress_char = keycode
				self.hud:close_overlays()
			elseif ctrl_b == 15 and self.hud.top_right.map_open_sig() then
				self._suppress_char = keycode
				self.hud:close_overlays()
			end
		end
		return
	elseif self.hud.interact:is_open() and keycode == input_mod.K_ESCAPE and not was_down then
		self.hud.interact:close()
		return
	elseif keycode == input_mod.K_ESCAPE and not was_down then
		local snap <const> = self.session.snap
		local h <const> = snap and snap.world and snap.world.ready and snap.world.hero
		if h and (((h.state_flags or 0) & 2048) ~= 0) then
			self.session:interrupt_occupation()
			return
		end
	end

	-- Alt+Q/E or Alt+Left/Right orbit 360° camera; Alt+R resets north
	if self.inp.alt and not self.inp.ctrl and not self.inp.super then
		if keycode == input_mod.K_Q or keycode == input_mod.K_E
			or keycode == input_mod.K_LEFT or keycode == input_mod.K_RIGHT then
			return
		elseif keycode == input_mod.K_R then
			if not was_down then self.world:reset_camera_angle() end
			return
		end
	end

	-- Layer 2: Inline prompt
	local p_handled <const>, p_sup <const> = self.prompt:on_key(keycode, self.session, self.inp, was_down, self.world:camera_octant())
	if p_handled then
		self._suppress_char = p_sup
		return
	end

	local pkind <const> = self.prompt.kind
	local dir_poskey <const> = (pkind == "poskey")
		and (self.prompt.command or self.prompt.prefix or self.prompt.targeting)

	if dir_poskey or pkind == "none" then
		local kp_ch <const> = self.inp:kp_char_byte(keycode)
		if kp_ch then self._suppress_char = kp_ch end
	end

	if was_down then
		if keycode == input_mod.K_SPACE then self._suppress_char = 32 end
		return
	end

	if keycode == input_mod.K_SPACE
		and (self.prompt.command or self.prompt.prefix or (pkind == "none" and not self.prompt.was_targeting)) then
		self._suppress_char = 32
		self.session:toggle_pause(self.inp)
		return
	end

	if pkind == "poskey" then
		if dir_poskey then
			local dir_b <const>, dir_ext <const> = self.inp:dir_byte(keycode, self.world:camera_octant())
			if dir_b then
				self.hud.interact:close()
				if self.prompt.erase_key and dir_ext and dir_b >= 48 and dir_b <= 57 then
					self.session:request_count_move(dir_ext)
					return
				end
				send_poskey_move(self, keycode, dir_b, self.prompt.command and not self.session.paused and not self.inp.shift)
				return
			end
		end
		local ctrl_b <const> = self.inp:ctrl_byte(keycode)
		if ctrl_b then
			self._suppress_char = keycode
			if self.prompt.command then
				if ctrl_b == 16 then -- ^P Chronicle drawer
					self.hud:open_drawer("sheet", "log")
					return
				elseif ctrl_b == 24 then -- ^X Attributes sheet
					self.hud:open_drawer("sheet", "attr")
					return
				elseif ctrl_b == 15 then -- ^O Floor Map / Dungeon Overview
					self.hud.top_right:toggle_map()
					return
				end
			end
			self.session:send_key(ctrl_b)
			return
		end
		if keycode == input_mod.K_ESCAPE then
			self.session:send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			self.session:send_key(13)
		elseif keycode == input_mod.K_TAB then
			self.session:send_key(9)
		elseif keycode == input_mod.K_BACKSPACE and self.prompt.erase_key then
			self.session:send_key(self.prompt.erase_key)
		elseif keycode == input_mod.K_SPACE and self.prompt.targeting then
			self._suppress_char = 32
			self.session:send_key(32)
		end
	end
end

function PlayScreen:on_char(codepoint)
	local sup <const> = self._suppress_char
	self._suppress_char = nil
	if sup and (codepoint == sup or (sup >= 65 and sup <= 90 and codepoint == sup + 32)) then
		return
	end
	if self.inp.ctrl or self.inp.alt or self.inp.super then return end
	local is_repeat <const> = self.inp.last_repeat

	-- Allow UTF-8 IME input strictly for the searchable '#' extended-command dialog
	if codepoint > 126 then
		if codepoint ~= 127 and self.dialogs:active_kind() == "extcmd" then
			self.dialogs:on_char(codepoint, utf8_char(codepoint), self.prompt, self.session, self._cycle_tod, is_repeat)
		end
		return
	end
	if codepoint < 32 then return end

	if not is_repeat and self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	local ch <const> = string_char(codepoint)

	-- Layer 1: Active engine modal dialog
	if self.dialogs:on_char(codepoint, ch, self.prompt, self.session, self._cycle_tod, is_repeat) then
		return
	end
	-- Layer 1b: Stage 3 Drawer toggle shortcuts when open
	if self.hud:has_overlay_open() then
		if not is_repeat then
			if ch == "i" and self.hud.active_drawer_sig() == "bag" then self.hud:close_overlays()
			elseif (ch == "Z" or ch == "+") and self.hud.active_drawer_sig() == "spells" then self.hud:close_overlays()
			elseif ch == "O" and self.hud.active_drawer_sig() == "options" then self.hud:close_overlays()
			elseif ch == "\\" and self.hud.active_drawer_sig() == "sheet" then self.hud:close_overlays() end
		end
		return
	end
	-- Layer 2: Inline prompt
	if self.prompt:on_char(codepoint, ch, self.session, is_repeat) then
		return
	end
	-- Layer 3: World exploration & Stage 3 drawer shortcuts
	if self.prompt.kind == "poskey" then
		if is_repeat then return end
		self.hud.interact:close()
		if self.prompt.command and not self.prompt.targeting then
			if ch == "i" then self.hud:open_drawer("bag", "all"); return
			elseif ch == "+" or ch == "Z" then self.hud:open_drawer("spells"); return
			elseif ch == "O" then self.hud:open_drawer("options"); return
			elseif ch == "\\" then self.hud:open_drawer("sheet", "disc"); return
			elseif ch >= "1" and ch <= "5" and not self.prompt.prefix then
				local slot_idx <const> = codepoint - 48
				if self.hud.quickbar:on_slot_click(slot_idx, self.session) then
					return
				end
			end
		end
		local arm <const> = self.prompt.command and not self.session.paused
			and self.inp.last_key ~= nil and self.inp:is_walk_char(codepoint)
		send_poskey_move(self, self.inp.last_key, codepoint, arm)
	end
end

function PlayScreen:deactivate()
	self.inp:clear_hold()
	self._suppress_char = nil
	self:_clear_pointer_state()
end

function PlayScreen:on_focus_lost()
	self.inp:reset()
	self._suppress_char = nil
	self:_clear_pointer_state()
end

function PlayScreen:reset()
	self.inp:reset_session()
	self.prompt:reset()
	self.dialogs:reset()
	self.hud:reset()
	self._suppress_char = nil
	self:_clear_pointer_state()
end

function PlayScreen:is_animating()
	if self._orbit_drag or self._map_dragging then return true end
	if self.hud:is_animating() then return true end
	if not self.dialogs:is_open() and not self.hud:has_overlay_open() then
		if self.inp.held_byte ~= nil then return true end
		if self.inp.alt and not self.inp.ctrl and not self.inp.super then
			if self.inp:is_key_down(input_mod.K_Q) or self.inp:is_key_down(input_mod.K_E)
				or self.inp:is_key_down(input_mod.K_LEFT) or self.inp:is_key_down(input_mod.K_RIGHT) then
				return true
			end
		end
	end
	return self.world:is_animating()
end

function PlayScreen:draw(batch, draw_ctx, dt, clock, mono_font, ui_font)
	local blink <const> = (math_floor(clock * 2) % 2 == 0)
	if blink ~= self._last_blink then
		self._last_blink = blink
		self._set_blink(blink)
	end

	-- Fire live long-press tile menu while finger/mouse is held still on a tile!
	if self._map_ptr and not self._map_dragging and not self._map_long_fired
		and self._map_down_x and self._map_down_y
		and (ltask.counter() - self._map_down_t) >= POINTER_LONG_PRESS_SEC then
		self._map_long_fired = true
		self:_click_map_tile(self._map_down_x, self._map_down_y, true)
	end

	local modal_open <const> = self.dialogs:is_open()
	local overlay_blocks <const> = modal_open or self.hud:has_overlay_open()
	if not overlay_blocks and self.inp.alt and not self.inp.ctrl and not self.inp.super then
		local rot_dir = 0
		if self.inp:is_key_down(input_mod.K_Q) or self.inp:is_key_down(input_mod.K_LEFT) then rot_dir = rot_dir + 1 end
		if self.inp:is_key_down(input_mod.K_E) or self.inp:is_key_down(input_mod.K_RIGHT) then rot_dir = rot_dir - 1 end
		if rot_dir ~= 0 then self.world:rotate_camera(rot_dir * ORBIT_KEY_SPEED * dt) end
	end

	local hero_rem <const>, hero_tx <const>, hero_ty <const> = self.world:hero_nav_state()
	self.session:step_realtime(dt, self.inp, overlay_blocks, hero_rem, hero_tx, hero_ty)
	self.prompt:step_busy(dt)
	self.hud:update(dt)

	local key_held <const> = (not overlay_blocks) and (self.inp.held_byte ~= nil)
	local want_run <const> = key_held and (self.inp.held_steps >= 3 or self.inp.shift)
	local world_drawn <const> = self.world:draw(batch, self.session.snap, dt, clock, key_held, want_run)
	self.hud:draw(batch, draw_ctx, self.world, self.session, self.prompt, self.inp, world_drawn, mono_font, ui_font, self._hover_tx, self._hover_ty, modal_open)
	self.dialogs:draw(batch, draw_ctx, self.hud.hover_x, self.hud.hover_y, mono_font, ui_font)
end

local play_mod <const> = {}

function play_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 20), PlayScreen)
	self.world = opts.world
	self.session = opts.session
	self.ui_layout = opts.ui_layout
	self.draw_ctx = opts.draw_ctx
	self.on_toggle_lang = opts.on_toggle_lang
	self.on_return_to_create = opts.on_return_to_create
	self.inp = input_mod.new()
	self.prompt = prompt_mod.new()

	local blink_sig <const>, set_blink <const> = S.signal(true)
	self._last_blink = true
	self._set_blink = set_blink

	local dialogs <const> = dialogs_mod.new(opts.ui_layout, opts.draw_ctx, opts.session, self.prompt, blink_sig)
	self.dialogs = dialogs

	self.hud = hud_mod.new(
		opts.ui_layout, opts.draw_ctx, opts.session, self.prompt, opts.world,
		dialogs.active_kind_sig, blink_sig
	)
	self._suppress_char = nil
	self:_clear_pointer_state()
	self._cycle_tod = function()
		self.world:cycle_tod()
	end
	return self
end

return play_mod
