-- Deterministic 80x21 isometric auto-tiler for NetHack 5.0 structured world snapshots.
-- Produces static terrain, architecture, garden groves, boulders, and light placements
-- matching the locked v8.4 atlas without mutating NetHack state.
local ipairs <const> = ipairs
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_huge <const> = math.huge
local math_min <const> = math.min
local math_sqrt <const> = math.sqrt
local math_tointeger <const> = math.tointeger
local math_type <const> = math.type
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local string_format <const> = string.format
local string_lower <const> = string.lower
local string_sub <const> = string.sub
local table_create <const> = table.create
local table_sort <const> = table.sort
local tonumber <const> = tonumber
local tostring <const> = tostring

global <const> none

local W <const> = 800
local H <const> = 450
local CX <const> = 7.15
local CY <const> = 6.59
local HALF <const> = 35.5
local HALF_Y <const> = HALF * 0.5
local RISE <const> = HALF * math_sqrt(1.5)
local SOIL <const> = -0.46
local MAP_W <const> = 80
local MAP_H <const> = 21
local BORDER <const> = 4

local SIDES <const> = { { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 } }
local DOORS <const> = { doorway = true, broken_door = true, open_door = true, closed_door = true }
local FLOWERS <const> = { "flowers_pink", "flowers_white", "fern" }
local SPECIES <const> = { "pine", "pine", "pine_small", "ginkgo", "maple" }
local OFFSETS <const> = { { 0, 0 }, { -0.45, 0 }, { 0.45, 0 }, { 0, -0.45 }, { 0, 0.45 } }
local SCATTER <const> = { { -0.32, 0.25 }, { 0.27, 0.28 }, { 0.28, -0.29 }, { -0.24, -0.285 } }
local ROCKS <const> = { "jade", "box", "garden_rock", "box", "garden_rock_m", "jade" }
local HERBS <const> = {
	"grass", "grass_small", "grass", "fern", "herb", "fern", "grass_small", "gravel", "herb",
	"fern", "grass", "grass", "herb", "flowers_lily", "flowers_red", "flowers_pink", "flowers_white",
}
local AXES <const> = { "EW", "NS" }
local SIGNS <const> = { -1, 1 }
local CORNERS_SIGN <const> = { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }

-- Map nhrt_terrain enum (0..21) to atlas terrain_map keys.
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

local WFLAG_TRAP <const> = 2

local M <const> = {}

local function project(x, y, z)
	return W * 0.5 + HALF * (x - CX - y + CY), H * 0.5 + HALF_Y * (x - CX + y - CY) - RISE * (z or 0)
end

local function unproject(u, v)
	local a <const> = (u - W * 0.5) / (HALF * 2)
	local b <const> = (v - H * 0.5) / HALF
	return CX + b + a, CY + b - a
end

M.project = project
M.unproject = unproject
M.RISE = RISE
M.HALF = HALF
M.SOIL = SOIL

local blake
do
	local IV <const> = {
		0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
		0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
	}
	local SIGMA <const> = {
		{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
		{ 14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3 },
		{ 11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4 },
		{ 7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8 },
		{ 9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13 },
		{ 2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9 },
		{ 12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11 },
		{ 13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10 },
		{ 6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5 },
		{ 10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0 },
	}
	local MASK <const> = 0xffffffff
	local v <const> = table_create(16, 0)
	local mbuf <const> = table_create(16, 0)
	local hbuf <const> = table_create(8, 0)

	local function rot(x, n)
		return ((x >> n) | (x << (32 - n))) & MASK
	end

	local function g(a, b, c, d, x, y)
		v[a] = (v[a] + v[b] + mbuf[x]) & MASK
		v[d] = rot(v[d] ~ v[a], 16)
		v[c] = (v[c] + v[d]) & MASK
		v[b] = rot(v[b] ~ v[c], 12)
		v[a] = (v[a] + v[b] + mbuf[y]) & MASK
		v[d] = rot(v[d] ~ v[a], 8)
		v[c] = (v[c] + v[d]) & MASK
		v[b] = rot(v[b] ~ v[c], 7)
	end

	local function compress(s, at, t, last)
		for i = 0, 15 do
			local p <const> = at + i * 4
			local a, b, c, d = string_byte(s, p, p + 3)
			mbuf[i] = (a or 0) | ((b or 0) << 8) | ((c or 0) << 16) | ((d or 0) << 24)
		end
		for i = 0, 7 do
			v[i] = hbuf[i]
			v[i + 8] = IV[i + 1]
		end
		v[12] = v[12] ~ (t & MASK)
		v[13] = v[13] ~ (t >> 32)
		if last then
			v[14] = v[14] ~ MASK
		end
		for r = 1, 10 do
			local q <const> = SIGMA[r]
			g(0, 4, 8, 12, q[1], q[2])
			g(1, 5, 9, 13, q[3], q[4])
			g(2, 6, 10, 14, q[5], q[6])
			g(3, 7, 11, 15, q[7], q[8])
			g(0, 5, 10, 15, q[9], q[10])
			g(1, 6, 11, 12, q[11], q[12])
			g(2, 7, 8, 13, q[13], q[14])
			g(3, 4, 9, 14, q[15], q[16])
		end
		for i = 0, 7 do
			hbuf[i] = hbuf[i] ~ v[i] ~ v[i + 8]
		end
	end

	function blake(s)
		for i = 0, 7 do
			hbuf[i] = IV[i + 1]
		end
		hbuf[0] = hbuf[0] ~ 0x01010004
		local n <const> = #s
		local at = 1
		while n - at + 1 > 64 do
			compress(s, at, at + 63, false)
			at = at + 64
		end
		compress(s, at, n, true)
		return hbuf[0]
	end
end

local function repr(v)
	if math_type(v) == "integer" then
		return tostring(v)
	end
	if v == math_floor(v) then
		return string_format("%.1f", v)
	end
	for p = 1, 17 do
		local s <const> = string_format("%." .. p .. "g", v)
		if tonumber(s) == v then
			return s
		end
	end
	return tostring(v)
end

local function roll(seed, x, y, stream)
	return blake(repr(seed) .. "/" .. repr(x) .. "/" .. repr(y) .. "/" .. stream)
end

M.roll = roll

local random
do
	local N <const> = 624
	local MASK <const> = 0xffffffff
	local R <const> = {}
	R.__index = R

	function random(seed)
		local mt <const> = table_create(N, 1)
		mt[0] = 19650218
		for i = 1, N - 1 do
			local p <const> = mt[i - 1]
			mt[i] = (1812433253 * (p ~ (p >> 30)) + i) & MASK
		end
		local i = 1
		for _ = 1, N do
			local p <const> = mt[i - 1]
			mt[i] = ((mt[i] ~ ((p ~ (p >> 30)) * 1664525)) + seed) & MASK
			i = i + 1
			if i >= N then
				mt[0] = mt[N - 1]
				i = 1
			end
		end
		for _ = 1, N - 1 do
			local p <const> = mt[i - 1]
			mt[i] = ((mt[i] ~ ((p ~ (p >> 30)) * 1566083941)) - i) & MASK
			i = i + 1
			if i >= N then
				mt[0] = mt[N - 1]
				i = 1
			end
		end
		mt[0] = 0x80000000
		local obj <const> = table_create(0, 2)
		obj.mt = mt
		obj.i = N
		return setmetatable(obj, R)
	end

	function R:u32()
		local mt <const> = self.mt
		if self.i >= N then
			for k = 0, N - 1 do
				local y <const> = (mt[k] & 0x80000000) | (mt[(k + 1) % N] & 0x7fffffff)
				local x = mt[(k + 397) % N] ~ (y >> 1)
				if (y & 1) ~= 0 then
					x = x ~ 0x9908b0df
				end
				mt[k] = x
			end
			self.i = 0
		end
		local y = mt[self.i]
		self.i = self.i + 1
		y = y ~ (y >> 11)
		y = y ~ ((y << 7) & 0x9d2c5680)
		y = y ~ ((y << 15) & 0xefc60000)
		y = y ~ (y >> 18)
		return y & MASK
	end

	function R:random()
		local a <const> = self:u32() >> 5
		local b <const> = self:u32() >> 6
		return (a * 67108864.0 + b) / 9007199254740992.0
	end

	function R:choice(t)
		local n <const> = #t
		local k = 0
		while (1 << k) <= n do
			k = k + 1
		end
		local r = self:u32() >> (32 - k)
		while r >= n do
			r = self:u32() >> (32 - k)
		end
		return t[r + 1]
	end

	function R:uniform(a, b)
		return a + (b - a) * self:random()
	end
end

local function round(x)
	local f = math_floor(x)
	local d <const> = x - f
	if d > 0.5 or (d == 0.5 and f % 2 == 1) then
		f = f + 1
	end
	return math_tointeger(f)
end

local function hypot(a, b)
	return math_sqrt(a * a + b * b)
end

local function key(x, y)
	return (y + 64) * 256 + x + 64
end

M.key = key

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

local function compare_rank_score(a, b)
	local sa <const>, sb <const> = a.score, b.score
	if sa ~= sb then
		return sa < sb
	end
	return a.rank < b.rank
end

local function compare_pair_score(a, b)
	if a.score1 ~= b.score1 then
		return a.score1 < b.score1
	end
	if a.score2 ~= b.score2 then
		return a.score2 < b.score2
	end
	return a.rank < b.rank
end

local L <const> = {}
L.__index = L

function L:finish(c)
	if not c or c.room == nil then
		return self.atlas.default_material
	end
	return self.atlas.room_materials[c.room % 3 + 1]
end

function L:infer_wall_orient(x, y)
	local n <const> = self:kind(x, y - 1)
	local s <const> = self:kind(x, y + 1)
	local e <const> = self:kind(x + 1, y)
	local w <const> = self:kind(x - 1, y)
	local hn <const> = (n == "wall" or DOORS[n])
	local hs <const> = (s == "wall" or DOORS[s])
	local he <const> = (e == "wall" or DOORS[e])
	local hw <const> = (w == "wall" or DOORS[w])
	if hn and he and hs and hw then return "NESW" end
	if hn and he and hw then return "NEW" end
	if hs and he and hw then return "SEW" end
	if hn and hs and hw then return "NSW" end
	if hn and hs and he then return "NSE" end
	if he and hs then return "ES" end
	if hw and hs then return "WS" end
	if he and hn then return "EN" end
	if hw and hn then return "WN" end
	if hn or hs then return "NS" end
	return "EW"
end

function L:choose(c, terrain)
	local k <const> = terrain or c.terrain
	local group <const> = self.atlas.terrain_map[k] or self.atlas.terrain_map.stone
	local opt
	if string_sub(k, 1, 5) == "room_" then
		opt = self:finish(c)
	else
		opt = c.orientation or "default"
	end
	local list = group[opt]
	if not list then
		if k == "wall" then
			local inf <const> = self:infer_wall_orient(c.lx, c.ly)
			c.orientation = inf
			list = group[inf] or group.EW
		elseif DOORS[k] then
			local vn <const> = self:kind(c.lx, c.ly - 1) == "wall" or self:kind(c.lx, c.ly + 1) == "wall"
			local inf <const> = vn and "NS" or "EW"
			c.orientation = inf
			list = group[inf] or group.EW
		else
			list = group.default or group.stone or group.EW
		end
	end
	return list[roll(self.seed, c.x, c.y, "variant") % #list + 1]
end

function L:noise(x, y, s, stream)
	local gx <const>, gy <const> = math_floor(x / s), math_floor(y / s)
	local fx = x / s - gx
	local fy = y / s - gy
	fx = fx * fx * (3 - 2 * fx)
	fy = fy * fy * (3 - 2 * fy)
	local lattice <const> = self.lattice
	local seed <const> = self.seed
	local function sample(ix, iy)
		local k <const> = stream .. "/" .. ix .. "/" .. iy
		local v = lattice[k]
		if not v then
			v = (roll(seed, ix, iy, stream) % 65536) / 65535
			lattice[k] = v
		end
		return v
	end
	local a0 <const> = sample(gx, gy)
	local a1 <const> = sample(gx + 1, gy)
	local b0 <const> = sample(gx, gy + 1)
	local b1 <const> = sample(gx + 1, gy + 1)
	local a <const> = a0 + (a1 - a0) * fx
	local b <const> = b0 + (b1 - b0) * fx
	return a + (b - a) * fy
end

function L:earth(x, y)
	local e <const> = 0.7 * self:noise(x, y, 3.3, "earth") + 0.3 * self:noise(x, y, 1.4, "loam")
	return e < 0.55 and 0 or e < 0.63 and 1 or 2
end

function L:ground(c)
	local x <const>, y <const> = c.x, c.y
	return "rock_ground_"
		.. self:earth(x - 0.5, y - 0.5)
		.. self:earth(x + 0.5, y - 0.5)
		.. self:earth(x - 0.5, y + 0.5)
		.. self:earth(x + 0.5, y + 0.5)
end

function L:cell(x, y)
	return self.cells[key(x, y)]
end

function L:kind(x, y)
	local c <const> = self.cells[key(x, y)]
	return c and c.terrain or "stone"
end

function L:put(uid, x, y, z)
	z = z or 0
	local m <const> = self.atlas.modules[uid]
	if not m then
		return
	end
	local phase = 0
	if m.wind then
		local jitter <const> = roll(self.seed, x, y, "wind") % 5 - 2
		phase = round(-project(x, y) * 36 / 312) + jitter
	end
	local items <const> = self.items
	items[#items + 1] = { uid, x, y, z, phase }
	local lamp <const> = m.light
	if lamp then
		local o <const> = lamp.offset
		self.lights[#self.lights + 1] = { light = lamp, uid = uid, x + o[1], y + o[2], z + o[3] }
	end
end

function L:rear(x, y, axis)
	local dx, dy = 1, 0
	if axis == "EW" then
		dx, dy = 0, 1
	end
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
	length = length * 0.5
	if length <= 2.51 and self:finish(self:cell(x, y)) ~= "timber" then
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

function L:lantern(x, y, z)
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

function L:decorate()
	local cabinets <const> = {}
	local order <const> = self.order
	for idx = 1, #order do
		local c <const> = order[idx]
		local x <const>, y <const> = c.lx, c.ly
		local kind <const> = c.terrain
		if kind ~= "stone" then
			local rng <const> = random(roll(self.seed, x, y, "room"))
			local timber <const> = self:finish(c) == "timber"
			local skip = false
			if kind == "wall" then
				local o <const> = c.orientation or "EW"
				local rear_ew <const> = common("EW", o) > 0 and self:rear(x, y, "EW")
				local rear_ns <const> = common("NS", o) > 0 and self:rear(x, y, "NS")
				if rear_ew and rear_ns and o == "ES" then
					self:put(timber and "corner_timber" or "corner_plaster", x, y)
					skip = true
				else
					for ai = 1, 2 do
						local axis <const> = AXES[ai]
						if common(axis, o) > 0 then
							local is_rear <const> = (axis == "EW") and rear_ew or rear_ns
							if is_rear then
								self:put("facade_" .. (timber and "timber" or "plaster") .. "_" .. string_lower(axis), x, y)
								local rkey <const> = c.room or -1
								if axis == "EW" and timber and o == axis and self:kind(x + 1, y) == "wall"
									and not cabinets[rkey] then
									self:put("apothecary", x + 0.48, y + 0.426)
									cabinets[rkey] = true
								end
							elseif timber and axis == o then
								self:put("rail_" .. string_lower(axis), x, y)
							end
						end
					end
					if not timber and (o == "EW" or o == "NS") and not self:rear(x, y, o) and rng:random() < 0.15 then
						self:lantern(x, y, 0.448)
					end
				end
			end
			if not skip then
				if string_sub(kind, 1, 4) == "room" then
					if c.trap then
						self:put("flagstone", x, y)
					end
					if rng:random() < 0.04 then
						self:put("litter", x, y)
					elseif not timber and (self:kind(x - 1, y) == "wall" or self:kind(x, y - 1) == "wall")
						and rng:random() < 0.36 then
						self:put(rng:choice(FLOWERS), x - 0.22, y - 0.23)
					end
				end
				if kind == "corridor" and rng:random() < 0.32 then
					self:put("litter", x + 0.32, y - 0.29, 0.018)
				end
			end
		end
	end
end

function L:grove()
	local order <const> = self.order
	local walk <const> = table_create(512, 0)
	local walk_n = 0
	for i = 1, #order do
		local c <const> = order[i]
		local k <const> = c.terrain
		if k ~= "stone" and k ~= "wall" then
			local u <const>, v <const> = project(c.lx, c.ly)
			walk_n = walk_n + 1
			walk[walk_n] = { u, v }
		end
	end

	local sites <const> = table_create(1024, 0)
	local banks <const> = table_create(256, 0)
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local u <const>, v <const> = project(x, y, SOIL)
			local near_site = false
			for j = 1, walk_n do
				local p <const> = walk[j]
				local dv <const> = v - p[2]
				if math_abs(u - p[1]) < 51 and dv > -14 and dv < 101 then
					near_site = true
					break
				end
			end
			if not near_site then
				sites[#sites + 1] = { x, y, u, v }
			end

			local bend = 0
			for si = 1, 4 do
				local d <const> = SIDES[si]
				if self:kind(x + d[1], y + d[2]) == "corridor" then
					bend = bend + 1
				end
			end
			if bend > 0 then
				local near_bank = false
				for j = 1, walk_n do
					local p <const> = walk[j]
					local dv <const> = v - p[2]
					if math_abs(u - p[1]) < 33 and dv > -1 and dv < 98 then
						near_bank = true
						break
					end
				end
				if not near_bank then
					local idx <const> = #banks + 1
					banks[idx] = {
						x, y, u, v,
						rank = idx,
						score1 = -bend,
						score2 = roll(self.seed, x, y, "reeds"),
					}
				end
			end
		end
	end

	local plants <const> = table_create(0, 256)
	local occ <const> = table_create(256, 0)
	local occ_n = 0
	local function reserve(s, name)
		plants[key(s[1], s[2])] = name
		occ_n = occ_n + 1
		occ[occ_n] = { s[3], s[4], name }
	end

	table_sort(banks, compare_pair_score)
	for i = 1, #banks do
		local s <const> = banks[i]
		local su <const>, sv <const> = s[3], s[4]
		local ok = true
		for j = 1, occ_n do
			local o <const> = occ[j]
			if hypot(su - o[1], sv - o[2]) <= (o[3] == "bamboo" and 221 or 93) then
				ok = false
				break
			end
		end
		if ok then
			reserve(s, "bamboo")
		end
	end

	local sn <const> = #sites
	local list <const> = table_create(sn, 0)
	for i = 1, sn do
		local s <const> = sites[i]
		s.rank = i
		s.score = roll(self.seed, s[1], s[2], "grove")
		list[i] = s
	end
	table_sort(list, compare_rank_score)

	for i = 1, sn do
		local s <const> = list[i]
		local x <const>, y <const>, u <const>, v <const> = s[1], s[2], s[3], s[4]
		local ok = true
		for j = 1, occ_n do
			local o <const> = occ[j]
			if math_abs(o[1] - u) < (o[3] == "bamboo" and 76 or 108) and math_abs(o[2] - v) < 111 then
				ok = false
				break
			end
		end
		if ok then
			local rng <const> = random(roll(self.seed, x, y, "species"))
			if rng:random() <= 0.38 then
				local name = rng:choice(SPECIES)
				if name == "maple" then
					for j = 1, occ_n do
						local o <const> = occ[j]
						if o[3] == "maple" and math_abs(o[1] - u) < 420 then
							name = "pine_small"
							break
						end
					end
				end
				if name == "pine" or name == "maple" or name == "pine_small" then
					for j = 1, walk_n do
						local p <const> = walk[j]
						local dv <const> = v - p[2]
						if math_abs(u - p[1]) < 77 and dv > 0 and dv < 143 then
							name = "ginkgo"
							break
						end
					end
				end
				local ginkgo_blocked = false
				if name == "ginkgo" then
					for j = 1, occ_n do
						local o <const> = occ[j]
						if o[3] == "ginkgo" and hypot(o[1] - u, o[2] - v) < 165 then
							ginkgo_blocked = true
							break
						end
					end
				end
				if not ginkgo_blocked then
					reserve(s, name)
				end
			end
		end
	end

	for i = 1, sn do
		local s <const> = sites[i]
		s.rank = i
		s.score = roll(self.seed, s[1], s[2], "canes")
		list[i] = s
	end
	table_sort(list, compare_rank_score)

	for i = 1, sn do
		local s <const> = list[i]
		local su <const>, sv <const> = s[3], s[4]
		local ok = true
		for j = 1, occ_n do
			local o <const> = occ[j]
			if hypot(su - o[1], sv - o[2]) < (o[3] == "bamboo" and 240 or 82) then
				ok = false
				break
			end
		end
		if ok then
			reserve(s, "bamboo")
		end
	end

	return plants
end

function L:tree_site(x, y, tree)
	local mod <const> = self.atlas.modules[tree]
	if not mod then
		return nil, nil
	end
	local fp <const> = mod.footprint
	local hw <const>, hh <const> = fp[1] * 0.5 + 0.32, fp[2] * 0.5 + 0.32
	local near <const> = table_create(12, 0)
	local near_n = 0
	for i = -2, 2 do
		for j = -2, 2 do
			local k <const> = self:kind(x + i, y + j)
			if k == "wall" or DOORS[k] then
				near_n = near_n + 1
				near[near_n] = { i, j }
			end
		end
	end
	for oi = 1, #OFFSETS do
		local d <const> = OFFSETS[oi]
		local dx <const>, dy <const> = d[1], d[2]
		local ok = true
		for ni = 1, near_n do
			local p <const> = near[ni]
			if not (math_abs(dx - p[1]) >= hw or math_abs(dy - p[2]) >= hh) then
				ok = false
				break
			end
		end
		if ok then
			return x + dx, y + dy
		end
	end
	return nil, nil
end

function L:solid(x, y, r)
	for i = 1, 4 do
		local d <const> = CORNERS_SIGN[i]
		local c <const> = self:cell(math_floor(x + d[1] * r + 0.5), math_floor(y + d[2] * r + 0.5))
		if not c or c.terrain ~= "stone" then
			return false
		end
	end
	return true
end

function L:boulders(trees)
	local out <const> = table_create(256, 0)
	local grid <const> = table_create(0, 512)
	local function free(x, y, r)
		local cx <const>, cy <const> = math_floor(x + 0.5), math_floor(y + 0.5)
		for i = -1, 1 do
			for j = -1, 1 do
				local bucket <const> = grid[key(cx + i, cy + j)]
				if bucket then
					for bi = 1, #bucket do
						local o <const> = bucket[bi]
						if hypot(x - o[1], y - o[2]) < (r + o[3]) * o[4] then
							return false
						end
					end
				end
			end
		end
		return true
	end
	local function claim(x, y, r, k)
		local g <const> = key(math_floor(x + 0.5), math_floor(y + 0.5))
		local bucket = grid[g]
		if not bucket then
			bucket = table_create(4, 0)
			grid[g] = bucket
		end
		bucket[#bucket + 1] = { x, y, r, k }
	end
	local order <const> = self.order
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" and trees[key(c.lx, c.ly)] then
			claim(c.lx, c.ly, 0.45, 1)
		end
	end
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local rng <const> = random(roll(self.seed, c.x, c.y, "boulder"))
			local d <const> = 0.75 * self:noise(c.x, c.y, 2.6, "crag") + 0.25 * self:noise(c.x, c.y, 1.1, "scree")
			local n <const> = d > 0.66 and 3 or d > 0.52 and 2 or d > 0.36 and 1 or 0
			for _ = 1, n do
				local px <const>, py <const> = x + rng:uniform(-0.5, 0.5), y + rng:uniform(-0.5, 0.5)
				local k <const> = rng:random() + (d - 0.5) * 0.6
				local size <const> = k < 0.4 and "small" or k < 0.78 and "medium" or "large"
				local r <const> = size == "small" and 0.24 or 0.32
				if self:solid(px, py, r) and free(px, py, r) then
					claim(px, py, r, 0.8)
					out[#out + 1] = { "boulder_" .. size .. (rng:random() < 0.5 and "_m" or ""), px, py, r }
				end
			end
		end
	end
	return out, free
end

function L:garden()
	local trees <const> = self:grove()
	local rocks <const>, free <const> = self:boulders(trees)
	local order <const> = self.order
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local rng <const> = random(roll(self.seed, x, y, "garden"))
			local tree <const> = trees[key(x, y)]
			local sx, sy
			if tree then
				sx, sy = self:tree_site(x, y, tree)
			end
			if sx then
				self:put(tree, sx, sy, SOIL)
			elseif free(x, y, 0.2) then
				local wall = false
				for si = 1, 4 do
					local d <const> = SIDES[si]
					if self:kind(x + d[1], y + d[2]) == "wall" then
						wall = true
						break
					end
				end
				if wall and rng:random() < 0.14 then
					self:lantern(x, y, SOIL)
				elseif rng:random() < 0.6 then
					self:put(rng:choice(ROCKS), x + rng:uniform(-0.2, 0.2), y + rng:uniform(-0.2, 0.2), SOIL)
				end
			end
			for si = 1, #SCATTER do
				local d <const> = SCATTER[si]
				if rng:random() < 0.61 then
					local item <const> = rng:choice(HERBS)
					local px <const> = x + d[1] + rng:uniform(-0.2, 0.2)
					local py <const> = y + d[2] + rng:uniform(-0.2, 0.2)
					if free(px, py, 0.05) then
						self:put(item, px, py, SOIL)
					end
				end
			end
		end
	end
	for i = 1, #rocks do
		local b <const> = rocks[i]
		self:put(b[1], b[2], b[3])
	end
end

function L:lamps()
	local mounts <const> = {}
	local items <const> = self.items
	for i = 1, #items do
		local it <const> = items[i]
		if string_sub(it[1], 1, 7) == "facade_" then
			mounts[key(it[2], it[3])] = it[1]
		end
	end
	local rooms <const> = self.rooms
	for ri = 1, #rooms do
		local room <const> = rooms[ri]
		local sum = 0
		for i = 1, #room do
			sum = sum + room[i][1]
		end
		local mid <const> = sum / #room
		local best, bd
		for i = 1, #room do
			local p <const> = room[i]
			local m <const> = mounts[key(p[1], p[2] - 1)]
			if m and string_sub(m, -3) == "_ew" then
				local d <const> = math_abs(p[1] - mid)
				if bd == nil or d < bd then
					best, bd = { p[1], p[2] - 1 }, d
				end
			end
		end
		if best then
			local off <const> = has(mounts[key(best[1], best[2])], "timber") and -0.042 or -0.448
			self:put("paper_lamp_ew", best[1], best[2], off)
		else
			local west <const> = table_create(4, 0)
			for i = 1, #room do
				local p <const> = room[i]
				local m <const> = mounts[key(p[1] - 1, p[2])]
				if m and string_sub(m, -3) == "_ns" then
					west[#west + 1] = { p[1] - 1, p[2] }
				end
			end
			if #west > 0 then
				local p <const> = west[#west // 2 + 1]
				self:put("paper_lamp_ns", p[1], p[2])
			elseif room[1] then
				self:put("candle", room[1][1], room[1][2])
			end
		end
	end
end

function M.build(atlas, world)
	local total_cells <const> = (MAP_W + BORDER * 2) * (MAP_H + BORDER * 2)
	local self <const> = setmetatable({
		atlas = atlas,
		seed = world.seed or 1,
		whole = true,
		cells = table_create(0, total_cells),
		order = table_create(total_cells, 0),
		terrain = table_create(0, total_cells),
		items = table_create(total_cells * 3, 0),
		lights = table_create(64, 0),
		rooms = table_create(16, 0),
		lanterns = table_create(32, 0),
		lattice = table_create(0, 512),
	}, L)

	local cells_map <const> = self.cells
	local order <const> = self.order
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
			cells_map[key(x, y)] = c
			order_n = order_n + 1
			order[order_n] = c
		end
	end

	local room_buckets <const> = {}
	for i = 1, order_n do
		local c <const> = order[i]
		local x <const>, y <const> = c.lx, c.ly
		local uid <const> = c.terrain == "stone" and self:ground(c) or self:choose(c)
		self.terrain[key(x, y)] = uid
		local m <const> = atlas.modules[uid]
		if m then
			if m.underlay then
				self:put(self:choose(c, m.underlay), x, y)
			end
			self:put(uid, x, y)
			if m.attachment then
				self:put(m.attachment, x, y)
			end
		end
		if c.terrain == "room_lit" then
			local rk <const> = c.room or -1
			local room = room_buckets[rk]
			if not room then
				room = table_create(16, 0)
				room_buckets[rk] = room
				self.rooms[#self.rooms + 1] = room
			end
			room[#room + 1] = { x, y }
		end
	end

	self:garden()
	self:decorate()
	self:lamps()
	return self
end

return M
