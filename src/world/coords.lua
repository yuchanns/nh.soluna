-- Isometric world projection, tile keys, and walkable surface elevation helpers.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_sqrt <const> = math.sqrt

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
local FOG_PAD <const> = 3
local BORDER <const> = 7

local WALKABLE <const> = {
	room_lit = true, room_dark = true, corridor = true, doorway = true,
	open_door = true, broken_door = true, stairs_up = true, stairs_down = true,
	fountain = true,
}

local DOORWAY <const> = { doorway = true, open_door = true, broken_door = true }

local FOOT_OFFSETS <const> = {
	{ 0, 0 }, { 0.18, 0 }, { -0.18, 0 }, { 0, 0.18 }, { 0, -0.18 },
}

local function project(x, y, z)
	return W * 0.5 + HALF * (x - CX - y + CY),
		H * 0.5 + HALF_Y * (x - CX + y - CY) - RISE * (z or 0)
end

local function unproject(u, v)
	local a <const> = (u - W * 0.5) / (HALF * 2)
	local b <const> = (v - H * 0.5) / HALF
	return CX + b + a, CY + b - a
end

local function project_rot(x, y, z, vw, vh, cx, cy, ca, sa, ps)
	local s <const> = ps or 1.0
	local dx <const>, dy <const> = x - cx, y - cy
	local rx <const> = ca * dx - sa * dy
	local ry <const> = sa * dx + ca * dy
	return vw * 0.5 + (HALF * s) * (rx - ry),
		vh * 0.5 + (HALF_Y * s) * (rx + ry) - (RISE * s) * (z or 0)
end

local function unproject_rot(u, v, vw, vh, cx, cy, ca, sa, ps)
	local inv <const> = 1.0 / (ps or 1.0)
	local du <const> = (u - vw * 0.5) * inv
	local dv <const> = (v - vh * 0.5) * inv
	local rx <const> = 0.5 * (dv / HALF_Y + du / HALF)
	local ry <const> = 0.5 * (dv / HALF_Y - du / HALF)
	return cx + ca * rx + sa * ry, cy - sa * rx + ca * ry
end

local function key(x, y)
	return (y + 64) * 256 + x + 64
end

local function rint(x)
	local f = math_floor(x)
	local d <const> = x - f
	if d > 0.5 or (d == 0.5 and f % 2 == 1) then
		f = f + 1
	end
	return f
end

local function cell_surface_z(cells, cx, cy, wx, wy)
	local c <const> = cells[key(cx, cy)]
	if not c or not WALKABLE[c.terrain] then
		return nil
	end
	local t <const> = c.terrain
	if t == "corridor" then
		return 0.020
	elseif DOORWAY[t] then
		return 0.048
	elseif t == "stairs_up" then
		local fx <const>, fy <const> = (wx or cx) - cx, (wy or cy) - cy
		return math_max(0.08, math_min(0.48, 0.28 - 0.14 * (fx + fy)))
	end
	return 0.0
end

local function ground_z(cells, x, y)
	local ix <const>, iy <const> = math_floor(x), math_floor(y)
	local tx <const>, ty <const> = x - ix, y - iy
	local sum, wsum = 0.0, 0.0
	for dy = 0, 1 do
		for dx = 0, 1 do
			local cz <const> = cell_surface_z(cells, ix + dx, iy + dy, x, y)
			if cz then
				local w <const> = (dx == 0 and (1 - tx) or tx) * (dy == 0 and (1 - ty) or ty)
				sum = sum + cz * w
				wsum = wsum + w
			end
		end
	end
	local gz_vis <const> = wsum > 1e-6 and (sum / wsum) or 0.0
	local gz_dep = gz_vis
	for i = 1, #FOOT_OFFSETS do
		local o <const> = FOOT_OFFSETS[i]
		local ox <const>, oy <const> = x + o[1], y + o[2]
		local cz <const> = cell_surface_z(cells, math_floor(ox + 0.5), math_floor(oy + 0.5), ox, oy)
		if cz and cz > gz_dep then
			gz_dep = cz
		end
	end
	return gz_vis, gz_dep
end

return {
	W = W,
	H = H,
	CX = CX,
	CY = CY,
	HALF = HALF,
	HALF_Y = HALF_Y,
	RISE = RISE,
	SOIL = SOIL,
	MAP_W = MAP_W,
	MAP_H = MAP_H,
	FOG_PAD = FOG_PAD,
	BORDER = BORDER,
	project = project,
	unproject = unproject,
	project_rot = project_rot,
	unproject_rot = unproject_rot,
	key = key,
	rint = rint,
	ground_z = ground_z,
}
