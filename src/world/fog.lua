-- Quarter-res approved v5 scenic 3-state Fog-of-War raster builder.
-- Rebuilds ONLY when terrain_ver or vis_ver changes (zero work on pure modal/prompt frames).
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_concat <const> = table.concat
local table_create <const> = table.create
local type <const> = type

local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"

global <const> none

local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local FOG_PAD <const> = coords.FOG_PAD
local project <const> = coords.project

local MAX <const> = 1
local FOG_CELL <const> = 14
local F_FOG_VIS <const> = 1
local F_FOG_EXP <const> = 2
local F_FOG_BLK <const> = 4
local F_FOG_TALL <const> = 8

-- Precomputed 29-neighbor offsets within scenic_radius = 3.1 (d2 <= 9.61)
local SCENIC_OFFS <const> = table_create(29, 0)
do
	local n = 0
	for dy = -3, 3 do
		for dx = -3, 3 do
			local d2 <const> = dx * dx + dy * dy
			if d2 > 0 and d2 <= 10 then
				n = n + 1
				SCENIC_OFFS[n] = { dx, dy, d2 }
			end
		end
	end
end

local Fog <const> = {}
Fog.__index = Fog

function Fog:rebuild(terr, vis_src, dummy_sprite)
	local vis
	if type(vis_src) == "string" then
		vis = self._vis_buf
		for i = 1, MAP_W * MAP_H do
			vis[i] = string_byte(vis_src, i) or 0
		end
	else
		vis = vis_src
	end
	self.vis = vis
	local buf <const> = self._buf
	local push <const> = lit.push
	local n = 0
	local has_exp = false
	local exp_u0, exp_u1 = 1e9, -1e9
	local exp_v0, exp_v1 = 1e9, -1e9

	for y = -FOG_PAD, MAP_H - 1 + FOG_PAD do
		local in_y <const> = (y >= 0 and y < MAP_H)
		for x = -FOG_PAD, MAP_W - 1 + FOG_PAD do
			local fl = 0
			local is_tall = false
			if in_y and x >= 0 and x < MAP_W then
				local idx <const> = y * MAP_W + x + 1
				local t <const> = (terr[idx] or 0) & 0xff
				local v <const> = vis[idx] or 0
				if t ~= 0 then
					if v == 2 then
						fl = F_FOG_VIS | F_FOG_EXP
						is_tall = (t == 1 or (t >= 5 and t <= 8) or t == 20)
					elseif v == 1 then
						fl = F_FOG_EXP
						is_tall = (t == 1 or (t >= 5 and t <= 8) or t == 20)
					else
						fl = F_FOG_BLK
					end
				end
			end

			if fl == 0 then
				local min_e = 999
				local min_v = 999
				local min_u = 999
				for oi = 1, #SCENIC_OFFS do
					local o <const> = SCENIC_OFFS[oi]
					local nx <const> = x + o[1]
					local ny <const> = y + o[2]
					if nx >= 0 and nx < MAP_W and ny >= 0 and ny < MAP_H then
						local nidx <const> = ny * MAP_W + nx + 1
						local nt <const> = (terr[nidx] or 0) & 0xff
						if nt ~= 0 then
							local nv <const> = vis[nidx] or 0
							local d2 <const> = o[3]
							if nv >= 1 then
								if d2 < min_e then min_e = d2 end
								if nv == 2 and d2 < min_v then min_v = d2 end
							else
								if d2 < min_u then min_u = d2 end
							end
						end
					end
				end
				if min_e <= 9.61 and not (min_u < 1.5625 and min_e > 3.24) then
					fl = F_FOG_EXP
					if min_v <= 5.5225 and min_u >= 2.25 then
						fl = fl | F_FOG_VIS
					end
				end
			end

			if fl ~= 0 then
				local su <const>, sv <const> = project(x, y, 0)
				if (fl & F_FOG_EXP) ~= 0 then
					has_exp = true
					if su < exp_u0 then exp_u0 = su end
					if su > exp_u1 then exp_u1 = su end
					if sv < exp_v0 then exp_v0 = sv end
					if sv > exp_v1 then exp_v1 = sv end
				end
				n = n + 1
				if is_tall then
					buf[n] = push(MAX, FOG_CELL, fl | F_FOG_TALL, dummy_sprite, su * 0.25 - 11.0, sv * 0.25 - 15.0, 0, 22, 21)
				else
					buf[n] = push(MAX, FOG_CELL, fl, dummy_sprite, su * 0.25 - 11.0, sv * 0.25 - 6.0, 0, 22, 12)
				end
			end
		end
	end
	for i = n + 1, #buf do
		buf[i] = nil
	end
	self.str = n > 0 and table_concat(buf, "", 1, n) or ""
	self.has_exp = has_exp
	self.exp_u0 = exp_u0
	self.exp_u1 = exp_u1
	self.exp_v0 = exp_v0
	self.exp_v1 = exp_v1
end

local fog_mod <const> = {}

function fog_mod.new()
	local self <const> = setmetatable(table_create(0, 10), Fog)
	self._buf = table_create(2400, 0)
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self.vis = nil
	self.str = ""
	self.vis_ver = -1
	self.has_exp = false
	self.exp_u0 = 0
	self.exp_u1 = 0
	self.exp_v0 = 0
	self.exp_v1 = 0
	return self
end

return fog_mod
