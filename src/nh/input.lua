-- Keyboard and directional-repeat translator from Sokol keycodes/chars to NetHack keys.
local pairs <const> = pairs
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

global <const> none

local K_SPACE      <const> = 32
local K_E          <const> = 69
local K_Q          <const> = 81
local K_R          <const> = 82
local K_ESCAPE     <const> = 256
local K_ENTER      <const> = 257
local K_TAB        <const> = 258
local K_BACKSPACE  <const> = 259
local K_DELETE     <const> = 261
local K_RIGHT      <const> = 262
local K_LEFT       <const> = 263
local K_DOWN       <const> = 264
local K_UP         <const> = 265
local K_PAGE_UP    <const> = 266
local K_PAGE_DOWN  <const> = 267
local K_HOME       <const> = 268
local K_END        <const> = 269
local K_F2         <const> = 291
local K_F3         <const> = 292
local K_F4         <const> = 293
local K_KP_1       <const> = 321
local K_KP_2       <const> = 322
local K_KP_3       <const> = 323
local K_KP_4       <const> = 324
local K_KP_5       <const> = 325
local K_KP_6       <const> = 326
local K_KP_7       <const> = 327
local K_KP_8       <const> = 328
local K_KP_9       <const> = 329
local K_KP_ENTER   <const> = 335
local K_LSHIFT     <const> = 340
local K_LCTRL      <const> = 341
local K_LALT       <const> = 342
local K_LSUPER     <const> = 343
local K_RSHIFT     <const> = 344
local K_RCTRL      <const> = 345
local K_RALT       <const> = 346
local K_RSUPER     <const> = 347

-- Physical direction keys mapped to NetHack movementdir slots (1=W, 2=NW, 3=N, 4=NE, 5=E, 6=SE, 7=S, 8=SW; 0=wait '.').
local KEY_DIR_SLOT <const> = {
	[K_LEFT]      = 1,
	[K_HOME]      = 2,
	[K_UP]        = 3,
	[K_PAGE_UP]   = 4,
	[K_RIGHT]     = 5,
	[K_PAGE_DOWN] = 6,
	[K_DOWN]      = 7,
	[K_END]       = 8,
	[K_KP_4]      = 1,
	[K_KP_7]      = 2,
	[K_KP_8]      = 3,
	[K_KP_9]      = 4,
	[K_KP_6]      = 5,
	[K_KP_3]      = 6,
	[K_KP_2]      = 7,
	[K_KP_1]      = 8,
	[K_KP_5]      = 0,
}

local DEFAULT_DIR_WALK <const> = "hykulnjb"
local DEFAULT_DIR_RUN  <const> = "HYKULNJB"

-- Built-in NetHack movement extended commands indexed by movementdir slot (1..8).
local DIR_EXT_CMDS <const> = {
	"movewest",
	"movenorthwest",
	"movenorth",
	"movenortheast",
	"moveeast",
	"movesoutheast",
	"movesouth",
	"movesouthwest",
}

local Input <const> = {}
Input.__index = Input

function Input:update_modifier(keycode, down)
	if keycode == K_LSHIFT or keycode == K_RSHIFT then
		self.shift = down
		return true
	elseif keycode == K_LCTRL or keycode == K_RCTRL then
		self.ctrl = down
		return true
	elseif keycode == K_LALT or keycode == K_RALT then
		self.alt = down
		return true
	elseif keycode == K_LSUPER or keycode == K_RSUPER then
		self.super = down
		return true
	end
	return false
end

function Input:clear_hold()
	self.held_keycode = nil
	self.held_byte = nil
	self.held_elapsed = 0
	self.held_steps = 0
	self.held_wait_reply = false
	self.held_prev_x = nil
	self.held_prev_y = nil
	self.held_bump_cd = 0
end

function Input:key_down(keycode)
	local was_down <const> = self._down[keycode] == true
	self._down[keycode] = true
	self.last_key = keycode
	self.last_repeat = was_down
	return was_down
end

function Input:key_up(keycode)
	self._down[keycode] = nil
	if self.held_keycode == keycode then
		self:clear_hold()
	end
	if self.last_key == keycode then
		self.last_key = nil
		self.last_repeat = false
	end
end

-- Clears per-session movement hold while preserving physically held keys/modifiers
-- until real key-up (so holding Enter on Exited does not bleed into CreateScreen).
function Input:reset_session()
	self:clear_hold()
	self.last_key = nil
	self.last_repeat = false
end

function Input:reset()
	self:reset_session()
	self.shift = false
	self.ctrl = false
	self.alt = false
	self.super = false
	local down <const> = self._down
	for k in pairs(down) do
		down[k] = nil
	end
end

function Input:kp_char_byte(keycode)
	if keycode >= K_KP_1 and keycode <= K_KP_9 then
		return keycode - 272 -- '1' (49) .. '9' (57)
	end
	return nil
end

function Input:sync_dirs(serial, walk_s, run_s)
	if serial == self._dir_serial then
		return
	end
	self._dir_serial = serial
	local walk <const> = self._dir_walk
	local run <const> = self._dir_run
	local wchars <const> = self._walk_chars
	for k in pairs(wchars) do
		wchars[k] = nil
	end
	wchars[46] = true -- '.' wait
	for d = 1, 8 do
		local wb <const> = string_byte(walk_s, d)
		local rb <const> = string_byte(run_s, d)
		walk[d] = wb
		run[d] = rb
		if wb >= 33 and wb <= 126 then
			wchars[wb] = true
		end
	end
end

function Input:is_walk_char(codepoint)
	return self._walk_chars[codepoint] == true
end

function Input:dir_slot_byte(slot, shift)
	if slot == 0 then
		return 46 -- '.'
	end
	if shift then
		return self._dir_run[slot]
	end
	return self._dir_walk[slot]
end

function Input:dir_byte(keycode, octant_offset)
	if self.ctrl or self.alt or self.super then
		return nil, nil
	end
	local slot <const> = KEY_DIR_SLOT[keycode]
	if not slot then
		return nil, nil
	end
	local eff_slot = slot
	if slot > 0 and octant_offset and octant_offset ~= 0 then
		eff_slot = ((slot - 1 - octant_offset) % 8) + 1
	end
	local shift <const> = self.shift
	return self:dir_slot_byte(eff_slot, shift), (not shift) and DIR_EXT_CMDS[eff_slot] or nil
end

function Input:is_key_down(keycode)
	return self._down[keycode] == true
end

function Input:ctrl_byte(keycode)
	if not self.ctrl or self.super then
		return nil
	end
	if keycode >= 65 and keycode <= 90 then
		return keycode - 64 -- Ctrl-A = 1 .. Ctrl-Z = 26
	end
	return nil
end

function Input:start_hold(keycode, nh_byte, hero_tx, hero_ty, keep_momentum)
	local prev_steps <const> = keep_momentum and self.held_steps or 0
	self.held_keycode = keycode
	self.held_byte = nh_byte
	self.held_elapsed = prev_steps >= 2 and 0.16 or 0
	self.held_steps = prev_steps
	self.held_wait_reply = true
	self.held_prev_x = hero_tx
	self.held_prev_y = hero_ty
	self.held_bump_cd = 0
end

-- Distance-pipelined continuous step scheduler:
-- Pre-fires the next step while hero still has `prefire_dist` tiles left to glide so
-- consecutive tiles join at constant velocity with zero tile-center stops.
function Input:step_hold(dt, hero_rem, hero_tx, hero_ty, min_delay, prefire_dist, bump_cd)
	if not self.held_byte then
		return nil
	end
	self.held_elapsed = self.held_elapsed + dt
	if self.held_wait_reply then
		self.held_wait_reply = false
		if hero_tx ~= nil and self.held_prev_x ~= nil
			and (hero_tx ~= self.held_prev_x or hero_ty ~= self.held_prev_y) then
			self.held_steps = self.held_steps + 1
			self.held_bump_cd = 0
		else
			self.held_steps = 1
			self.held_bump_cd = bump_cd
		end
	end
	if self.held_bump_cd > 0 then
		self.held_bump_cd = self.held_bump_cd - dt
		return nil
	end
	if self.held_elapsed < min_delay then
		return nil
	end
	if hero_rem <= prefire_dist then
		self.held_wait_reply = true
		self.held_prev_x = hero_tx
		self.held_prev_y = hero_ty
		return self.held_byte
	end
	return nil
end

local input <const> = {
	K_SPACE     = K_SPACE,
	K_E         = K_E,
	K_Q         = K_Q,
	K_R         = K_R,
	K_ESCAPE    = K_ESCAPE,
	K_ENTER     = K_ENTER,
	K_KP_ENTER  = K_KP_ENTER,
	K_TAB       = K_TAB,
	K_BACKSPACE = K_BACKSPACE,
	K_DELETE    = K_DELETE,
	K_RIGHT     = K_RIGHT,
	K_LEFT      = K_LEFT,
	K_DOWN      = K_DOWN,
	K_UP        = K_UP,
	K_PAGE_UP   = K_PAGE_UP,
	K_PAGE_DOWN = K_PAGE_DOWN,
	K_HOME      = K_HOME,
	K_END       = K_END,
	K_F2        = K_F2,
	K_F3        = K_F3,
	K_F4        = K_F4,
}

function input.new()
	local self <const> = setmetatable(table_create(0, 20), Input)
	self.shift = false
	self.ctrl = false
	self.alt = false
	self.super = false
	self.held_keycode = nil
	self.held_byte = nil
	self.held_elapsed = 0
	self.held_steps = 0
	self.held_wait_reply = false
	self.held_prev_x = nil
	self.held_prev_y = nil
	self.held_bump_cd = 0
	self.last_key = nil
	self.last_repeat = false
	self._down = table_create(0, 8)
	self._dir_serial = -2
	self._dir_walk = table_create(8, 0)
	self._dir_run = table_create(8, 0)
	self._walk_chars = table_create(0, 10)
	self:sync_dirs(-1, DEFAULT_DIR_WALK, DEFAULT_DIR_RUN)
	return self
end

return input
