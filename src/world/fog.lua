-- World-space 3-state scenic Fog-of-War builder and 4x4 spatial chunk visibility tracker.
-- Recomputes active world-space fog cells, 2-step exterior rim (r <= 4.0) + 1-tile open-passage
-- floor bridge, per-cell reveal fade coverage, and chunk lists ONLY when vis_ver changes;
-- camera pan, orbit, zoom, TOD, and fade require zero fog rebuilds or texture uploads.
local math_floor <const> = math.floor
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

-- Flat grid covering [-GRID_PAD .. MAP_W - 1 + GRID_PAD] (FOG_PAD=3 + r<=4.0 reaches [-7 .. MAP+6], fits inside GRID_PAD=8)
local GRID_PAD <const> = 8
local GRID_W <const> = MAP_W + GRID_PAD * 2
local GRID_H <const> = MAP_H + GRID_PAD * 2

-- 4x4 spatial chunk grid matching src/world/scene.lua (BORDER = 7)
local BORDER <const> = 7
local CHUNK_SHIFT <const> = 2
local CHUNK_OX <const> = BORDER
local CHUNK_W <const> = ((MAP_W + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_H <const> = ((MAP_H + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_N <const> = CHUNK_W * CHUNK_H

-- Cell flag bits matching clibs/lit/lit.c
local F_FOG_VIS <const> = 1
local F_FOG_EXP <const> = 2
local F_FOG_BLK <const> = 4

-- Terrain enum values that represent open walk/passage tiles (excludes stone=0, wall/secret=1, closed_door=7, tree=19, ironbars=20).
local function is_open_passage(t)
	return (t >= 2 and t <= 6) or (t >= 8 and t <= 18) or t == 21
end

local ORTHO_OFFS <const> = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }

-- Precomputed 28-neighbor offsets within scenic_radius = 3.1 (integer d^2 <= 9.61 => d^2 <= 9)
local SCENIC_OFFS <const> = table_create(28, 0)
do
	local n = 0
	for dy = -3, 3 do
		for dx = -3, 3 do
			local d2 <const> = dx * dx + dy * dy
			if d2 > 0 and d2 <= 9 then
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

local function advance_fade(w0_map, idxs, n, had_prev, prev_s)
	if not had_prev or prev_s >= 1.0 then
		for i = 1, n do
			w0_map[idxs[i]] = nil
		end
		return 0
	end
	for i = 1, n do
		local idx <const> = idxs[i]
		local w0 <const> = w0_map[idx]
		w0_map[idx] = w0 + (1.0 - w0) * prev_s
	end
	return n
end

local function eval_cov(grid, w0_map, stamp, fading, wx, wy, fog_s)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return 0.0
	end
	local idx <const> = gy * GRID_W + gx + 1
	if grid[idx] ~= stamp then
		return 0.0
	end
	if not fading then
		return 1.0
	end
	local w0 <const> = w0_map[idx]
	if not w0 then
		return 1.0
	end
	return w0 + (1.0 - w0) * fog_s
end

function Fog:finish_fade()
	local ew <const>, ei <const> = self._exp_w0, self._exp_fidxs
	for i = 1, self._exp_fn do
		ew[ei[i]] = nil
	end
	self._exp_fn = 0

	local rw <const>, ri <const> = self._rim_w0, self._rim_fidxs
	for i = 1, self._rim_fn do
		rw[ri[i]] = nil
	end
	self._rim_fn = 0

	local fw <const>, fi <const> = self._floor_w0, self._floor_fidxs
	for i = 1, self._floor_fn do
		fw[fi[i]] = nil
	end
	self._floor_fn = 0

	self.fading = false
end

function Fog:rebuild(terr, vis_src, snap, prev_s)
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
	local rim_cstamp <const> = self._rim_cstamp
	local rim_chunks <const> = self.rim_chunks

	local prev_stamp <const> = self._rim_stamp
	local had_prev <const> = (prev_stamp > 0) and (not snap)
	local ps <const> = prev_s or 1.0
	local stamp <const> = prev_stamp + 1
	self._rim_stamp = stamp

	local exp_w0 <const>, exp_fidxs <const> = self._exp_w0, self._exp_fidxs
	local rim_w0 <const>, rim_fidxs <const> = self._rim_w0, self._rim_fidxs
	local floor_w0 <const>, floor_fidxs <const> = self._floor_w0, self._floor_fidxs
	local exp_fn = advance_fade(exp_w0, exp_fidxs, self._exp_fn, had_prev, ps)
	local rim_fn = advance_fade(rim_w0, rim_fidxs, self._rim_fn, had_prev, ps)
	local floor_fn = advance_fade(floor_w0, floor_fidxs, self._floor_fn, had_prev, ps)

	local en = 0
	local on = 0
	local cell_n = 0
	local rim_cn = 0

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
					local gidx <const> = grow_off + x
					if had_prev and exp_grid[gidx] ~= prev_stamp then
						if exp_w0[gidx] == nil then
							exp_fn = exp_fn + 1
							exp_fidxs[exp_fn] = gidx
						end
						exp_w0[gidx] = 0.0
					end
					exp_grid[gidx] = stamp
					en = en + 1
					exp_xs[en] = x
					exp_ys[en] = y
				end
			end
		end
	end

	-- Pass 2a: stamp explored cells + r <= 4.0 exterior scenic rim ONLY (never stamping unexplored playable blk_grid cells).
	-- Coordinates x in [-3..82], y in [-3..23] + RIM_OFFS in [-4..4] stay strictly inside [1..GRID_W-2] x [1..GRID_H-2].
	for i = 1, en do
		local x <const>, y <const> = exp_xs[i], exp_ys[i]
		local gidx <const> = (y + GRID_PAD) * GRID_W + (x + GRID_PAD) + 1
		if rim_grid[gidx] ~= stamp then
			if had_prev and rim_grid[gidx] ~= prev_stamp then
				if rim_w0[gidx] == nil then
					rim_fn = rim_fn + 1
					rim_fidxs[rim_fn] = gidx
				end
				rim_w0[gidx] = 0.0
			end
			rim_grid[gidx] = stamp
			if floor_rim_grid[gidx] ~= stamp then
				if had_prev and floor_rim_grid[gidx] ~= prev_stamp then
					if floor_w0[gidx] == nil then
						floor_fn = floor_fn + 1
						floor_fidxs[floor_fn] = gidx
					end
					floor_w0[gidx] = 0.0
				end
				floor_rim_grid[gidx] = stamp
			end
			rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, x, y)
		end
		for ri = 1, #RIM_OFFS do
			local ro <const> = RIM_OFFS[ri]
			local rx <const> = x + ro[1]
			local ry <const> = y + ro[2]
			local ridx <const> = (ry + GRID_PAD) * GRID_W + (rx + GRID_PAD) + 1
			if rim_grid[ridx] ~= stamp and blk_grid[ridx] ~= stamp then
				if had_prev and rim_grid[ridx] ~= prev_stamp then
					if rim_w0[ridx] == nil then
						rim_fn = rim_fn + 1
						rim_fidxs[rim_fn] = ridx
					end
					rim_w0[ridx] = 0.0
				end
				rim_grid[ridx] = stamp
				if floor_rim_grid[ridx] ~= stamp then
					if had_prev and floor_rim_grid[ridx] ~= prev_stamp then
						if floor_w0[ridx] == nil then
							floor_fn = floor_fn + 1
							floor_fidxs[floor_fn] = ridx
						end
						floor_w0[ridx] = 0.0
					end
					floor_rim_grid[ridx] = stamp
				end
				rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, rx, ry)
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
						if had_prev and floor_rim_grid[ngidx] ~= prev_stamp then
							if floor_w0[ngidx] == nil then
								floor_fn = floor_fn + 1
								floor_fidxs[floor_fn] = ngidx
							end
							floor_w0[ngidx] = 0.0
						end
						floor_rim_grid[ngidx] = stamp
						rim_cn = mark_rim_chunk(rim_cstamp, rim_chunks, rim_cn, stamp, nx, ny)
					end
				end
			end
		end
	end

	self._exp_fn = exp_fn
	self._rim_fn = rim_fn
	self._floor_fn = floor_fn
	self.fading = (exp_fn > 0) or (rim_fn > 0) or (floor_fn > 0)
	self.cell_n = cell_n
	self.rim_chunk_n = rim_cn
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

function Fog:light_cov(wx, wy, fog_s)
	return eval_cov(self._exp_grid, self._exp_w0, self._rim_stamp, self.fading, wx, wy, fog_s)
end

function Fog:prop_cov(wx, wy, fog_s)
	return eval_cov(self._rim_grid, self._rim_w0, self._rim_stamp, self.fading, wx, wy, fog_s)
end

function Fog:ground_cov(wx, wy, fog_s)
	return eval_cov(self._floor_rim_grid, self._floor_w0, self._rim_stamp, self.fading, wx, wy, fog_s)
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
	local self <const> = setmetatable(table_create(0, 24), Fog)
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
	self._exp_w0 = table_create(0, 64)
	self._exp_fidxs = table_create(64, 0)
	self._exp_fn = 0
	self._rim_w0 = table_create(0, 64)
	self._rim_fidxs = table_create(64, 0)
	self._rim_fn = 0
	self._floor_w0 = table_create(0, 64)
	self._floor_fidxs = table_create(64, 0)
	self._floor_fn = 0
	self._rim_stamp = 0
	self._rim_cstamp = table_create(CHUNK_N, 0)
	self.rim_chunks = table_create(CHUNK_N, 0)
	self.rim_chunk_n = 0
	self.vis = nil
	self.cell_n = 0
	self.vis_ver = -1
	self.fading = false
	return self
end

return fog_mod
