-- Keyboard and directional-repeat translator from Sokol keycodes/chars to NetHack keys.
local pairs <const> = pairs
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

global <const> none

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

-- Directional NetHack vi-keys mapped from arrow keys and numpad.
local DIR_KEY_BYTE <const> = {
	[K_LEFT]      = string_byte("h"),
	[K_DOWN]      = string_byte("j"),
	[K_UP]        = string_byte("k"),
	[K_RIGHT]     = string_byte("l"),
	[K_HOME]      = string_byte("y"),
	[K_PAGE_UP]   = string_byte("u"),
	[K_END]       = string_byte("b"),
	[K_PAGE_DOWN] = string_byte("n"),
	[K_KP_1]      = string_byte("b"),
	[K_KP_2]      = string_byte("j"),
	[K_KP_3]      = string_byte("n"),
	[K_KP_4]      = string_byte("h"),
	[K_KP_5]      = string_byte("."),
	[K_KP_6]      = string_byte("l"),
	[K_KP_7]      = string_byte("y"),
	[K_KP_8]      = string_byte("k"),
	[K_KP_9]      = string_byte("u"),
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
	self.held_timer = 0
	self.held_repeated = false
end

function Input:is_down(keycode)
	return self._down[keycode] == true
end

function Input:mark_down(keycode)
	self._down[keycode] = true
end

function Input:key_up(keycode)
	self._down[keycode] = nil
	if self.held_keycode == keycode then
		self:clear_hold()
	end
end

function Input:reset()
	self:clear_hold()
	self.shift = false
	self.ctrl = false
	self.alt = false
	self.super = false
	local down <const> = self._down
	for k in pairs(down) do
		down[k] = nil
	end
end

function Input:dir_byte(keycode)
	local b <const> = DIR_KEY_BYTE[keycode]
	if not b then
		return nil
	end
	-- Shift + direction = run (uppercase vi-key), except '.'
	if self.shift and b >= 97 and b <= 122 then
		return b - 32
	end
	return b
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

function Input:start_hold(keycode, nh_byte)
	self.held_keycode = keycode
	self.held_byte = nh_byte
	self.held_timer = 0
	self.held_repeated = false
end

function Input:step_hold(dt, delay, interval)
	if not self.held_byte then
		return nil
	end
	self.held_timer = self.held_timer + dt
	local threshold <const> = self.held_repeated and interval or delay
	if self.held_timer >= threshold then
		self.held_timer = self.held_timer - threshold
		self.held_repeated = true
		return self.held_byte
	end
	return nil
end

local input <const> = {
	K_SPACE     = K_SPACE,
	K_ESCAPE    = K_ESCAPE,
	K_ENTER     = K_ENTER,
	K_KP_ENTER  = K_KP_ENTER,
	K_TAB       = K_TAB,
	K_BACKSPACE = K_BACKSPACE,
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
	local self <const> = setmetatable(table_create(0, 9), Input)
	self.shift = false
	self.ctrl = false
	self.alt = false
	self.super = false
	self.held_keycode = nil
	self.held_byte = nil
	self.held_timer = 0
	self.held_repeated = false
	self._down = table_create(0, 8)
	return self
end

return input
