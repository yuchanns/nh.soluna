-- Keyboard and directional-repeat translator from Sokol keycodes/chars to NetHack keys.
local string = string

local input = {}

local K_SPACE      <const> = 32
local K_ESCAPE     <const> = 256
local K_ENTER      <const> = 257
local K_TAB        <const> = 258
local K_BACKSPACE  <const> = 259
local K_RIGHT      <const> = 262
local K_LEFT       <const> = 263
local K_DOWN       <const> = 264
local K_UP         <const> = 265
local K_PAGE_UP    <const> = 266
local K_PAGE_DOWN  <const> = 267
local K_HOME       <const> = 268
local K_END        <const> = 269
local K_F2         <const> = 291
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

input.K_SPACE     = K_SPACE
input.K_ESCAPE    = K_ESCAPE
input.K_ENTER     = K_ENTER
input.K_KP_ENTER  = K_KP_ENTER
input.K_TAB       = K_TAB
input.K_BACKSPACE = K_BACKSPACE
input.K_RIGHT     = K_RIGHT
input.K_LEFT      = K_LEFT
input.K_DOWN      = K_DOWN
input.K_UP        = K_UP
input.K_PAGE_UP   = K_PAGE_UP
input.K_PAGE_DOWN = K_PAGE_DOWN
input.K_HOME      = K_HOME
input.K_END       = K_END
input.K_F2        = K_F2

-- Directional NetHack vi-keys mapped from arrow keys and numpad.
local DIR_KEY_BYTE <const> = {
	[K_LEFT]  = string.byte("h"),
	[K_DOWN]  = string.byte("j"),
	[K_UP]    = string.byte("k"),
	[K_RIGHT] = string.byte("l"),
	[K_HOME]  = string.byte("y"),
	[K_PAGE_UP] = string.byte("u"),
	[K_END]   = string.byte("b"),
	[K_PAGE_DOWN] = string.byte("n"),
	[K_KP_1]  = string.byte("b"),
	[K_KP_2]  = string.byte("j"),
	[K_KP_3]  = string.byte("n"),
	[K_KP_4]  = string.byte("h"),
	[K_KP_5]  = string.byte("."),
	[K_KP_6]  = string.byte("l"),
	[K_KP_7]  = string.byte("y"),
	[K_KP_8]  = string.byte("k"),
	[K_KP_9]  = string.byte("u"),
}

-- Direct movement keys eligible for smooth held-key repeat during poskey play.
local REPEATABLE_CHAR <const> = {
	[string.byte("h")] = true, [string.byte("j")] = true,
	[string.byte("k")] = true, [string.byte("l")] = true,
	[string.byte("y")] = true, [string.byte("u")] = true,
	[string.byte("b")] = true, [string.byte("n")] = true,
}

function input.new()
	local self = {
		shift = false,
		ctrl = false,
		alt = false,
		super = false,
		held_keycode = nil,
		held_byte = nil,
		held_timer = 0,
		held_repeated = false,
	}

	function self:update_modifier(keycode, down)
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

	function self:clear_hold()
		self.held_keycode = nil
		self.held_byte = nil
		self.held_timer = 0
		self.held_repeated = false
	end

	function self:dir_byte(keycode)
		local b = DIR_KEY_BYTE[keycode]
		if not b then
			return nil
		end
		-- Shift + direction = run (uppercase vi-key), except '.'
		if self.shift and b >= 97 and b <= 122 then
			return b - 32
		end
		return b
	end

	function self:ctrl_byte(keycode)
		if not self.ctrl or self.super then
			return nil
		end
		if keycode >= 65 and keycode <= 90 then
			return keycode - 64 -- Ctrl-A = 1 .. Ctrl-Z = 26
		end
		return nil
	end

	function self:start_hold(keycode, nh_byte)
		if DIR_KEY_BYTE[keycode] or REPEATABLE_CHAR[nh_byte] then
			self.held_keycode = keycode
			self.held_byte = nh_byte
			self.held_timer = 0
			self.held_repeated = false
		end
	end

	function self:stop_hold(keycode)
		if self.held_keycode == keycode then
			self:clear_hold()
		end
	end

	-- Advance held-key repeat timer; returns a NetHack byte when a repeat step fires.
	function self:step_hold(dt, delay, interval)
		if not self.held_byte then
			return nil
		end
		self.held_timer = self.held_timer + dt
		local threshold = self.held_repeated and interval or delay
		if self.held_timer >= threshold then
			self.held_timer = self.held_timer - threshold
			self.held_repeated = true
			return self.held_byte
		end
		return nil
	end

	return self
end

return input
