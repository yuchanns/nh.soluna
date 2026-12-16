-- Deterministic 80x21 isometric auto-tiler and incremental door updater.
-- Uses 64-bit SplitMix64 integer mixing (core.rand) with zero string/MT allocations
-- and separates single-door state transitions from full-level scene construction.
local math_floor <const> = math.floor
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_sub <const> = string.sub
local table_create <const> = table.create

local rand <const> = require "core.rand"
local coords <const> = require "world.coords"
local flora <const> = require "world.flora"

global <const> none

local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local RISE <const> = coords.RISE
local SOIL <const> = coords.SOIL
local project <const> = coords.project
local cell_key <const> = coords.key
local rint <const> = coords.rint
local hash_xy <const> = rand.hash_xy
local rand_u32 <const> = rand.u32
local rand_float <const> = rand.next_float
local rand_choice <const> = rand.choice

local BORDER <const> = 4
local WFLAG_TRAP <const> = 2
-- Match C cell_sig (clibs/nhbridge/nh_runtime.c): terrain | orient<<8 | room<<16 | (wflags & TRAP)<<24.
-- Ignores dynamic occupancy/lighting bits (HERO/PET/MON/OBJ/LIT) so walking never defeats O(1) door updates.
local CELL_SIG_MASK <const> = 0x00ffffff | (WFLAG_TRAP << 24)

-- Integer PRNG stream IDs (zero string hashing/concatenation)
local S_VARIANT <const> = 1
local S_EARTH <const> = 2
local S_LOAM <const> = 3
local S_WIND <const> = 4

-- Per-draw shader flags matching clibs/lit/lit.glsl
local F_GATE <const> = 1
local F_TREE <const> = 2
local F_TILE <const> = 8
local F_LOW_PLANT <const> = 16
local F_FLOOR <const> = 32
local F_STAIR_GVEG <const> = 64
local F_CUSTOM <const> = 128

local DOORS <const> = { doorway = true, broken_door = true, open_door = true, closed_door = true }
local SIGNS <const> = { -1, 1 }

-- Precomputed 81 rock_ground_ABCD names (zero per-tile string concat)
local ROCK_GROUND <const> = table_create(81, 0)
do
	local d <const> = { "0", "1", "2" }
	for a = 0, 2 do
		for b = 0, 2 do
			for c = 0, 2 do
				for e = 0, 2 do
					ROCK_GROUND[((a * 3 + b) * 3 + c) * 3 + e + 1] = "rock_ground_" .. d[a + 1] .. d[b + 1] .. d[c + 1] .. d[e + 1]
				end
			end
		end
	end
end

local TERRAIN_NAME <const> = {
	[0]  = "stone",
	[1]  = "wall",
	[2]  = "room_lit",
	[3]  = "room_dark",
	[4]  = "corridor",
	[5]  = "doorway",
	[6]  = "open_door",
	[7]  = "closed_door",
	[8]  = "broken_door",
	[9]  = "stairs_up",
	[10] = "stairs_down",
	[11] = "fountain",
	[12] = "room_lit",    -- altar
	[13] = "fountain",    -- sink
	[14] = "room_lit",    -- throne
	[15] = "room_dark",   -- pool
	[16] = "room_dark",   -- lava
	[17] = "room_lit",    -- ice
	[18] = "room_dark",   -- grave
	[19] = "stone",       -- tree
	[20] = "wall",        -- ironbars
	[21] = "corridor",    -- drawbridge
}

local ORIENT_NAME <const> = {
	[1] = "NS", [2] = "EW", [3] = "ES", [4] = "WS",
	[5] = "EN", [6] = "WN", [7] = "NESW", [8] = "NEW",
	[9] = "SEW", [10] = "NSW", [11] = "NSE",
}

local TREES <const> = {
	maple = true, pine = true, pine_small = true, ginkgo = true,
}

local LOW_PLANTS <const> = {
	box = true, jade = true, bamboo = true,
	grass = true, grass_small = true, fern = true, herb = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
}

local GROUND_VEG <const> = {
	grass = true, grass_small = true, fern = true, herb = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
}

local CUSTOM_4STEP <const> = {
	maple = true, pine = true, pine_small = true, ginkgo = true, bamboo = true,
	box = true, jade = true, fern = true, herb = true, grass = true, grass_small = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
	boulder_large = true, boulder_large_m = true,
	boulder_medium = true, boulder_medium_m = true,
	boulder_small = true, boulder_small_m = true,
	garden_rock = true, garden_rock_m = true,
}

local POOL_COL_LAMP_IN <const> = { 1.0, 0.58, 0.18 }
local POOL_COL_LAMP_OUT <const> = { 1.0, 0.68, 0.26 }
local POOL_COL_CANDLE_IN <const> = { 1.0, 0.54, 0.16 }
local POOL_COL_CANDLE_OUT <const> = { 1.0, 0.64, 0.24 }
local POOL_COL_SLAMP_IN <const> = { 1.0, 0.62, 0.22 }
local POOL_COL_SLAMP_OUT <const> = { 1.0, 0.70, 0.30 }
local POOL_COL_WIN <const> = { 1.0, 0.72, 0.30 }
local POOL_COL_FOUNTAIN <const> = { 0.18, 0.72, 1.0 }

local U0 <const> = 400 - (7.15 * 35.5 + 6.59 * -35.5)
local V0 <const> = 225 - (7.15 * 17.75 + 6.59 * 17.75)

local function is_door_enum(t)
	return t >= 5 and t <= 8
end

local function is_floor_uid(uid)
	return string_sub(uid, 1, 6) == "floor_"
		or string_sub(uid, 1, 9) == "corridor_"
		or string_sub(uid, 1, 11) == "rock_ground"
		or uid == "flagstone"
		or uid == "gravel"
		or uid == "litter"
end

local function item_flags(uid, m)
	local flags = F_TILE
	local t <const> = m.terrain or ""
	if string_sub(t, -4) == "door" or t == "doorway" then
		flags = flags | F_GATE
	end
	if TREES[uid] then flags = flags | F_TREE end
	if LOW_PLANTS[uid] then flags = flags | F_LOW_PLANT end
	if is_floor_uid(uid) then flags = flags | F_FLOOR end
	if GROUND_VEG[uid] or string_sub(uid, 1, 7) == "stairs_" then flags = flags | F_STAIR_GVEG end
	if CUSTOM_4STEP[uid] then flags = flags | F_CUSTOM end
	return flags
end

local function hypot(a, b)
	return math_sqrt(a * a + b * b)
end

local function has(s, ch)
	return string_find(s, ch, 1, true) ~= nil
end

local function common(a, b)
	local n = 0
	for i = 1, #a do
		if has(b, string_sub(a, i, i)) then
			n = n + 1
		end
	end
	return n
end

local function choose_module(atlas, seed, cells, c, terrain)
	local k <const> = terrain or c.terrain
	local group <const> = atlas.terrain_map[k] or atlas.terrain_map.stone
	local opt
	if string_sub(k, 1, 5) == "room_" then
		if c.room == nil then
			opt = atlas.default_material
		else
			opt = atlas.room_materials[c.room % 3 + 1]
		end
	else
		opt = c.orientation or "default"
	end
	local list = group[opt]
	if not list then
		if k == "wall" then
			local function knd(x, y)
				local nc <const> = cells[cell_key(x, y)]
				return nc and nc.terrain or "stone"
			end
			local n <const>, s <const> = knd(c.lx, c.ly - 1), knd(c.lx, c.ly + 1)
			local e <const>, w <const> = knd(c.lx + 1, c.ly), knd(c.lx - 1, c.ly)
			local hn <const> = (n == "wall" or DOORS[n])
			local hs <const> = (s == "wall" or DOORS[s])
			local he <const> = (e == "wall" or DOORS[e])
			local hw <const> = (w == "wall" or DOORS[w])
			local inf
			if hn and he and hs and hw then inf = "NESW"
			elseif hn and he and hw then inf = "NEW"
			elseif hs and he and hw then inf = "SEW"
			elseif hn and hs and hw then inf = "NSW"
			elseif hn and hs and he then inf = "NSE"
			elseif he and hs then inf = "ES"
			elseif hw and hs then inf = "WS"
			elseif he and hn then inf = "EN"
			elseif hw and hn then inf = "WN"
			elseif hn or hs then inf = "NS"
			else inf = "EW" end
			c.orientation = inf
			list = group[inf] or group.EW
		elseif DOORS[k] then
			local nc <const> = cells[cell_key(c.lx, c.ly - 1)]
			local sc <const> = cells[cell_key(c.lx, c.ly + 1)]
			local vn <const> = (nc and nc.terrain == "wall") or (sc and sc.terrain == "wall")
			local inf <const> = vn and "NS" or "EW"
			c.orientation = inf
			list = group[inf] or group.EW
		else
			list = group.default or group.stone or group.EW
		end
	end
	return list[rand_u32(seed, c.x, c.y, S_VARIANT) % #list + 1]
end

local function make_gpu_item(atlas, uid, x, y, z, tick, pools)
	local m <const> = atlas.modules[uid]
	if not m then
		return nil
	end
	local s <const> = x + y
	local phase <const> = (s >= 0 and math_floor(s) or -math_floor(-s)) % 4
	local sample <const> = (phase ~= 0 and m.phases and m.phases[phase]) or m
	local a <const> = sample.anchor
	local su <const> = U0 + (x * 35.5 + y * -35.5)
	local sv <const> = V0 + (x * 17.75 + y * 17.75 + z * -RISE)
	local f <const> = atlas.frames[sample.frames[1]]
	local bx <const>, by <const> = rint(su - a[1]), rint(sv - a[2])
	local iw <const>, ih <const> = f[3], f[4]

	if pools then
		if uid == "paper_lamp_ew" then
			local eu <const>, ev <const>, ez <const> = su - 12, sv - 51, z + 1.38
			pools[#pools + 1] = { u = su - 8, v = sv - 18, rx = 58, ry = 38, inten = 0.84, col = POOL_COL_LAMP_IN, z = z + 0.5, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			pools[#pools + 1] = { u = su - 8, v = sv + 14, rx = 140, ry = 82, inten = 0.48, col = POOL_COL_LAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
		elseif uid == "paper_lamp_ns" then
			local eu <const>, ev <const>, ez <const> = su + 9, sv - 42, z + 1.13
			pools[#pools + 1] = { u = su + 6, v = sv - 16, rx = 58, ry = 38, inten = 0.84, col = POOL_COL_LAMP_IN, z = z + 0.5, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			pools[#pools + 1] = { u = su + 8, v = sv + 14, rx = 140, ry = 82, inten = 0.48, col = POOL_COL_LAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
		elseif uid == "candle" then
			local eu <const>, ev <const>, ez <const> = su - 1, sv - 14, z + 0.30
			pools[#pools + 1] = { u = su, v = sv - 8, rx = 46, ry = 30, inten = 0.90, col = POOL_COL_CANDLE_IN, z = z, eu = eu, ev = ev, ez = ez, kind = 2, tick = tick }
			pools[#pools + 1] = { u = su, v = sv + 2, rx = 124, ry = 72, inten = 0.54, col = POOL_COL_CANDLE_OUT, z = 0.0, eu = eu, ev = ev, ez = ez, kind = 2, tick = tick }
		elseif uid == "stone_lamp" then
			local eu <const>, ev <const>, ez <const> = su, sv - 27, z + 0.64
			pools[#pools + 1] = { u = su, v = sv - 16, rx = 48, ry = 32, inten = 0.80, col = POOL_COL_SLAMP_IN, z = z + 0.35, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			pools[#pools + 1] = { u = su, v = sv + 6, rx = 116, ry = 66, inten = 0.46, col = POOL_COL_SLAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
		elseif uid == "facade_timber_ew" then
			local eu <const>, ev <const>, ez <const> = su - 4, sv - 36, z + 0.82
			pools[#pools + 1] = { u = su - 18, v = sv + 14, rx = 92, ry = 56, inten = 0.38, col = POOL_COL_WIN, z = 0.10, eu = eu, ev = ev, ez = ez, kind = 3, tick = 0 }
		elseif uid == "facade_timber_ns" then
			local eu <const>, ev <const>, ez <const> = su + 2, sv - 36, z + 0.82
			pools[#pools + 1] = { u = su + 18, v = sv + 12, rx = 92, ry = 56, inten = 0.38, col = POOL_COL_WIN, z = 0.10, eu = eu, ev = ev, ez = ez, kind = 3, tick = 0 }
		elseif uid == "fountain" then
			local eu <const>, ev <const>, ez <const> = su, sv - 22, z + 0.58
			pools[#pools + 1] = { u = su, v = sv + 4, rx = 104, ry = 62, inten = 0.50, col = POOL_COL_FOUNTAIN, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = 0 }
		end
	end

	return {
		fids = sample.frames,
		z = z,
		tick = tick,
		flags = item_flags(uid, m),
		bx = bx,
		by = by,
		w = iw,
		h = ih,
	}
end

local Builder <const> = {}
Builder.__index = Builder

function Builder:cell(x, y)
	return self.cells[cell_key(x, y)]
end

function Builder:kind(x, y)
	local c <const> = self.cells[cell_key(x, y)]
	return c and c.terrain or "stone"
end

function Builder:finish(c)
	if not c or c.room == nil then
		return self.atlas.default_material
	end
	return self.atlas.room_materials[c.room % 3 + 1]
end

local function sample_lattice(lattice, seed, stream, base_s, ix, iy)
	local k <const> = base_s | ((iy + 1024) << 12) | (ix + 1024)
	local v = lattice[k]
	if not v then
		v = (rand_u32(seed, ix, iy, stream) & 0xffff) / 65535.0
		lattice[k] = v
	end
	return v
end

function Builder:noise(x, y, s, stream)
	local gx <const>, gy <const> = math_floor(x / s), math_floor(y / s)
	local fx = x / s - gx
	local fy = y / s - gy
	fx = fx * fx * (3 - 2 * fx)
	fy = fy * fy * (3 - 2 * fy)
	local lattice <const> = self.lattice
	local seed <const> = self.seed
	local base_s <const> = stream << 24
	local a0 <const> = sample_lattice(lattice, seed, stream, base_s, gx, gy)
	local a1 <const> = sample_lattice(lattice, seed, stream, base_s, gx + 1, gy)
	local b0 <const> = sample_lattice(lattice, seed, stream, base_s, gx, gy + 1)
	local b1 <const> = sample_lattice(lattice, seed, stream, base_s, gx + 1, gy + 1)
	local a <const> = a0 + (a1 - a0) * fx
	local b <const> = b0 + (b1 - b0) * fx
	return a + (b - a) * fy
end

function Builder:earth(x, y)
	local e <const> = 0.7 * self:noise(x, y, 3.3, S_EARTH) + 0.3 * self:noise(x, y, 1.4, S_LOAM)
	return e < 0.55 and 0 or (e < 0.63 and 1 or 2)
end

function Builder:ground(c)
	local x <const>, y <const> = c.x, c.y
	local a <const> = self:earth(x - 0.5, y - 0.5)
	local b <const> = self:earth(x + 0.5, y - 0.5)
	local d <const> = self:earth(x - 0.5, y + 0.5)
	local e <const> = self:earth(x + 0.5, y + 0.5)
	return ROCK_GROUND[((a * 3 + b) * 3 + d) * 3 + e + 1]
end

function Builder:put(uid, x, y, z, door_key)
	z = z or 0
	local m <const> = self.atlas.modules[uid]
	if not m then
		return
	end
	local tick = 0
	if m.wind then
		local jitter <const> = rand_u32(self.seed, x, y, S_WIND) % 5 - 2
		tick = rint(-project(x, y) * 36 / 312) + jitter
	end
	local item <const> = make_gpu_item(self.atlas, uid, x, y, z, tick, self.pools)
	if not item then
		return
	end
	local items <const> = self.items
	local idx <const> = #items + 1
	items[idx] = item
	if door_key then
		self.door_map[door_key] = idx
	end
	if item.bx < self.x0 then self.x0 = item.bx end
	if item.by < self.y0 then self.y0 = item.by end
	if item.bx + item.w > self.x1 then self.x1 = item.bx + item.w end
	if item.by + item.h > self.y1 then self.y1 = item.by + item.h end
end

function Builder:rear(x, y, axis)
	local dx, dy = 1, 0
	if axis == "EW" then dx, dy = 0, 1 end
	local pts <const> = { { x, y } }
	for i = 1, 2 do
		local sign <const> = SIGNS[i]
		local a, b = x, y
		local side
		if axis == "EW" then
			side = string_sub(axis, sign < 0 and 2 or 1, sign < 0 and 2 or 1)
		else
			side = string_sub(axis, sign > 0 and 2 or 1, sign > 0 and 2 or 1)
		end
		while true do
			local cur <const> = self:cell(a, b)
			if not cur or not has(cur.orientation or "", side) then
				break
			end
			a, b = a + sign * dy, b + sign * dx
			if self:kind(a, b) ~= "wall" then
				break
			end
			pts[#pts + 1] = { a, b }
		end
	end
	local length = 0
	for i = 1, #pts do
		local p <const> = pts[i]
		local pc <const> = self:cell(p[1], p[2])
		if pc and pc.orientation then
			length = length + common(axis, pc.orientation)
		end
	end
	if length * 0.5 <= 2.51 and self:finish(self:cell(x, y)) ~= "timber" then
		return false
	end
	for i = 1, #pts do
		local p <const> = pts[i]
		local k <const> = self:kind(p[1] + dx, p[2] + dy)
		if not (k == "stone" or k == "corridor" or k == "wall" or DOORS[k]) then
			return true
		end
	end
	return false
end

function Builder:lantern(x, y, z)
	local u <const>, v <const> = project(x, y, z)
	local lanterns <const> = self.lanterns
	for i = 1, #lanterns do
		local p <const> = lanterns[i]
		if hypot(u - p[1], v - p[2]) <= 105 then
			return
		end
	end
	self:put("stone_lamp", x, y, z)
	lanterns[#lanterns + 1] = { u, v }
end

local scene_mod <const> = {}

function scene_mod.build(atlas, world)
	local total_cells <const> = (MAP_W + BORDER * 2) * (MAP_H + BORDER * 2)
	local b <const> = setmetatable({
		atlas = atlas,
		seed = world.seed or 1,
		cells = table_create(0, total_cells),
		order = table_create(total_cells, 0),
		items = table_create(total_cells * 3, 0),
		pools = table_create(32, 0),
		door_map = table_create(0, 32),
		rooms = table_create(16, 0),
		lanterns = table_create(32, 0),
		mounts = table_create(0, 128),
		lattice = table_create(0, 512),
		x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9,
	}, Builder)

	local cells_map <const> = b.cells
	local order <const> = b.order
	local order_n = 0
	local packed_arr <const> = world.terrain

	for y = -BORDER, MAP_H - 1 + BORDER do
		local in_y <const> = (y >= 0 and y < MAP_H)
		for x = -BORDER, MAP_W - 1 + BORDER do
			local c
			if in_y and x >= 0 and x < MAP_W then
				local packed <const> = packed_arr[y * MAP_W + x + 1] or 0
				local t_enum <const> = packed & 0xff
				local o_enum <const> = (packed >> 8) & 0xff
				local r_raw <const> = ((packed >> 16) & 0xff) - 1
				local wflags <const> = (packed >> 24) & 0xff
				c = {
					x = x, y = y, lx = x, ly = y,
					terrain = TERRAIN_NAME[t_enum] or "stone",
					orientation = ORIENT_NAME[o_enum],
					room = r_raw >= 0 and r_raw or nil,
					trap = (wflags & WFLAG_TRAP) ~= 0,
				}
			else
				c = {
					x = x, y = y, lx = x, ly = y,
					terrain = "stone",
				}
			end
			cells_map[cell_key(x, y)] = c
			order_n = order_n + 1
			order[order_n] = c
		end
	end

	local room_buckets <const> = {}
	for i = 1, order_n do
		local c <const> = order[i]
		local x <const>, y <const> = c.lx, c.ly
		local uid <const> = c.terrain == "stone" and b:ground(c) or choose_module(atlas, b.seed, cells_map, c)
		local m <const> = atlas.modules[uid]
		if m then
			if m.underlay then
				b:put(choose_module(atlas, b.seed, cells_map, c, m.underlay), x, y)
			end
			local dkey <const> = DOORS[c.terrain] and cell_key(x, y) or nil
			b:put(uid, x, y, 0, dkey)
			if m.attachment then
				b:put(m.attachment, x, y)
			end
		end
		if c.terrain == "room_lit" or c.terrain == "room_dark" then
			local rk <const> = c.room or -1
			local room = room_buckets[rk]
			if not room then
				room = table_create(16, 0)
				room_buckets[rk] = room
				b.rooms[#b.rooms + 1] = room
			end
			room[#room + 1] = { x, y }
		end
	end

	flora.apply(b)

	return {
		seed = b.seed,
		cells = b.cells,
		items = b.items,
		pools = b.pools,
		door_map = b.door_map,
		x0 = b.x0, y0 = b.y0, x1 = b.x1, y1 = b.y1,
	}
end

-- Fast O(1)-per-door incremental update when ONLY door states changed on the current level.
-- Returns true if handled in-place without rebuilding the full level, false if full rebuild needed.
function scene_mod.try_update_doors(sc, atlas, world, prev_terrain)
	if not sc or not prev_terrain then
		return false
	end
	local cur <const> = world.terrain
	local changed <const> = table_create(4, 0)
	local cn = 0
	for idx = 1, MAP_W * MAP_H do
		local a <const> = (prev_terrain[idx] or 0) & CELL_SIG_MASK
		local b <const> = (cur[idx] or 0) & CELL_SIG_MASK
		if a ~= b then
			local ta_raw <const> = a & 0xff
			local tb_raw <const> = b & 0xff
			local ta <const> = (ta_raw == 3) and 2 or ta_raw
			local tb <const> = (tb_raw == 3) and 2 or tb_raw
			local meta_same <const> = ((a >> 8) == (b >> 8))
			if ta == tb and meta_same then
				-- room_lit (2) <-> room_dark (3) share identical floor geometry & room buckets; no rebuild needed
			else
				-- Only fast-path pure door-state transitions with unchanged trap/room metadata
				if not (is_door_enum(ta) and is_door_enum(tb)) then
					return false
				end
				if ((a >> 16) & 0xff) ~= ((b >> 16) & 0xff) then
					return false
				end
				if ((a >> 24) & WFLAG_TRAP) ~= ((b >> 24) & WFLAG_TRAP) then
					return false
				end
				local y <const> = (idx - 1) // MAP_W
				local x <const> = (idx - 1) % MAP_W
				local ck <const> = cell_key(x, y)
				if not sc.door_map[ck] then
					return false
				end
				cn = cn + 1
				changed[cn] = { x, y, ck, tb, (b >> 8) & 0xff }
			end
		end
	end

	if cn == 0 then
		return true
	end

	local cells <const> = sc.cells
	local items <const> = sc.items
	local door_map <const> = sc.door_map
	for i = 1, cn do
		local ch <const> = changed[i]
		local x <const>, y <const>, ck <const>, tb <const>, ob <const> = ch[1], ch[2], ch[3], ch[4], ch[5]
		local c <const> = cells[ck]
		c.terrain = TERRAIN_NAME[tb] or "doorway"
		if ob ~= 0 then
			c.orientation = ORIENT_NAME[ob]
		end
		local uid <const> = choose_module(atlas, sc.seed, cells, c)
		local updated <const> = make_gpu_item(atlas, uid, x, y, 0, 0, nil)
		if not updated then
			return false
		end
		items[door_map[ck]] = updated
	end
	return true
end

return scene_mod
