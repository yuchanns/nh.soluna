-- Eye-level mountain-gate stage renderer running natively through clibs/lit/lit.glsl
-- and asset/world/tod.dl (zero duplicate GPU targets, extensible per-role stage registry).
local math_abs <const> = math.abs
local math_cos <const> = math.cos
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_rad <const> = math.rad
local math_sin <const> = math.sin
local require <const> = require
local table_create <const> = table.create

local lit <const> = require "ext.material.lit"
local tod_mod <const> = require "world.tod"

global <const> none

-- Shader pass modes & draw flags matching clibs/lit/lit.glsl
local G <const> = 1
local G_NRM <const> = 2
local DROP <const> = 6
local LAMP <const> = 8
local LIT <const> = 9
local GRADE <const> = 13

local F_CHAR <const> = 4
local F_TILE <const> = 8
local F_STAGE <const> = 256
local F_DIM <const> = 512
local F_SCALE2 <const> = 1024

local PUT <const> = 0
local MAX <const> = 1
local ADD <const> = 2
local GBUF <const> = 3
local GNRM <const> = 4

local IDLE_FRAMES <const> = 4
local IDLE_FPS <const> = 5.5
local CHAR_SCALE <const> = 2
local SWORDS <const> = 3

local stage_mod <const> = {}

function stage_mod.resolve(stage_pack, role_code)
	if not stage_pack then
		return nil, nil
	end
	local sid <const> = (role_code and stage_pack.roles and stage_pack.roles[role_code])
		or stage_pack.default
	return stage_pack.defs[sid], stage_pack.sprites[sid]
end

function stage_mod.collect_char_layers(sheets, dir, fi, out_layers)
	local ln = 0
	local back_idle <const> = sheets.back.idle
	for i = 1, SWORDS + 1 do
		local pair <const> = back_idle[i][dir] and back_idle[i][dir][fi]
		if pair then
			ln = ln + 1
			out_layers[ln] = pair
		end
	end
	local base_pair <const> = sheets.base.idle[dir][fi]
	if base_pair then
		ln = ln + 1
		out_layers[ln] = base_pair
	end
	local front_idle <const> = sheets.front.idle
	for i = 1, SWORDS + 1 do
		local pair <const> = front_idle[i][dir] and front_idle[i][dir][fi]
		if pair then
			ln = ln + 1
			out_layers[ln] = pair
		end
	end
	return ln
end
local collect_char_layers <const> = stage_mod.collect_char_layers

-- Renders the eye-level stage + visible carousel heroes through Renderer's existing GPU targets.
-- Populates out_slots[1..slot_n] with visible hero screen coords (in stage logical pixels) and
-- returns (slot_n, dais_u, dais_v).
local function dais_anchor_for_def(def, vw, vh, origin_y)
	if not def then
		return math_floor(vw * 0.5 + 0.5), (origin_y or math_floor(vh * 0.62)) + 5, 0, 0, 1.0, 0.0
	end
	local pitch <const> = math_rad(def.pitch_deg or 18.0)
	local cos_p <const> = math_cos(pitch)
	local sin_p <const> = math_sin(pitch)
	local min_oy_for_bottom <const> = vh - (def.h - def.origin_v)
	local target_origin_y <const> = math_max(origin_y or math_floor(vh * 0.62), min_oy_for_bottom)
	local ox <const> = math_floor(vw * 0.5 - def.origin_u + 0.5)
	local oy <const> = math_floor(target_origin_y - def.origin_v + 0.5)
	local scale_px <const> = def.scale_px or 76.0
	local hero_y <const> = def.hero_y or -0.25
	local hero_z <const> = def.hero_z or 0.015
	local dais_u <const> = math_floor(ox + def.origin_u + 0.5)
	local dais_v <const> = math_floor(oy + def.origin_v - (hero_z * cos_p + hero_y * sin_p) * scale_px + 0.5)
	return dais_u, dais_v, ox, oy, cos_p, sin_p
end

function stage_mod.dais_anchor(stages, role_code, vw, vh, origin_y)
	local def <const> = stages and stage_mod.resolve(stages, role_code) or nil
	return dais_anchor_for_def(def, vw, vh, origin_y)
end

function stage_mod.draw(renderer, batch, params, clock, out_slots)
	if not renderer.ready or renderer.unsupported or not renderer._stages then
		return 0, 0, 0
	end
	local def <const>, stage_spr <const> = stage_mod.resolve(renderer._stages, params.role_code)
	if not def or not stage_spr then
		return 0, 0, 0
	end

	local vw <const>, vh <const> = renderer.vw, renderer.vh

	-- Keep solid stone steps covering all the way to the bottom edge on tall mobile viewports.
	local dais_u <const>, dais_v <const>, ox <const>, oy <const>, cos_p <const>, sin_p <const> =
		dais_anchor_for_def(def, vw, vh, params.origin_y)

	local scale_px <const> = def.scale_px or 76.0
	local role_stride <const> = def.role_stride or 1.72
	local hero_y <const> = def.hero_y or -0.25
	local hero_z <const> = def.hero_z or 0.015
	local flank_y <const> = def.flank_y or 0.50
	local flank_z <const> = def.flank_z or 0.0
	local d_start <const> = def.d_start or 14.0
	local occ_ref <const> = def.occ_ref or 18.0
	local occ_scale <const> = def.occ_scale or 0.25

	local total_roles <const> = params.role_count or 13
	local scroll_pos <const> = params.scroll_pos or 1.0
	local center_dir <const> = params.center_dir or 1
	local fi <const> = math_floor(clock * IDLE_FPS) % IDLE_FRAMES + 1
	local char_scale <const> = (params.use_2x == false or (params.use_2x == nil and vh < 320)) and 1 or CHAR_SCALE
	local use_scale2 <const> = (char_scale == 2)
	-- Full trimmed hero half-width including sword box so culling happens strictly off-screen.
	local half_vis <const> = use_scale2 and 34 or 18
	local show_flanks <const> = (params.show_flanks ~= false)
	local stride_px <const> = role_stride * scale_px
	local edge_dx <const> = vw * 0.5 + half_vis + 4.0
	local outer_dx <const> = show_flanks and math_max(stride_px * 2.0, edge_dx) or edge_dx
	local outer_extra <const> = outer_dx - stride_px * 2.0
	local center_u <const> = ox + def.origin_u

	-- Collect visible heroes:
	-- - show_flanks == true: resting roles sit at 0 / +-1 (linear stride); outer roles (1..2)
	--   glide with C1-continuous acceleration cleanly past the viewport edge so idle stays 3 heroes
	--   while scrolling never pops a whole hero in or out inside the screen.
	-- - show_flanks == false (ultra-compact conflict state): single hero at rest, while scrolling
	--   glides outgoing/incoming heroes linearly off/onto the viewport edges at hero_y height
	--   (never jumping left->right at midpoint and never rising into top_bar).
	local slot_n = 0
	for i = 1, total_roles do
		local raw_rel <const> = ((i - scroll_pos + total_roles * 0.5) % total_roles) - total_roles * 0.5
		local arel <const> = math_abs(raw_rel)
		local sign <const> = raw_rel < 0 and -1.0 or 1.0
		local dx
		if not show_flanks then
			dx = arel * outer_dx
		elseif arel <= 1.0 then
			dx = arel * stride_px
		else
			local t <const> = arel - 1.0
			dx = stride_px + stride_px * t + outer_extra * t * t
		end
		local u <const> = center_u + sign * dx
		local is_center <const> = (raw_rel > -0.5 and raw_rel <= 0.5)
		if u >= -half_vis and u <= (vw + half_vis) then
			local wy, wz
			if show_flanks then
				local tc <const> = math_min(1.0, arel)
				wy = hero_y + (flank_y - hero_y) * tc
				wz = hero_z + (flank_z - hero_z) * tc
			else
				wy = hero_y
				wz = hero_z
			end
			local v <const> = oy + def.origin_v - (wz * cos_p + wy * sin_p) * scale_px
			local d_cam <const> = d_start + wy * cos_p - wz * sin_p
			local z_occ <const> = (occ_ref - d_cam) * occ_scale
			local dir <const> = is_center and center_dir or (raw_rel < 0 and 2 or 8)

			slot_n = slot_n + 1
			local s = out_slots[slot_n]
			if not s then
				s = table_create(0, 8)
				s.layers = table_create(12, 0)
				out_slots[slot_n] = s
			end
			s.role_idx = i
			s.is_center = is_center
			s.u = math_floor(u + 0.5)
			s.v = math_floor(v + 0.5)
			s.z_occ = z_occ
			s.dim = not is_center
			s.layer_n = collect_char_layers(renderer._sheets, dir, fi, s.layers)
		end
	end

	-- Evaluate live 24h TOD parameters
	local tt <const> = renderer._tod
	local hour <const> = params.hour or renderer.hour
	if renderer._tod_hour ~= hour then
		tod_mod.eval(renderer._tod_data, hour, tt)
		renderer._tod_hour = hour
	end

	local spr <const> = renderer._dummy.sprite
	local push <const> = lit.push
	local stage_flags <const> = F_STAGE | F_TILE

	-- 1. G-buffer: 1 stage quad + visible 2x heroes, then hero normals
	batch:pass(renderer._gpass)
	batch:add(push(GBUF, G, stage_flags, stage_spr, ox, oy, 0))
	for pslot = 1, 2 do
		local slot <const> = pslot == 1 and GBUF or GNRM
		local mode <const> = pslot == 1 and G or G_NRM
		for si = 1, slot_n do
			local hs <const> = out_slots[si]
			local cfl <const> = F_CHAR | F_STAGE | (use_scale2 and F_SCALE2 or 0) | (hs.dim and F_DIM or 0)
			local clist <const> = hs.layers
			for li = 1, hs.layer_n do
				batch:add(push(slot, mode, cfl, clist[li][pslot], hs.u, hs.v, hs.z_occ))
			end
		end
	end

	-- 2. Half-res DROP pass: pre-baked stage shadow/AO + foot ovals (_drop clears to 0 on pass load)
	local hw <const>, hh <const> = renderer.hw, renderer.hh
	batch:pass(renderer._drop.pass)
	batch:add(renderer._tex_drop)
	local sx0 <const> = math_max(0, math_floor(ox * 0.5))
	local sy0 <const> = math_max(0, math_floor(oy * 0.5))
	local sx1 <const> = math_min(hw, math_floor((ox + def.w + 1) * 0.5))
	local sy1 <const> = math_min(hh, math_floor((oy + def.h + 1) * 0.5))
	if sx1 > sx0 and sy1 > sy0 then
		renderer:_add_param(batch, PUT, 2, 0, 0, 0, 0) -- disable hero shadow lookup on stage
		renderer:_add_param(batch, PUT, 5, ox, oy, def.w, def.h)
		renderer:_add_param(batch, PUT, 6, 1.0, 0, 0, 3) -- f6.w > 2.5 selects stage shadow/AO readback
		renderer:_add_param(batch, PUT, 7, vw, vh, 0, 0)
		batch:add(push(PUT, DROP, stage_flags, stage_spr, sx0, sy0, 0, sx1 - sx0, sy1 - sy0))
	end
	if slot_n > 0 then
		renderer:_add_param(batch, MAX, 7, vw, vh, 0, 0)
	end
	for si = 1, slot_n do
		local hs <const> = out_slots[si]
		local rx <const> = use_scale2 and 17.0 or 9.5
		local ry <const> = use_scale2 and 5.2 or 3.0
		local x0 <const> = math_max(0, math_floor((hs.u - rx - 2) * 0.5))
		local y0 <const> = math_max(0, math_floor((hs.v - ry - 2) * 0.5))
		local x1 <const> = math_min(hw, math_floor((hs.u + rx + 4) * 0.5))
		local y1 <const> = math_min(hh, math_floor((hs.v + ry + 4) * 0.5))
		if x1 > x0 and y1 > y0 then
			renderer:_add_param(batch, MAX, 5, hs.u + 0.5, hs.v - 1.0, rx, ry)
			renderer:_add_param(batch, MAX, 6, hs.z_occ, 0.14, 0.72, 0)
			batch:add(push(MAX, DROP, 0, spr, x0, y0, 0, x1 - x0, y1 - y0))
		end
	end

	-- 3. LAMP pass (half-res into _bloom_a before Pass 5 BRIGHT): hanging paper lantern, glowing windows, stone garden lanterns!
	local has_lamps = false
	local lights <const> = def.lights
	if lights then
		local lamp_g <const>, win_g <const> = tt.lamp_g, tt.win_g
		for i = 1, #lights do
			local L <const> = lights[i]
			local g <const> = (L.kind == 3) and win_g or lamp_g
			local flk = 1.0
			if L.kind == 2 then
				flk = 1.0 + 0.05 * math_sin(clock * 11 + i * 1.7)
			elseif L.kind == 1 then
				flk = 1.0 + 0.03 * math_sin(clock * 6 + i * 2.1)
			end
			local inten <const> = L.inten * g * flk * 0.52
			local col <const> = L.col
			local peak <const> = math_max(col[1], col[2], col[3]) * inten
			if peak >= (2.0 / 255.0) then
				local lu <const>, lv <const> = L.u + ox, L.v + oy
				local rx <const>, ry <const> = L.rx, L.ry
				local x0 <const> = math_max(0, math_floor((lu - rx - 2) * 0.5))
				local y0 <const> = math_max(0, math_floor((lv - ry - 2) * 0.5))
				local x1 <const> = math_min(hw, math_floor((lu + rx + 4) * 0.5))
				local y1 <const> = math_min(hh, math_floor((lv + ry + 4) * 0.5))
				if x1 > x0 and y1 > y0 then
					if not has_lamps then
						batch:pass(renderer._bloom_a.pass)
						batch:add(renderer._tex_lamp)
						renderer:_add_param(batch, ADD, 2, 0, 0, 0, 0) -- disable hero lookup on stage
						renderer:_add_param(batch, ADD, 4, vw, vh, 1, 1.0) -- f4.z = 1 enables stage ambient lamp mode
						has_lamps = true
					end
					renderer:_add_param(batch, ADD, 5, lu, lv, rx, ry)
					renderer:_add_param(batch, ADD, 6, col[1], col[2], col[3], inten)
					renderer:_add_param(batch, ADD, 7, L.z, L.eu + ox, L.ev + oy, L.ez)
					batch:add(push(ADD, LAMP, 0, spr, x0, y0, 0, x1 - x0, y1 - y0))
				end
			end
		end
	end

	-- 4. LIT pass: exact 4-step hue-shifted material ramps + procedural pixel mountain sky!
	local ao_str <const> = 0.45 + 0.35 * tt.bg_lum
	local horizon_y <const> = oy + (def.horizon_v or 256)
	local center_x <const> = ox + def.origin_u
	batch:pass(renderer._lit_buf.pass)
	batch:add(renderer._tex_lit)
	renderer:_add_param(batch, PUT, 0, 0, 0, tt.sh_str, ao_str)
	renderer:_add_param(batch, PUT, 1, tt.sun[1], tt.sun[2], tt.sun[3], tt.emi)
	renderer:_add_param(batch, PUT, 2, tt.lit[1], tt.lit[2], tt.lit[3], tt.bg_lum)
	renderer:_add_param(batch, PUT, 3, tt.shade[1], tt.shade[2], tt.shade[3], has_lamps and 0 or 1)
	renderer:_add_param(batch, PUT, 4, tt.sh_tint[1], tt.sh_tint[2], tt.sh_tint[3], 1) -- f4.w = 1 enables stage sky
	renderer:_add_param(batch, PUT, 5, horizon_y, center_x, tt.fog_day, tt.fog_dusk)
	renderer:_add_param(batch, PUT, 6, clock, 0, 0, 0)
	renderer:_add_param(batch, PUT, 7, vw, vh, 0, 0)
	batch:add(push(PUT, LIT, 0, spr, 0, 0, 0, vw, vh))

	-- 5. Half-res emissive lantern/window bloom
	renderer:_draw_bloom(batch)

	-- 6. Final grade + bloom + Bayer dither directly onto Swapchain Pass 1 (fog disabled: f1.w = 0)
	renderer:_draw_grade(batch, tt, 0.0, 0, 0, clock, vw, vh, renderer.scale, renderer.sx, renderer.sy)

	return slot_n, dais_u, dais_v
end

return stage_mod
