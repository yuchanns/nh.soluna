-- Static world-space shadow, contact-AO, and light-occluder emitter for the 392x152 RGBA8 lit-shd map.
-- Emits geometry casters ONLY when the level/scene builds or a door changes state, and updates
-- sun projection ONLY when TOD sun direction changes (zero work on pan, orbit, zoom, or hero walk).
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"

global <const> none

local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local HALF_PI <const> = math_pi * 0.5

-- Caster shape enum matching clibs/lit/lit.c
local SH_BOX <const> = 0
local SH_CIRCLE <const> = 1
local SH_JAMBS_EW <const> = 2
local SH_JAMBS_NS <const> = 3
local SH_CANOPY <const> = 4
local SH_LOW_PLANT <const> = 5
local SH_ELEV_TILE <const> = 6
local SH_CORNER_ES <const> = 7
local SH_CORNER_WS <const> = 8
local SH_CORNER_WN <const> = 9
local SH_CORNER_EN <const> = 10
local SH_T_SEW <const> = 11
local SH_T_NSW <const> = 12
local SH_T_NEW <const> = 13
local SH_T_NSE <const> = 14
local SH_CROSS <const> = 15

-- Caster behavior flags matching clibs/lit/lit.c
local CF_LIGHT_OCC <const> = 1
local CF_SUN_CAST <const> = 2
local CF_CONTACT_AO <const> = 4
local CF_SOFT_AO <const> = 8

local F_TREE <const> = 2
local F_LOW_PLANT <const> = 16
local F_FLOOR <const> = 32
local F_STAIR_GVEG <const> = 64

local W_SOLID <const> = 255
local W_TREE <const> = 224  -- 0.88 matching d215da9
local W_PLANT <const> = 199 -- 0.78 matching d215da9

local function rot_quadrant(rot)
	-- Map radians in (-pi..pi] to quarter turns 0, 1 (pi/2), 2 (pi), 3 (-pi/2)
	return math_floor(rot / HALF_PI + 0.5) % 4
end

local CORNER_SHAPES <const> = { [0] = SH_CORNER_ES, [1] = SH_CORNER_WS, [2] = SH_CORNER_WN, [3] = SH_CORNER_EN }
local T_SHAPES <const> = { [0] = SH_T_SEW, [1] = SH_T_NSW, [2] = SH_T_NEW, [3] = SH_T_NSE }

-- Models that emit their own light (never block point lights)
local EMITTER_MODELS <const> = {
	candle = true,
	stone_lamp = true,
	paper_lamp = true,
	fountain = true,
}

local Shadow <const> = {}
Shadow.__index = Shadow

function Shadow:emit_geom(batch, spr, sc)
	if not sc then
		return
	end
	local add_caster <const> = lit.shd_caster
	lit.shd_begin()

	-- 1. Merge elevated non-soil ground tiles into horizontal spans (~25 boxes total) for cliff shadow & cliff-base AO.
	local elev <const> = self._elev_buf
	local ncells <const> = MAP_W * MAP_H
	for i = 1, ncells do
		elev[i] = false
	end
	local grounds <const> = sc.grounds
	for i = 1, #grounds do
		local g <const> = grounds[i]
		if not g.soil then
			local gx <const>, gy <const> = g.x, g.y
			if gx >= 0 and gx < MAP_W and gy >= 0 and gy < MAP_H then
				elev[gy * MAP_W + gx + 1] = true
			end
		end
	end
	for y = 0, MAP_H - 1 do
		local row <const> = y * MAP_W
		local x = 0
		while x < MAP_W do
			if elev[row + x + 1] then
				local x0 <const> = x
				while x + 1 < MAP_W and elev[row + x + 2] do
					x = x + 1
				end
				local cx <const> = (x0 + x) * 0.5
				local hx <const> = (x - x0 + 1) * 0.5
				add_caster(cx, y, SH_ELEV_TILE, W_SOLID, hx, 0.5, 0.0, CF_SUN_CAST | CF_CONTACT_AO)
			end
			x = x + 1
		end
	end

	-- 2. Stamp static architecture, doors, rocks, props, trees, and low plants directly into C staging (1 batch item total).
	local props <const> = sc.props
	for i = 1, #props do
		local p <const> = props[i]
		local m <const> = p.model
		local name <const> = m.name
		local flags <const> = m.flags or 0
		local x <const>, y <const>, z0 <const> = p.x, p.y, p.z or 0.0
		local rot <const> = p.rot or 0.0
		local q <const> = rot_quadrant(rot)
		local is_ns <const> = (q == 1 or q == 3)
		local z_lo <const> = z0 + (m.z_lo or 0.0)
		local z_hi <const> = z0 + (m.z_hi or m.sh_h or 0.45)
		local h_span <const> = z_hi - z_lo
		local fp <const> = m.footprint
		local fx <const>, fy <const> = fp and fp[1] or 0.8, fp and fp[2] or 0.8

		if (flags & F_TREE) ~= 0 then
			-- Tree: narrow solid trunk (light blocker + contact AO + trunk shadow) + elevated soft canopy (0.88 shadow)
			local tr <const> = (name == "ginkgo") and 0.16 or 0.22
			add_caster(x, y, SH_CIRCLE, W_SOLID, tr, tr, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
			local cr <const> = math_max(0.45, math_min(1.15, math_max(fx, fy) * 0.38))
			add_caster(x, y, SH_CANOPY, W_TREE, cr, cr, z_hi, CF_SUN_CAST)
		elseif (flags & F_LOW_PLANT) ~= 0 then
			-- Low flora/bamboo: never blocks point lights; casts soft ground contact AO (0.72) + short canopy shadow (0.78)
			local pr <const> = math_max(0.16, math_min(0.46, math_max(fx, fy) * 0.42))
			local is_tall_plant <const> = (name == "bamboo" or name == "box" or name == "jade")
			local pf <const> = is_tall_plant and (CF_SUN_CAST | CF_CONTACT_AO | CF_SOFT_AO) or (CF_CONTACT_AO | CF_SOFT_AO)
			add_caster(x, y, SH_LOW_PLANT, W_PLANT, pr, pr, z_hi, pf)
		elseif (flags & (F_FLOOR | F_STAIR_GVEG)) ~= 0 then
			-- Walkable tiles (flagstone, gravel, litter, stairs_up, stairs_down):
			-- never block point lights or cast wall shadows; stairs_up gets subtle side grounding AO.
			if name == "stairs_up" then
				add_caster(x, y, SH_BOX, W_SOLID, 0.42, 0.42, z_lo + 0.35, CF_CONTACT_AO | CF_SOFT_AO)
			end
		elseif name == "closed_door" then
			-- Closed door: full-span solid light & sun blocker across the doorway tile
			local hx <const>, hy <const> = is_ns and 0.26 or 0.54, is_ns and 0.54 or 0.26
			add_caster(x, y, SH_BOX, W_SOLID, hx, hy, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "open_door" or name == "doorway" or name == "broken_door" then
			-- Open doorway: two outer jambs block light/cast shadow, leaving center threshold wide open
			local sh <const> = is_ns and SH_JAMBS_NS or SH_JAMBS_EW
			add_caster(x, y, sh, W_SOLID, 0.54, 0.26, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "wall_straight" or name == "facade_timber" or name == "facade_plaster" or name == "rail" then
			local thick <const> = (name == "rail") and 0.14 or ((name == "facade_timber") and 0.30 or 0.26)
			local span <const> = 0.54
			local hx <const>, hy <const> = is_ns and thick or span, is_ns and span or thick
			local cf <const> = (name == "rail") and (CF_SUN_CAST | CF_CONTACT_AO) or (CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
			add_caster(x, y, SH_BOX, W_SOLID, hx, hy, z_hi, cf)
		elseif name == "wall_corner" or name == "corner_timber" or name == "corner_plaster" then
			local thick <const> = (name == "corner_timber") and 0.30 or 0.26
			add_caster(x, y, CORNER_SHAPES[q], W_SOLID, 0.54, thick, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "wall_t" then
			add_caster(x, y, T_SHAPES[q], W_SOLID, 0.54, 0.26, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "wall_cross" then
			add_caster(x, y, SH_CROSS, W_SOLID, 0.54, 0.26, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "candle" or name == "paper_lamp" then
			-- Small emissive holders: never self-occlude lights
			if name == "candle" then
				add_caster(x, y, SH_CIRCLE, W_SOLID, 0.14, 0.14, z_hi, CF_CONTACT_AO | CF_SOFT_AO)
			end
		elseif name == "stone_lamp" or name == "fountain" then
			-- Emissive architectural fixtures: cast sun shadow & contact AO, never self-occlude their own point lights
			local r <const> = (name == "fountain") and 0.44 or 0.22
			add_caster(x, y, SH_CIRCLE, W_SOLID, r, r, z_hi, CF_SUN_CAST | CF_CONTACT_AO)
		elseif name == "apothecary" or name == "crate" or name == "basket" then
			local hx0 <const>, hy0 <const> = fx * 0.45, fy * 0.45
			local hx <const>, hy <const> = is_ns and hy0 or hx0, is_ns and hx0 or hy0
			local cf <const> = (h_span >= 0.5) and (CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO) or (CF_SUN_CAST | CF_CONTACT_AO)
			add_caster(x, y, SH_BOX, W_SOLID, hx, hy, z_hi, cf)
		elseif not EMITTER_MODELS[name] then
			-- Boulders, garden rocks, jars, and any other solid props
			local rx <const> = math_max(0.14, fx * 0.44)
			local ry <const> = math_max(0.14, fy * 0.44)
			local hx <const>, hy <const> = is_ns and ry or rx, is_ns and rx or ry
			local cf <const> = (h_span >= 0.45) and (CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO) or (CF_SUN_CAST | CF_CONTACT_AO)
			add_caster(x, y, SH_CIRCLE, W_SOLID, hx, hy, z_hi, cf)
		end
	end
	batch:add(lit.shd_commit_geom(spr))
end

function Shadow:emit_sun(batch, spr, sun_dx, sun_dy)
	batch:add(lit.shd_sun(spr, sun_dx, sun_dy))
end

local shadow_mod <const> = {}

function shadow_mod.new()
	local self <const> = setmetatable(table_create(0, 2), Shadow)
	self._elev_buf = table_create(MAP_W * MAP_H, 0)
	return self
end

return shadow_mod
