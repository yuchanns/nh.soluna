-- World-space 3-state scenic Fog-of-War builder and 4x4 chunk visibility tracker.
-- Delegates the single 21-tap Gaussian blur, 2D binary SAT (196x76 uint16), and render-thread
-- upload notification to native C (clibs/lit/lit.c) so Lua never duplicates the blur or holds
-- redundant blur buffers. Recomputes ONLY when vis_ver changes (or fade finishes); pan, orbit,
-- zoom, and TOD require zero rebuilds.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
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
local F_FOG_HARD_BLK <const> = 8

-- Worst-case 360-degree camera-up world projection per unit z: (RISE / 35.5) * sqrt(2) = sqrt(3).
local MAX_UP_Z_360 <const> = 1.733
local TILE_HALF_PAD <const> = 0.52
local GROUND_360_RAD <const> = TILE_HALF_PAD + 0.49 * MAX_UP_Z_360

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

-- Precomputed circular 49-neighbor rim offsets (0 <= r <= 4.0 tiles, covering center + soft mist radius)
local RIM_OFFS <const> = table_create(49, 0)
do
	local n = 0
	for dy = -4, 4 do
		for dx = -4, 4 do
			if dx * dx + dy * dy <= 16 then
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
	if not had_prev or not prev_s or prev_s >= 1.0 then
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

local function mark_fade(w0_map, fidxs, fn, idx)
	if w0_map[idx] == nil then
		fn = fn + 1
		fidxs[fn] = idx
	end
	w0_map[idx] = 0.0
	return fn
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
	lit.fog_finish_fade()
	self._exp_ver = self._exp_ver + 1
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
	local stamp <const> = prev_stamp + 1
	self._rim_stamp = stamp

	local exp_w0 <const>, exp_fidxs <const> = self._exp_w0, self._exp_fidxs
	local rim_w0 <const>, rim_fidxs <const> = self._rim_w0, self._rim_fidxs
	local floor_w0 <const>, floor_fidxs <const> = self._floor_w0, self._floor_fidxs
	local exp_fn = advance_fade(exp_w0, exp_fidxs, self._exp_fn, had_prev, prev_s)
	local rim_fn = advance_fade(rim_w0, rim_fidxs, self._rim_fn, had_prev, prev_s)
	local floor_fn = advance_fade(floor_w0, floor_fidxs, self._floor_fn, had_prev, prev_s)

	local en = 0
	local on = 0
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
						fl = F_FOG_BLK | F_FOG_HARD_BLK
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
				if min_u < min_e then
					-- Scenic stone strictly closer to unexplored dungeon than explored dungeon stays in opaque fog
					-- (negative stamp keeps lowered soil eligible for Pass 2a mist blending while excluding tall props from rim_grid).
					fl = F_FOG_BLK
					blk_grid[grow_off + x] = -stamp
				elseif min_e <= 9 then
					fl = F_FOG_EXP
					if min_v <= 5 and min_u >= 4 then
						fl = fl | F_FOG_VIS
					end
				end
			end

			cell_fl[row_off + x] = fl
			if (fl & F_FOG_EXP) ~= 0 then
				local gidx <const> = grow_off + x
				if had_prev and exp_grid[gidx] ~= prev_stamp then
					exp_fn = mark_fade(exp_w0, exp_fidxs, exp_fn, gidx)
				end
				exp_grid[gidx] = stamp
				en = en + 1
				exp_xs[en] = x
				exp_ys[en] = y
			end
		end
	end

	-- Pass 2a: stamp explored cells + r <= 4.0 exterior scenic rim ONLY (never stamping unexplored playable blk_grid cells;
	-- Voronoi-blocked scenic stone (-stamp) keeps floor_rim_grid for smooth mist edges while skipping rim_grid props).
	-- Coordinates x in [-3..82], y in [-3..23] + RIM_OFFS in [-4..4] stay strictly inside [1..GRID_W-2] x [1..GRID_H-2].
	for i = 1, en do
		local x <const>, y <const> = exp_xs[i], exp_ys[i]
		for ri = 1, #RIM_OFFS do
			local ro <const> = RIM_OFFS[ri]
			local rx <const> = x + ro[1]
			local ry <const> = y + ro[2]
			local ridx <const> = (ry + GRID_PAD) * GRID_W + (rx + GRID_PAD) + 1
			local b <const> = blk_grid[ridx]
			if floor_rim_grid[ridx] ~= stamp and b ~= stamp then
				if had_prev and floor_rim_grid[ridx] ~= prev_stamp then
					floor_fn = mark_fade(floor_w0, floor_fidxs, floor_fn, ridx)
				end
				floor_rim_grid[ridx] = stamp
				if b ~= -stamp then
					if had_prev and rim_grid[ridx] ~= prev_stamp then
						rim_fn = mark_fade(rim_w0, rim_fidxs, rim_fn, ridx)
					end
					rim_grid[ridx] = stamp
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
							floor_fn = mark_fade(floor_w0, floor_fidxs, floor_fn, ngidx)
						end
						floor_rim_grid[ngidx] = stamp
						-- Release hard block on rendered 1-tile open-passage floor bridge so corridor ends fade smoothly into mist.
						cell_fl[(ny + FOG_PAD) * FOG_CW + FOG_PAD + nx + 1] = F_FOG_BLK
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
	self.rim_chunk_n = rim_cn
	-- Single native C 21-tap Gaussian blur + 2D SAT (zero duplicate blur or staging copy).
	lit.fog_build(cell_fl, snap, prev_s)
	self._exp_ver = self._exp_ver + 1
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

-- Exact O(1) 4-read C SAT visibility queries (exact bilinear footprint [floor(2*(w-r)+17.5)..floor(2*(w+r)+17.5)+1]).
function Fog:box_visible(wx, wy, rx, ry)
	return lit.fog_box_vis(wx, wy, rx, ry)
end

function Fog:ground_flat_visible(wx, wy)
	return lit.fog_box_vis(wx, wy, TILE_HALF_PAD)
end

function Fog:ground_360_possible(wx, wy)
	return lit.fog_box_vis(wx, wy, GROUND_360_RAD)
end

function Fog:ground_dyn_visible(wx, wy, is_soil, has_cliff, up_x, up_y)
	if has_cliff then
		return lit.fog_prop_vis(wx, wy, TILE_HALF_PAD, -0.49, 0.0, up_x, up_y)
	end
	if is_soil then
		return lit.fog_box_vis(wx - 0.46 * up_x, wy - 0.46 * up_y, TILE_HALF_PAD)
	end
	return lit.fog_box_vis(wx, wy, TILE_HALF_PAD)
end

function Fog:prop_360_possible(wx, wy, rad, z_lo, z_hi)
	local mz <const> = math_max(math_abs(z_lo), math_abs(z_hi))
	return lit.fog_box_vis(wx, wy, rad + mz * MAX_UP_Z_360)
end

function Fog:prop_dyn_visible(wx, wy, rad, z_lo, z_hi, up_x, up_y)
	return lit.fog_prop_vis(wx, wy, rad, z_lo, z_hi, up_x, up_y)
end

function Fog:light_visible(wx, wy, rx, ry)
	local r <const> = math_max(rx * (1.0 / 50.2), (ry or rx * 0.65) * (1.0 / 25.1)) + 0.5
	return lit.fog_box_vis(wx, wy, r)
end

function Fog:chunk_possible(ch)
	local cx <const> = (ch.min_x + ch.max_x) * 0.5
	local cy <const> = (ch.min_y + ch.max_y) * 0.5
	local hx <const> = (ch.max_x - ch.min_x) * 0.5
	local hy <const> = (ch.max_y - ch.min_y) * 0.5
	local base_pad <const> = ch.has_canopy and 1.75 or ((#ch.props > 0) and 1.1 or TILE_HALF_PAD)
	local z_pad <const> = math_max(ch.max_z_top, 0.49) * MAX_UP_Z_360
	return lit.fog_box_vis(cx, cy, hx + base_pad + z_pad, hy + base_pad + z_pad)
end

function Fog:emit_chunks(batch, spr)
	local pkt <const> = lit.fog_notify(spr)
	if pkt then
		batch:add(pkt)
	end
end

local fog_mod <const> = {}

function fog_mod.new()
	local self <const> = setmetatable(table_create(0, 26), Fog)
	self._cell_fl = table_create(FOG_CELLS, 0)
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self._exp_grid = table_create(GRID_W * GRID_H, 0)
	self._blk_grid = table_create(GRID_W * GRID_H, 0)
	self._rim_grid = table_create(GRID_W * GRID_H, 0)
	self._floor_rim_grid = table_create(GRID_W * GRID_H, 0)
	self._exp_ver = 0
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
	self.vis_ver = -1
	self.fading = false
	return self
end

return fog_mod
