-- Deterministic 80x21 3D voxel-slice scene builder and incremental door updater.
-- Separates seamless top-down ground tiles + cliff edges from canonical deduplicated
-- 3D slice models (with rotation offsets) and world-space light pools.
local math_ceil <const> = math.ceil
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_sub <const> = string.sub
local table_create <const> = table.create
local table_sort <const> = table.sort

local rand <const> = require "core.rand"
local coords <const> = require "world.coords"
local flora <const> = require "world.flora"

global <const> none

local HALF_PI <const> = math_pi * 0.5
local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local RISE <const> = coords.RISE
local SOIL <const> = coords.SOIL
local project <const> = coords.project
local cell_key <const> = coords.key
local rand_u32 <const> = rand.u32

local BORDER <const> = 4
local CHUNK_SHIFT <const> = 2
local CHUNK_OX <const> = BORDER
local CHUNK_W <const> = ((MAP_W + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_H <const> = ((MAP_H + BORDER * 2 - 1) >> CHUNK_SHIFT) + 1
local CHUNK_N <const> = CHUNK_W * CHUNK_H
-- Match C cell_sig (clibs/nhbridge/nh_runtime.c): terrain | orient<<8 | room<<16.
local CELL_SIG_MASK <const> = 0x00ffffff

local S_VARIANT <const> = 1
local S_EARTH <const> = 2
local S_LOAM <const> = 3

local DOORS <const> = { doorway = true, broken_door = true, open_door = true, closed_door = true }
local SIGNS <const> = { -1, 1 }
local ROOM_MATERIALS <const> = { "timber", "stone", "earth" }
local DEFAULT_MATERIAL <const> = "stone"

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

-- Canonical model + rotation (radians in Y-down NetHack space) for deduplicated world assets.
local WALL_ORIENT <const> = {
	EW   = { "wall_straight", 0 },
	NS   = { "wall_straight", -HALF_PI },
	ES   = { "wall_corner", 0 },
	WS   = { "wall_corner", HALF_PI },
	WN   = { "wall_corner", math_pi },
	EN   = { "wall_corner", -HALF_PI },
	SEW  = { "wall_t", 0 },
	NSW  = { "wall_t", HALF_PI },
	NEW  = { "wall_t", math_pi },
	NSE  = { "wall_t", -HALF_PI },
	NESW = { "wall_cross", 0 },
}

local UID_ALIAS <const> = {
	facade_timber_ew  = { "facade_timber", 0 },
	facade_timber_ns  = { "facade_timber", -HALF_PI },
	facade_plaster_ew = { "facade_plaster", 0 },
	facade_plaster_ns = { "facade_plaster", -HALF_PI },
	rail_ew           = { "rail", 0 },
	rail_ns           = { "rail", -HALF_PI },
	paper_lamp_ew     = { "paper_lamp", 0 },
	paper_lamp_ns     = { "paper_lamp", -HALF_PI },
	boulder_large_m   = { "boulder_large", math_pi },
	boulder_medium_m  = { "boulder_medium", math_pi },
	boulder_small_m   = { "boulder_small", math_pi },
	garden_rock_m     = { "garden_rock", math_pi },
}

local POOL_COL_LAMP <const> = { 1.0, 0.64, 0.22 }
local POOL_COL_CANDLE <const> = { 1.0, 0.60, 0.20 }
local POOL_COL_SLAMP <const> = { 1.0, 0.66, 0.26 }
local POOL_COL_WIN <const> = { 1.0, 0.72, 0.30 }
local POOL_COL_FOUNTAIN <const> = { 0.18, 0.72, 1.0 }

local function is_door_enum(t)
	return t >= 5 and t <= 8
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

local function infer_wall_orient(cells, c)
	local o = c.orientation
	if o and WALL_ORIENT[o] then
		return o
	end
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
	if hn and he and hs and hw then o = "NESW"
	elseif hn and he and hw then o = "NEW"
	elseif hs and he and hw then o = "SEW"
	elseif hn and hs and hw then o = "NSW"
	elseif hn and hs and he then o = "NSE"
	elseif he and hs then o = "ES"
	elseif hw and hs then o = "WS"
	elseif he and hn then o = "EN"
	elseif hw and hn then o = "WN"
	elseif hn or hs then o = "NS"
	else o = "EW" end
	c.orientation = o
	return o
end

local function infer_door_orient(cells, c)
	local o = c.orientation
	if o == "NS" or o == "EW" then
		return o
	end
	local nc <const> = cells[cell_key(c.lx, c.ly - 1)]
	local sc <const> = cells[cell_key(c.lx, c.ly + 1)]
	local vn <const> = (nc and nc.terrain == "wall") or (sc and sc.terrain == "wall")
	o = vn and "NS" or "EW"
	c.orientation = o
	return o
end

local function room_floor_tid(ground_idx, seed, c)
	local mat <const> = c.room == nil and DEFAULT_MATERIAL or ROOM_MATERIALS[c.room % 3 + 1]
	if mat == "timber" then
		return ground_idx.floor_timber or 3
	elseif mat == "earth" then
		return ground_idx.floor_earth or 2
	end
	return (rand_u32(seed, c.x, c.y, S_VARIANT) & 1) == 0
		and (ground_idx.floor_stone_0 or 0)
		or (ground_idx.floor_stone_1 or 1)
end

local function corridor_tid(ground_idx, seed, c)
	local v <const> = rand_u32(seed, c.x, c.y, S_VARIANT) & 3
	return (ground_idx.corridor_0 or 4) + v
end

local function emit_pools(pools, win_ew, win_ns, uid, x, y, z)
	local tick <const> = (math_floor(x * 7 + y * 13) & 31)
	if uid == "paper_lamp_ew" then
		pools[#pools + 1] = { wx = x, wy = y + 0.34, wz = z + 1.38, ox = x, oy = y, radius = 3.0, inv_r2 = 1.0 / 9.0, inten = 0.50, inner = 1.65, col = POOL_COL_LAMP, kind = 1, tick = tick }
	elseif uid == "paper_lamp_ns" then
		pools[#pools + 1] = { wx = x + 0.34, wy = y, wz = z + 1.32, ox = x, oy = y, radius = 3.0, inv_r2 = 1.0 / 9.0, inten = 0.50, inner = 1.65, col = POOL_COL_LAMP, kind = 1, tick = tick }
	elseif uid == "candle" then
		pools[#pools + 1] = { wx = x, wy = y, wz = z + 0.30, ox = x, oy = y, radius = 2.6, inv_r2 = 1.0 / 6.76, inten = 0.54, inner = 1.60, col = POOL_COL_CANDLE, kind = 2, tick = tick }
	elseif uid == "stone_lamp" then
		pools[#pools + 1] = { wx = x, wy = y, wz = z + 0.64, ox = x, oy = y, radius = 2.5, inv_r2 = 1.0 / 6.25, inten = 0.48, inner = 1.60, col = POOL_COL_SLAMP, kind = 1, tick = tick }
	elseif uid == "facade_timber_ew" then
		win_ew[#win_ew + 1] = { x, y, z }
	elseif uid == "facade_timber_ns" then
		win_ns[#win_ns + 1] = { x, y, z }
	elseif uid == "fountain" then
		pools[#pools + 1] = { wx = x, wy = y, wz = z + 0.58, ox = x, oy = y, radius = 2.3, inv_r2 = 1.0 / 5.29, inten = 0.50, inner = 0.0, col = POOL_COL_FOUNTAIN, kind = 4, tick = 0 }
	end
end

local function compare_win_ew(a, b)
	if a[2] ~= b[2] then return a[2] < b[2] end
	if a[3] ~= b[3] then return a[3] < b[3] end
	return a[1] < b[1]
end

local function compare_win_ns(a, b)
	if a[1] ~= b[1] then return a[1] < b[1] end
	if a[3] ~= b[3] then return a[3] < b[3] end
	return a[2] < b[2]
end

-- Merge contiguous timber window facade runs into evenly spaced warm pools (<= 2.5 tiles/pool)
local function emit_window_runs(pools, list, is_ew)
	local n <const> = #list
	if n == 0 then
		return
	end
	table_sort(list, is_ew and compare_win_ew or compare_win_ns)
	local i = 1
	while i <= n do
		local a <const> = list[i]
		local j = i
		while j < n do
			local cur <const>, nxt <const> = list[j], list[j + 1]
			if is_ew then
				if nxt[2] == cur[2] and nxt[3] == cur[3] and nxt[1] == cur[1] + 1 then
					j = j + 1
				else
					break
				end
			else
				if nxt[1] == cur[1] and nxt[3] == cur[3] and nxt[2] == cur[2] + 1 then
					j = j + 1
				else
					break
				end
			end
		end
		local run_len <const> = j - i + 1
		local count <const> = math_ceil(run_len / 2.5)
		local span <const> = run_len / count
		local x0 <const>, y0 <const>, z0 <const> = a[1], a[2], a[3]
		local r <const> = run_len > 1 and 2.3 or 2.0
		local inten <const> = run_len > 1 and 0.44 or 0.38
		for k = 0, count - 1 do
			local off <const> = (k + 0.5) * span - 0.5
			if is_ew then
				local wx <const> = x0 + off
				pools[#pools + 1] = { wx = wx, wy = y0 + 0.30, wz = z0 + 0.82, ox = math_floor(wx + 0.5), oy = y0, radius = r, inv_r2 = 1.0 / (r * r), inten = inten, inner = 0.0, col = POOL_COL_WIN, kind = 3, tick = 0 }
			else
				local wy <const> = y0 + off
				pools[#pools + 1] = { wx = x0 + 0.30, wy = wy, wz = z0 + 0.82, ox = x0, oy = math_floor(wy + 0.5), radius = r, inv_r2 = 1.0 / (r * r), inten = inten, inner = 0.0, col = POOL_COL_WIN, kind = 3, tick = 0 }
			end
		end
		i = j + 1
	end
end

local function ensure_chunk(chunks, x, y)
	-- Match Fog:is_near_exp nearest-tile rounding so fractional prop offsets stay in the same chunk.
	local cx <const> = math_max(0, math_min(CHUNK_W - 1, (math_floor(x + 0.5) + CHUNK_OX) >> CHUNK_SHIFT))
	local cy <const> = math_max(0, math_min(CHUNK_H - 1, (math_floor(y + 0.5) + CHUNK_OX) >> CHUNK_SHIFT))
	local cid <const> = cy * CHUNK_W + cx + 1
	local ch = chunks[cid]
	if not ch then
		ch = {
			grounds = table_create(16, 0),
			props = table_create(16, 0),
			min_x = 1e9, max_x = -1e9,
			min_y = 1e9, max_y = -1e9,
			max_rx = 56, max_ry = 64,
			max_top = 4, max_bot = 26,
		}
		chunks[cid] = ch
	end
	return ch
end

local function expand_chunk_prop(ch, p)
	local m <const> = p.model
	local ptop <const> = math_max(0, p.z * RISE + m.top)
	local pbot <const> = math_max(0, -p.z * RISE + m.bot)
	if m.rx > ch.max_rx then ch.max_rx = m.rx end
	if m.ry > ch.max_ry then ch.max_ry = m.ry end
	if ptop > ch.max_top then ch.max_top = ptop end
	if pbot > ch.max_bot then ch.max_bot = pbot end
end

local function build_chunks(grounds, props)
	local chunks <const> = table_create(CHUNK_N, 0)
	for i = 1, #grounds do
		local g <const> = grounds[i]
		local ch <const> = ensure_chunk(chunks, g.x, g.y)
		ch.grounds[#ch.grounds + 1] = g
		if g.x < ch.min_x then ch.min_x = g.x end
		if g.x > ch.max_x then ch.max_x = g.x end
		if g.y < ch.min_y then ch.min_y = g.y end
		if g.y > ch.max_y then ch.max_y = g.y end
	end
	for i = 1, #props do
		local p <const> = props[i]
		local ch <const> = ensure_chunk(chunks, p.x, p.y)
		ch.props[#ch.props + 1] = p
		p.chunk = ch
		if p.x < ch.min_x then ch.min_x = p.x end
		if p.x > ch.max_x then ch.max_x = p.x end
		if p.y < ch.min_y then ch.min_y = p.y end
		if p.y > ch.max_y then ch.max_y = p.y end
		expand_chunk_prop(ch, p)
	end
	return chunks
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
		return DEFAULT_MATERIAL
	end
	return ROOM_MATERIALS[c.room % 3 + 1]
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

function Builder:soil_mask(x, y)
	local a <const> = self:earth(x - 0.5, y - 0.5)
	local b <const> = self:earth(x + 0.5, y - 0.5)
	local d <const> = self:earth(x - 0.5, y + 0.5)
	local e <const> = self:earth(x + 0.5, y + 0.5)
	return a | (b << 2) | (d << 4) | (e << 6)
end

function Builder:put_model(name, x, y, z, rot, door_key, pool_uid)
	local m <const> = self.models[name]
	if not m then
		return
	end
	z = z or 0
	rot = rot or 0
	if pool_uid then
		emit_pools(self.pools, self.win_ew, self.win_ns, pool_uid, x, y, z)
	end
	local props <const> = self.props
	local idx <const> = #props + 1
	props[idx] = {
		x = x,
		y = y,
		z = z,
		model = m,
		rot = rot,
		sx = 0,
		sy = 0,
	}
	if door_key then
		self.door_map[door_key] = idx
	end
end

function Builder:put(uid, x, y, z, door_key)
	local alias <const> = UID_ALIAS[uid]
	if alias then
		self:put_model(alias[1], x, y, z, alias[2], door_key, uid)
	else
		self:put_model(uid, x, y, z, 0, door_key, uid)
	end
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

function scene_mod.build(models, ground_idx, world)
	local total_cells <const> = (MAP_W + BORDER * 2) * (MAP_H + BORDER * 2)
	local b <const> = setmetatable({
		models = models,
		ground_idx = ground_idx,
		seed = world.seed or 1,
		cells = table_create(0, total_cells),
		order = table_create(total_cells, 0),
		grounds = table_create(total_cells, 0),
		props = table_create(total_cells * 2, 0),
		pools = table_create(32, 0),
		win_ew = table_create(16, 0),
		win_ns = table_create(16, 0),
		door_map = table_create(0, 32),
		rooms = table_create(16, 0),
		lanterns = table_create(32, 0),
		mounts = table_create(0, 128),
		lattice = table_create(0, 512),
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
				c = {
					x = x, y = y, lx = x, ly = y,
					terrain = TERRAIN_NAME[t_enum] or "stone",
					orientation = ORIENT_NAME[o_enum],
					room = r_raw >= 0 and r_raw or nil,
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

	local grounds <const> = b.grounds
	local gn = 0
	local room_buckets <const> = {}

	for i = 1, order_n do
		local c <const> = order[i]
		local x <const>, y <const> = c.lx, c.ly
		local t <const> = c.terrain
		local wpack <const> = (x & 63) | ((y & 63) << 6)

		if t == "stone" then
			gn = gn + 1
			grounds[gn] = {
				x = x, y = y,
				soil = true,
				tid = b:soil_mask(x, y),
				wpack = wpack,
				cliff_mask = 0,
				sx = 0, sy = 0,
			}
		else
			-- Cliff side mask: emit stone cliff strata on edges bordering lowered 'stone' tiles.
			local cm = 0
			if b:kind(x + 1, y) == "stone" then cm = cm | 1 end
			if b:kind(x - 1, y) == "stone" then cm = cm | 2 end
			if b:kind(x, y + 1) == "stone" then cm = cm | 4 end
			if b:kind(x, y - 1) == "stone" then cm = cm | 8 end

			if t == "stairs_down" then
				-- Keep recessed stairwell open: put lowered soil below stairs_down + cliff edges on rim
				gn = gn + 1
				grounds[gn] = {
					x = x, y = y,
					soil = true,
					tid = b:soil_mask(x, y),
					wpack = wpack,
					cliff_mask = cm,
					sx = 0, sy = 0,
				}
				b:put_model("stairs_down", x, y, 0, 0)
			else
				local tid
				if t == "corridor" then
					tid = corridor_tid(ground_idx, b.seed, c)
				elseif t == "room_lit" or t == "room_dark" or t == "stairs_up" or t == "fountain" then
					tid = room_floor_tid(ground_idx, b.seed, c)
				else
					tid = ground_idx.floor_stone_0 or 0
				end
				gn = gn + 1
				grounds[gn] = {
					x = x, y = y,
					soil = false,
					tid = tid,
					wpack = wpack,
					cliff_mask = cm,
					sx = 0, sy = 0,
				}

				if t == "wall" then
					local wo <const> = infer_wall_orient(cells_map, c)
					local spec <const> = WALL_ORIENT[wo] or WALL_ORIENT.EW
					b:put_model(spec[1], x, y, 0, spec[2])
				elseif DOORS[t] then
					local do_ <const> = infer_door_orient(cells_map, c)
					b:put_model(t, x, y, 0, do_ == "NS" and -HALF_PI or 0, cell_key(x, y))
				elseif t == "stairs_up" then
					b:put_model("stairs_up", x, y, 0, 0)
				elseif t == "fountain" then
					b:put_model("fountain", x, y, 0, 0, nil, "fountain")
				end
			end

			if t == "room_lit" or t == "room_dark" then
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
	end

	flora.apply(b)
	emit_window_runs(b.pools, b.win_ew, true)
	emit_window_runs(b.pools, b.win_ns, false)

	return {
		seed = b.seed,
		cells = b.cells,
		grounds = b.grounds,
		props = b.props,
		chunks = build_chunks(b.grounds, b.props),
		chunk_w = CHUNK_W,
		chunk_h = CHUNK_H,
		chunk_ox = CHUNK_OX,
		pools = b.pools,
		door_map = b.door_map,
	}
end

-- Fast O(1)-per-door incremental update when ONLY door states changed on the current level.
function scene_mod.try_update_doors(sc, models, world, prev_terrain)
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
				-- room_lit (2) <-> room_dark (3) share identical floor geometry
			else
				if not (is_door_enum(ta) and is_door_enum(tb)) then
					return false
				end
				if ((a >> 16) & 0xff) ~= ((b >> 16) & 0xff) then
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

	for i = 1, cn do
		local tname <const> = TERRAIN_NAME[changed[i][4]] or "doorway"
		if not models[tname] then
			return false
		end
	end

	local cells <const> = sc.cells
	local props <const> = sc.props
	local door_map <const> = sc.door_map
	for i = 1, cn do
		local ch <const> = changed[i]
		local ck <const>, tb <const>, ob <const> = ch[3], ch[4], ch[5]
		local c <const> = cells[ck]
		local tname <const> = TERRAIN_NAME[tb] or "doorway"
		c.terrain = tname
		if ob ~= 0 then
			c.orientation = ORIENT_NAME[ob]
		end
		local do_ <const> = infer_door_orient(cells, c)
		local prop <const> = props[door_map[ck]]
		prop.model = models[tname]
		prop.rot = do_ == "NS" and -HALF_PI or 0
		if prop.chunk then
			expand_chunk_prop(prop.chunk, prop)
		end
	end
	return true
end

return scene_mod
