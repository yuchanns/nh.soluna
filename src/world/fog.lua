-- World-space 3-state scenic Fog-of-War builder and 4x4 spatial chunk visibility tracker.
-- Recomputes active world-space fog cells, 2-step exterior rim (r <= 4.0) + 1-tile open-passage
-- floor bridge, and chunk lists ONLY when vis_ver changes; camera pan, orbit, zoom, TOD, and fade
-- require zero fog rebuilds or texture uploads.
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
local FOG_CW <const> = MAP_W + FOG_PAD * 2
local FOG_CH <const> = MAP_H + FOG_PAD * 2
local FOG_CELLS <const> = FOG_CW * FOG_CH

-- Flat grid covering [-GRID_PAD .. MAP_W - 1 + GRID_PAD] for O(1) explored/rim culling
local GRID_PAD <const> = 12
local GRID_W <const> = MAP_W + GRID_PAD * 2
local GRID_H <const> = MAP_H + GRID_PAD * 2

-- 4x4 spatial chunk grid matching src/world/scene.lua (BORDER = 7)
local BORDER <const> = 7
local CHUNK_SHIFT <const> = 2
local CHUNK_OX <const> = BORDER
local CHUNK_W <const> = ((MAP_W + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_H <const> = ((MAP_H + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_N <const> = CHUNK_W * CHUNK_H

local F_FOG_VIS <const> = 1
local F_FOG_EXP <const> = 2
local F_FOG_BLK <const> = 4

-- Terrain enum values that represent open walk/passage tiles (excludes stone=0, wall/secret=1, closed_door=7, tree=19, ironbars=20).
local function is_open_passage(t)
	return (t >= 2 and t <= 6) or (t >= 8 and t <= 18) or t == 21
end

local ORTHO_OFFS <const> = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }

-- Precomputed 28-neighbor offsets within scenic_radius = 3.1 (d2 <= 9.61)
local SCENIC_OFFS <const> = table_create(28, 0)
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

-- Precomputed circular 48-neighbor rim offsets (0 < r <= 4.0 tiles, covering full soft mist radius)
local RIM_OFFS <const> = table_create(48, 0)
do
	local n = 0
	for dy = -4, 4 do
		for dx = -4, 4 do
			local d2 <const> = dx * dx + dy * dy
			if d2 > 0 and d2 <= 16 then
				n = n + 1
				RIM_OFFS[n] = { dx, dy }
			end
		end
	end
end

local Fog <const> = {}
Fog.__index = Fog

local function mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, rx, ry)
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
	return rim_cn
end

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

	local cell_fl <const> = self._cell_fl
	local exp_grid <const> = self._exp_grid
	local blk_grid <const> = self._blk_grid
	local rim_grid <const> = self._rim_grid
	local floor_rim_grid <const> = self._floor_rim_grid
	local exp_xs <const> = self._exp_xs
	local exp_ys <const> = self._exp_ys
	local open_xs <const> = self._open_xs
	local open_ys <const> = self._open_ys
	local exp_cstamp <const> = self._exp_cstamp
	local rim_cstamp <const> = self._rim_cstamp
	local exp_chunks <const> = self.exp_chunks
	local exp_cx0 <const> = self.exp_chunk_x0
	local exp_cx1 <const> = self.exp_chunk_x1
	local exp_cy0 <const> = self.exp_chunk_y0
	local exp_cy1 <const> = self.exp_chunk_y1
	local rim_chunks <const> = self.rim_chunks
	local stamp <const> = self._rim_stamp + 1
	self._rim_stamp = stamp

	local en = 0
	local on = 0
	local cell_n = 0
	local exp_cn = 0
	local rim_cn = 0
	local has_exp = false
	local exp_x0, exp_x1 = 1e9, -1e9
	local exp_y0, exp_y1 = 1e9, -1e9

	-- Pass 1: classify playable & scenic cells into visible / explored / unexplored-block (blk_grid).
	for y = -FOG_PAD, MAP_H - 1 + FOG_PAD do
		local in_y <const> = (y >= 0 and y < MAP_H)
		local row_off <const> = (y + FOG_PAD) * FOG_CW + FOG_PAD + 1
		local grow_off <const> = (y + GRID_PAD) * GRID_W + GRID_PAD + 1
		for x = -FOG_PAD, MAP_W - 1 + FOG_PAD do
			local fl = 0
			if in_y and x >= 0 and x < MAP_W then
				local idx <const> = y * MAP_W + x + 1
				local t <const> = (terr[idx] or 0) & 0xff
				local v <const> = vis[idx] or 0
				if t ~= 0 then
					if v == 2 then
						fl = F_FOG_VIS | F_FOG_EXP
					elseif v == 1 then
						fl = F_FOG_EXP
					else
						fl = F_FOG_BLK
						blk_grid[grow_off + x] = stamp
					end
					if v >= 1 and is_open_passage(t) then
						on = on + 1
						open_xs[on] = x
						open_ys[on] = y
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

			cell_fl[row_off + x] = fl
			if fl ~= 0 then
				cell_n = cell_n + 1
				if (fl & F_FOG_EXP) ~= 0 then
					has_exp = true
					exp_grid[grow_off + x] = stamp
					en = en + 1
					exp_xs[en] = x
					exp_ys[en] = y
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
				end
			end
		end
	end

	-- Pass 2a: stamp explored cells + r <= 4.0 exterior scenic rim ONLY (never stamping unexplored playable blk_grid cells).
	for i = 1, en do
		local x <const>, y <const> = exp_xs[i], exp_ys[i]
		local gidx <const> = (y + GRID_PAD) * GRID_W + (x + GRID_PAD) + 1
		if rim_grid[gidx] ~= stamp then
			rim_grid[gidx] = stamp
			floor_rim_grid[gidx] = stamp
			rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, x, y)
		end
		for ri = 1, #RIM_OFFS do
			local ro <const> = RIM_OFFS[ri]
			local rx <const> = x + ro[1]
			local ry <const> = y + ro[2]
			local gx <const> = rx + GRID_PAD
			local gy <const> = ry + GRID_PAD
			if gx >= 0 and gx < GRID_W and gy >= 0 and gy < GRID_H then
				local ridx <const> = gy * GRID_W + gx + 1
				if rim_grid[ridx] ~= stamp and blk_grid[ridx] ~= stamp then
					rim_grid[ridx] = stamp
					floor_rim_grid[ridx] = stamp
					rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, rx, ry)
				end
			end
		end
	end

	-- Pass 2b: 1-tile orthogonal open-passage adjacent floor bridge ONLY (never props, lights, diagonals, or behind closed doors/walls/ironbars).
	for i = 1, on do
		local x <const>, y <const> = open_xs[i], open_ys[i]
		for oi = 1, 4 do
			local o <const> = ORTHO_OFFS[oi]
			local nx <const> = x + o[1]
			local ny <const> = y + o[2]
			if nx >= 0 and nx < MAP_W and ny >= 0 and ny < MAP_H then
				local ngidx <const> = (ny + GRID_PAD) * GRID_W + (nx + GRID_PAD) + 1
				if blk_grid[ngidx] == stamp and floor_rim_grid[ngidx] ~= stamp then
					local nt <const> = (terr[ny * MAP_W + nx + 1] or 0) & 0xff
					if is_open_passage(nt) then
						floor_rim_grid[ngidx] = stamp
						rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, nx, ny)
					end
				end
			end
		end
	end

	self.cell_n = cell_n
	self.exp_chunk_n = exp_cn
	self.rim_chunk_n = rim_cn
	self.has_exp = has_exp
	self.exp_x0 = exp_x0
	self.exp_x1 = exp_x1
	self.exp_y0 = exp_y0
	self.exp_y1 = exp_y1
end

function Fog:is_exp(wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return false
	end
	return self._exp_grid[gy * GRID_W + gx + 1] == self._rim_stamp
end

function Fog:is_near_exp(wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return false
	end
	return self._rim_grid[gy * GRID_W + gx + 1] == self._rim_stamp
end

function Fog:is_ground_rim(wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return false
	end
	return self._floor_rim_grid[gy * GRID_W + gx + 1] == self._rim_stamp
end

function Fog:emit_chunks(batch, spr, snap, prev_blend)
	batch:add(lit.fog_reset(spr, snap, prev_blend))
	local cfl <const> = self._cell_fl
	local fog_chunk <const> = lit.fog_chunk
	for off = 0, FOG_CELLS - 1, 20 do
		local lo = 0
		local hi = 0
		local base <const> = off + 1
		for k = 0, 9 do
			local v <const> = cfl[base + k]
			if v and v ~= 0 then
				lo = lo | (v << (k * 4))
			end
		end
		for k = 0, 9 do
			local v <const> = cfl[base + 10 + k]
			if v and v ~= 0 then
				hi = hi | (v << (k * 4))
			end
		end
		if lo ~= 0 or hi ~= 0 then
			batch:add(fog_chunk(spr, off, lo, hi))
		end
	end
end

local fog_mod <const> = {}

function fog_mod.new()
	local self <const> = setmetatable(table_create(0, 28), Fog)
	self._cell_fl = table_create(FOG_CELLS, 0)
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self._exp_grid = table_create(GRID_W * GRID_H, 0)
	self._blk_grid = table_create(GRID_W * GRID_H, 0)
	self._rim_grid = table_create(GRID_W * GRID_H, 0)
	self._floor_rim_grid = table_create(GRID_W * GRID_H, 0)
	self._exp_xs = table_create(2400, 0)
	self._exp_ys = table_create(2400, 0)
	self._open_xs = table_create(1680, 0)
	self._open_ys = table_create(1680, 0)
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
