-- 2-pass eye-level mountain-gate stage renderer into _scene_pass (Pass 1: normal-mapped & point-lit
-- stage + carousel heroes + Early-Z 24h procedural sky) composited via lit_post onto Swapchain Pass 1
-- (Pass 2: highlight bevels + TOD tone grading + Bayer dither).
local math_abs <const> = math.abs
local math_ceil <const> = math.ceil
local math_cos <const> = math.cos
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_rad <const> = math.rad
local math_sin <const> = math.sin
local require <const> = require
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lit <const> = require "ext.material.lit"

global <const> none

-- Shader draw mode & flags matching clibs/lit/lit.glsl
local G <const> = 1
local F_CHAR <const> = 4
local F_TILE <const> = 8
local F_STAGE <const> = 256
local F_DIM <const> = 512
local F_SCALE2 <const> = 1024

local IDLE_FRAMES <const> = 4
local IDLE_FPS <const> = 5.5
local CHAR_SCALE <const> = 2
local SWORDS <const> = 3
local MAX_LIGHTS <const> = lit.max_lights
local MIN_LIGHT_PEAK <const> = 0.025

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
	local half_vis <const> = use_scale2 and 34 or 18
	local show_flanks <const> = (params.show_flanks ~= false)
	local stride_px <const> = role_stride * scale_px
	local edge_dx <const> = vw * 0.5 + half_vis + 4.0
	local outer_dx <const> = show_flanks and math_max(stride_px * 2.0, edge_dx) or edge_dx
	local outer_extra <const> = outer_dx - stride_px * 2.0
	local center_u <const> = ox + def.origin_u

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

	-- Pass 1 (_scene_pass): render stage, carousel heroes, and Early-Z sky at native stage art resolution (0..vw, 0..vh)
	local tt <const> = renderer:_eval_tod(params.hour or renderer.hour)

	local win_w <const>, win_h <const> = renderer.win_w, renderer.win_h
	local sx <const>, sy <const>, scale <const> = renderer.sx, renderer.sy, renderer.scale
	local cx0 <const> = math_max(0, sx)
	local cy0 <const> = math_max(0, sy)
	local cx1 <const> = math_min(win_w, sx + math_ceil(vw * scale - 1e-6))
	local cy1 <const> = math_min(win_h, sy + math_ceil(vh * scale - 1e-6))
	local horizon_y <const> = oy + (def.horizon_v or 256)
	local push <const> = lit.push
	local sun <const> = tt.sun

	local stg_rot <const> = renderer._stage_rot
	local rt_s <const> = renderer._stage_rt_s
	local rt_w <const> = renderer._stage_rt_w
	local rt_h <const> = renderer._stage_rt_h
	local act_tw <const> = stg_rot and rt_h or rt_w
	local act_th <const> = stg_rot and rt_w or rt_h

	renderer._scene_cache_valid = false
	batch:pass(renderer._scene_pass)
	batch:add(matclip.rect(act_tw, act_th), 0, 0)

	local light_n = 0
	local lights <const> = def.lights
	local lamp_g <const>, win_g <const> = tt.lamp_g, tt.win_g
	if lights and (lamp_g > MIN_LIGHT_PEAK or win_g > MIN_LIGHT_PEAK) then
		local light_push <const> = lit.light
		for i = 1, #lights do
			local L <const> = lights[i]
			local lu <const>, lv <const> = L.u + ox, L.v + oy
			local rx <const>, ry <const> = L.rx, L.ry
			if lu + rx > 0 and lu - rx < vw and lv + ry > 0 and lv - ry < vh then
				local kind <const> = L.kind
				local g <const> = (kind == 3) and win_g or lamp_g
				local flk = 1.0
				if kind == 2 then
					flk = 1.0 + 0.05 * math_sin(clock * 11 + i * 1.7)
				elseif kind == 1 then
					flk = 1.0 + 0.03 * math_sin(clock * 6 + i * 2.1)
				end
				local inten <const> = L.inten * g * flk * 0.52
				if inten >= MIN_LIGHT_PEAK then
					local col <const> = L.col
					local pa <const>, pb <const> = light_push(
						light_n, stage_spr, lu, lv, 1.0 / rx, 1.0 / ry,
						L.eu + ox, L.ev + oy, L.z, L.ez,
						col[1] * inten, col[2] * inten, col[3] * inten
					)
					batch:add(pa)
					batch:add(pb)
					light_n = light_n + 1
					if light_n >= MAX_LIGHTS then
						break
					end
				end
			end
		end
	end

	-- Pack all visible carousel hero foot ovals (slot_n <= 4 because outer_dx >= edge_dx) into free stage EV lanes.
	-- EV(11).xyz = slot 0, EV(12).xyz = slot 1, EV(8).xyz = slot 2, (EV(9).xy, EV(12).w) = slot 3, (EV(8).w, EV(9).z) = inv_r.
	local inv_rx <const> = 1.0 / (use_scale2 and 17.0 or 9.5)
	local inv_ry <const> = 1.0 / (use_scale2 and 5.2 or 3.0)
	local s0u, s0v, s0z = -1e5, -1e5, 0.0
	local s1u, s1v, s1z = -1e5, -1e5, 0.0
	local s2u, s2v, s2z = -1e5, -1e5, 0.0
	local s3u, s3v, s3z = -1e5, -1e5, 0.0
	if slot_n >= 1 then
		local h0 <const> = out_slots[1]
		s0u, s0v, s0z = h0.u + 0.5, h0.v - 1.0, h0.z_occ
	end
	if slot_n >= 2 then
		local h1 <const> = out_slots[2]
		s1u, s1v, s1z = h1.u + 0.5, h1.v - 1.0, h1.z_occ
	end
	if slot_n >= 3 then
		local h2 <const> = out_slots[3]
		s2u, s2v, s2z = h2.u + 0.5, h2.v - 1.0, h2.z_occ
	end
	if slot_n >= 4 then
		local h3 <const> = out_slots[4]
		s3u, s3v, s3z = h3.u + 0.5, h3.v - 1.0, h3.z_occ
	end

	if renderer._shd_release_pending then
		batch:add(lit.shd_release(stage_spr))
		renderer._shd_release_pending = false
	end
	renderer:_emit_env(batch, stage_spr, sun[1], sun[2], sun[3], tt, clock, horizon_y, center_u, vw, vh, rt_s, light_n, -1.0, s2u, s2v, s2z, inv_rx, s3u, s3v, inv_ry, 0.0, s0u, s0v, s0z, s1u, s1v, s1z, s3z, stg_rot)
	local stage_flags <const> = F_STAGE | F_TILE
	renderer:_add_param(batch, stage_spr, 0, 0, rt_s, stg_rot and 1.0 or 0.0)
	for si = 1, slot_n do
		local hs <const> = out_slots[si]
		renderer:_ensure_char_nrm(batch, hs.layers, hs.layer_n)
	end
	batch:add(push(G, stage_flags, stage_spr, ox, oy, 0))
	for si = 1, slot_n do
		local hs <const> = out_slots[si]
		local cfl <const> = F_CHAR | F_STAGE | (use_scale2 and F_SCALE2 or 0) | (hs.dim and F_DIM or 0)
		local clist <const> = hs.layers
		for li = 1, hs.layer_n do
			batch:add(push(G, cfl, clist[li][1], hs.u, hs.v, hs.z_occ, clist[li][2]))
		end
	end
	batch:add(lit.sky(rt_w, rt_h, stg_rot))
	batch:add(matclip.rect())

	-- Passes 2-4: Half-res Bloom (BRIGHT -> BLUR_H -> BLUR_V)
	renderer:_emit_bloom(batch, act_tw, act_th)

	-- Pass 5 (Swapchain Pass 1): highlight bevels + Bloom + TOD tone grade + Bayer dither + scale fit
	batch:pass(1)
	if cx1 > cx0 and cy1 > cy0 then
		batch:add(matclip.rect(cx1 - cx0, cy1 - cy0), cx0, cy0)
		batch:add(lit.post_geo(renderer._scene_geo))
		batch:add(lit.post_bloom(renderer._bloom_a))
		batch:add(lit.post(renderer._scene_col, sx, sy, rt_w, rt_h, scale / rt_s))
		batch:add(matclip.rect())
	end

	return slot_n, dais_u, dais_v
end

return stage_mod
