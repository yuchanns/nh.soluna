-- Play screen: composes sibling world, reactive HUD, and reactive modal dialog host,
-- routing input strictly by layer without interpreting dialog-specific options.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local table_create <const> = table.create

local input_mod <const> = require "nh.input"
local prompt_mod <const> = require "nh.prompt"
local coords_mod <const> = require "world.coords"
local S <const> = require "ui.signal"
local hud_mod <const> = require "ui.hud"
local dialogs_mod <const> = require "ui.dialogs.host"

global <const> none

local TOUCH_TAP_SLOP <const> = 12
local MAP_W <const> = coords_mod.MAP_W
local TERRAIN_CLOSED_DOOR <const> = 7 -- NHRT_TERRAIN_CLOSED_DOOR
-- Delta (dx, dy) in {-1..1} -> NetHack movementdir slot (1=W..8=SW), indexed by (dy + 1) * 3 + dx + 2.
local DELTA_DIR_SLOT <const> = {
	2, 3, 4,
	1, 0, 5,
	8, 7, 6,
}

local PlayScreen <const> = {}
PlayScreen.__index = PlayScreen

-- NetHack 5.0 domouseaction() queues doopen/dokick on adjacent doors without cmdq_add_dir(),
-- which forces an extra "In what direction?" prompt; walking into a known adjacent closed door
-- invokes autoopen -> doopen_indir(x, y) directly without prompting.
local function adjacent_closed_door_walk_byte(self, tx, ty)
	local snap <const> = self.session.snap
	local w <const> = snap and snap.world
	if not w then
		return nil
	end
	local dx <const>, dy <const> = tx - w.hero.x, ty - w.hero.y
	if dx < -1 or dx > 1 or dy < -1 or dy > 1 or (dx == 0 and dy == 0) then
		return nil
	end
	local idx <const> = ty * MAP_W + tx + 1
	if w.vis[idx] == 0 or (w.terrain[idx] & 0xff) ~= TERRAIN_CLOSED_DOOR then
		return nil
	end
	return self.inp:dir_slot_byte(DELTA_DIR_SLOT[(dy + 1) * 3 + dx + 2], false)
end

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
end

function PlayScreen:toggle_debug()
	self.dialogs:toggle_debug(self.prompt, self.session, self.inp)
end

function PlayScreen:cycle_tod()
	self.world:cycle_tod()
end

function PlayScreen:on_mouse_move(x, y)
	self.hud:set_mouse(x, y)
end

function PlayScreen:on_mouse_scroll(dy)
	if self.dialogs:is_open() then
		local step <const> = dy > 0 and -3 or (dy < 0 and 3 or 0)
		if step ~= 0 then
			self.dialogs:on_scroll(step)
		end
		return
	end
	if dy and dy ~= 0 then
		self.world:adjust_zoom(dy)
	end
end

function PlayScreen:on_touch_begin(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	self._touch_active = true
	self._touch_x = x
	self._touch_y = y
	self._touch_moved = false
end

function PlayScreen:on_touch_moved(x, y)
	if x and y then
		self.hud:set_mouse(x, y)
	end
	if self._touch_active and not self._touch_moved and x and y and self._touch_x and self._touch_y then
		if math_abs(x - self._touch_x) > TOUCH_TAP_SLOP or math_abs(y - self._touch_y) > TOUCH_TAP_SLOP then
			self._touch_moved = true
		end
	end
end

function PlayScreen:on_touch_end(x, y)
	local should_tap <const> = self._touch_active and not self._touch_moved
	local tx <const> = x or self._touch_x
	local ty <const> = y or self._touch_y
	self._touch_active = false
	self._touch_moved = false
	if should_tap and tx and ty then
		self:on_pointer_down(tx, ty)
	end
end

function PlayScreen:on_touch_cancelled()
	self._touch_active = false
	self._touch_moved = false
end

function PlayScreen:_handle_hud_button(id)
	if id == "lang" then
		self.on_toggle_lang()
	elseif id == "debug" then
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		self:toggle_debug()
	elseif id == "pause" then
		self.session:toggle_pause(self.inp)
	elseif id == "save" then
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if self.prompt.command then
			self.session:send_key(string_byte("S"))
		end
	elseif id == "help" then
		if self.prompt.kind == "none" then
			self.session:refresh(false)
		end
		if self.prompt.command or self.prompt.targeting then
			self.session:send_key(string_byte("?"))
		end
	end
end

function PlayScreen:on_pointer_down(x, y)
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
			self:_handle_hud_button(bhit.id)
		end
		return
	end

	-- Layer 2: Persistent HUD & inline prompt bar
	local hit <const> = self.hud:hit_test(mx, my)
	if hit then
		if hit.kind == "button" then
			self:_handle_hud_button(hit.id)
		elseif hit.kind == "prompt_btn" then
			self.prompt:on_button(hit.action, hit.byte, self.session)
		end
		return
	end

	-- Layer 3: World map click
	if self.prompt.kind == "none" then
		self.session:refresh(false)
	end
	if self.prompt.kind == "poskey" then
		local tx <const>, ty <const> = self.world:screen_to_tile(mx, my)
		if tx and ty then
			self.inp:clear_hold()
			if self.prompt.command and not self.prompt.erase_key then
				local walk_b <const> = adjacent_closed_door_walk_byte(self, tx, ty)
				if walk_b then
					self.session:send_key(walk_b)
					return
				end
			end
			self.session:send_pos(tx, ty, 1)
		end
	end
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

	-- Layer 2: Inline prompt (preserves native OS repeat for line editing only)
	local p_handled <const>, p_sup <const> = self.prompt:on_key(keycode, self.session, self.inp, was_down)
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
			local dir_b <const>, dir_ext <const> = self.inp:dir_byte(keycode)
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

	if codepoint < 32 or codepoint > 126 then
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
	-- Layer 2: Inline prompt (preserves native OS repeat for line editing only)
	if self.prompt:on_char(codepoint, ch, self.session, is_repeat) then
		return
	end
	-- Layer 3: World exploration & targeting character commands
	if self.prompt.kind == "poskey" and not (self.inp.ctrl or self.inp.super) then
		if is_repeat then
			return
		end
		local arm <const> = self.prompt.command and not self.session.paused
			and self.inp.last_key ~= nil and self.inp:is_walk_char(codepoint)
		send_poskey_move(self, self.inp.last_key, codepoint, arm)
	end
end

function PlayScreen:deactivate()
	self.inp:clear_hold()
	self._suppress_char = nil
	self._touch_active = false
	self._touch_moved = false
end

function PlayScreen:on_focus_lost()
	self.inp:reset()
	self._suppress_char = nil
	self._touch_active = false
	self._touch_moved = false
end

function PlayScreen:reset()
	self.inp:reset_session()
	self.prompt:reset()
	self.dialogs:reset()
	self._suppress_char = nil
	self._touch_active = false
	self._touch_x = nil
	self._touch_y = nil
	self._touch_moved = false
end

function PlayScreen:draw(batch, draw_ctx, dt, clock, mono_font, ui_font)
	local blink <const> = (math_floor(clock * 2) % 2 == 0)
	if blink ~= self._last_blink then
		self._last_blink = blink
		self._set_blink(blink)
	end

	local modal_open <const> = self.dialogs:is_open()
	local hero_rem <const>, hero_tx <const>, hero_ty <const> = self.world:hero_nav_state()
	self.session:step_realtime(dt, self.inp, modal_open, hero_rem, hero_tx, hero_ty)
	self.prompt:step_busy(dt)

	local key_held <const> = (not modal_open) and (self.inp.held_byte ~= nil)
	local want_run <const> = key_held and (self.inp.held_steps >= 3 or self.inp.shift)
	local world_drawn <const> = self.world:draw(batch, self.session.snap, dt, clock, key_held, want_run)
	self.hud:draw(batch, draw_ctx, world_drawn, mono_font, ui_font)
	self.dialogs:draw(batch, draw_ctx, self.hud.hover_x, self.hud.hover_y, mono_font, ui_font)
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

	local hint_key_sig
	S.root(function()
		hint_key_sig = S.memo(function()
			local dh <const> = dialogs.active_hint_key_sig()
			if dh then
				return dh
			end
			local ps <const> = self.prompt.state_sig()
			local k <const> = ps and ps.kind or "none"
			if k == "yn" or k == "msgmenu" then return "hud.hint.yn" end
			if k == "line" then return "hud.hint.line" end
			if k == "key" or (ps and ps.targeting) then return "hud.hint.key" end
			if opts.session.paused_sig() then return "hud.hint.paused" end
			return "hud.hint.live"
		end)
	end)

	self.hud = hud_mod.new(
		opts.ui_layout, opts.draw_ctx, opts.session, self.prompt,
		dialogs.active_kind_sig, hint_key_sig, blink_sig
	)
	self._suppress_char = nil
	self._touch_active = false
	self._touch_x = nil
	self._touch_y = nil
	self._touch_moved = false
	self._cycle_tod = function()
		self.world:cycle_tod()
	end
	return self
end

return play_mod
