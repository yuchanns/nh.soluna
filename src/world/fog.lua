-- Quarter-res approved v5 scenic 3-state Fog-of-War builder with 360-degree camera support.
-- Recomputes active world-space fog cells ONLY when terrain_ver or vis_ver changes, and
-- emits rotated FOG_CELL quads ONLY when visibility, camera, or viewport changes.
local math_floor <const> = math.floor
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
local project_rot <const> = coords.project_rot

-- Flat grid covering [-GRID_PAD .. MAP_W - 1 + GRID_PAD] for O(1) explored+shadow-rim culling
local GRID_PAD <const> = 8
local GRID_W <const> = MAP_W + GRID_PAD * 2
local GRID_H <const> = MAP_H + GRID_PAD * 2
local SHADOW_RIM <const> = 3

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

function Fog:rebuild(terr, vis_src)
	local vis
	if type(vis_src) == "string" then
		vis = self._vis_buf
		for i = 1, MAP_W * MAP_H do
			vis[i] = string_byte(vis_src, i)
		end
	else
		vis = vis_src
	end
	self.vis = vis

	local cx_arr <const> = self._cx
	local cy_arr <const> = self._cy
	local fl_arr <const> = self._cfl
	local tall_arr <const> = self._ctall
	local rim_grid <const> = self._rim_grid
	local stamp <const> = self._rim_stamp + 1
	self._rim_stamp = stamp
	local n = 0
	local has_exp = false
	local exp_x0, exp_x1 = 1e9, -1e9
	local exp_y0, exp_y1 = 1e9, -1e9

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
				if (fl & F_FOG_EXP) ~= 0 then
					has_exp = true
					if x < exp_x0 then exp_x0 = x end
					if x > exp_x1 then exp_x1 = x end
					if y < exp_y0 then exp_y0 = y end
					if y > exp_y1 then exp_y1 = y end
					local gy0 <const> = y - SHADOW_RIM + GRID_PAD
					local gy1 <const> = y + SHADOW_RIM + GRID_PAD
					local gx0 <const> = x - SHADOW_RIM + GRID_PAD
					local gx1 <const> = x + SHADOW_RIM + GRID_PAD
					for gy = gy0 < 0 and 0 or gy0, gy1 >= GRID_H and GRID_H - 1 or gy1 do
						local row <const> = gy * GRID_W + 1
						for gx = gx0 < 0 and 0 or gx0, gx1 >= GRID_W and GRID_W - 1 or gx1 do
							rim_grid[row + gx] = stamp
						end
					end
				end
				n = n + 1
				cx_arr[n] = x
				cy_arr[n] = y
				fl_arr[n] = is_tall and (fl | F_FOG_TALL) or fl
				tall_arr[n] = is_tall
			end
		end
	end

	self.cell_n = n
	self.has_exp = has_exp
	self.exp_x0 = exp_x0
	self.exp_x1 = exp_x1
	self.exp_y0 = exp_y0
	self.exp_y1 = exp_y1
end

function Fog:is_near_exp(wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return false
	end
	return self._rim_grid[gy * GRID_W + gx + 1] == self._rim_stamp
end

function Fog:emit(dummy_sprite, vw, vh, cam_wx, cam_wy, ca, sa, ps, fog_margin)
	local cell_n <const> = self.cell_n
	if cell_n == 0 then
		return ""
	end
	local s <const> = ps or 1.0
	local margin <const> = fog_margin or 0
	local cx_arr <const> = self._cx
	local cy_arr <const> = self._cy
	local fl_arr <const> = self._cfl
	local tall_arr <const> = self._ctall
	local buf <const> = self._buf
	local push <const> = lit.push
	local pad <const> = math_floor(80 * s + 16) + margin * 4
	local max_u <const> = vw + pad
	local max_v <const> = vh + pad
	local n = 0
	for i = 1, cell_n do
		local su <const>, sv <const> = project_rot(cx_arr[i], cy_arr[i], 0, vw, vh, cam_wx, cam_wy, ca, sa, s)
		if su >= -pad and su <= max_u and sv >= -pad and sv <= max_v then
			local fl <const> = fl_arr[i]
			local qx <const>, qy <const> = su * 0.25 + margin, sv * 0.25 + margin
			n = n + 1
			buf[n] = push(MAX, FOG_CELL, fl, dummy_sprite, qx, qy, 0)
			if tall_arr[i] then
				n = n + 1
				buf[n] = push(MAX, FOG_CELL, fl, dummy_sprite, qx, qy, 0.72)
			end
		end
	end
	for i = n + 1, self._last_buf_n do
		buf[i] = nil
	end
	self._last_buf_n = n
	return n > 0 and table_concat(buf, "", 1, n) or ""
end

local fog_mod <const> = {}

function fog_mod.new()
	local self <const> = setmetatable(table_create(0, 16), Fog)
	self._cx = table_create(2400, 0)
	self._cy = table_create(2400, 0)
	self._cfl = table_create(2400, 0)
	self._ctall = table_create(2400, 0)
	self._buf = table_create(3200, 0)
	self._last_buf_n = 0
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self._rim_grid = table_create(GRID_W * GRID_H, 0)
	self._rim_stamp = 0
	self.vis = nil
	self.cell_n = 0
	self.vis_ver = -1
	self.has_exp = false
	self.exp_x0 = 0
	self.exp_x1 = 0
	self.exp_y0 = 0
	self.exp_y1 = 0
	return self
end

return fog_mod
