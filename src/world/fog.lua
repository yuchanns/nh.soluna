-- World-space 3-state scenic Fog-of-War builder and 4x4 spatial chunk visibility tracker.
-- Recomputes active world-space fog cells and explored/rim chunk lists ONLY when vis_ver changes;
-- camera panning, 360-degree rotation, zooming, and viewport resizing require zero fog passes.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create
local type <const> = type

local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"

global <const> none

local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local FOG_PAD <const> = coords.FOG_PAD

-- Flat grid covering [-GRID_PAD .. MAP_W - 1 + GRID_PAD] for O(1) explored+rim culling
local GRID_PAD <const> = 8
local GRID_W <const> = MAP_W + GRID_PAD * 2
local GRID_H <const> = MAP_H + GRID_PAD * 2

-- 4x4 spatial chunk grid matching src/world/scene.lua (coords.BORDER)
local BORDER <const> = coords.BORDER
local CHUNK_SHIFT <const> = 2
local CHUNK_OX <const> = BORDER
local CHUNK_W <const> = ((MAP_W + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_H <const> = ((MAP_H + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_N <const> = CHUNK_W * CHUNK_H

local F_FOG_VIS <const> = 1
local F_FOG_EXP <const> = 2
local F_FOG_BLK <const> = 4

-- Rim cell visibility bitmask packed into the low 4 bits of _rim_grid (stamp advances by 16).
local RF_LIGHT <const> = 1
local RF_GND <const> = 2
local RF_PROP <const> = 4
local RF_TREE <const> = 8
local RF_ALL <const> = 14

-- Playable open floor/corridor/open-doorway terrains (excludes stone=0, wall=1, closed_door=7, tree=19, ironbars=20).
local function is_open_playable(t)
	return t >= 2 and t ~= 7 and t ~= 19 and t ~= 20
end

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

-- Precomputed circular 49-cell rim offsets (r <= 4.0 tiles, covers full Gaussian exp tail < 0.025)
local RIM_OFFS <const> = table_create(49, 0)
do
	local n = 0
	for dy = -4, 4 do
		for dx = -4, 4 do
			local d2 <const> = dx * dx + dy * dy
			if d2 <= 16 then
				n = n + 1
				RIM_OFFS[n] = { dx, dy, d2 }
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
	local rim_grid <const> = self._rim_grid
	local exp_cstamp <const> = self._exp_cstamp
	local rim_cstamp <const> = self._rim_cstamp
	local exp_chunks <const> = self.exp_chunks
	local exp_cx0 <const> = self.exp_chunk_x0
	local exp_cx1 <const> = self.exp_chunk_x1
	local exp_cy0 <const> = self.exp_chunk_y0
	local exp_cy1 <const> = self.exp_chunk_y1
	local rim_chunks <const> = self.rim_chunks
	local stamp <const> = self._rim_stamp + 16
	self._rim_stamp = stamp

	local n = 0
	local exp_cn = 0
	local rim_cn = 0
	local has_exp = false
	local exp_x0, exp_x1 = 1e9, -1e9
	local exp_y0, exp_y1 = 1e9, -1e9

	for y = -FOG_PAD, MAP_H - 1 + FOG_PAD do
		local in_y <const> = (y >= 0 and y < MAP_H)
		for x = -FOG_PAD, MAP_W - 1 + FOG_PAD do
			local fl = 0
			local src_open = false
			if in_y and x >= 0 and x < MAP_W then
				local idx <const> = y * MAP_W + x + 1
				local t <const> = (terr[idx] or 0) & 0xff
				local v <const> = vis[idx] or 0
				if t ~= 0 then
					if v == 2 then
						fl = F_FOG_VIS | F_FOG_EXP
						src_open = is_open_playable(t)
					elseif v == 1 then
						fl = F_FOG_EXP
						src_open = is_open_playable(t)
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

					local ec_x <const> = math_max(0, math_min(CHUNK_W - 1, (x + CHUNK_OX) >> CHUNK_SHIFT))
					local ec_y <const> = math_max(0, math_min(CHUNK_H - 1, (y + CHUNK_OX) >> CHUNK_SHIFT))
					local ecid <const> = ec_y * CHUNK_W + ec_x + 1
					if exp_cstamp[ecid] ~= stamp then
						exp_cstamp[ecid] = stamp
						exp_cn = exp_cn + 1
						exp_chunks[exp_cn] = ecid
						exp_cx0[ecid] = x
						exp_cx1[ecid] = x
						exp_cy0[ecid] = y
						exp_cy1[ecid] = y
					else
						if x < exp_cx0[ecid] then exp_cx0[ecid] = x end
						if x > exp_cx1[ecid] then exp_cx1[ecid] = x end
						if y < exp_cy0[ecid] then exp_cy0[ecid] = y end
						if y > exp_cy1[ecid] then exp_cy1[ecid] = y end
					end

					for ri = 1, #RIM_OFFS do
						local ro <const> = RIM_OFFS[ri]
						local rx <const> = x + ro[1]
						local ry <const> = y + ro[2]
						local gx <const> = rx + GRID_PAD
						local gy <const> = ry + GRID_PAD
						if gx >= 0 and gx < GRID_W and gy >= 0 and gy < GRID_H then
							local ridx <const> = gy * GRID_W + gx + 1
							if (rim_grid[ridx] or 0) < stamp then
								local is_blk = false
								local allow_blk = false
								if rx >= 0 and rx < MAP_W and ry >= 0 and ry < MAP_H then
									local tidx <const> = ry * MAP_W + rx + 1
									local rt <const> = (terr[tidx] or 0) & 0xff
									if rt ~= 0 and (vis[tidx] or 0) == 0 then
										is_blk = true
										allow_blk = src_open and ro[3] == 1 and is_open_playable(rt)
									end
								end
								if not is_blk or allow_blk then
									rim_grid[ridx] = stamp | (is_blk and RF_ALL or (RF_LIGHT | RF_ALL))
									local rc_x <const> = (rx + CHUNK_OX) >> CHUNK_SHIFT
									local rc_y <const> = (ry + CHUNK_OX) >> CHUNK_SHIFT
									if rc_x >= 0 and rc_x < CHUNK_W and rc_y >= 0 and rc_y < CHUNK_H then
										local rcid <const> = rc_y * CHUNK_W + rc_x + 1
										if rim_cstamp[rcid] ~= stamp then
											rim_cstamp[rcid] = stamp
											rim_cn = rim_cn + 1
											rim_chunks[rim_cn] = rcid
										end
									end
								end
							end
						end
					end
				end
				n = n + 1
				cx_arr[n] = x
				cy_arr[n] = y
				fl_arr[n] = fl
			end
		end
	end

	self.cell_n = n
	self.exp_chunk_n = exp_cn
	self.rim_chunk_n = rim_cn
	self.has_exp = has_exp
	self.exp_x0 = exp_x0
	self.exp_x1 = exp_x1
	self.exp_y0 = exp_y0
	self.exp_y1 = exp_y1
end

function Fog:_rim_flags(wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return 0
	end
	local st <const> = self._rim_stamp
	if st == 0 then
		return 0
	end
	local diff <const> = (self._rim_grid[gy * GRID_W + gx + 1] or 0) - st
	return diff >= 0 and diff or 0
end

function Fog:is_ground_visible(wx, wy)
	return (self:_rim_flags(wx, wy) & RF_GND) ~= 0
end

function Fog:is_prop_visible(wx, wy, is_wide)
	return (self:_rim_flags(wx, wy) & (is_wide and RF_TREE or RF_PROP)) ~= 0
end

function Fog:is_near_exp(wx, wy, exclude_blk)
	return (self:_rim_flags(wx, wy) & (exclude_blk and RF_LIGHT or RF_PROP)) ~= 0
end

function Fog:build_upload(spr, prev_blend)
	local upload <const> = lit.build_fog(self._cx, self._cy, self._cfl, self.cell_n, spr, prev_blend)
	local st <const> = self._rim_stamp
	local rim_cn <const> = self.rim_chunk_n
	if st > 0 and rim_cn > 0 then
		local rim_grid <const> = self._rim_grid
		local rim_chunks <const> = self.rim_chunks
		local cell_vis <const> = lit.fog_cell_vis
		local kept = 0
		for ci = 1, rim_cn do
			local rcid <const> = rim_chunks[ci]
			local rcid0 <const> = rcid - 1
			local bx <const> = ((rcid0 % CHUNK_W) << CHUNK_SHIFT) - CHUNK_OX
			local by <const> = ((rcid0 // CHUNK_W) << CHUNK_SHIFT) - CHUNK_OX
			local alive = false
			for dy = 0, 3 do
				local ry <const> = by + dy
				local gy <const> = ry + GRID_PAD
				if gy >= 0 and gy < GRID_H then
					local row_off <const> = gy * GRID_W + 1
					for dx = 0, 3 do
						local rx <const> = bx + dx
						local gx <const> = rx + GRID_PAD
						if gx >= 0 and gx < GRID_W then
							local ridx <const> = row_off + gx
							local v <const> = rim_grid[ridx] or 0
							if v >= st then
								local vis_bits <const> = cell_vis(rx, ry)
								rim_grid[ridx] = st | (v & RF_LIGHT) | vis_bits
								if vis_bits ~= 0 then
									alive = true
								end
							end
						end
					end
				end
			end
			if alive then
				kept = kept + 1
				rim_chunks[kept] = rcid
			end
		end
		self.rim_chunk_n = kept
	end
	return upload
end

local fog_mod <const> = {}

function fog_mod.new()
	local self <const> = setmetatable(table_create(0, 20), Fog)
	self._cx = table_create(2400, 0)
	self._cy = table_create(2400, 0)
	self._cfl = table_create(2400, 0)
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self._rim_grid = table_create(GRID_W * GRID_H, 0)
	self._rim_stamp = 0
	self._exp_cstamp = table_create(CHUNK_N, 0)
	self._rim_cstamp = table_create(CHUNK_N, 0)
	self.exp_chunks = table_create(CHUNK_N, 0)
	self.exp_chunk_x0 = table_create(CHUNK_N, 0)
	self.exp_chunk_x1 = table_create(CHUNK_N, 0)
	self.exp_chunk_y0 = table_create(CHUNK_N, 0)
	self.exp_chunk_y1 = table_create(CHUNK_N, 0)
	self.exp_chunk_n = 0
	self.rim_chunks = table_create(CHUNK_N, 0)
	self.rim_chunk_n = 0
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
