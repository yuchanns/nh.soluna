-- Smooth 8-direction Jianxiu hero interpolation, elevation, and swordbox layer assembly.
local math_abs <const> = math.abs
local math_atan <const> = math.atan
local math_floor <const> = math.floor
local math_pi <const> = math.pi
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local coords <const> = require "world.coords"

global <const> none

local project <const> = coords.project
local ground_z <const> = coords.ground_z

local ACTIONS <const> = {
	idle = { frames = 4, fps = 5.5 },
	walk = { frames = 8, fps = 10.0 },
	run = { frames = 8, fps = 14.0 },
}

local OCTANT <const> = { [0] = 3, 2, 1, 8, 7, 6, 5, 4 }

local function face_dir(dx, dy, fallback)
	local su <const> = 35.5 * (dx - dy)
	local sv <const> = 17.75 * (dx + dy) * 2
	if su * su + sv * sv < 1e-8 then
		return fallback
	end
	return OCTANT[math_floor(math_atan(sv, su) / (math_pi * 0.25) + 0.5) % 8]
end

local Hero <const> = {}
Hero.__index = Hero

function Hero:sync(hero_data, level_changed)
	if not hero_data then
		return false
	end
	local tx <const>, ty <const> = hero_data.x or 0, hero_data.y or 0
	if level_changed or not self.has_pos then
		self.x, self.y = tx, ty
		self.tx, self.ty = tx, ty
		self.has_pos = true
		return true
	end
	if tx ~= self.tx or ty ~= self.ty then
		local dx <const>, dy <const> = tx - self.tx, ty - self.ty
		self.dir = face_dir(dx, dy, self.dir)
		local snap = false
		if math_abs(dx) > 2 or math_abs(dy) > 2 then
			self.x, self.y = tx, ty
			snap = true
		end
		self.tx, self.ty = tx, ty
		self._move_grace = 0.16
		return snap
	end
	return false
end

function Hero:update(dt)
	local dx <const> = self.tx - self.x
	local dy <const> = self.ty - self.y
	local dist <const> = math_sqrt(dx * dx + dy * dy)
	local moving = false
	if dist > 0.01 then
		local step <const> = 9.0 * dt
		if step >= dist then
			self.x, self.y = self.tx, self.ty
		else
			self.x = self.x + dx / dist * step
			self.y = self.y + dy / dist * step
		end
		moving = true
	end
	if self._move_grace > 0 then
		self._move_grace = self._move_grace - dt
		moving = true
	end
	local next_act <const> = moving and "walk" or "idle"
	if next_act ~= self.action then
		self.action = next_act
		self._anim_t = 0
	else
		self._anim_t = self._anim_t + dt
	end
end

function Hero:collect_layers(sheets, cells, cam_x, cam_y)
	local act <const> = self.action
	local info <const> = ACTIONS[act]
	local fi <const> = math_floor(self._anim_t * info.fps) % info.frames + 1
	local gz_vis <const>, gz_dep <const> = ground_z(cells, self.x, self.y)
	local u <const>, v <const> = project(self.x, self.y, gz_vis)
	local fu <const> = math_floor(u + 0.5) - cam_x
	local fv <const> = math_floor(v + 0.5) - cam_y

	local dir <const> = self.dir
	local swords <const> = self.swords
	local list <const> = self.layers
	local ln = 0

	local back_act <const> = sheets.back[act]
	for i = 1, swords + 1 do
		local pair <const> = back_act[i][dir] and back_act[i][dir][fi]
		if pair then
			ln = ln + 1
			list[ln] = pair
		end
	end
	local base_pair <const> = sheets.base[act][dir][fi]
	if base_pair then
		ln = ln + 1
		list[ln] = base_pair
	end
	local front_act <const> = sheets.front[act]
	for i = 1, swords + 1 do
		local pair <const> = front_act[i][dir] and front_act[i][dir][fi]
		if pair then
			ln = ln + 1
			list[ln] = pair
		end
	end
	return ln, fu, fv, gz_dep
end

local hero_mod <const> = {}

function hero_mod.new()
	local self <const> = setmetatable(table_create(0, 12), Hero)
	self.has_pos = false
	self.x = 0
	self.y = 0
	self.tx = 0
	self.ty = 0
	self.dir = 1
	self.action = "idle"
	self.swords = 3
	self._anim_t = 0
	self._move_grace = 0
	self.layers = table_create(12, 0)
	return self
end

return hero_mod
