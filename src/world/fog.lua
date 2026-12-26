-- World-space 3-state scenic Fog-of-War builder, exact Gaussian exp field for 4-tier deep-fog
-- culling (ground, regular props, big canopies, point lights), and 4x4 chunk visibility tracker.
-- Recomputes active world-space fog cells, blurred exp map, tiered cull grids, 2-step exterior rim
-- (r <= 4.0) + 1-tile open-passage floor bridge, per-cell reveal fade coverage, and chunk lists
-- ONLY when vis_ver changes (or fade finishes); pan, orbit, zoom, and TOD require zero rebuilds.
local math_ceil <const> = math.ceil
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

-- Blurred fog texture geometry & fixed-point Gaussian weights matching clibs/lit/lit.c (2 texels/tile).
local FOG_W <const> = 196
local FOG_H <const> = 76
local FOG_X0 <const> = 11
local FOG_Y0 <const> = 11
local FOG_PIX <const> = FOG_W * FOG_H
-- Threshold 8/255 (~0.0314): at fog_exp <= 0.0314, APPLY_SCENIC_FOG outputs 0.000/255 scene weight in Day
-- and <= 0.002/255 in Night (0/255 8-bit diff); keeps tall props near the mist rim from shifting z-sampled edge fade.
local DEEP_FOG_U8 <const> = 8
local FOG_WG0 <const>, FOG_WG1 <const>, FOG_WG2 <const>, FOG_WG3 <const>, FOG_WG4 <const>, FOG_WG5 <const> =
	7934, 7578, 6603, 5248, 3806, 2518
local FOG_WG6 <const>, FOG_WG7 <const>, FOG_WG8 <const>, FOG_WG9 <const>, FOG_WG10 <const> =
	1519, 836, 420, 192, 80
local FOG_WB0 <const>, FOG_WB1 <const>, FOG_WB2 <const>, FOG_WB3 <const>, FOG_WB4 <const>, FOG_WB5 <const> =
	23768, 15723, 4552, 577, 32, 1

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

function Fog:_refresh_tier_grids(use_prev)
	local cur <const> = self._exp_cur
	local prev <const> = self._exp_prev
	local tile_exp <const> = self._tile_exp
	local prop_h <const> = self._prop_h
	local prop_exp <const> = self._prop_exp
	local can_h <const> = self._can_h
	local can_exp <const> = self._canopy_exp

	for gy = 0, GRID_H - 1 do
		local wy <const> = gy - GRID_PAD
		local fy0 <const> = FOG_Y0 + (wy + FOG_PAD) * 2
		local y_lo <const> = fy0 >= 0 and fy0 or 0
		local y_hi <const> = (fy0 + 1) < FOG_H and (fy0 + 1) or (FOG_H - 1)
		local grow <const> = gy * GRID_W + 1
		if y_lo > y_hi then
			for gx = 0, GRID_W - 1 do
				tile_exp[grow + gx] = 0
			end
		else
			for gx = 0, GRID_W - 1 do
				local wx <const> = gx - GRID_PAD
				local fx0 <const> = FOG_X0 + (wx + FOG_PAD) * 2
				local x_lo <const> = fx0 >= 0 and fx0 or 0
				local x_hi <const> = (fx0 + 1) < FOG_W and (fx0 + 1) or (FOG_W - 1)
				local mv = 0
				if x_lo <= x_hi then
					for fy = y_lo, y_hi do
						local frow <const> = fy * FOG_W + 1
						for fx = x_lo, x_hi do
							local idx <const> = frow + fx
							local v = cur[idx]
							if use_prev then
								local pv <const> = prev[idx]
								if pv > v then v = pv end
							end
							if v > mv then mv = v end
						end
					end
				end
				tile_exp[grow + gx] = mv
			end
		end
	end

	-- Separable 3x3 (props/cliffs) and 5x5 (big canopies) max filters over tile_exp.
	for gy = 0, GRID_H - 1 do
		local row <const> = gy * GRID_W + 1
		for gx = 0, GRID_W - 1 do
			local m1 = tile_exp[row + gx]
			if gx > 0 then
				local v <const> = tile_exp[row + gx - 1]
				if v > m1 then m1 = v end
			end
			if gx + 1 < GRID_W then
				local v <const> = tile_exp[row + gx + 1]
				if v > m1 then m1 = v end
			end
			prop_h[row + gx] = m1
			local m2 = m1
			if gx > 1 then
				local v <const> = tile_exp[row + gx - 2]
				if v > m2 then m2 = v end
			end
			if gx + 2 < GRID_W then
				local v <const> = tile_exp[row + gx + 2]
				if v > m2 then m2 = v end
			end
			can_h[row + gx] = m2
		end
	end

	for gy = 0, GRID_H - 1 do
		local row <const> = gy * GRID_W + 1
		local r_m1 <const> = gy > 0 and ((gy - 1) * GRID_W + 1) or row
		local r_p1 <const> = (gy + 1 < GRID_H) and ((gy + 1) * GRID_W + 1) or row
		local r_m2 <const> = gy > 1 and ((gy - 2) * GRID_W + 1) or r_m1
		local r_p2 <const> = (gy + 2 < GRID_H) and ((gy + 2) * GRID_W + 1) or r_p1
		for gx = 0, GRID_W - 1 do
			local p = prop_h[row + gx]
			local pa <const> = prop_h[r_m1 + gx]
			if pa > p then p = pa end
			local pb <const> = prop_h[r_p1 + gx]
			if pb > p then p = pb end
			prop_exp[row + gx] = p

			local c = can_h[row + gx]
			local c1 <const> = can_h[r_m1 + gx]
			if c1 > c then c = c1 end
			local c2 <const> = can_h[r_p1 + gx]
			if c2 > c then c = c2 end
			local c3 <const> = can_h[r_m2 + gx]
			if c3 > c then c = c3 end
			local c4 <const> = can_h[r_p2 + gx]
			if c4 > c then c = c4 end
			can_exp[row + gx] = c
		end
	end

	self._exp_ver = self._exp_ver + 1
end

function Fog:_build_exp_map(snap, prev_s)
	local cell_fl <const> = self._cell_fl
	local cur <const> = self._exp_cur
	local prev <const> = self._exp_prev

	if not snap then
		if not prev_s or prev_s >= 1.0 then
			for i = 1, FOG_PIX do
				prev[i] = cur[i]
			end
		else
			for i = 1, FOG_PIX do
				local pv <const> = prev[i]
				prev[i] = math_floor(pv + (cur[i] - pv) * prev_s + 0.5)
			end
		end
	end

	local min_cx, max_cx = FOG_CW, -1
	local min_cy, max_cy = FOG_CH, -1
	for cy = 0, FOG_CH - 1 do
		local row <const> = cy * FOG_CW + 1
		for cx = 0, FOG_CW - 1 do
			if cell_fl[row + cx] ~= 0 then
				if cx < min_cx then min_cx = cx end
				if cx > max_cx then max_cx = cx end
				if cy < min_cy then min_cy = cy end
				if cy > max_cy then max_cy = cy end
			end
		end
	end

	if max_cx < min_cx then
		for i = 1, FOG_PIX do
			cur[i] = 0
			if snap then prev[i] = 0 end
		end
		self:_refresh_tier_grids(not snap)
		return
	end

	local fx0 <const> = math_max(0, FOG_X0 + min_cx * 2 - 10)
	local fx1 <const> = math_min(FOG_W - 1, FOG_X0 + max_cx * 2 + 1 + 10)
	local fy0 <const> = math_max(0, FOG_Y0 + min_cy * 2 - 10)
	local fy1 <const> = math_min(FOG_H - 1, FOG_Y0 + max_cy * 2 + 1 + 10)

	local rg <const> = self._blur_rg
	local rb <const> = self._blur_rb
	local hg_rows <const> = self._blur_hg
	local hb_rows <const> = self._blur_hb

	for cy = min_cy, max_cy do
		local raw_row <const> = cy * FOG_CW + 1
		for cx = min_cx, max_cx do
			local fl <const> = cell_fl[raw_row + cx]
			local p <const> = 11 + FOG_X0 + cx * 2
			local vg <const> = (fl >> 1) & 1
			local vb <const> = (fl >> 2) & 1
			rg[p] = vg
			rg[p + 1] = vg
			rb[p] = vb
			rb[p + 1] = vb
		end
		local hg <const> = hg_rows[cy + 1]
		local hb <const> = hb_rows[cy + 1]
		for x = fx0, fx1 do
			local p <const> = x + 11
			local sg <const> = rg[p] * FOG_WG0
				+ (rg[p - 1] + rg[p + 1]) * FOG_WG1
				+ (rg[p - 2] + rg[p + 2]) * FOG_WG2
				+ (rg[p - 3] + rg[p + 3]) * FOG_WG3
				+ (rg[p - 4] + rg[p + 4]) * FOG_WG4
				+ (rg[p - 5] + rg[p + 5]) * FOG_WG5
				+ (rg[p - 6] + rg[p + 6]) * FOG_WG6
				+ (rg[p - 7] + rg[p + 7]) * FOG_WG7
				+ (rg[p - 8] + rg[p + 8]) * FOG_WG8
				+ (rg[p - 9] + rg[p + 9]) * FOG_WG9
				+ (rg[p - 10] + rg[p + 10]) * FOG_WG10
			local sb <const> = rb[p] * FOG_WB0
				+ (rb[p - 1] + rb[p + 1]) * FOG_WB1
				+ (rb[p - 2] + rb[p + 2]) * FOG_WB2
				+ (rb[p - 3] + rb[p + 3]) * FOG_WB3
				+ (rb[p - 4] + rb[p + 4]) * FOG_WB4
				+ (rb[p - 5] + rb[p + 5]) * FOG_WB5
			local g8 <const> = (sg * 255 + 32768) >> 16
			local b8 <const> = (sb * 255 + 32768) >> 16
			hg[x + 1] = g8 > 255 and 255 or g8
			hb[x + 1] = b8 > 255 and 255 or b8
		end
		for cx = min_cx, max_cx do
			local p <const> = 11 + FOG_X0 + cx * 2
			rg[p] = 0
			rg[p + 1] = 0
			rb[p] = 0
			rb[p + 1] = 0
		end
	end

	local zero_row <const> = self._blur_zero
	local row_g <const> = self._row_g
	local row_b <const> = self._row_b
	for y = 0, FOG_H - 1 do
		local cy <const> = (y >= FOG_Y0) and ((y - FOG_Y0) >> 1) or -1
		if cy >= min_cy and cy <= max_cy then
			row_g[y + 1] = hg_rows[cy + 1]
			row_b[y + 1] = hb_rows[cy + 1]
		else
			row_g[y + 1] = zero_row
			row_b[y + 1] = zero_row
		end
	end

	for y = 0, FOG_H - 1 do
		local dst_row <const> = y * FOG_W + 1
		if y < fy0 or y > fy1 then
			for x = 0, FOG_W - 1 do
				cur[dst_row + x] = 0
				if snap then prev[dst_row + x] = 0 end
			end
		else
			local g0 <const> = row_g[y + 1]
			local gm1 <const> = row_g[y > 0 and y or 1]
			local gp1 <const> = row_g[(y + 1 < FOG_H) and (y + 2) or FOG_H]
			local gm2 <const> = row_g[y > 1 and (y - 1) or 1]
			local gp2 <const> = row_g[(y + 2 < FOG_H) and (y + 3) or FOG_H]
			local gm3 <const> = row_g[y > 2 and (y - 2) or 1]
			local gp3 <const> = row_g[(y + 3 < FOG_H) and (y + 4) or FOG_H]
			local gm4 <const> = row_g[y > 3 and (y - 3) or 1]
			local gp4 <const> = row_g[(y + 4 < FOG_H) and (y + 5) or FOG_H]
			local gm5 <const> = row_g[y > 4 and (y - 4) or 1]
			local gp5 <const> = row_g[(y + 5 < FOG_H) and (y + 6) or FOG_H]
			local gm6 <const> = row_g[y > 5 and (y - 5) or 1]
			local gp6 <const> = row_g[(y + 6 < FOG_H) and (y + 7) or FOG_H]
			local gm7 <const> = row_g[y > 6 and (y - 6) or 1]
			local gp7 <const> = row_g[(y + 7 < FOG_H) and (y + 8) or FOG_H]
			local gm8 <const> = row_g[y > 7 and (y - 7) or 1]
			local gp8 <const> = row_g[(y + 8 < FOG_H) and (y + 9) or FOG_H]
			local gm9 <const> = row_g[y > 8 and (y - 8) or 1]
			local gp9 <const> = row_g[(y + 9 < FOG_H) and (y + 10) or FOG_H]
			local gm10 <const> = row_g[y > 9 and (y - 9) or 1]
			local gp10 <const> = row_g[(y + 10 < FOG_H) and (y + 11) or FOG_H]

			local b0 <const> = row_b[y + 1]
			local bm1 <const> = row_b[y > 0 and y or 1]
			local bp1 <const> = row_b[(y + 1 < FOG_H) and (y + 2) or FOG_H]
			local bm2 <const> = row_b[y > 1 and (y - 1) or 1]
			local bp2 <const> = row_b[(y + 2 < FOG_H) and (y + 3) or FOG_H]
			local bm3 <const> = row_b[y > 2 and (y - 2) or 1]
			local bp3 <const> = row_b[(y + 3 < FOG_H) and (y + 4) or FOG_H]
			local bm4 <const> = row_b[y > 3 and (y - 3) or 1]
			local bp4 <const> = row_b[(y + 4 < FOG_H) and (y + 5) or FOG_H]
			local bm5 <const> = row_b[y > 4 and (y - 4) or 1]
			local bp5 <const> = row_b[(y + 5 < FOG_H) and (y + 6) or FOG_H]

			for x = 0, fx0 - 1 do
				cur[dst_row + x] = 0
				if snap then prev[dst_row + x] = 0 end
			end
			for x = fx0, fx1 do
				local xi <const> = x + 1
				local sg <const> = g0[xi] * FOG_WG0
					+ (gm1[xi] + gp1[xi]) * FOG_WG1
					+ (gm2[xi] + gp2[xi]) * FOG_WG2
					+ (gm3[xi] + gp3[xi]) * FOG_WG3
					+ (gm4[xi] + gp4[xi]) * FOG_WG4
					+ (gm5[xi] + gp5[xi]) * FOG_WG5
					+ (gm6[xi] + gp6[xi]) * FOG_WG6
					+ (gm7[xi] + gp7[xi]) * FOG_WG7
					+ (gm8[xi] + gp8[xi]) * FOG_WG8
					+ (gm9[xi] + gp9[xi]) * FOG_WG9
					+ (gm10[xi] + gp10[xi]) * FOG_WG10
				local sb <const> = b0[xi] * FOG_WB0
					+ (bm1[xi] + bp1[xi]) * FOG_WB1
					+ (bm2[xi] + bp2[xi]) * FOG_WB2
					+ (bm3[xi] + bp3[xi]) * FOG_WB3
					+ (bm4[xi] + bp4[xi]) * FOG_WB4
					+ (bm5[xi] + bp5[xi]) * FOG_WB5
				local g8 = (sg + 32768) >> 16
				local b8 = (sb + 32768) >> 16
				if b8 > 0 then
					if b8 > 255 then b8 = 255 end
					local keep_g <const> = 65536 - ((b8 * 58982) // 255)
					g8 = (g8 * keep_g + 32768) >> 16
				end
				if g8 > 255 then g8 = 255 end
				cur[dst_row + x] = g8
				if snap then prev[dst_row + x] = g8 end
			end
			for x = fx1 + 1, FOG_W - 1 do
				cur[dst_row + x] = 0
				if snap then prev[dst_row + x] = 0 end
			end
		end
	end

	self:_refresh_tier_grids(not snap)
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
	self:_refresh_tier_grids(false)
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

	-- Pass 2a: stamp explored cells + r <= 4.0 exterior scenic rim ONLY (never stamping unexplored playable blk_grid cells).
	-- Coordinates x in [-3..82], y in [-3..23] + RIM_OFFS in [-4..4] stay strictly inside [1..GRID_W-2] x [1..GRID_H-2].
	for i = 1, en do
		local x <const>, y <const> = exp_xs[i], exp_ys[i]
		for ri = 1, #RIM_OFFS do
			local ro <const> = RIM_OFFS[ri]
			local rx <const> = x + ro[1]
			local ry <const> = y + ro[2]
			local ridx <const> = (ry + GRID_PAD) * GRID_W + (rx + GRID_PAD) + 1
			if rim_grid[ridx] ~= stamp and blk_grid[ridx] ~= stamp then
				if had_prev then
					if rim_grid[ridx] ~= prev_stamp then
						rim_fn = mark_fade(rim_w0, rim_fidxs, rim_fn, ridx)
					end
					if floor_rim_grid[ridx] ~= prev_stamp then
						floor_fn = mark_fade(floor_w0, floor_fidxs, floor_fn, ridx)
					end
				end
				rim_grid[ridx] = stamp
				floor_rim_grid[ridx] = stamp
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
	self:_build_exp_map(snap, prev_s)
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

local function sample_grid_u8(grid, wx, wy)
	local gx <const> = math_floor(wx + 0.5) + GRID_PAD
	local gy <const> = math_floor(wy + 0.5) + GRID_PAD
	if gx < 0 or gx >= GRID_W or gy < 0 or gy >= GRID_H then
		return 0
	end
	return grid[gy * GRID_W + gx + 1]
end

-- Tier 1 (Ground): flat tile footprint (or 3x3 expanded for cliff sides reaching z = -0.46).
function Fog:ground_visible(wx, wy, has_cliff)
	local grid <const> = has_cliff and self._prop_exp or self._tile_exp
	return sample_grid_u8(grid, wx, wy) >= DEEP_FOG_U8
end

-- Tier 2 (Small props tier==0, Wide props tier==1) & Tier 3 (Big canopies tier==2):
-- Checks base footprint max-exp plus live camera-up projected mid/top over the 3D swept column.
function Fog:prop_visible(wx, wy, z_top, up_x, up_y, tier)
	local grid <const> = (tier == 2) and self._canopy_exp or (tier == 1 and self._prop_exp or self._tile_exp)
	if sample_grid_u8(grid, wx, wy) >= DEEP_FOG_U8 then
		return true
	end
	if z_top > 0.15 then
		if sample_grid_u8(grid, wx + z_top * up_x, wy + z_top * up_y) >= DEEP_FOG_U8 then
			return true
		end
		if z_top > 1.2 then
			local hz <const> = z_top * 0.5
			if sample_grid_u8(grid, wx + hz * up_x, wy + hz * up_y) >= DEEP_FOG_U8 then
				return true
			end
		end
	end
	return false
end

-- Tier 4 (Point lights): keeps a light iff its world center or elliptical pool boundary touches non-deep fog.
function Fog:light_visible(wx, wy, rx)
	local grid <const> = self._prop_exp
	if sample_grid_u8(grid, wx, wy) >= DEEP_FOG_U8 then
		return true
	end
	local r <const> = math_min(2.5, rx * (1.0 / 35.5) * 0.7)
	if r > 0.25 then
		if sample_grid_u8(grid, wx - r, wy) >= DEEP_FOG_U8
			or sample_grid_u8(grid, wx + r, wy) >= DEEP_FOG_U8
			or sample_grid_u8(grid, wx, wy - r) >= DEEP_FOG_U8
			or sample_grid_u8(grid, wx, wy + r) >= DEEP_FOG_U8 then
			return true
		end
	end
	return false
end

-- Conservative 360-degree chunk visibility check (used once per fog update to prune empty deep-fog chunks).
function Fog:chunk_possible(ch)
	local tile_exp <const> = self._tile_exp
	local base_pad <const> = ch.has_canopy and 2 or ((#ch.props > 0 or ch.has_cliff) and 1 or 0)
	local z_pad <const> = math_ceil(math_max(0.0, ch.max_z_top) * 1.74)
	local pad <const> = base_pad + z_pad
	local gx0 <const> = math_max(0, math_floor(ch.min_x) - pad + GRID_PAD)
	local gx1 <const> = math_min(GRID_W - 1, math_ceil(ch.max_x) + pad + GRID_PAD)
	local gy0 <const> = math_max(0, math_floor(ch.min_y) - pad + GRID_PAD)
	local gy1 <const> = math_min(GRID_H - 1, math_ceil(ch.max_y) + pad + GRID_PAD)
	for gy = gy0, gy1 do
		local row <const> = gy * GRID_W + 1
		for gx = gx0, gx1 do
			if tile_exp[row + gx] >= DEEP_FOG_U8 then
				return true
			end
		end
	end
	return false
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
	local self <const> = setmetatable(table_create(0, 40), Fog)
	self._cell_fl = table_create(FOG_CELLS, 0)
	self._vis_buf = table_create(MAP_W * MAP_H, 0)
	self._exp_grid = table_create(GRID_W * GRID_H, 0)
	self._blk_grid = table_create(GRID_W * GRID_H, 0)
	self._rim_grid = table_create(GRID_W * GRID_H, 0)
	self._floor_rim_grid = table_create(GRID_W * GRID_H, 0)
	local exp_cur <const> = table_create(FOG_PIX, 0)
	local exp_prev <const> = table_create(FOG_PIX, 0)
	for i = 1, FOG_PIX do
		exp_cur[i] = 0
		exp_prev[i] = 0
	end
	self._exp_cur = exp_cur
	self._exp_prev = exp_prev
	local gcells <const> = GRID_W * GRID_H
	local tile_exp <const> = table_create(gcells, 0)
	local prop_h <const> = table_create(gcells, 0)
	local prop_exp <const> = table_create(gcells, 0)
	local can_h <const> = table_create(gcells, 0)
	local can_exp <const> = table_create(gcells, 0)
	for i = 1, gcells do
		tile_exp[i] = 0
		prop_h[i] = 0
		prop_exp[i] = 0
		can_h[i] = 0
		can_exp[i] = 0
	end
	self._tile_exp = tile_exp
	self._prop_h = prop_h
	self._prop_exp = prop_exp
	self._can_h = can_h
	self._canopy_exp = can_exp
	local blur_rg <const> = table_create(FOG_W + 20, 0)
	local blur_rb <const> = table_create(FOG_W + 20, 0)
	for i = 1, FOG_W + 20 do
		blur_rg[i] = 0
		blur_rb[i] = 0
	end
	self._blur_rg = blur_rg
	self._blur_rb = blur_rb
	local blur_zero <const> = table_create(FOG_W, 0)
	for i = 1, FOG_W do
		blur_zero[i] = 0
	end
	self._blur_zero = blur_zero
	local blur_hg <const> = table_create(FOG_CH, 0)
	local blur_hb <const> = table_create(FOG_CH, 0)
	for cy = 1, FOG_CH do
		local rg_r <const> = table_create(FOG_W, 0)
		local rb_r <const> = table_create(FOG_W, 0)
		for x = 1, FOG_W do
			rg_r[x] = 0
			rb_r[x] = 0
		end
		blur_hg[cy] = rg_r
		blur_hb[cy] = rb_r
	end
	self._blur_hg = blur_hg
	self._blur_hb = blur_hb
	self._row_g = table_create(FOG_H, 0)
	self._row_b = table_create(FOG_H, 0)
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
