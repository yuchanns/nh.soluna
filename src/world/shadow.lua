-- Static world-space shadow, contact-AO, and light-occluder emitter for the 392x152 RGBA8 lit-shd map.
-- Emits geometry casters ONLY when the level/scene builds or a door changes state, and updates
-- sun projection ONLY when TOD sun direction changes (zero work on pan, orbit, zoom, or hero walk).
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local require <const> = require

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
local MIN_CIRCLE_R <const> = 0.18 -- > sqrt(2)/8 (~0.177) so integer tile centers always cover 4 texels

local function rot_quadrant(rot)
	-- Map radians in (-pi..pi] to quarter turns 0, 1 (pi/2), 2 (pi), 3 (-pi/2)
	return math_floor(rot / HALF_PI + 0.5) % 4
end

local CORNER_SHAPES <const> = { [0] = SH_CORNER_ES, [1] = SH_CORNER_WS, [2] = SH_CORNER_WN, [3] = SH_CORNER_EN }
local T_SHAPES <const> = { [0] = SH_T_SEW, [1] = SH_T_NSW, [2] = SH_T_NEW, [3] = SH_T_NSE }

local shadow_mod <const> = {}

function shadow_mod.emit_geom(batch, spr, sc)
	local add_caster <const> = lit.shd_caster
	lit.shd_begin()

	-- 1. Merge contiguous elevated non-soil tiles directly in row-major order (scene.build generates grounds by y then x).
	local run_y, run_x0, run_x1 = nil, 0, 0
	local grounds <const> = sc.grounds
	for i = 1, #grounds do
		local g <const> = grounds[i]
		if not g.soil then
			local gx <const>, gy <const> = g.x, g.y
			if gx >= 0 and gx < MAP_W and gy >= 0 and gy < MAP_H then
				if run_y == gy and gx == run_x1 + 1 then
					run_x1 = gx
				else
					if run_y ~= nil then
						add_caster((run_x0 + run_x1) * 0.5, run_y, SH_ELEV_TILE, W_SOLID, (run_x1 - run_x0 + 1) * 0.5, 0.5, 0.0, CF_SUN_CAST | CF_CONTACT_AO)
					end
					run_y, run_x0, run_x1 = gy, gx, gx
				end
			end
		end
	end
	if run_y ~= nil then
		add_caster((run_x0 + run_x1) * 0.5, run_y, SH_ELEV_TILE, W_SOLID, (run_x1 - run_x0 + 1) * 0.5, 0.5, 0.0, CF_SUN_CAST | CF_CONTACT_AO)
	end

	-- 2. Stamp static architecture, doors, rocks, props, trees, and low plants directly into C staging (1 batch item total).
	local props <const> = sc.props
	for i = 1, #props do
		local p <const> = props[i]
		local m <const> = p.model
		local name <const> = m.name
		local flags <const> = m.flags
		local x <const>, y <const>, z0 <const> = p.x, p.y, p.z
		local q <const> = rot_quadrant(p.rot)
		local is_ns <const> = (q == 1 or q == 3)
		local z_lo <const> = z0 + m.z_lo
		local z_hi <const> = z0 + m.z_hi
		local h_span <const> = z_hi - z_lo
		local fp <const> = m.footprint
		local fx <const>, fy <const> = fp[1], fp[2]

		if (flags & F_TREE) ~= 0 then
			-- Tree: narrow solid trunk (light blocker + contact AO + trunk shadow) + elevated soft canopy (0.88 shadow)
			local tr <const> = (name == "ginkgo") and MIN_CIRCLE_R or 0.22
			add_caster(x, y, SH_CIRCLE, W_SOLID, tr, tr, z_hi, CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO)
			local cr <const> = math_max(0.45, math_min(1.15, math_max(fx, fy) * 0.38))
			add_caster(x, y, SH_CANOPY, W_TREE, cr, cr, z_hi, CF_SUN_CAST)
		elseif (flags & F_LOW_PLANT) ~= 0 then
			-- Low flora/bamboo: never blocks point lights; casts soft ground contact AO (0.72) + short canopy shadow (0.78)
			local pr <const> = math_max(MIN_CIRCLE_R, math_min(0.46, math_max(fx, fy) * 0.42))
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
				add_caster(x, y, SH_CIRCLE, W_SOLID, MIN_CIRCLE_R, MIN_CIRCLE_R, z_hi, CF_CONTACT_AO | CF_SOFT_AO)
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
		else
			-- Boulders, garden rocks, jars, and any other solid props
			local rx <const> = math_max(MIN_CIRCLE_R, fx * 0.44)
			local ry <const> = math_max(MIN_CIRCLE_R, fy * 0.44)
			local hx <const>, hy <const> = is_ns and ry or rx, is_ns and rx or ry
			local cf <const> = (h_span >= 0.45) and (CF_LIGHT_OCC | CF_SUN_CAST | CF_CONTACT_AO) or (CF_SUN_CAST | CF_CONTACT_AO)
			add_caster(x, y, SH_CIRCLE, W_SOLID, hx, hy, z_hi, cf)
		end
	end
	batch:add(lit.shd_commit_geom(spr))
end

function shadow_mod.emit_sun(batch, spr, sun_dx, sun_dy)
	batch:add(lit.shd_sun(spr, sun_dx, sun_dy))
end

return shadow_mod
