-- Procedural level dressing passes: room facades/railings, bamboo/tree groves,
-- boulder scatter, garden flora, and room paper lamps.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local require <const> = require
local string_find <const> = string.find
local string_sub <const> = string.sub
local table_create <const> = table.create
local table_sort <const> = table.sort

local rand <const> = require "core.rand"
local coords <const> = require "world.coords"

global <const> none

local SOIL <const> = coords.SOIL
local project <const> = coords.project
local cell_key <const> = coords.key
local hash_xy <const> = rand.hash_xy
local rand_u32 <const> = rand.u32
local rand_float <const> = rand.next_float
local rand_uniform <const> = rand.uniform
local rand_choice <const> = rand.choice

local S_ROOM <const> = 5
local S_REEDS <const> = 6
local S_GROVE <const> = 7
local S_SPECIES <const> = 8
local S_CANES <const> = 9
local S_BOULDER <const> = 10
local S_CRAG <const> = 11
local S_SCREE <const> = 12
local S_GARDEN <const> = 13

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
local CORNERS_SIGN <const> = { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } }
local BOULDER_UID <const> = {
	"boulder_small", "boulder_small_m",
	"boulder_medium", "boulder_medium_m",
	"boulder_large", "boulder_large_m",
}

local function has(s, ch)
	return s ~= nil and string_find(s, ch, 1, true) ~= nil
end

local function common(a, b)
	if not a or not b then return 0 end
	local n = 0
	for i = 1, #a do
		if has(b, string_sub(a, i, i)) then
			n = n + 1
		end
	end
	return n
end

local function compare_rank_score(a, b)
	if a.score ~= b.score then return a.score < b.score end
	return a.rank < b.rank
end

local function compare_pair_score(a, b)
	if a.score1 ~= b.score1 then return a.score1 < b.score1 end
	if a.score2 ~= b.score2 then return a.score2 < b.score2 end
	return a.rank < b.rank
end

local function occ_key(gx, gy)
	return (gy + 64) * 256 + gx + 64
end

local function decorate(b)
	local cabinets <const> = {}
	local mounts <const> = b.mounts
	local order <const> = b.order
	local seed <const> = b.seed
	for idx = 1, #order do
		local c <const> = order[idx]
		local x <const>, y <const> = c.lx, c.ly
		local kind <const> = c.terrain
		if kind ~= "stone" then
			local rng = hash_xy(seed, x, y, S_ROOM)
			local timber <const> = b:finish(c) == "timber"
			local skip = false
			if kind == "wall" then
				local o <const> = c.orientation or "EW"
				local rear_ew <const> = common("EW", o) > 0 and b:rear(x, y, "EW")
				local rear_ns <const> = common("NS", o) > 0 and b:rear(x, y, "NS")
				if rear_ew and rear_ns and o == "ES" then
					b:put(timber and "corner_timber" or "corner_plaster", x, y)
					skip = true
				else
					for ai = 1, 2 do
						local axis <const> = AXES[ai]
						if common(axis, o) > 0 then
							local is_rear <const> = (axis == "EW") and rear_ew or rear_ns
							if is_rear then
								local fuid <const> = (axis == "EW")
									and (timber and "facade_timber_ew" or "facade_plaster_ew")
									or (timber and "facade_timber_ns" or "facade_plaster_ns")
								b:put(fuid, x, y)
								mounts[cell_key(x, y)] = fuid
								local rkey <const> = c.room or -1
								if axis == "EW" and timber and o == axis and b:kind(x + 1, y) == "wall"
									and not cabinets[rkey] then
									b:put("apothecary", x + 0.48, y + 0.426)
									cabinets[rkey] = true
								end
							elseif timber and axis == o then
								b:put(axis == "EW" and "rail_ew" or "rail_ns", x, y)
							end
						end
					end
					if not timber and (o == "EW" or o == "NS") and not b:rear(x, y, o) then
						local r
						rng, r = rand_float(rng)
						if r < 0.15 then
							b:lantern(x, y, 0.448)
						end
					end
				end
			end
			if not skip then
				if string_sub(kind, 1, 4) == "room" then
					local r
					rng, r = rand_float(rng)
					if r < 0.04 then
						b:put("litter", x, y)
					elseif not timber and (b:kind(x - 1, y) == "wall" or b:kind(x, y - 1) == "wall") then
						rng, r = rand_float(rng)
						if r < 0.36 then
							local flw
							rng, flw = rand_choice(rng, FLOWERS)
							b:put(flw, x - 0.22, y - 0.23)
						end
					end
				elseif kind == "corridor" then
					local r
					rng, r = rand_float(rng)
					if r < 0.32 then
						b:put("litter", x + 0.32, y - 0.29, 0.018)
					end
				end
			end
		end
	end
end

local function grove(b)
	local order <const> = b.order
	local seed <const> = b.seed
	local cells <const> = b.cells

	local function near_walk(x, y, u, v, du_lim, dv_lo, dv_hi)
		for wy = y - 5, y + 2 do
			local row_base <const> = (wy + 64) * 256 + 64
			for wx = x - 5, x + 2 do
				local wc <const> = cells[row_base + wx]
				if wc then
					local wk <const> = wc.terrain
					if wk ~= "stone" and wk ~= "wall" then
						local wu <const>, wv <const> = project(wx, wy)
						local du <const> = u - wu
						if du > -du_lim and du < du_lim then
							local dv <const> = v - wv
							if dv > dv_lo and dv < dv_hi then
								return true
							end
						end
					end
				end
			end
		end
		return false
	end

	local sites <const> = table_create(1024, 0)
	local banks <const> = table_create(256, 0)
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local u <const>, v <const> = project(x, y, SOIL)
			if not near_walk(x, y, u, v, 51, -14, 101) then
				sites[#sites + 1] = { x, y, u, v }
			end

			local bend = 0
			for si = 1, 4 do
				local d <const> = SIDES[si]
				if b:kind(x + d[1], y + d[2]) == "corridor" then
					bend = bend + 1
				end
			end
			if bend > 0 and not near_walk(x, y, u, v, 33, -1, 98) then
				local idx <const> = #banks + 1
				banks[idx] = {
					x, y, u, v,
					rank = idx,
					score1 = -bend,
					score2 = rand_u32(seed, x, y, S_REEDS),
				}
			end
		end
	end

	local plants <const> = table_create(0, 256)
	local occ_grid <const> = table_create(0, 128)
	local maples_u <const> = table_create(16, 0)
	local maples_n = 0
	local function reserve(s, name)
		local u <const>, v <const> = s[3], s[4]
		plants[cell_key(s[1], s[2])] = name
		local gk <const> = occ_key(math_floor(u / 128), math_floor(v / 128))
		local bucket = occ_grid[gk]
		if not bucket then
			bucket = table_create(4, 0)
			occ_grid[gk] = bucket
		end
		local bn <const> = #bucket
		bucket[bn + 1] = u
		bucket[bn + 2] = v
		bucket[bn + 3] = name
		if name == "maple" then
			maples_n = maples_n + 1
			maples_u[maples_n] = u
		end
	end

	table_sort(banks, compare_pair_score)
	for i = 1, #banks do
		local s <const> = banks[i]
		local su <const>, sv <const> = s[3], s[4]
		local gx <const>, gy <const> = math_floor(su / 128), math_floor(sv / 128)
		local ok = true
		for dy = -2, 2 do
			for dx = -2, 2 do
				local bk <const> = occ_grid[occ_key(gx + dx, gy + dy)]
				if bk then
					for j = 1, #bk, 3 do
						local du <const>, dv <const> = su - bk[j], sv - bk[j + 1]
						local r2 <const> = (bk[j + 2] == "bamboo") and 48841 or 8649
						if du * du + dv * dv <= r2 then
							ok = false
							break
						end
					end
				end
				if not ok then break end
			end
			if not ok then break end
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
		s.score = rand_u32(seed, s[1], s[2], S_GROVE)
		list[i] = s
	end
	table_sort(list, compare_rank_score)

	for i = 1, sn do
		local s <const> = list[i]
		local x <const>, y <const>, u <const>, v <const> = s[1], s[2], s[3], s[4]
		local gx <const>, gy <const> = math_floor(u / 128), math_floor(v / 128)
		local ok = true
		for dy = -1, 1 do
			for dx = -1, 1 do
				local bk <const> = occ_grid[occ_key(gx + dx, gy + dy)]
				if bk then
					for j = 1, #bk, 3 do
						local du <const> = bk[j] - u
						local lim <const> = (bk[j + 2] == "bamboo") and 76 or 108
						if du > -lim and du < lim then
							local dv <const> = bk[j + 1] - v
							if dv > -111 and dv < 111 then
								ok = false
								break
							end
						end
					end
				end
				if not ok then break end
			end
			if not ok then break end
		end
		if ok then
			local rng, r = rand_float(hash_xy(seed, x, y, S_SPECIES))
			if r <= 0.38 then
				local name
				rng, name = rand_choice(rng, SPECIES)
				if name == "maple" then
					for j = 1, maples_n do
						if math_abs(maples_u[j] - u) < 420 then
							name = "pine_small"
							break
						end
					end
				end
				if (name == "pine" or name == "maple" or name == "pine_small")
					and near_walk(x, y, u, v, 77, 0, 143) then
					name = "ginkgo"
				end
				local ginkgo_blocked = false
				if name == "ginkgo" then
					for dy = -2, 2 do
						for dx = -2, 2 do
							local bk <const> = occ_grid[occ_key(gx + dx, gy + dy)]
							if bk then
								for j = 1, #bk, 3 do
									if bk[j + 2] == "ginkgo" then
										local du <const>, dv <const> = bk[j] - u, bk[j + 1] - v
										if du * du + dv * dv < 27225 then
											ginkgo_blocked = true
											break
										end
									end
								end
							end
							if ginkgo_blocked then break end
						end
						if ginkgo_blocked then break end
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
		s.score = rand_u32(seed, s[1], s[2], S_CANES)
		list[i] = s
	end
	table_sort(list, compare_rank_score)

	for i = 1, sn do
		local s <const> = list[i]
		local su <const>, sv <const> = s[3], s[4]
		local gx <const>, gy <const> = math_floor(su / 128), math_floor(sv / 128)
		local ok = true
		for dy = -2, 2 do
			for dx = -2, 2 do
				local bk <const> = occ_grid[occ_key(gx + dx, gy + dy)]
				if bk then
					for j = 1, #bk, 3 do
						local du <const>, dv <const> = su - bk[j], sv - bk[j + 1]
						local r2 <const> = (bk[j + 2] == "bamboo") and 57600 or 6724
						if du * du + dv * dv < r2 then
							ok = false
							break
						end
					end
				end
				if not ok then break end
			end
			if not ok then break end
		end
		if ok then
			reserve(s, "bamboo")
		end
	end

	return plants
end

local function tree_site(b, x, y, tree)
	local mod <const> = b.models[tree]
	if not mod or not mod.footprint then
		return nil, nil
	end
	local fp <const> = mod.footprint
	local hw <const>, hh <const> = fp[1] * 0.5 + 0.32, fp[2] * 0.5 + 0.32
	local near <const> = table_create(12, 0)
	local near_n = 0
	for i = -2, 2 do
		for j = -2, 2 do
			local k <const> = b:kind(x + i, y + j)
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

local function solid(b, x, y, r)
	for i = 1, 4 do
		local d <const> = CORNERS_SIGN[i]
		local c <const> = b:cell(math_floor(x + d[1] * r + 0.5), math_floor(y + d[2] * r + 0.5))
		if not c or c.terrain ~= "stone" then
			return false
		end
	end
	return true
end

local function boulders(b, trees)
	local out <const> = table_create(256, 0)
	local grid <const> = table_create(0, 512)
	local function free(x, y, r)
		local cx <const>, cy <const> = math_floor(x + 0.5), math_floor(y + 0.5)
		for j = -1, 1 do
			local row_base <const> = (cy + j + 64) * 256 + 64
			for i = -1, 1 do
				local bucket <const> = grid[row_base + cx + i]
				if bucket then
					for bi = 1, #bucket, 4 do
						local dx <const>, dy <const> = x - bucket[bi], y - bucket[bi + 1]
						local lim <const> = (r + bucket[bi + 2]) * bucket[bi + 3]
						if dx * dx + dy * dy < lim * lim then
							return false
						end
					end
				end
			end
		end
		return true
	end
	local function claim(x, y, r, k)
		local g <const> = (math_floor(y + 0.5) + 64) * 256 + math_floor(x + 0.5) + 64
		local bucket = grid[g]
		if not bucket then
			bucket = table_create(12, 0)
			grid[g] = bucket
		end
		local bn <const> = #bucket
		bucket[bn + 1] = x
		bucket[bn + 2] = y
		bucket[bn + 3] = r
		bucket[bn + 4] = k
	end
	local order <const> = b.order
	local seed <const> = b.seed
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" and trees[cell_key(c.lx, c.ly)] then
			claim(c.lx, c.ly, 0.45, 1)
		end
	end
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local rng = hash_xy(seed, c.x, c.y, S_BOULDER)
			local d <const> = 0.75 * b:noise(c.x, c.y, 2.6, S_CRAG) + 0.25 * b:noise(c.x, c.y, 1.1, S_SCREE)
			local n <const> = d > 0.66 and 3 or (d > 0.52 and 2 or (d > 0.36 and 1 or 0))
			for _ = 1, n do
				local ox, oy, rk, rm
				rng, ox = rand_uniform(rng, -0.5, 0.5)
				rng, oy = rand_uniform(rng, -0.5, 0.5)
				rng, rk = rand_float(rng)
				local px <const>, py <const> = x + ox, y + oy
				local k <const> = rk + (d - 0.5) * 0.6
				local bidx <const> = k < 0.4 and 1 or (k < 0.78 and 3 or 5)
				local r <const> = bidx == 1 and 0.24 or 0.32
				if solid(b, px, py, r) and free(px, py, r) then
					claim(px, py, r, 0.8)
					rng, rm = rand_float(rng)
					out[#out + 1] = { BOULDER_UID[rm < 0.5 and (bidx + 1) or bidx], px, py }
				end
			end
		end
	end
	return out, free
end

local function garden(b)
	local trees <const> = grove(b)
	local rocks <const>, free <const> = boulders(b, trees)
	local order <const> = b.order
	local seed <const> = b.seed
	for i = 1, #order do
		local c <const> = order[i]
		if c.terrain == "stone" then
			local x <const>, y <const> = c.lx, c.ly
			local rng = hash_xy(seed, x, y, S_GARDEN)
			local tree <const> = trees[cell_key(x, y)]
			local sx, sy
			if tree then
				sx, sy = tree_site(b, x, y, tree)
			end
			if sx then
				b:put(tree, sx, sy, SOIL)
			elseif free(x, y, 0.2) then
				local wall = false
				for si = 1, 4 do
					local d <const> = SIDES[si]
					if b:kind(x + d[1], y + d[2]) == "wall" then
						wall = true
						break
					end
				end
				local r1, r2, pick, ox, oy
				rng, r1 = rand_float(rng)
				if wall and r1 < 0.14 then
					b:lantern(x, y, SOIL)
				else
					rng, r2 = rand_float(rng)
					if r2 < 0.6 then
						rng, pick = rand_choice(rng, ROCKS)
						rng, ox = rand_uniform(rng, -0.2, 0.2)
						rng, oy = rand_uniform(rng, -0.2, 0.2)
						b:put(pick, x + ox, y + oy, SOIL)
					end
				end
			end
			for si = 1, #SCATTER do
				local d <const> = SCATTER[si]
				local rs
				rng, rs = rand_float(rng)
				if rs < 0.61 then
					local item, ox, oy
					rng, item = rand_choice(rng, HERBS)
					rng, ox = rand_uniform(rng, -0.2, 0.2)
					rng, oy = rand_uniform(rng, -0.2, 0.2)
					local px <const> = x + d[1] + ox
					local py <const> = y + d[2] + oy
					if free(px, py, 0.05) then
						b:put(item, px, py, SOIL)
					end
				end
			end
		end
	end
	for i = 1, #rocks do
		local rk <const> = rocks[i]
		b:put(rk[1], rk[2], rk[3])
	end
end

local function lamps(b)
	local mounts <const> = b.mounts
	local rooms <const> = b.rooms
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
			local m <const> = mounts[cell_key(p[1], p[2] - 1)]
			if m and string_sub(m, -3) == "_ew" then
				local d <const> = math_abs(p[1] - mid)
				if bd == nil or d < bd then
					best, bd = { p[1], p[2] - 1 }, d
				end
			end
		end
		if best then
			local off <const> = has(mounts[cell_key(best[1], best[2])], "timber") and -0.042 or -0.448
			b:put("paper_lamp_ew", best[1], best[2], off)
		else
			local west <const> = table_create(4, 0)
			for i = 1, #room do
				local p <const> = room[i]
				local m <const> = mounts[cell_key(p[1] - 1, p[2])]
				if m and string_sub(m, -3) == "_ns" then
					west[#west + 1] = { p[1] - 1, p[2] }
				end
			end
			if #west > 0 then
				local p <const> = west[#west // 2 + 1]
				local off <const> = has(mounts[cell_key(p[1], p[2])], "timber") and -0.042 or -0.448
				b:put("paper_lamp_ns", p[1], p[2], off)
			elseif room[1] then
				b:put("candle", room[1][1], room[1][2])
			end
		end
	end
end

local flora <const> = {}

function flora.apply(b)
	garden(b)
	decorate(b)
	lamps(b)
end

return flora
