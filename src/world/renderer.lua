-- Single-pass forward 3D voxel-slice renderer directly onto Swapchain Pass 1.
-- Zero offscreen render targets: Pass 1 forward sun + hemisphere ambient + point lights +
-- world-space shadows/Contact AO + fog of war + normal-mapped material ramps + live 24h TOD grading across slices, ground/cliffs, 2D hero, and CreateScreen stage.
local collectgarbage <const> = collectgarbage
local math_abs <const> = math.abs
local math_ceil <const> = math.ceil
local math_cos <const> = math.cos
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sin <const> = math.sin
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local table_concat <const> = table.concat
local table_create <const> = table.create

local soluna <const> = require "soluna"
local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"
local sprites_mod <const> = require "world.sprites"
local tod_mod <const> = require "world.tod"
local scene_mod <const> = require "world.scene"
local fog_mod <const> = require "world.fog"
local hero_mod <const> = require "world.hero"
local entities_mod <const> = require "world.entities"
local stage_mod <const> = require "world.stage"
local S <const> = require "ui.signal"

global <const> none

local TWO_PI <const> = math_pi * 2.0
local STAGE_MAX_W <const> = 800
local STAGE_MAX_H <const> = 960

local MIN_PLAY_W <const> = 320
local MIN_PLAY_H <const> = 240
local MIN_ZOOM_W <const> = 240
local MIN_ZOOM_H <const> = 180
local PLAY_ZOOM_MIN <const> = 0.5
local PLAY_ZOOM_MAX <const> = 6.0
local PLAY_ZOOM_STEP <const> = 1.06
local PLAY_ZOOM_SPEED <const> = 16.0
local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local project_rot <const> = coords.project_rot
local unproject_rot <const> = coords.unproject_rot

-- Shader draw mode & flags matching clibs/lit/lit.glsl
local G <const> = 1
local G_NRM_SET <const> = 2
local F_CHAR <const> = 4
local F_GROUND_TILE <const> = 2048
local F_GROUND_SOIL <const> = 4096
local F_GROUND_SIDE <const> = 8192

local SLICE_MAX_BUDGET <const> = 130000
local MAX_LIGHTS <const> = 16
local RISE <const> = coords.RISE
local FOG_FADE_SEC <const> = 0.20

local function play_zoom_bounds(win_w, win_h)
	local min_s <const> = PLAY_ZOOM_MIN
	local max_s <const> = math_max(min_s, math_min(PLAY_ZOOM_MAX, win_w / MIN_ZOOM_W, win_h / MIN_ZOOM_H))
	return min_s, max_s
end

local function default_play_zoom(win_w)
	if win_w < 640 then
		return math_floor((win_w / 520) * 4.0 + 0.5) * 0.25
	end
	return math_max(1.0, math_floor((win_w / 1280) * 2.0 + 0.5) * 0.5)
end

local function wrap_angle(a)
	return ((a + math_pi) % TWO_PI) - math_pi
end

local function outer_fog_argb(tt)
	local day_mix <const> = math_max(0.0, math_min(1.0, tt.fog_day))
	local dusk_mix <const> = math_max(0.0, math_min(1.0, tt.fog_dusk))
	local ml_r <const> = 0.84 + (0.74 - 0.84) * dusk_mix
	local ml_g <const> = 0.87 + (0.67 - 0.87) * dusk_mix
	local ml_b <const> = 0.90 + (0.77 - 0.90) * dusk_mix
	local md_r <const> = 0.74 + (0.54 - 0.74) * dusk_mix
	local md_g <const> = 0.78 + (0.48 - 0.78) * dusk_mix
	local md_b <const> = 0.83 + (0.64 - 0.83) * dusk_mix
	local day_r <const> = ml_r + (md_r - ml_r) * 0.85
	local day_g <const> = ml_g + (md_g - ml_g) * 0.85
	local day_b <const> = ml_b + (md_b - ml_b) * 0.85
	local r <const> = math_floor((0.024 + (day_r - 0.024) * day_mix) * 255.0 + 0.5)
	local g <const> = math_floor((0.020 + (day_g - 0.020) * day_mix) * 255.0 + 0.5)
	local b <const> = math_floor((0.050 + (day_b - 0.050) * day_mix) * 255.0 + 0.5)
	return 0xff000000 | (r << 16) | (g << 8) | b
end

local Renderer <const> = {}
Renderer.__index = Renderer

function Renderer:adjust_zoom(dy)
	if not dy or dy == 0 or self.unsupported then
		return self._target_zoom
	end
	local min_s <const>, max_s <const> = play_zoom_bounds(self.win_w, self.win_h)
	local steps <const> = math_max(-6, math_min(6, dy))
	local next_z <const> = math_max(min_s, math_min(max_s, self._target_zoom * (PLAY_ZOOM_STEP ^ steps)))
	self._user_zoomed = true
	self._target_zoom = next_z
	return next_z
end

function Renderer:rotate_camera(delta_rad)
	if not delta_rad or delta_rad == 0 then
		return
	end
	self.cam_angle = wrap_angle(self.cam_angle + delta_rad)
	self._target_angle = self.cam_angle
end

function Renderer:reset_camera_angle()
	self._target_angle = 0.0
end

function Renderer:camera_octant()
	return math_floor(self.cam_angle / (math_pi * 0.25) + 0.5)
end

function Renderer:_add_param(batch, spr, a, b, c, d)
	batch:add(lit.param(0, a, b, spr))
	batch:add(lit.param(1, c, d, spr))
end

function Renderer:_eval_tod(hour)
	local tt <const> = self._tod
	if self._tod_hour ~= hour then
		tod_mod.eval(self._tod_data, hour, tt)
		self._tod_hour = hour
		local exp_g <const> = tt.expo ^ (1.0 / 2.2)
		local g <const> = tt.gain
		local egx <const>, egy <const>, egz <const> = exp_g * g[1], exp_g * g[2], exp_g * g[3]
		local lit_c <const>, sh_c <const> = tt.lit, tt.shade
		local emi <const> = tt.emi
		self._tod_egx = egx
		self._tod_egy = egy
		self._tod_egz = egz
		local sh_r <const>, sh_g <const>, sh_b <const> = sh_c[1] * egx, sh_c[2] * egy, sh_c[3] * egz
		self._tod_sd_r = lit_c[1] * egx - sh_r
		self._tod_sd_g = lit_c[2] * egy - sh_g
		self._tod_sd_b = lit_c[3] * egz - sh_b
		self._tod_sh_r = sh_r
		self._tod_sh_g = sh_g
		self._tod_sh_b = sh_b
		self._tod_emi_r = emi * egx
		self._tod_emi_g = emi * egy
		self._tod_emi_b = emi * egz
		self._tod_ao_str = 0.45 + 0.35 * tt.bg_lum
		local st <const> = tt.sh_tint
		self._tod_sh_tint_r = 0.58 * 0.50 + st[1] * 0.50
		self._tod_sh_tint_g = 0.64 * 0.50 + st[2] * 0.50
		self._tod_sh_tint_b = 0.80 * 0.50 + st[3] * 0.50
	end
	return tt
end

function Renderer:_push_lit_params(batch, spr, tt, sun_x, sun_y, sun_z, clock, light_n, horizon_y, center_x)
	local param <const> = lit.param
	batch:add(param(2, sun_x, sun_y, spr))
	batch:add(param(3, sun_z, tt.sat, spr))
	batch:add(param(4, self._tod_sd_r, self._tod_sd_g, spr))
	batch:add(param(5, self._tod_sd_b, light_n, spr))
	batch:add(param(6, self._tod_sh_r, self._tod_sh_g, spr))
	batch:add(param(7, self._tod_sh_b, tt.sh_str, spr))
	batch:add(param(8, self._tod_emi_r, self._tod_emi_g, spr))
	batch:add(param(9, self._tod_emi_b, clock, spr))
	if horizon_y ~= nil then
		local st <const> = tt.sh_tint
		batch:add(param(10, st[1], st[2], spr))
		batch:add(param(11, st[3], self._tod_ao_str, spr))
		batch:add(param(12, self._tod_egx, self._tod_egy, spr))
		batch:add(param(13, self._tod_egz, tt.vig, spr))
		batch:add(param(14, horizon_y, center_x, spr))
		batch:add(param(15, tt.fog_day, tt.fog_dusk, spr))
	end
end

function Renderer:ensure_world_assets()
	if self.world_ready then
		return true
	end
	collectgarbage("collect")
	local wpack <const> = sprites_mod.load_world()
	self._ground_spr = wpack.ground_spr
	self._ground_idx = wpack.ground_idx
	self._models = wpack.models
	self._model_list = wpack.model_list
	self._scale_groups = wpack.scale_groups
	self._slice_mat = wpack.slice_mat
	self._slice_step_ps = nil
	self.world_ready = true
	return true
end

function Renderer:load_assets()
	if self.ready then
		return true
	end
	local spack <const> = sprites_mod.load_stage()
	self._sheets = spack.sheets
	self._stages = spack.stages
	self._tod_data = tod_mod.load()
	self._gbuf_flush = lit.flush_gbuf()

	self:resize(self.win_w, self.win_h)
	self.ready = true
	self._set_ready(true)
	if soluna.platform ~= "wasm" then
		self:ensure_world_assets()
	end
	return true
end

function Renderer:resize(win_w, win_h)
	win_w = win_w or self.win_w
	win_h = win_h or self.win_h
	self.win_w = win_w
	self.win_h = win_h

	if win_w < MIN_PLAY_W or win_h < MIN_PLAY_H then
		self.unsupported = true
		return
	end
	self.unsupported = false

	local stage_def <const> = self._stages and stage_mod.resolve(self._stages) or nil
	local smw <const> = (stage_def and stage_def.w) or STAGE_MAX_W
	local smh <const> = STAGE_MAX_H
	local s = 1
	while (win_w // (s + 1)) >= 480 and (win_h // (s + 1)) >= 320 do
		s = s + 1
	end
	if win_w > smw * s or win_h > smh * s then
		s = math_max(s, win_w / smw, win_h / smh)
	end
	local vw <const> = math_max(MIN_ZOOM_W, math_min(smw, ((math_ceil(win_w / s - 1e-6) + 3) // 4) * 4))
	local vh <const> = math_max(MIN_ZOOM_H, math_min(smh, ((math_ceil(win_h / s - 1e-6) + 3) // 4) * 4))

	self.scale = s
	self.vw = vw
	self.vh = vh
	self.sx = math_floor((win_w - vw * s) * 0.5)
	self.sy = math_floor((win_h - vh * s) * 0.5)
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	self._set_scale(s)
	self._set_sx(self.sx)
	self._set_sy(self.sy)
	S.end_batch()
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	local z <const> = math_max(min_s, math_min(max_s, self._user_zoomed and self._target_zoom or default_play_zoom(win_w)))
	local pv <const> = self._play_view
	self._target_zoom = z
	self._play_zoom = z
	pv.scale = 1.0
	pv.proj_scale = z
	pv.vw = win_w
	pv.vh = win_h
	pv.sx = 0
	pv.sy = 0
end

function Renderer:cycle_tod()
	if not self._tod_data then
		return self.hour
	end
	self.hour = tod_mod.cycle(self._tod_data, self.hour)
	return self.hour
end

function Renderer:tod_preset_count()
	if not self._tod_data then
		return 0
	end
	return tod_mod.preset_count(self._tod_data)
end

function Renderer:tod_preset_hour(idx)
	if not self._tod_data then
		return self.hour
	end
	return tod_mod.preset_hour(self._tod_data, idx)
end

function Renderer:tod_nearest_preset(hour)
	if not self._tod_data then
		return 1
	end
	return tod_mod.nearest_preset(self._tod_data, hour)
end

function Renderer:screen_to_tile(mx, my)
	if not self.ready or self.unsupported or not self._scene then
		return nil, nil
	end
	local pv <const> = self._play_view
	local sx <const>, sy <const>, scale <const> = pv.sx, pv.sy, pv.scale
	local pw <const>, ph <const> = pv.vw * scale, pv.vh * scale
	if mx < sx or mx >= sx + pw or my < sy or my >= sy + ph then
		return nil, nil
	end
	local u <const> = (mx - sx) / scale
	local v <const> = (my - sy) / scale
	local fx <const>, fy <const> = unproject_rot(u, v, pv.vw, pv.vh, pv.cam_wx, pv.cam_wy, pv.ca, pv.sa, pv.proj_scale)
	local tx <const>, ty <const> = math_floor(fx + 0.5), math_floor(fy + 0.5)
	if tx >= 1 and tx < MAP_W and ty >= 0 and ty < MAP_H then
		return tx, ty
	end
	return nil, nil
end

function Renderer:_copy_terrain(src)
	local dst <const> = self._prev_terrain
	for i = 1, MAP_W * MAP_H do
		dst[i] = src[i] or 0
	end
end

function Renderer:_clear_scene_scratch()
	local model_list <const> = self._model_list
	if model_list then
		for i = 1, #model_list do
			local m <const> = model_list[i]
			m.count = 0
			local pl <const> = m.placements
			for k = 1, #pl do
				pl[k] = nil
			end
		end
	end
	local groups <const> = self._scale_groups
	if groups then
		for i = 1, #groups do
			local g <const> = groups[i]
			g.n = 0
			local gl <const> = g.list
			for k = 1, #gl do
				gl[k] = nil
			end
		end
	end
	local z_buckets <const> = self._z_buckets
	if z_buckets then
		for _, zl in pairs(z_buckets) do
			zl.n = 0
			for k = 1, #zl do
				zl[k] = nil
			end
		end
	end
	local z_list <const> = self._z_list
	if z_list then
		for i = 1, #z_list do
			z_list[i] = nil
		end
	end
	local sel_pool <const> = self._sel_pool
	if sel_pool then
		for i = 1, MAX_LIGHTS do
			sel_pool[i] = nil
		end
	end
end

function Renderer:sync_world(snap)
	if not self.ready or not self.world_ready or not snap or not snap.world or not snap.world.ready then
		return
	end
	local world <const> = snap.world
	local level_changed <const> = (world.dnum ~= self._dnum or world.dlevel ~= self._dlevel)
	local terrain_changed <const> = level_changed or (world.terrain_ver ~= self._terrain_ver) or (self._scene == nil)

	if terrain_changed then
		local patched, doors_changed = false, false
		if not level_changed and self._scene then
			patched, doors_changed = scene_mod.try_update_doors(self._scene, self._models, world, self._prev_terrain)
		end
		if not patched then
			self:_clear_scene_scratch()
			self._scene = scene_mod.build(self._models, self._ground_idx, world)
			self._shadow_dirty = true
		elseif doors_changed then
			self._shadow_dirty = true
		end
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self:_copy_terrain(world.terrain)
	end

	local vis_ver <const> = world.vis_ver or 0
	local vis_changed <const> = terrain_changed or (vis_ver ~= self._last_world_vis_ver)
	self._last_world_vis_ver = vis_ver
	self._terrain_ref = world.terrain

	if self._hero:sync(world.hero, level_changed, world.vis, vis_changed) then
		self._snap_cam = true
	end

	if terrain_changed then
		self._applied_vis_seq = -1
	end
end

function Renderer:_add_bucket_prop(z_buckets, z_list, zn, bz, item)
	local list = z_buckets[bz]
	if not list then
		list = { n = 0, z = bz }
		z_buckets[bz] = list
	end
	if list.n == 0 then
		zn = zn + 1
		z_list[zn] = list
	end
	local k <const> = list.n + 1
	list.n = k
	list[k] = item
	return zn
end

function Renderer:_sync_slice_steps(ps)
	if self._slice_step_ps == ps or not self._scale_groups then
		return
	end
	local groups <const> = self._scale_groups
	for i = 1, #groups do
		local g <const> = groups[i]
		g.step:set(0, math_floor(g.rise * ps * 256 + 0.5) / 256)
	end
	self._slice_step_ps = ps
end

function Renderer:_rebuild_shadow(sun)
	local sc <const> = self._scene
	if not sc or not self._ground_spr then
		return
	end
	local grounds <const> = sc.grounds
	local gx <const>, gy <const> = self._sh_gx, self._sh_gy
	local gn = 0
	for i = 1, #grounds do
		local o <const> = grounds[i]
		if not o.soil then
			gn = gn + 1
			gx[gn] = o.x
			gy[gn] = o.y
		end
	end
	local props <const> = sc.props
	local px <const>, py <const> = self._sh_px, self._sh_py
	local pz0 <const>, pz1 <const> = self._sh_pz0, self._sh_pz1
	local prx <const>, pry <const> = self._sh_prx, self._sh_pry
	local prot <const>, pkind <const> = self._sh_prot, self._sh_pkind
	local pn = 0
	for i = 1, #props do
		local b <const> = props[i]
		local m <const> = b.model
		local kind <const> = m.sh_kind
		if kind and kind > 0 then
			pn = pn + 1
			px[pn] = b.x
			py[pn] = b.y
			pz0[pn] = b.z + m.sh_z0
			pz1[pn] = b.z + m.sh_z1
			prx[pn] = m.sh_rx
			pry[pn] = m.sh_ry
			prot[pn] = b.rot
			pkind[pn] = kind
		end
	end
	self._sh_upload = lit.build_shadow(gx, gy, gn, px, py, pz0, pz1, prx, pry, prot, pkind, pn,
		sun[1], sun[2], sun[3], self._ground_spr)
	self._shadow_dirty = false
	self._sh_sun_x = sun[1]
	self._sh_sun_y = sun[2]
	self._sh_sun_z = sun[3]
end

function Renderer:_draw_world(batch, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, tt, sun_x, sun_y, sun_z, sun_w, clock)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local sc <const> = self._scene
	local fog <const> = self._fog
	batch:add(matquad.quad(vw, vh, outer_fog_argb(tt)), 0, 0)
	local rim_cn <const> = fog.rim_chunk_n
	if not fog.has_exp or rim_cn == 0 then
		return
	end
	self:_sync_slice_steps(ps)

	local chunks <const> = sc.chunks
	local rim_chunks <const> = fog.rim_chunks
	local gm_x <const>, gm_y <const> = 56 * ps, 64 * ps

	local X <const> = 35.5 * (ca - sa)
	local Y <const> = -35.5 * (ca + sa)
	local side_x_idx <const> = Y < 0 and 0 or 1
	local side_y_idx <const> = X > 0 and 2 or 3
	local side_x_bit <const> = 1 << side_x_idx
	local side_y_bit <const> = 1 << side_y_idx
	local side_x_flag <const> = F_GROUND_SIDE | (side_x_idx << 14)
	local side_y_flag <const> = F_GROUND_SIDE | (side_y_idx << 14)

	local gbuf_str <const> = self._gbuf_str
	local gn = 0
	local push <const> = lit.push
	local gspr <const> = self._ground_spr

	local z_buckets <const> = self._z_buckets
	local z_list <const> = self._z_list
	local zn = 0
	local slice_budget = SLICE_MAX_BUDGET

	for rci = 1, rim_cn do
		local ch <const> = chunks[rim_chunks[rci]]
		if ch then
			local u00 <const>, v00 <const> = project_rot(ch.min_x, ch.min_y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
			local u10 <const>, v10 <const> = project_rot(ch.max_x, ch.min_y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
			local u01 <const>, v01 <const> = project_rot(ch.min_x, ch.max_y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
			local u11 <const>, v11 <const> = project_rot(ch.max_x, ch.max_y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
			local pad_x <const> = ch.max_rx * ps + 2
			local pad_top <const> = (ch.max_ry + ch.max_top) * ps + 2
			local pad_bot <const> = (ch.max_ry + ch.max_bot) * ps + 2
			local cu0 <const> = math_min(u00, u10, u01, u11) - pad_x
			local cu1 <const> = math_max(u00, u10, u01, u11) + pad_x
			local cv0 <const> = math_min(v00, v10, v01, v11) - pad_top
			local cv1 <const> = math_max(v00, v10, v01, v11) + pad_bot
			if cu1 > 0 and cu0 < vw and cv1 > 0 and cv0 < vh then
				local inside <const> = (cu0 >= 0 and cu1 <= vw and cv0 >= 0 and cv1 <= vh)
				local grounds <const> = ch.grounds
				for i = 1, #grounds do
					local o <const> = grounds[i]
					if fog:is_ground_visible(o.x, o.y) then
						local sx <const>, sy <const> = project_rot(o.x, o.y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
						if inside or (sx > -gm_x and sx < vw + gm_x and sy > -gm_y and sy < vh + gm_y) then
							gn = gn + 1
							gbuf_str[gn] = push(G, o.soil and F_GROUND_SOIL or F_GROUND_TILE, gspr, sx, sy, 0, o.tid, o.wpack)
							local cm <const> = o.cliff_mask
							if cm ~= 0 then
								if (cm & side_x_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(G, side_x_flag, gspr, sx, sy, 0, 0, 0)
								end
								if (cm & side_y_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(G, side_y_flag, gspr, sx, sy, 0, 0, 0)
								end
							end
						end
					end
				end

				local props <const> = ch.props
				for i = 1, #props do
					local b <const> = props[i]
					local m <const> = b.model
					if fog:is_prop_visible(b.x, b.y, m.wide) then
						if slice_budget >= m.layers then
							local sx <const>, sy <const> = project_rot(b.x, b.y, b.z, vw, vh, cam_wx, cam_wy, ca, sa, ps)
							if inside
								or (sx > -2 - m.rx * ps
									and sx < vw + 2 + m.rx * ps
									and sy > -2 - (m.ry + m.bot) * ps
									and sy < vh + 2 + (m.ry + m.top) * ps) then
								slice_budget = slice_budget - m.layers
								b.sx = sx
								b.sy = sy
								local mc <const> = m.count + 1
								m.count = mc
								m.placements[mc] = b
							end
						end
					end
				end
			end
		end
	end

	local model_list <const> = self._model_list
	for mi = 1, #model_list do
		local m <const> = model_list[mi]
		local mc <const> = m.count
		if mc > 0 then
			local pl <const> = m.placements
			for i = 1, mc do
				local b <const> = pl[i]
				zn = self:_add_bucket_prop(z_buckets, z_list, zn, b.z, b)
			end
			m.count = 0
		end
	end

	local pools <const> = sc.pools
	local lamp_g <const>, win_g <const> = tt.lamp_g, tt.win_g
	local light_n = 0
	if lamp_g >= 0.025 or win_g >= 0.025 then
		local sel_pool <const> = self._sel_pool
		local sel_score <const> = self._sel_score
		local sel_rx <const> = self._sel_rx
		local sel_ry <const> = self._sel_ry
		local sel_inten <const> = self._sel_inten
		local half_vw <const>, half_vh <const> = vw * 0.5, vh * 0.5
		local k_u <const>, k_v <const>, k_z <const> = 35.5 * ps, 17.75 * ps, RISE * ps
		for i = 1, #pools do
			local p <const> = pools[i]
			local g <const> = (p.kind == 3) and win_g or lamp_g
			if g >= 0.025 and fog:is_near_exp(p.wx, p.wy, true) then
				local flk = 1.0
				if p.kind == 2 then
					flk = 1.0 + 0.06 * math_sin(clock * 14 + p.tick) + 0.04 * math_sin(clock * 27)
				elseif p.kind == 1 then
					flk = 1.0 + 0.025 * math_sin(clock * 6 + p.tick)
				end
				local inten <const> = p.inten * g * flk
				if inten * (1.0 + p.inner) >= 0.03 then
					local dx <const>, dy <const> = p.wx - cam_wx, p.wy - cam_wy
					local rx <const> = ca * dx - sa * dy
					local ry <const> = sa * dx + ca * dy
					local lu <const> = half_vw + k_u * (rx - ry)
					local lv <const> = half_vh + k_v * (rx + ry) - k_z * p.wz
					local r <const> = p.radius
					local sx_pad <const> = 51.0 * r * ps
					local max_dz <const> = r * 1.7
					local sy_down <const> = (25.2 * r + RISE * math_min(max_dz, math_max(0.0, p.wz + 0.95))) * ps
					local sy_up <const> = (25.2 * r + RISE * math_min(max_dz, math_max(0.0, 3.25 - p.wz))) * ps
					if lu + sx_pad > 0 and lu - sx_pad < vw and lv + sy_down > 0 and lv - sy_up < vh then
						local score <const> = dx * dx + dy * dy + (p.kind == 3 and 4.0 or 0.0)
						local pos = 0
						if light_n < MAX_LIGHTS then
							light_n = light_n + 1
							pos = light_n
						elseif score < sel_score[MAX_LIGHTS] then
							pos = MAX_LIGHTS
						end
						if pos > 0 then
							while pos > 1 and sel_score[pos - 1] > score do
								sel_score[pos] = sel_score[pos - 1]
								sel_pool[pos] = sel_pool[pos - 1]
								sel_rx[pos] = sel_rx[pos - 1]
								sel_ry[pos] = sel_ry[pos - 1]
								sel_inten[pos] = sel_inten[pos - 1]
								pos = pos - 1
							end
							sel_score[pos] = score
							sel_pool[pos] = p
							sel_rx[pos] = rx
							sel_ry[pos] = ry
							sel_inten[pos] = inten
						end
					end
				end
			end
		end
	end

	self:_add_param(batch, gspr, ca, sa, ps, 0)
	self:_push_lit_params(batch, gspr, tt, sun_x, sun_y, sun_z, clock, light_n)
	local param <const> = lit.param
	batch:add(param(10, cam_wx, cam_wy, gspr))
	batch:add(param(11, ca, sa, gspr))
	batch:add(param(12, self._tod_sh_tint_r, self._tod_sh_tint_g, gspr))
	batch:add(param(13, self._tod_sh_tint_b, self._tod_ao_str, gspr))
	batch:add(param(14, 1.0 / vh, self._fog_blend, gspr))
	batch:add(param(15, tt.fog_day, tt.fog_dusk, gspr))
	batch:add(param(16, vw * 0.5, vh * 0.5, gspr))
	batch:add(param(17, 1.0 / (71.0 * ps), 1.0 / (35.5 * ps), gspr))
	if char_n > 0 then
		local hero <const> = self._hero
		batch:add(param(18, hero.x - sun_w[1] * 0.05, hero.y - sun_w[2] * 0.05, gspr))
		batch:add(param(19, char_gz, 1.0, gspr))
	else
		batch:add(param(18, 0.0, 0.0, gspr))
		batch:add(param(19, 0.0, 0.0, gspr))
	end
	local fog_upload <const> = self._fog_upload
	if fog_upload ~= nil then
		batch:add(fog_upload)
		self._fog_upload = nil
	end
	local sh_upload <const> = self._sh_upload
	if sh_upload ~= nil then
		batch:add(sh_upload)
		self._sh_upload = nil
	end
	if light_n > 0 then
		local light_fn <const> = lit.light
		local egx <const>, egy <const>, egz <const> = self._tod_egx, self._tod_egy, self._tod_egz
		local sel_pool <const> = self._sel_pool
		local sel_rx <const> = self._sel_rx
		local sel_ry <const> = self._sel_ry
		local sel_inten <const> = self._sel_inten
		for i = 1, light_n do
			local p <const> = sel_pool[i]
			sel_pool[i] = nil
			local col <const> = p.col
			local inten <const> = sel_inten[i]
			batch:add(light_fn(i - 1, sel_rx[i], sel_ry[i], p.wz, p.inv_r2,
				col[1] * inten * egx, col[2] * inten * egy, col[3] * inten * egz, p.inner, gspr))
		end
	end
	if gn > 0 then
		for i = gn + 1, self._last_gbuf_n do
			gbuf_str[i] = nil
		end
		self._last_gbuf_n = gn
		batch:add(table_concat(gbuf_str, "", 1, gn))
	end

	if char_n > 0 then
		local clist <const> = self._hero.layers
		for i = 1, char_n do
			batch:add(push(G_NRM_SET, 0, clist[i][2], 0, 0, 0))
			batch:add(push(G, F_CHAR, clist[i][1], char_fu, char_fv, char_gz))
		end
	end
	batch:depth()
	batch:add(self._gbuf_flush)

	local scale_groups <const> = self._scale_groups
	local slice_mat <const> = self._slice_mat
	local slice_z_fn <const> = lit.slice_z
	for zi = 1, zn do
		local list <const> = z_list[zi]
		local d <const> = (list.z + 2.0) / 6.5
		batch:depth(d)
		if light_n > 0 then
			batch:add(slice_z_fn(list.z))
		end
		for i = 1, list.n do
			local b <const> = list[i]
			local g <const> = b.model.group
			local g_idx <const> = g.n + 1
			g.n = g_idx
			g.list[g_idx] = b
		end
		for gi = 1, #scale_groups do
			local g <const> = scale_groups[gi]
			if g.n > 0 then
				local s <const> = batch:mark()
				for i = 1, g.n do
					local b <const> = g.list[i]
					local m <const> = b.model
					batch:layer(ps, angle + b.rot, b.sx, b.sy - (m.z + m.layers - 0.5) * m.rise * ps)
					batch:add(m.slices[m.layers] | slice_mat)
					batch:layer()
				end
				local e <const> = batch:mark()
				g.n = 0
				local cur_s, cur_e = s, e
				while true do
					local ns <const> = batch:mark()
					if batch:transform(cur_s, cur_e, g.step) == 0 then
						break
					end
					cur_s, cur_e = ns, batch:mark()
				end
			end
		end
		list.n = 0
	end
	if zn > 0 then
		batch:depth()
	end
end

function Renderer:stage_dais_anchor(role_code, origin_y)
	return stage_mod.dais_anchor(self._stages, role_code, self.vw, self.vh, origin_y)
end

function Renderer:draw_stage(batch, params, clock, out_slots)
	return stage_mod.draw(self, batch, params, clock, out_slots)
end

function Renderer:hero_nav_state()
	local hero <const> = self._hero
	return hero:remaining_dist(), hero.tx, hero.ty
end

function Renderer:is_animating()
	if not self.ready or not self.world_ready or self.unsupported or not self._scene then
		return false
	end
	if self._snap_cam or self._cam_moving or self._fog_fade < 1.0 then
		return true
	end
	if self._hero.action ~= "idle" or self._hero:remaining_dist() > 1e-4 then
		return true
	end
	if math_abs(wrap_angle(self._target_angle - self.cam_angle)) >= 0.0005 then
		return true
	end
	return math_abs(self._target_zoom - self._play_zoom) >= 0.0008 * self._target_zoom
end

function Renderer:draw(batch, snap, dt, clock, key_held, want_run)
	if not self.ready or not self.world_ready or self.unsupported or not self._scene or not snap or not snap.world or not snap.world.ready then
		return false
	end

	local hero <const> = self._hero
	hero:update(dt, key_held, want_run)

	local vis_seq <const> = hero.active_vis_seq
	if vis_seq ~= self._applied_vis_seq and hero.active_vis and self._terrain_ref then
		local snap_fog <const> = self._snap_cam or (self._fog_seq == 0)
		self._applied_vis_seq = vis_seq
		self._fog_seq = self._fog_seq + 1
		self._fog.vis_ver = self._fog_seq
		self._fog:rebuild(self._terrain_ref, hero.active_vis)
		if snap_fog then
			self._fog_upload = self._fog:build_upload(self._ground_spr, -1.0)
			self._fog_fade = 1.0
			self._fog_blend = 1.0
		else
			self._fog_upload = self._fog:build_upload(self._ground_spr, self._fog_blend)
			self._fog_fade = 0.0
			self._fog_blend = 0.0
		end
	elseif self._fog_fade < 1.0 then
		local f <const> = math_min(1.0, self._fog_fade + math_min(dt, 0.05) / FOG_FADE_SEC)
		self._fog_fade = f
		local inv <const> = 1.0 - f
		self._fog_blend = 1.0 - inv * inv
	end

	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local sc <const> = self._scene
	local targeting <const> = snap.prompt and snap.prompt.targeting == true
	local curs_tx, curs_ty
	if targeting then
		local cx_raw <const>, cy_raw <const> = snap.curs_x, snap.curs_y
		if cx_raw and cy_raw and cx_raw >= 0 and cx_raw < MAP_W and cy_raw >= 0 and cy_raw < MAP_H then
			curs_tx, curs_ty = cx_raw, cy_raw
		end
	end

	local target_wx <const> = math_max(0, math_min(MAP_W - 1, curs_tx or hero.x))
	local target_wy <const> = math_max(0, math_min(MAP_H - 1, curs_ty or hero.y))
	if self._snap_cam then
		self._cam_wx = target_wx
		self._cam_wy = target_wy
		self._snap_cam = false
		self._cam_moving = false
	else
		local k <const> = 1 - math_exp(-dt * 10.0)
		local dwx <const> = target_wx - self._cam_wx
		local dwy <const> = target_wy - self._cam_wy
		if math_abs(dwx) < 0.0005 and math_abs(dwy) < 0.0005 then
			self._cam_wx = target_wx
			self._cam_wy = target_wy
			self._cam_moving = false
		else
			self._cam_wx = self._cam_wx + dwx * k
			self._cam_wy = self._cam_wy + dwy * k
			self._cam_moving = true
		end
	end

	local adiff <const> = wrap_angle(self._target_angle - self.cam_angle)
	if math_abs(adiff) < 0.0005 then
		self.cam_angle = self._target_angle
	else
		self.cam_angle = wrap_angle(self.cam_angle + adiff * (1 - math_exp(-dt * 14.0)))
	end

	local zdiff <const> = self._target_zoom - self._play_zoom
	if zdiff ~= 0 then
		local z <const> = math_abs(zdiff) < 0.0008 * self._target_zoom
			and self._target_zoom
			or (self._play_zoom + zdiff * (1 - math_exp(-dt * PLAY_ZOOM_SPEED)))
		self._play_zoom = z
		pv.proj_scale = z
	end

	local cam_wx <const>, cam_wy <const> = self._cam_wx, self._cam_wy
	local angle <const> = self.cam_angle
	local ca <const>, sa <const> = math_cos(angle), math_sin(angle)
	pv.cam_wx = cam_wx
	pv.cam_wy = cam_wy
	pv.cam_angle = angle
	pv.ca = ca
	pv.sa = sa

	local tt <const> = self:_eval_tod(self.hour)
	local sun <const> = tt.sun
	if self._shadow_dirty
		or math_abs(sun[1] - self._sh_sun_x) + math_abs(sun[2] - self._sh_sun_y) + math_abs(sun[3] - self._sh_sun_z) > 0.005 then
		self:_rebuild_shadow(sun)
	end
	local sun_rx <const> = ca * sun[1] - sa * sun[2]
	local sun_ry <const> = sa * sun[1] + ca * sun[2]

	local ps <const> = pv.proj_scale or 1.0
	local char_n <const>, char_fu <const>, char_fv <const>, char_gz <const> =
		hero:collect_layers(self._sheets, sc.cells, vw, vh, cam_wx, cam_wy, ca, sa, ps)

	-- Single main Swapchain Pass 1 (activated by Soluna batch:reset): forward-lit ground, hero, slices, and entities
	self:_draw_world(batch, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, tt, sun_rx, sun_ry, sun[3], sun, clock)

	local cx0 <const> = math_max(0, pv.sx)
	local cy0 <const> = math_max(0, pv.sy)
	local cx1 <const> = math_min(self.win_w, math_floor(pv.sx + vw * pv.scale + 0.5))
	local cy1 <const> = math_min(self.win_h, math_floor(pv.sy + vh * pv.scale + 0.5))
	if cx1 > cx0 and cy1 > cy0 then
		batch:add(matclip.rect(cx1 - cx0, cy1 - cy0), cx0, cy0)
		self._entities:draw(batch, snap.world, pv, curs_tx, curs_ty, self._fog.vis)
		batch:add(matclip.rect())
	end
	return true
end

local renderer_mod <const> = {}

local function init_play_state(self)
	self._scene = nil
	self._dnum = nil
	self._dlevel = nil
	self._terrain_ver = nil
	self._terrain_ref = nil
	self._last_world_vis_ver = -1
	self._applied_vis_seq = -1
	self._fog_seq = 0
	self._fog_upload = nil
	self._fog_fade = 1.0
	self._fog_blend = 1.0
	self._shadow_dirty = true
	self._sh_upload = nil
	self._sh_sun_x = 99.0
	self._sh_sun_y = 99.0
	self._sh_sun_z = 99.0
	local prev <const> = self._prev_terrain
	for i = 1, MAP_W * MAP_H do
		prev[i] = 0
	end
	self._fog = fog_mod.new()
	self._hero = hero_mod.new()
	self._entities = entities_mod.new()
	self.cam_angle = 0.0
	self._target_angle = 0.0
	self._cam_wx = 0.0
	self._cam_wy = 0.0
	self._snap_cam = true
	self._cam_moving = false
end

function Renderer:reset_play_state()
	self:_clear_scene_scratch()
	init_play_state(self)
end

function renderer_mod.new(win_w, win_h)
	local self <const> = setmetatable(table_create(0, 64), Renderer)
	self.ready = false
	self.world_ready = false
	self.unsupported = false
	self.win_w = win_w or 1280
	self.win_h = win_h or 720
	self._slice_step_ps = nil
	self._gbuf_flush = nil
	self.scale = 2
	self.vw = 640
	self.vh = 360
	self.sx = 0
	self.sy = 0
	local vw_sig <const>, set_vw <const> = S.signal(0)
	local vh_sig <const>, set_vh <const> = S.signal(0)
	local scale_sig <const>, set_scale <const> = S.signal(1)
	local sx_sig <const>, set_sx <const> = S.signal(0)
	local sy_sig <const>, set_sy <const> = S.signal(0)
	local ready_sig <const>, set_ready <const> = S.signal(false)
	self.vw_sig = vw_sig
	self.vh_sig = vh_sig
	self.scale_sig = scale_sig
	self.sx_sig = sx_sig
	self.sy_sig = sy_sig
	self.ready_sig = ready_sig
	self._set_vw = set_vw
	self._set_vh = set_vh
	self._set_scale = set_scale
	self._set_sx = set_sx
	self._set_sy = set_sy
	self._set_ready = set_ready
	self.hour = 15.0
	self._play_zoom = 1.0
	self._target_zoom = 1.0
	self._user_zoomed = false
	self._play_view = {
		scale = 1.0, proj_scale = 1.0, vw = 1280, vh = 720,
		sx = 0, sy = 0, cam_wx = 0, cam_wy = 0, cam_angle = 0, ca = 1, sa = 0,
	}

	self._ground_spr = nil
	self._ground_idx = nil
	self._models = nil
	self._model_list = nil
	self._scale_groups = nil
	self._slice_mat = nil
	self._sheets = nil
	self._stages = nil
	self._tod_data = nil
	self._tod = tod_mod.new_state()
	self._tod_hour = nil
	self._tod_egx = 1.0
	self._tod_egy = 1.0
	self._tod_egz = 1.0
	self._tod_sd_r = 0.0
	self._tod_sd_g = 0.0
	self._tod_sd_b = 0.0
	self._tod_sh_r = 1.0
	self._tod_sh_g = 1.0
	self._tod_sh_b = 1.0
	self._tod_emi_r = 1.0
	self._tod_emi_g = 1.0
	self._tod_emi_b = 1.0
	self._tod_ao_str = 0.80
	self._tod_sh_tint_r = 0.63
	self._tod_sh_tint_g = 0.70
	self._tod_sh_tint_b = 0.88
	self._sh_gx = table_create(1024, 0)
	self._sh_gy = table_create(1024, 0)
	self._sh_px = table_create(1024, 0)
	self._sh_py = table_create(1024, 0)
	self._sh_pz0 = table_create(1024, 0)
	self._sh_pz1 = table_create(1024, 0)
	self._sh_prx = table_create(1024, 0)
	self._sh_pry = table_create(1024, 0)
	self._sh_prot = table_create(1024, 0)
	self._sh_pkind = table_create(1024, 0)
	self._prev_terrain = table_create(MAP_W * MAP_H, 0)
	self._gbuf_str = table_create(1024, 0)
	self._last_gbuf_n = 0
	self._z_buckets = table_create(0, 16)
	self._z_list = table_create(16, 0)
	self._sel_pool = table_create(MAX_LIGHTS, 0)
	self._sel_score = table_create(MAX_LIGHTS, 0)
	self._sel_rx = table_create(MAX_LIGHTS, 0)
	self._sel_ry = table_create(MAX_LIGHTS, 0)
	self._sel_inten = table_create(MAX_LIGHTS, 0)
	init_play_state(self)

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
