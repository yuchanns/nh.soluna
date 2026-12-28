-- Play screen: composes sibling world, reactive HUD, and reactive modal dialog host,
-- routing input strictly by layer without interpreting dialog-specific options.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local table_create <const> = table.create

local ltask <const> = require "ltask"
local input_mod <const> = require "nh.input"
local prompt_mod <const> = require "nh.prompt"
local S <const> = require "ui.signal"
local hud_mod <const> = require "ui.hud"
local cursor_mod <const> = require "ui.pixel_cursor"
local dialogs_mod <const> = require "ui.dialogs.host"

global <const> none

local POINTER_DRAG_SLOP <const> = 12
local POINTER_TAP_MAX_SEC <const> = 0.35
local ORBIT_DRAG_SENS <const> = 0.008
local ORBIT_KEY_SPEED <const> = 1.8

local PlayScreen <const> = {}
PlayScreen.__index = PlayScreen

local function send_poskey_move(self, keycode, byte_val, arm)
	-- Arm hold before send_key (which synchronously refreshes to transient 'none');
	-- Prompt:sync clears it immediately if NetHack enters targeting/prompt/modal.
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
	self.hud:sync_snapshot(snap)
end

function PlayScreen:toggle_debug()
	if self.prompt.kind == "none" then
		self.session:refresh(false)
	end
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
	self._touch_ui = false
	self._touch_x = nil
	self._touch_y = nil
	self._touch_last_y = nil
	self._touch_moved = false
end

function PlayScreen:_begin_map_pointer(source, x, y)
	self._map_ptr = source
	self._map_down_x = x
	self._map_down_y = y
	self._map_last_x = x
	self._map_down_t = ltask.counter()
	self._map_dragging = false
end

function PlayScreen:_move_map_pointer(source, x, y)
	if self._map_ptr ~= source then
		return
	end
	if self.dialogs:is_open() or self.hud:is_overlay_open() then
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
	if self._map_ptr ~= source then
		return
	end
	if x and y then
		self:_move_map_pointer(source, x, y)
		if self._map_ptr ~= source then
			return
		end
	end
	local was_drag <const> = self._map_dragging
	local elapsed <const> = ltask.counter() - self._map_down_t
	local tx <const> = x or self._map_down_x
	local ty <const> = y or self._map_down_y
	self._map_ptr = nil
	self._map_dragging = false
	if not was_drag and elapsed <= POINTER_TAP_MAX_SEC and tx and ty then
		self:_click_map_tile(tx, ty)
	end
end

function PlayScreen:on_mouse_move(x, y)
	if self._orbit_drag and self._orbit_x ~= nil and not self.dialogs:is_open() and not self.hud:is_overlay_open() then
		local dx <const> = x - self._orbit_x
		self._orbit_x = x
		if dx ~= 0 then
			self.world:rotate_camera(-dx * ORBIT_DRAG_SENS)
		end
	else
		self:_move_map_pointer("mouse", x, y)
	end
	self.hud:set_mouse(x, y)
end

function PlayScreen:on_mouse_button(btn, pressed)
	if btn == 0 then
		local mx <const>, my <const> = self.hud.hover_x, self.hud.hover_y
		if pressed == 1 then
			if self.dialogs:is_open() or self.hud:hit_test(mx, my) then
				self:on_pointer_down(mx, my)
			else
				self:_begin_map_pointer("mouse", mx, my)
			end
		else
			self:_end_map_pointer("mouse", mx, my)
		end
	elseif btn == 1 then
		if pressed == 1 and not self.dialogs:is_open() and not self.hud:is_overlay_open() then
			self._orbit_drag = true
			self._orbit_x = self.hud.hover_x
		else
			self._orbit_drag = false
			self._orbit_x = nil
		end
	elseif btn == 2 and pressed == 1 and not self.dialogs:is_open() and not self.hud:is_overlay_open() then
		self.world:reset_camera_angle()
	end
end

function PlayScreen:on_mouse_scroll(dy)
	if self.dialogs:is_open() then
		local step <const> = dy > 0 and -3 or (dy < 0 and 3 or 0)
		if step ~= 0 then
			self.dialogs:on_scroll(step)
		end
		return
	end
	if self.hud:is_overlay_open() then
		local step <const> = dy > 0 and -2 or (dy < 0 and 2 or 0)
		if step ~= 0 then
			self.hud:on_scroll(step)
		end
		return
	end
	if self.hud.interact:is_open() then
		self.hud.interact:close()
	end
	self._pending_step_act = nil
	if dy and dy ~= 0 then
		self.world:adjust_zoom(dy)
	end
end

function PlayScreen:on_touch_begin(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	if self.dialogs:is_open() or (x and y and self.hud:hit_test(x, y)) then
		self._touch_ui = true
		self._touch_x = x
		self._touch_y = y
		self._touch_last_y = y
		self._touch_moved = false
		if self.dialogs:is_open() then
			self.dialogs:reset_touch_drag()
		elseif self.hud:is_overlay_open() then
			self.hud:reset_touch_drag()
		end
	else
		self._touch_ui = false
		self._touch_last_y = nil
		self:_begin_map_pointer("touch", x, y)
	end
end

function PlayScreen:on_touch_moved(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	if self._touch_ui then
		if not self._touch_moved and x and y and self._touch_x and self._touch_y then
			if math_abs(x - self._touch_x) > POINTER_DRAG_SLOP or math_abs(y - self._touch_y) > POINTER_DRAG_SLOP then
				self._touch_moved = true
			end
		end
		if self._touch_moved and self.dialogs:is_open() and y and self._touch_last_y then
			local dy <const> = y - self._touch_last_y
			self._touch_last_y = y
			if dy ~= 0 then
				self.dialogs:on_touch_drag(dy)
			end
		elseif self._touch_moved and self.hud:is_overlay_open() and y and self._touch_last_y then
			local dy <const> = y - self._touch_last_y
			self._touch_last_y = y
			if dy ~= 0 then
				self.hud:on_touch_drag(dy)
			end
		elseif y then
			self._touch_last_y = y
		end
	else
		self:_move_map_pointer("touch", x, y)
	end
end

function PlayScreen:on_touch_end(x, y)
	if self._touch_ui then
		local down_x <const>, down_y <const> = self._touch_x, self._touch_y
		local tx <const> = x or down_x
		local ty <const> = y or down_y
		local moved_far <const> = tx and ty and down_x and down_y
			and (math_abs(tx - down_x) > POINTER_DRAG_SLOP or math_abs(ty - down_y) > POINTER_DRAG_SLOP)
		local should_tap <const> = not self._touch_moved and not moved_far
		self._touch_ui = false
		self._touch_moved = false
		if should_tap and tx and ty then
			self:on_pointer_down(tx, ty, true)
		end
		return
	end
	self:_end_map_pointer("touch", x, y)
end

function PlayScreen:is_touch_ui_gesture()
	return self._touch_ui == true
end

function PlayScreen:on_touch_cancelled()
	self._map_ptr = nil
	self._map_dragging = false
	self._touch_ui = false
	self._touch_moved = false
end

local CMD_KEY_MAP <const> = {
	save = string_byte("S"),
	autopickup = string_byte("@"),
	history = 16, -- ^P
	extcmd = 35,  -- #
	act_actions = 35,
	options = string_byte("O"),
	swap_wep = string_byte("x"),
	eat = string_byte("e"),
	drop = string_byte("d"),
	act_wait = 46, -- .
	act_search = string_byte("s"),
	act_examine = string_byte(";"),
	act_pickup = string_byte(","),
	act_stairs_up = string_byte("<"),
	act_stairs_down = string_byte(">"),
	act_pay = string_byte("p"),
	act_drink = string_byte("q"),
}

local EXT_CMD_MAP <const> = {
	quit = "quit",
	act_loot = "loot",
	act_offer = "offer",
	act_sit = "sit",
	act_untrap = "untrap",
}

function PlayScreen:_handle_hud_button(id, tx, ty)
	if id == "toggle_menu" then
		self.hud.inv_drawer:close()
		self.hud.spell_panel:close()
		self.hud.char_sheet:close()
		self.hud.top_right:toggle_menu()
		return
	elseif id == "toggle_map" then
		self.hud.inv_drawer:close()
		self.hud.spell_panel:close()
		self.hud.char_sheet:close()
		self.hud.top_right:toggle_map()
		return
	elseif id == "act_bag" then
		self.hud:toggle_inv_drawer()
		return
	elseif id == "act_spell" then
		self.hud:toggle_spell_panel()
		return
	elseif id == "char_sheet" then
		self.hud:toggle_char_sheet()
		return
	elseif id == "close_overlays" then
		self.hud:close_overlays()
		return
	elseif id == "dismiss_urgent" then
		self.hud.feedback:dismiss_urgent()
		return
	elseif id == "reset_north" then
		self.world:reset_camera_angle()
		return
	elseif id == "recenter_cam" then
		self.world:recenter_camera()
		return
	elseif id == "cycle_tod" then
		self:cycle_tod()
		return
	elseif id == "map_travel" then
		self.hud:close_overlays()
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if tx and ty and self.prompt.command then
			self.inp:clear_hold()
			self.session:send_pos(tx, ty, 1)
		end
		return
	end

	self.hud:close_overlays()

	if id == "lang" then
		self.on_toggle_lang()
	elseif id == "debug" then
		self:toggle_debug()
	elseif id == "pause" then
		self.session:toggle_pause(self.inp)
	elseif id == "exit_tutorial" then
		if self.on_return_to_create then
			self.on_return_to_create()
		end
	elseif id == "help" then
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if self.prompt.command or self.prompt.targeting then
			self.session:send_key(string_byte("?"))
		end
	else
		local ext_name <const> = EXT_CMD_MAP[id]
		if ext_name then
			if self.prompt.kind == "none" then
				self.session:refresh(false)
			end
			if self.prompt.command then
				self.session:request_ext_cmd(ext_name)
			end
			return
		end
		local key_b <const> = CMD_KEY_MAP[id]
		if key_b then
			if self.prompt.kind == "none" then
				self.session:refresh(false)
			end
			if self.prompt.command then
				self.session:send_key(key_b)
			end
		end
	end
end

function PlayScreen:_click_map_tile(mx, my)
	if self.dialogs:is_open() or self.hud:hit_test(mx, my) then
		return
	end
	if self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	if self.prompt.kind == "yn" and self.prompt.is_dir then
		local slot <const> = self.hud.interact:aim_world_click(mx, my)
		if slot ~= nil then
			local b <const> = self.inp:dir_slot_byte(slot, false)
			if b then
				self.session:send_key(b)
			end
		end
		return
	end
	if self.prompt.kind == "poskey" then
		local snap <const> = self.session.snap
		local w <const> = snap and snap.world or nil
		local tx <const>, ty <const> = self.world:pick_world_tile(mx, my, w)
		if tx and ty then
			self._pending_step_act = nil
			if self.prompt.command and not self.prompt.targeting then
				local mode <const> = self.hud.interact:try_open_for_tile(tx, ty)
				if mode == "bubble" then
					return
				elseif mode == "attack" then
					self.inp:clear_hold()
					self.session:send_tile_action("move", tx, ty)
					return
				end
			end
			self.inp:clear_hold()
			self.session:send_pos(tx, ty, 1)
		end
	end
end

function PlayScreen:_dispatch_panel_action(sub)
	if not sub then return end
	local k <const> = sub.kind
	if k == "inv_act" then
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if self.prompt.command and sub.act and sub.letter then
			self.inp:clear_hold()
			self.session:send_inv_action(sub.act, sub.letter, sub.count or 0)
		end
	elseif k == "cast_spell" then
		self.hud.spell_panel:close()
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if self.prompt.command and sub.letter then
			self.inp:clear_hold()
			self.session:cast_spell(sub.letter)
		end
	elseif k == "pin_item" then
		self.hud.quickbar:toggle_pin_item(sub.item)
	elseif k == "pin_spell" then
		self.hud.quickbar:toggle_pin_spell(sub.spell)
	elseif k == "qb_edit" then
		self.hud.quickbar:toggle_edit()
	elseif k == "qb_page" then
		self.hud.quickbar:step_page(sub.delta)
	elseif k == "qb_unpin" then
		self.hud.quickbar:remove_pin_index(sub.pin_idx)
	elseif k == "qb_add" then
		self.hud.quickbar:close_edit()
		self.hud:open_inv_drawer()
	elseif k == "open_inv_books" then
		self.hud:open_inv_drawer(4, sub.letter)
	end
end

function PlayScreen:on_pointer_down(x, y, from_touch)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	local mx <const>, my <const> = self.hud.hover_x, self.hud.hover_y

	-- Layer 1: Modal dialog host
	if self.dialogs:is_open() then
		if self.dialogs:handle_click(mx, my, self.prompt, self.session, self._cycle_tod, self.on_return_to_create) then
			return
		end
		local bhit <const> = self.hud:hit_test_overlay_buttons(mx, my)
		if bhit and bhit.kind == "button" then
			if from_touch then
				self.ui_layout:set_touch_ui(true)
			end
			self:_handle_hud_button(bhit.id, bhit.tx, bhit.ty)
		end
		return
	end

	-- Layer 2: Persistent HUD & inline prompt bar
	local hit <const> = self.hud:hit_test(mx, my)
	if hit then
		if from_touch then
			self.ui_layout:set_touch_ui(true)
		end
		self._pending_step_act = nil
		if hit.kind == "button" then
			self:_handle_hud_button(hit.id, hit.tx, hit.ty)
		elseif hit.kind == "sheet_hit" then
			self.hud.char_sheet:apply_local_hit(hit.sub)
		elseif hit.kind == "spell_hit" then
			local sub <const> = hit.sub
			if sub then
				if sub.kind == "close" then
					self.hud.spell_panel:close()
				elseif sub.kind == "scroll" then
					self.hud.spell_panel:scroll_by(sub.delta)
				elseif sub.kind ~= "consume" then
					self:_dispatch_panel_action(sub)
				end
			end
		elseif hit.kind == "inv_hit" then
			local sub <const> = hit.sub
			if sub and not self.hud.inv_drawer:apply_local_hit(sub) then
				self:_dispatch_panel_action(sub)
			end
		elseif hit.kind == "qb_hit" then
			local sub <const> = hit.sub
			if sub and sub.kind ~= "consume" then
				self:_dispatch_panel_action(sub)
			end
		elseif hit.kind == "prompt_btn" then
			if hit.action == "slot_page" then
				self.hud.prompt_overlay:step_slot_page(hit.byte)
			else
				self.prompt:on_button(hit.action, hit.byte, self.session)
			end
		elseif hit.kind == "bubble_act" then
			self.hud.interact:close()
			if self.prompt.kind == "none" then
				self.session:refresh(false)
			end
			if self.prompt.command and hit.tx and hit.ty then
				self.inp:clear_hold()
				if hit.id == "step_act" and hit.step_act then
					local w <const> = self.session.snap and self.session.snap.world or nil
					if w and w.ready then
						self._pending_step_act = {
							tx = hit.tx,
							ty = hit.ty,
							act = hit.step_act,
							dnum = w.dnum,
							dlevel = w.dlevel,
						}
					end
					self.session:send_tile_action("move", hit.tx, hit.ty)
				else
					self.session:send_tile_action(hit.id, hit.tx, hit.ty)
				end
			end
		elseif hit.kind == "bubble_dismiss" then
			self.hud.interact:close()
		elseif hit.kind == "compass_dir" then
			local b <const> = self.inp:dir_slot_byte(hit.byte, false)
			if b then
				self.session:send_key(b)
			end
		elseif hit.kind == "dismiss_npc_box" then
			self.hud.feedback:dismiss_npc_box()
		end
		return
	end

	-- Layer 3: World map click
	self:_click_map_tile(mx, my)
end

function PlayScreen:track_key_down(keycode)
	if self.inp:update_modifier(keycode, true) then
		return false, true
	end
	-- Any new non-modifier key-down invalidates an unconsumed paired-char suppression
	-- (e.g. Web keypad keydown that emitted no paired on_char).
	self._suppress_char = nil
	-- Record physical press even while inactive (loading / unsupported viewport) so
	-- global hotkeys (F2/F3/F4) and keys held across resize remain deduplicated.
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
	-- Pull an already-ready engine prompt when Lua is still holding a stale 'none' from
	-- an earlier send_key before the next frame tick; skip on OS repeats to keep dedup intact.
	if not was_down and self.prompt.kind == "none" then
		self.session:refresh(false)
	end

	-- Layer 1: Active modal dialog (preserves native OS repeat for scrolling/editing only)
	local m_handled <const>, m_sup <const> = self.dialogs:on_key(keycode, self.prompt, self.session, self.on_return_to_create, was_down)
	if m_handled then
		self._suppress_char = m_sup
		return
	end

	-- Route Esc, Ctrl+X toggle, and navigation keys while a HUD overlay/panel is open
	if self.hud:is_overlay_open() then
		local ctrl_b <const> = self.inp:ctrl_byte(keycode)
		if not was_down and ctrl_b == 24 and self.hud.char_sheet:is_open() then
			self._suppress_char = keycode
			self.hud.char_sheet:close()
			return
		end
		self.hud:on_overlay_key(keycode, was_down)
		return
	end

	-- Close world-anchored context bubble on Esc (consumed) or any gameplay key (pass-through)
	if self.hud.interact:is_open() then
		if not was_down and keycode == input_mod.K_ESCAPE then
			self.hud.interact:close()
			return
		elseif not was_down then
			self.hud.interact:close()
		end
	end
	if not was_down then
		self._pending_step_act = nil
	end

	-- Alt+Q/E or Alt+Left/Right orbit the 360-degree camera; Alt+R resets north (works during inline prompts too).
	if self.inp.alt and not self.inp.ctrl and not self.inp.super then
		if keycode == input_mod.K_Q or keycode == input_mod.K_E
			or keycode == input_mod.K_LEFT or keycode == input_mod.K_RIGHT then
			return
		elseif keycode == input_mod.K_R then
			if not was_down then
				self.world:reset_camera_angle()
			end
			return
		end
	end

	-- Layer 2: Inline prompt (preserves native OS repeat for line editing only)
	local p_handled <const>, p_sup <const> = self.prompt:on_key(keycode, self.session, self.inp, was_down, self.world:camera_octant())
	if p_handled then
		self._suppress_char = p_sup
		return
	end

	local pkind <const> = self.prompt.kind
	local dir_poskey <const> = (pkind == "poskey")
		and (self.prompt.command or self.prompt.prefix or self.prompt.targeting)

	-- Suppress paired Num Lock digit char ('1'..'9') on taken-over keypad directions across
	-- command/prefix/targeting and transient 'none' (let item-count poskey receive digits).
	if dir_poskey or pkind == "none" then
		local kp_ch <const> = self.inp:kp_char_byte(keycode)
		if kp_ch then
			self._suppress_char = kp_ch
		end
	end

	-- Ignore OS auto-repeat for exploration/targeting keys already physically held.
	if was_down then
		if keycode == input_mod.K_SPACE then
			self._suppress_char = 32
		end
		return
	end

	-- Layer 3: World exploration & getpos targeting keys
	-- Allow Space pause/resume during exploration ('command', 'prefix', or non-targeting
	-- transient 'none'); during getpos targeting, pass Space through to NetHack.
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
				-- Under number_pad, a physical walk key maps to '1'..'9', which get_count() would
				-- append as a digit (e.g. n3 + Left -> Count: 34); route it through #move<dir> instead.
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
			-- Suppress paired ASCII letter char emitted by X11 for Ctrl+A..Z before refresh/prompt dispatch.
			self._suppress_char = keycode
			if ctrl_b == 24 and self.prompt.command and not self.prompt.targeting then
				self.hud:toggle_char_sheet()
				return
			end
			self.session:send_key(ctrl_b)
			return
		end
		if keycode == input_mod.K_ESCAPE then
			self.session:send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			-- In NetHack getpos() targeting, Enter confirms current cursor tile via NHKF_GETPOS_PICK ('.' = 46).
			self.session:send_key(self.prompt.targeting and 46 or 13)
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

	if codepoint < 32 or codepoint > 126 then
		return
	end
	if self.inp.ctrl or self.inp.alt or self.inp.super then
		return
	end
	local is_repeat <const> = self.inp.last_repeat
	if not is_repeat and self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	local ch <const> = string_char(codepoint)

	-- Layer 1: Active modal dialog (preserves native OS repeat for filtering/scrolling only)
	if self.dialogs:on_char(codepoint, ch, self.prompt, self.session, self._cycle_tod, is_repeat) then
		return
	end
	if self.hud:is_overlay_open() then
		if not is_repeat then
			local sub <const> = self.hud:on_overlay_char(ch)
			if sub then
				self:_dispatch_panel_action(sub)
			end
		end
		return
	end
	if self.hud.interact:is_open() then
		self.hud.interact:close()
	end
	self._pending_step_act = nil
	-- Layer 2: Inline prompt (preserves native OS repeat for line editing only)
	if self.prompt:on_char(codepoint, ch, self.session, is_repeat) then
		return
	end
	-- Layer 3: World exploration & targeting character commands
	if self.prompt.kind == "poskey" then
		if is_repeat then
			return
		end
		if self.prompt.command and not self.prompt.targeting then
			if ch == "i" then
				self.hud:toggle_inv_drawer()
				return
			elseif ch == "Z" then
				self.hud:toggle_spell_panel()
				return
			end
		end
		local arm <const> = self.prompt.command and not self.session.paused
			and self.inp.last_key ~= nil and self.inp:is_walk_char(codepoint)
		send_poskey_move(self, self.inp.last_key, codepoint, arm)
	end
end

function PlayScreen:deactivate()
	self.inp:clear_hold()
	self._pending_step_act = nil
	self._suppress_char = nil
	self:_clear_pointer_state()
	self.cursor:reset(self.world)
end

function PlayScreen:on_mouse_leave()
	self.hud:set_mouse(-1, -1)
	self.cursor:reset(self.world)
end

function PlayScreen:on_focus_lost()
	self.inp:reset()
	self._pending_step_act = nil
	self._suppress_char = nil
	self:_clear_pointer_state()
	self.hud:set_mouse(-1, -1)
	self.cursor:reset(self.world)
end

function PlayScreen:reset()
	self.inp:reset_session()
	self.prompt:reset()
	self.dialogs:reset()
	self.hud:reset()
	self._pending_step_act = nil
	self._suppress_char = nil
	self:_clear_pointer_state()
	self.hud:set_mouse(-1, -1)
	self.cursor:reset(self.world)
end

function PlayScreen:is_animating()
	if self._orbit_drag or self._map_dragging or self.hud:is_animating() then
		return true
	end
	if not self.dialogs:is_open() and not self.hud:is_overlay_open() then
		if self.inp.held_byte ~= nil then
			return true
		end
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

	local modal_open <const> = self.dialogs:is_open()
	local overlay_open <const> = self.hud:is_overlay_open()
	if not modal_open and not overlay_open and self.inp.alt and not self.inp.ctrl and not self.inp.super then
		local rot_dir = 0
		if self.inp:is_key_down(input_mod.K_Q) or self.inp:is_key_down(input_mod.K_LEFT) then
			rot_dir = rot_dir + 1
		end
		if self.inp:is_key_down(input_mod.K_E) or self.inp:is_key_down(input_mod.K_RIGHT) then
			rot_dir = rot_dir - 1
		end
		if rot_dir ~= 0 then
			self.world:rotate_camera(rot_dir * ORBIT_KEY_SPEED * dt)
		end
	end
	local hero_rem <const>, hero_tx <const>, hero_ty <const> = self.world:hero_nav_state()
	local bubble_open <const> = self.hud.interact:is_open()
	self.session:step_realtime(dt, self.inp, modal_open or overlay_open or bubble_open, hero_rem, hero_tx, hero_ty)
	-- Safe 2-phase adjacent step_act: only fires follow-up self-action if hero actually arrived.
	local pa <const> = self._pending_step_act
	if pa then
		self._pending_step_act = nil
		local snap <const> = self.session.snap
		local w <const> = snap and snap.world or nil
		if self.prompt.command and not self.dialogs:is_open() and not self.hud:is_overlay_open()
			and w and w.ready and w.dnum == pa.dnum and w.dlevel == pa.dlevel
			and w.hero and w.hero.x == pa.tx and w.hero.y == pa.ty then
			self.session:send_tile_action(pa.act, pa.tx, pa.ty)
		end
	end
	self.prompt:step_busy(dt)
	self.hud:update(dt)
	self.cursor:update(self.ui_layout, self.world, self.session, self.prompt, self.hud, self.dialogs, self.hud.hover_x, self.hud.hover_y)

	local key_held <const> = (not modal_open) and (not overlay_open) and (not bubble_open) and (self.inp.held_byte ~= nil)
	local want_run <const> = key_held and (self.inp.held_steps >= 3 or self.inp.shift)
	local world_drawn <const> = self.world:draw(batch, self.session.snap, dt, clock, key_held, want_run)
	self.hud:draw(batch, draw_ctx, world_drawn, mono_font, ui_font)
	self.dialogs:draw(batch, draw_ctx, self.hud.hover_x, self.hud.hover_y, mono_font, ui_font)
	self.cursor:draw(batch, self.ui_layout.vw_sig(), self.ui_layout.vh_sig())
end

local play_mod <const> = {}

function play_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 18), PlayScreen)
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
	self.cursor = cursor_mod.new()
	self._pending_step_act = nil
	self._suppress_char = nil
	self:_clear_pointer_state()
	self._cycle_tod = function()
		self.world:cycle_tod()
	end
	return self
end

return play_mod
