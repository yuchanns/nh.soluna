-- Multi-pass 3D voxel-slice GPU lighting, bloom, and scenic Fog-of-War renderer for NetHack 5.0.
-- Supports continuous 360-degree camera orbit with instanced slice rendering while keeping
-- CreateScreen's eye-level mountain-gate stage renderer intact.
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
local MAX_W <const> = 1920
local MAX_H <const> = 1080

local MIN_PLAY_W <const> = 320
local MIN_PLAY_H <const> = 240
local MIN_ZOOM_W <const> = 240
local MIN_ZOOM_H <const> = 180
local PLAY_ZOOM_MIN <const> = 0.5
local PLAY_ZOOM_MAX <const> = 6.0
local PLAY_ZOOM_STEP <const> = 1.12
local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
local RISE <const> = coords.RISE
local project_rot <const> = coords.project_rot
local unproject_rot <const> = coords.unproject_rot

-- Shader pass modes & ground flags matching clibs/lit/lit.glsl
local G <const> = 1
local G_NRM <const> = 2
local DROP <const> = 6
local LAMP <const> = 8
local LIT <const> = 9
local BRIGHT <const> = 10
local BLUR_H <const> = 11
local BLUR_V <const> = 12
local GRADE <const> = 13
local FOG_BLUR_H <const> = 16
local FOG_BLUR_V <const> = 17
local HERO_LIT <const> = 18

local F_CHAR <const> = 4
local F_GROUND_TILE <const> = 2048
local F_GROUND_SOIL <const> = 4096
local F_GROUND_SIDE <const> = 8192

local PUT <const> = 0
local MAX <const> = 1
local ADD <const> = 2
local GBUF <const> = 3
local GNRM <const> = 4

local SLICE_MAX_BUDGET <const> = 130000
local FOG_W <const> = fog_mod.FOG_W
local FOG_H <const> = fog_mod.FOG_H
local FOG_OX <const> = fog_mod.FOG_OX
local FOG_OY <const> = fog_mod.FOG_OY
local HERO_TW <const> = 80
local HERO_TH <const> = 80
local HERO_AX <const> = 40
local HERO_AY <const> = 68
local GRID_NX <const> = 8
local GRID_NY <const> = 8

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

local function play_zoom_bounds(win_w, win_h)
	local min_s <const> = PLAY_ZOOM_MIN
	local max_s <const> = math_max(min_s, math_min(PLAY_ZOOM_MAX, win_w / MIN_ZOOM_W, win_h / MIN_ZOOM_H))
	return min_s, max_s
end

local function default_play_zoom(win_w, win_h)
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	local s
	if win_w < 640 then
		s = math_floor((win_w / 520) * 4.0 + 0.5) * 0.25
	else
		s = math_max(1.0, math_floor((win_w / 1280) * 2.0 + 0.5) * 0.5)
	end
	return math_max(min_s, math_min(max_s, s))
end

local function wrap_angle(a)
	return ((a + math_pi) % TWO_PI) - math_pi
end

local Renderer <const> = {}
Renderer.__index = Renderer

function Renderer:_apply_play_zoom(zoom)
	local win_w <const>, win_h <const> = self.win_w, self.win_h
	local max_w <const>, max_h <const> = self._target_w, self._target_h
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	local z <const> = math_max(min_s, math_min(max_s, zoom))
	-- Keep native target resolution when zooming in (proj_s scales 3D slices & ground cleanly);
	-- only upscale via blit_s if the window grows beyond the startup target allocation.
	local blit_s <const> = math_max(1.0, win_w / max_w, win_h / max_h)
	local proj_s <const> = z / blit_s
	local vw <const> = math_min(max_w, math_max(MIN_ZOOM_W, ((math_ceil(win_w / blit_s - 1e-6) + 3) // 4) * 4))
	local vh <const> = math_min(max_h, math_max(MIN_ZOOM_H, ((math_ceil(win_h / blit_s - 1e-6) + 3) // 4) * 4))
	local pv <const> = self._play_view
	local changed <const> = (vw ~= pv.vw or vh ~= pv.vh
		or math_abs(blit_s - pv.scale) > 1e-5
		or math_abs(proj_s - pv.proj_scale) > 1e-5)
	self._play_zoom = z
	pv.scale = blit_s
	pv.proj_scale = proj_s
	pv.vw = vw
	pv.vh = vh
	pv.hw = vw // 2
	pv.hh = vh // 2
	pv.fw = vw // 4
	pv.fh = vh // 4
	pv.sx = math_floor((win_w - vw * blit_s) * 0.5)
	pv.sy = math_floor((win_h - vh * blit_s) * 0.5)
	if changed then
		self._gbuf_cached = false
		self._drop_cached = false
	end
end

function Renderer:adjust_zoom(dy)
	if not dy or dy == 0 or self.unsupported then
		return self._play_zoom
	end
	local steps <const> = math_max(-4, math_min(4, dy))
	local raw <const> = self._play_zoom * (PLAY_ZOOM_STEP ^ steps)
	local nearest_half <const> = math_floor(raw * 2.0 + 0.5) * 0.5
	local next_z <const> = math_abs(raw - nearest_half) <= 0.03 and nearest_half or raw
	self._user_zoomed = true
	self:_apply_play_zoom(next_z)
	return self._play_zoom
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

function Renderer:_new_target(w, h, color)
	local pass, sprite = soluna.target { width = w, height = h, color0 = color }
	return { pass = pass, sprite = sprite }
end

function Renderer:_texs(list)
	local dummy <const> = self._dummy
	local t <const> = table_create(7, 0)
	for i = 1, 7 do
		t[i] = lit.tex((list[i] or dummy).sprite)
	end
	return table_concat(t)
end

function Renderer:_add_param(batch, slot, k, a, b, c, d)
	local spr <const> = self._dummy.sprite
	batch:add(lit.param(slot, k * 2, a, b, spr))
	batch:add(lit.param(slot, k * 2 + 1, c, d, spr))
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

	if not self._dummy then
		local tw <const> = math_min(MAX_W, math_max(MIN_PLAY_W, ((self.win_w + 3) // 4) * 4))
		local th <const> = math_min(MAX_H, math_max(MIN_PLAY_H, ((self.win_h + 3) // 4) * 4))
		local hw <const>, hh <const> = tw // 2, th // 2
		self._target_w = tw
		self._target_h = th
		self._dummy = self:_new_target(4, 4)
		lit.set_flush(self._dummy.sprite)
		local gpass <const>, gdep <const>, galb <const>, gnrm <const>, gemi <const> = soluna.target {
			width = tw,
			height = th,
			colors = 4,
			color1 = "dontcare",
			color2 = "dontcare",
			color3 = "dontcare",
			depth = 0,
		}
		self._gpass = gpass
		self._dep = { sprite = gdep }
		self._alb = { sprite = galb }
		self._nrm = { sprite = gnrm }
		self._emi = { sprite = gemi }
		local hpass <const>, hdep <const>, halb <const>, hnrm <const>, hemi <const> = soluna.target {
			width = HERO_TW,
			height = HERO_TH,
			colors = 4,
			color1 = "dontcare",
			color2 = "dontcare",
			color3 = "dontcare",
			depth = 0,
		}
		self._hpass = hpass
		self._h_dep = { sprite = hdep }
		self._h_alb = { sprite = halb }
		self._h_nrm = { sprite = hnrm }
		self._h_emi = { sprite = hemi }
		self._drop = self:_new_target(hw, hh)
		self._lit_buf = self:_new_target(tw, th)
		self._bloom_a = self:_new_target(hw, hh)
		self._bloom_b = self:_new_target(hw, hh)
		self._fog_a = self:_new_target(FOG_W, FOG_H)
		self._fog_b = self:_new_target(FOG_W, FOG_H)

		self._tex_none = self:_texs {}
		self._tex_drop = self:_texs { self._dep, self._h_dep, self._dummy, self._fog_a }
		self._tex_lamp = self:_texs { self._dep, self._h_dep, self._nrm, self._dummy, self._fog_a }
		self._tex_lit = self:_texs { self._dep, self._alb, self._nrm, self._drop, self._emi, self._bloom_a }
		self._tex_hero_lit = self:_texs { self._dep, self._h_dep, self._h_alb, self._h_nrm, self._h_emi, self._bloom_a }
		self._tex_bright = self:_texs { self._lit_buf, self._emi, self._dummy, self._dep }
		self._tex_blur_h = self:_texs { self._bloom_a }
		self._tex_blur_v = self:_texs { self._bloom_b }
		self._tex_fog_h = self:_texs { self._fog_a }
		self._tex_fog_v = self:_texs { self._fog_b }
		self._tex_grade = self:_texs { self._lit_buf, self._bloom_a, self._fog_a, self._dep }
	end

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

	-- Keep CreateScreen/stage viewport within active stage art width & allocated target bounds
	-- so wide viewports dynamically scale up and never expose empty gaps past the stage edges.
	local stage_def <const> = self._stages and stage_mod.resolve(self._stages) or nil
	local stage_w <const> = (stage_def and stage_def.w) or STAGE_MAX_W
	local smw <const> = math_min(stage_w, self._target_w)
	local smh <const> = math_min(STAGE_MAX_H, self._target_h)
	local s = 1
	while (win_w // (s + 1)) >= 480 and (win_h // (s + 1)) >= 320 do
		s = s + 1
	end
	if win_w > smw * s or win_h > smh * s then
		s = math_max(s, win_w / smw, win_h / smh)
	end
	local vw <const> = math_max(MIN_ZOOM_W, math_min(smw, ((math_ceil(win_w / s - 1e-6) + 3) // 4) * 4))
	local vh <const> = math_max(MIN_ZOOM_H, math_min(smh, ((math_ceil(win_h / s - 1e-6) + 3) // 4) * 4))

	local changed <const> = (vw ~= self.vw or vh ~= self.vh or math_abs(s - self.scale) > 1e-5)
	self.scale = s
	self.vw = vw
	self.vh = vh
	self.hw = vw // 2
	self.hh = vh // 2
	self.fw = vw // 4
	self.fh = vh // 4
	self.sx = math_floor((win_w - vw * s) * 0.5)
	self.sy = math_floor((win_h - vh * s) * 0.5)
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	self._set_scale(s)
	self._set_sx(self.sx)
	self._set_sy(self.sy)
	S.end_batch()
	if changed then
		self._gbuf_cached = false
		self._drop_cached = false
	end
	self:_apply_play_zoom(self._user_zoomed and self._play_zoom or default_play_zoom(win_w, win_h))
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
end

function Renderer:sync_world(snap)
	if not self.ready or not self.world_ready or not snap or not snap.world or not snap.world.ready then
		return
	end
	local world <const> = snap.world
	local level_changed <const> = (world.dnum ~= self._dnum or world.dlevel ~= self._dlevel)
	local terrain_changed <const> = level_changed or (world.terrain_ver ~= self._terrain_ver) or (self._scene == nil)

	if terrain_changed then
		local patched = false
		if not level_changed and self._scene then
			patched = scene_mod.try_update_doors(self._scene, self._models, world, self._prev_terrain)
		end
		if not patched then
			self:_clear_scene_scratch()
			self._scene = scene_mod.build(self._models, self._ground_idx, world)
		end
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self:_copy_terrain(world.terrain)
		self._gbuf_cached = false
		self._drop_cached = false
	end

	local vis_ver <const> = world.vis_ver or 0
	local vis_changed <const> = terrain_changed or (vis_ver ~= self._last_world_vis_ver)
	self._last_world_vis_ver = vis_ver
	self._terrain_ref = world.terrain

	if self._hero:sync(world.hero, level_changed, world.vis, vis_changed) then
		self._snap_cam = true
		self._gbuf_cached = false
		self._drop_cached = false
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

function Renderer:_draw_hero_gbuffer(batch, char_n, char_gz, ps)
	batch:pass(self._hpass)
	batch:add(self._tex_none)
	if char_n > 0 then
		local push <const> = lit.push
		local clist <const> = self._hero.layers
		self:_add_param(batch, GBUF, 7, 1, 0, ps, 0)
		for i = 1, char_n do
			batch:add(push(GBUF, G, F_CHAR, clist[i][1], HERO_AX, HERO_AY, char_gz))
		end
		self:_add_param(batch, GNRM, 7, 1, 0, ps, 0)
		for i = 1, char_n do
			batch:add(push(GNRM, G_NRM, F_CHAR, clist[i][2], HERO_AX, HERO_AY, char_gz))
		end
	end
end

function Renderer:_draw_gbuffer(batch, cam_wx, cam_wy, angle, ca, sa)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local sc <const> = self._scene
	local fog <const> = self._fog
	local rim_cn <const> = fog.rim_chunk_n
	if not fog.has_exp or rim_cn == 0 then
		batch:pass(self._gpass)
		batch:add(self._tex_none)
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
					if fog:is_near_exp(o.x, o.y) then
						local sx <const>, sy <const> = project_rot(o.x, o.y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
						if inside or (sx > -gm_x and sx < vw + gm_x and sy > -gm_y and sy < vh + gm_y) then
							gn = gn + 1
							gbuf_str[gn] = push(GBUF, G, o.soil and F_GROUND_SOIL or F_GROUND_TILE, gspr, sx, sy, 0, o.tid, o.wpack)
							local cm <const> = o.cliff_mask
							if cm ~= 0 then
								if (cm & side_x_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(GBUF, G, side_x_flag, gspr, sx, sy, 0, 0, 0)
								end
								if (cm & side_y_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(GBUF, G, side_y_flag, gspr, sx, sy, 0, 0, 0)
								end
							end
						end
					end
				end

				local props <const> = ch.props
				for i = 1, #props do
					local b <const> = props[i]
					if fog:is_near_exp(b.x, b.y) then
						local m <const> = b.model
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

	-- Group placements by model before z-bucketing so identical models/atlas pages stay contiguous,
	-- minimizing drawmgr chunk splits & material submit calls across slice layers.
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

	batch:pass(self._gpass)
	batch:add(self._tex_none)
	self:_add_param(batch, GBUF, 7, ca, sa, ps, 0)
	if gn > 0 then
		for i = gn + 1, self._last_gbuf_n do
			gbuf_str[i] = nil
		end
		self._last_gbuf_n = gn
		batch:add(table_concat(gbuf_str, "", 1, gn))
	end

	local scale_groups <const> = self._scale_groups
	local slice_mat <const> = self._slice_mat
	local flush_item <const> = self._dummy.sprite | slice_mat
	for zi = 1, zn do
		local list <const> = z_list[zi]
		batch:depth((list.z + 2.0) / 6.5)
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
		batch:add(flush_item)
		batch:depth()
		list.n = 0
	end
end

function Renderer:_build_active_rects(vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local fog <const> = self._fog
	local exp_cn <const> = fog.exp_chunk_n
	if not fog.has_exp or exp_cn == 0 then
		return 0
	end
	local gx <const> = self._grid_x
	local gy <const> = self._grid_y
	for c = 0, GRID_NX - 1 do
		gx[c] = (((vw * c) // GRID_NX) // 4) * 4
	end
	gx[GRID_NX] = vw
	for r = 0, GRID_NY - 1 do
		gy[r] = (((vh * r) // GRID_NY) // 4) * 4
	end
	gy[GRID_NY] = vh

	local mark <const> = self._grid_mark
	local stamp <const> = self._grid_stamp + 1
	self._grid_stamp = stamp

	local pad_x <const> = 196.0 * ps + 8.0
	local pad_top <const> = 200.0 * ps + 8.0
	local pad_bot <const> = 112.0 * ps + 8.0
	local exp_chunks <const> = fog.exp_chunks
	local cx0_arr <const> = fog.exp_chunk_x0
	local cx1_arr <const> = fog.exp_chunk_x1
	local cy0_arr <const> = fog.exp_chunk_y0
	local cy1_arr <const> = fog.exp_chunk_y1
	local any_hit = false

	for i = 1, exp_cn do
		local cid <const> = exp_chunks[i]
		local x0 <const>, x1 <const> = cx0_arr[cid] - 0.5, cx1_arr[cid] + 0.5
		local y0 <const>, y1 <const> = cy0_arr[cid] - 0.5, cy1_arr[cid] + 0.5
		local u00 <const>, v00 <const> = project_rot(x0, y0, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
		local u10 <const>, v10 <const> = project_rot(x1, y0, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
		local u01 <const>, v01 <const> = project_rot(x0, y1, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
		local u11 <const>, v11 <const> = project_rot(x1, y1, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
		local ru0 <const> = math_min(u00, u10, u01, u11) - pad_x
		local ru1 <const> = math_max(u00, u10, u01, u11) + pad_x
		local rv0 <const> = math_min(v00, v10, v01, v11) - pad_top
		local rv1 <const> = math_max(v00, v10, v01, v11) + pad_bot
		if ru1 > 0 and ru0 < vw and rv1 > 0 and rv0 < vh then
			local c0, c1 = GRID_NX, -1
			for c = 0, GRID_NX - 1 do
				if gx[c + 1] > ru0 and gx[c] < ru1 then
					if c < c0 then c0 = c end
					if c > c1 then c1 = c end
				end
			end
			local r0, r1 = GRID_NY, -1
			for r = 0, GRID_NY - 1 do
				if gy[r + 1] > rv0 and gy[r] < rv1 then
					if r < r0 then r0 = r end
					if r > r1 then r1 = r end
				end
			end
			if c0 <= c1 and r0 <= r1 then
				any_hit = true
				for r = r0, r1 do
					local row <const> = r * GRID_NX + 1
					for c = c0, c1 do
						mark[row + c] = stamp
					end
				end
			end
		end
	end

	if not any_hit then
		return 0
	end

	local rx0 <const> = self._rect_x0
	local ry0 <const> = self._rect_y0
	local rx1 <const> = self._rect_x1
	local ry1 <const> = self._rect_y1
	local rn = 0
	for r = 0, GRID_NY - 1 do
		local row <const> = r * GRID_NX + 1
		local y0 <const>, y1 <const> = gy[r], gy[r + 1]
		local c = 0
		while c < GRID_NX do
			if mark[row + c] == stamp then
				local sc = c
				while c + 1 < GRID_NX and mark[row + c + 1] == stamp do
					c = c + 1
				end
				local x0 <const>, x1 <const> = gx[sc], gx[c + 1]
				-- Merge vertically with previous rect when identical horizontal span & contiguous row
				local merged = false
				for k = rn, 1, -1 do
					if ry1[k] < y0 then
						break
					end
					if ry1[k] == y0 and rx0[k] == x0 and rx1[k] == x1 then
						ry1[k] = y1
						merged = true
						break
					end
				end
				if not merged then
					rn = rn + 1
					rx0[rn] = x0
					ry0[rn] = y0
					rx1[rn] = x1
					ry1[rn] = y1
				end
			end
			c = c + 1
		end
	end
	return rn
end

function Renderer:_add_drop_shadows(batch, ray_du, ray_dv, cam_wx, cam_wy, ca, sa, has_hero, hx_org, hy_org, h_zoom, char_fu, char_fv, char_gz, rect_n)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	self:_add_param(batch, PUT, 2, hx_org, hy_org, has_hero and h_zoom or 0, HERO_TW)
	self:_add_param(batch, PUT, 3, cam_wx, cam_wy, ca, sa)
	if has_hero then
		local dir <const> = self._hero.dir
		local dy_foot <const> = (dir == 1 or dir == 2 or dir == 8) and 0 or -2
		local u <const>, v <const> = char_fu + 0.5 * ps, char_fv + (-1 + dy_foot) * ps
		self:_add_param(batch, PUT, 4, u, v, char_gz or 0.0, ps)
	else
		self:_add_param(batch, PUT, 4, 0, 0, 0, 0)
	end
	self:_add_param(batch, PUT, 5, ray_du * ps, ray_dv * ps, 2.25, 0)
	self:_add_param(batch, PUT, 6, ps, 0, 1, 2)
	self:_add_param(batch, PUT, 7, vw, vh, 0, 0)
	local rx0 <const>, ry0 <const>, rx1 <const>, ry1 <const> = self._rect_x0, self._rect_y0, self._rect_x1, self._rect_y1
	for i = 1, rect_n do
		local x0 <const>, y0 <const> = rx0[i] // 2, ry0[i] // 2
		local w <const>, h <const> = (rx1[i] - rx0[i]) // 2, (ry1[i] - ry0[i]) // 2
		if w > 0 and h > 0 then
			batch:add(push(PUT, DROP, 0, spr, x0, y0, 0, w, h))
		end
	end
end

function Renderer:_add_lamp_pools(batch, tt, clock, cam_wx, cam_wy, ca, sa, has_hero, hx_org, hy_org, h_zoom)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local hw <const>, hh <const> = pv.hw, pv.hh
	local ps <const> = pv.proj_scale or 1.0
	local spr <const> = self._dummy.sprite
	local pools <const> = self._scene.pools
	local fog <const> = self._fog
	local has_exp <const> = fog.has_exp
	local ex0 <const>, ex1 <const> = fog.exp_x0 - 4, fog.exp_x1 + 4
	local ey0 <const>, ey1 <const> = fog.exp_y0 - 4, fog.exp_y1 + 4
	local lamp_g <const>, win_g <const> = tt.lamp_g, tt.win_g
	local pushed_header = false

	for i = 1, #pools do
		local p <const> = pools[i]
		local g <const> = (p.kind == 3) and win_g or lamp_g
		local flk = 1.0
		if p.kind == 2 then
			flk = 1.0 + 0.06 * math_sin(clock * 14 + p.tick) + 0.04 * math_sin(clock * 27)
		elseif p.kind == 1 then
			flk = 1.0 + 0.025 * math_sin(clock * 6 + p.tick)
		end
		local inten <const> = p.inten * g * flk
		local col <const> = p.col
		local peak <const> = math_max(col[1], col[2], col[3]) * inten
		if peak >= (2.0 / 255.0) then
			if not has_exp or (p.wx >= ex0 and p.wx <= ex1 and p.wy >= ey0 and p.wy <= ey1) then
				local u <const>, v <const> = project_rot(p.wx, p.wy, p.wz, vw, vh, cam_wx, cam_wy, ca, sa, ps)
				local rx <const>, ry <const> = p.rx * ps, p.ry * ps
				local x0 <const> = math_max(0, math_floor((u - rx - 2) * 0.5))
				local y0 <const> = math_max(0, math_floor((v - ry - 2) * 0.5))
				local x1 <const> = math_min(hw, math_floor((u + rx + 4) * 0.5))
				local y1 <const> = math_min(hh, math_floor((v + ry + 4) * 0.5))
				if x1 > x0 and y1 > y0 then
					local eu <const>, ev <const> = project_rot(p.ex, p.ey, p.ez, vw, vh, cam_wx, cam_wy, ca, sa, ps)
					if not pushed_header then
						batch:pass(self._bloom_a.pass)
						batch:add(self._tex_lamp)
						self:_add_param(batch, ADD, 2, hx_org, hy_org, has_hero and h_zoom or 0, HERO_TW)
						self:_add_param(batch, ADD, 3, cam_wx, cam_wy, ca, sa)
						self:_add_param(batch, ADD, 4, vw, vh, 0, ps)
						pushed_header = true
					end
					self:_add_param(batch, ADD, 5, u, v, rx, ry)
					self:_add_param(batch, ADD, 6, col[1], col[2], col[3], inten)
					self:_add_param(batch, ADD, 7, p.wz, eu, ev, p.ez)
					batch:add(lit.push(ADD, LAMP, 0, spr, x0, y0, 0, x1 - x0, y1 - y0))
				end
			end
		end
	end
	return pushed_header
end

function Renderer:stage_dais_anchor(role_code, origin_y)
	return stage_mod.dais_anchor(self._stages, role_code, self.vw, self.vh, origin_y)
end

function Renderer:draw_stage(batch, params, clock, out_slots)
	self._gbuf_cached = false
	self._drop_cached = false
	return stage_mod.draw(self, batch, params, clock, out_slots)
end

function Renderer:_draw_bloom(batch, hw, hh, rect_n)
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local bw <const>, bh <const> = hw or self.hw, hh or self.hh
	local rx0 <const>, ry0 <const>, rx1 <const>, ry1 <const> = self._rect_x0, self._rect_y0, self._rect_x1, self._rect_y1

	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_bright)
	self:_add_param(batch, PUT, 7, bw * 2, bh * 2, 0, 0)
	if rect_n then
		for i = 1, rect_n do
			local x0 <const>, y0 <const> = rx0[i] // 2, ry0[i] // 2
			local w <const>, h <const> = (rx1[i] - rx0[i]) // 2, (ry1[i] - ry0[i]) // 2
			if w > 0 and h > 0 then
				batch:add(push(PUT, BRIGHT, 0, spr, x0, y0, 0, w, h))
			end
		end
	else
		batch:add(push(PUT, BRIGHT, 0, spr, 0, 0, 0, bw, bh))
	end

	batch:pass(self._bloom_b.pass)
	batch:add(self._tex_blur_h)
	self:_add_param(batch, PUT, 7, bw, bh, 0, 0)
	if rect_n then
		for i = 1, rect_n do
			local x0 <const>, y0 <const> = rx0[i] // 2, ry0[i] // 2
			local w <const>, h <const> = (rx1[i] - rx0[i]) // 2, (ry1[i] - ry0[i]) // 2
			if w > 0 and h > 0 then
				batch:add(push(PUT, BLUR_H, 0, spr, x0, y0, 0, w, h))
			end
		end
	else
		batch:add(push(PUT, BLUR_H, 0, spr, 0, 0, 0, bw, bh))
	end

	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_blur_v)
	if rect_n then
		for i = 1, rect_n do
			local x0 <const>, y0 <const> = rx0[i] // 2, ry0[i] // 2
			local w <const>, h <const> = (rx1[i] - rx0[i]) // 2, (ry1[i] - ry0[i]) // 2
			if w > 0 and h > 0 then
				batch:add(push(PUT, BLUR_V, 0, spr, x0, y0, 0, w, h))
			end
		end
	else
		batch:add(push(PUT, BLUR_V, 0, spr, 0, 0, 0, bw, bh))
	end
end

function Renderer:_draw_grade(batch, tt, fog_on, fog_cx, fog_cy, clock, vw, vh, scale, sx, sy, ps, cam_wx, cam_wy, ca, sa, rect_n)
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local win_w <const>, win_h <const> = self.win_w, self.win_h
	batch:pass(1)
	if fog_on > 0.5 then
		batch:add(matquad.quad(win_w, win_h, outer_fog_argb(tt)), 0, 0)
		if not rect_n or rect_n == 0 then
			return
		end
		batch:add(self._tex_grade)
		self:_add_param(batch, PUT, 0, tt.bloom, tt.expo, tt.sat, tt.vig)
		self:_add_param(batch, PUT, 1, tt.gain[1], tt.gain[2], tt.gain[3], fog_on)
		self:_add_param(batch, PUT, 2, tt.lift[1], tt.lift[2], tt.lift[3], tt.fog_day)
		self:_add_param(batch, PUT, 3, fog_cx, fog_cy, clock, tt.fog_dusk)
		self:_add_param(batch, PUT, 4, vw, vh, scale, ps or 1.0)
		self:_add_param(batch, PUT, 5, sx, sy, cam_wx or 0, cam_wy or 0)
		self:_add_param(batch, PUT, 6, ca or 1, sa or 0, 0, 0)
		local rx0 <const>, ry0 <const>, rx1 <const>, ry1 <const> = self._rect_x0, self._rect_y0, self._rect_x1, self._rect_y1
		for i = 1, rect_n do
			local gx0 <const> = math_max(0, math_floor(sx + rx0[i] * scale + 0.5))
			local gy0 <const> = math_max(0, math_floor(sy + ry0[i] * scale + 0.5))
			local gx1 <const> = math_min(win_w, math_floor(sx + rx1[i] * scale + 0.5))
			local gy1 <const> = math_min(win_h, math_floor(sy + ry1[i] * scale + 0.5))
			if gx1 > gx0 and gy1 > gy0 then
				batch:add(push(PUT, GRADE, 0, spr, gx0, gy0, 0, gx1 - gx0, gy1 - gy0))
			end
		end
		return
	end
	local gw <const> = math_floor(vw * scale + 0.5)
	local gh <const> = math_floor(vh * scale + 0.5)
	if sx > 0 or sy > 0 or sx + gw < win_w or sy + gh < win_h then
		batch:add(matquad.quad(win_w, win_h, 0xff111a27), 0, 0)
	end
	batch:add(self._tex_grade)
	self:_add_param(batch, PUT, 0, tt.bloom, tt.expo, tt.sat, tt.vig)
	self:_add_param(batch, PUT, 1, tt.gain[1], tt.gain[2], tt.gain[3], fog_on)
	self:_add_param(batch, PUT, 2, tt.lift[1], tt.lift[2], tt.lift[3], tt.fog_day)
	self:_add_param(batch, PUT, 3, fog_cx, fog_cy, clock, tt.fog_dusk)
	self:_add_param(batch, PUT, 4, vw, vh, scale, 1.0)
	self:_add_param(batch, PUT, 5, sx, sy, 0, 0)
	self:_add_param(batch, PUT, 6, 1, 0, 0, 0)
	batch:add(push(PUT, GRADE, 0, spr, sx, sy, 0, gw, gh))
end

function Renderer:hero_nav_state()
	local hero <const> = self._hero
	return hero:remaining_dist(), hero.tx, hero.ty
end

function Renderer:draw(batch, snap, dt, clock, key_held, want_run)
	if not self.ready or not self.world_ready or self.unsupported or not self._scene or not snap or not snap.world or not snap.world.ready then
		return false
	end

	local hero <const> = self._hero
	hero:update(dt, key_held, want_run)

	local vis_seq <const> = hero.active_vis_seq
	if vis_seq ~= self._applied_vis_seq and hero.active_vis and self._terrain_ref then
		self._applied_vis_seq = vis_seq
		self._fog_seq = self._fog_seq + 1
		self._fog.vis_ver = self._fog_seq
		self._fog:rebuild(self._terrain_ref, hero.active_vis)
		self._fog_cached_ver = -1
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

	-- Smooth world-space camera pivot & 360-degree angle damping
	local target_wx <const> = math_max(0, math_min(MAP_W - 1, curs_tx or hero.x))
	local target_wy <const> = math_max(0, math_min(MAP_H - 1, curs_ty or hero.y))
	if self._snap_cam then
		self._cam_wx = target_wx
		self._cam_wy = target_wy
		self._snap_cam = false
	else
		local k <const> = 1 - math_exp(-dt * 10.0)
		local dwx <const> = target_wx - self._cam_wx
		local dwy <const> = target_wy - self._cam_wy
		if math_abs(dwx) < 0.0005 and math_abs(dwy) < 0.0005 then
			self._cam_wx = target_wx
			self._cam_wy = target_wy
		else
			self._cam_wx = self._cam_wx + dwx * k
			self._cam_wy = self._cam_wy + dwy * k
		end
	end

	local adiff <const> = wrap_angle(self._target_angle - self.cam_angle)
	if math_abs(adiff) < 0.0005 then
		self.cam_angle = self._target_angle
	else
		self.cam_angle = wrap_angle(self.cam_angle + adiff * (1 - math_exp(-dt * 14.0)))
	end

	local cam_wx <const>, cam_wy <const> = self._cam_wx, self._cam_wy
	local angle <const> = self.cam_angle
	local ca <const>, sa <const> = math_cos(angle), math_sin(angle)
	pv.cam_wx = cam_wx
	pv.cam_wy = cam_wy
	pv.cam_angle = angle
	pv.ca = ca
	pv.sa = sa

	local tt <const> = self._tod
	if self._tod_hour ~= self.hour then
		tod_mod.eval(self._tod_data, self.hour, tt)
		self._tod_hour = self.hour
	end

	local sun <const> = tt.sun
	local sun_rx <const> = ca * sun[1] - sa * sun[2]
	local sun_ry <const> = sa * sun[1] + ca * sun[2]
	local sun_rz <const> = sun[3]
	local dx_dz <const> = sun_rx / sun_rz
	local dy_dz <const> = sun_ry / sun_rz
	local ray_du <const> = 35.5 * (dx_dz - dy_dz)
	local ray_dv <const> = 17.75 * (dx_dz + dy_dz) - RISE

	local ps <const> = pv.proj_scale or 1.0
	local char_n <const>, char_fu <const>, char_fv <const>, char_gz <const>, char_fi <const>, char_dir <const> =
		hero:collect_layers(self._sheets, sc.cells, vw, vh, cam_wx, cam_wy, ca, sa, ps)

	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local has_hero <const> = char_n > 0
	local h_scale <const> = math_min(1.0, ps)
	local h_zoom <const> = ps / h_scale
	local hx_org <const> = char_fu - HERO_AX * h_zoom
	local hy_org <const> = char_fv - HERO_AY * h_zoom

	-- 0. World-space 3-state scenic Fog-of-War (196x76, rebuilds ONLY when vis_ver changes!)
	local fog <const> = self._fog
	if fog.vis_ver ~= self._fog_cached_ver then
		local fog_str <const> = fog.has_exp and fog:emit_world(spr) or ""
		batch:pass(self._fog_a.pass)
		batch:add(self._tex_none)
		if fog_str ~= "" then
			batch:add(fog_str)
		end

		if fog.has_exp and fog_str ~= "" then
			local fx0 <const> = math_max(0, (fog.exp_x0 + FOG_OX) * 2 - 11)
			local fy0 <const> = math_max(0, (fog.exp_y0 + FOG_OY) * 2 - 11)
			local fx1 <const> = math_min(FOG_W, (fog.exp_x1 + FOG_OX) * 2 + 11)
			local fy1 <const> = math_min(FOG_H, (fog.exp_y1 + FOG_OY) * 2 + 11)
			if fx1 > fx0 and fy1 > fy0 then
				local fy0_h <const> = math_max(0, fy0 - 10)
				local fy1_h <const> = math_min(FOG_H, fy1 + 10)

				batch:pass(self._fog_b.pass)
				batch:add(self._tex_fog_h)
				self:_add_param(batch, PUT, 7, FOG_W, FOG_H, 0, 0)
				batch:add(push(PUT, FOG_BLUR_H, 0, spr, fx0, fy0_h, 0, fx1 - fx0, fy1_h - fy0_h))

				batch:pass(self._fog_a.pass)
				batch:add(self._tex_fog_v)
				batch:add(push(PUT, FOG_BLUR_V, 0, spr, fx0, fy0, 0, fx1 - fx0, fy1 - fy0))
			end
		end
		self._fog_cached_ver = fog.vis_ver
	end

	-- 0b. Decoupled 80x80 Hero G-buffer (rebuilds ONLY when hero anim/dir/elev/h_scale changes)
	local hero_hit <const> = self._hero_cached
		and self._hero_cached_act == hero.action
		and self._hero_cached_dir == char_dir
		and self._hero_cached_fi == char_fi
		and self._hero_cached_sw == hero.swords
		and self._hero_cached_gz == char_gz
		and self._hero_cached_ps == h_scale
		and self._hero_cached_n == char_n
	if not hero_hit then
		self:_draw_hero_gbuffer(batch, char_n, char_gz, h_scale)
		self._hero_cached = true
		self._hero_cached_act = hero.action
		self._hero_cached_dir = char_dir
		self._hero_cached_fi = char_fi
		self._hero_cached_sw = hero.swords
		self._hero_cached_gz = char_gz
		self._hero_cached_ps = h_scale
		self._hero_cached_n = char_n
	end

	-- 1. Static 3D Slice G-buffer + active screen rects (cached across idle breathing, TOD changes, and hero-only changes)
	local gbuf_hit <const> = self._gbuf_cached
		and self._scene_cached_ver == self._terrain_ver
		and self._scene_cached_vis == fog.vis_ver
		and self._scene_cached_wx == cam_wx
		and self._scene_cached_wy == cam_wy
		and self._scene_cached_ang == angle
		and self._scene_cached_vw == vw
		and self._scene_cached_vh == vh
		and self._scene_cached_ps == ps

	local rect_n
	if not gbuf_hit then
		rect_n = self:_build_active_rects(vw, vh, cam_wx, cam_wy, ca, sa, ps)
		self._rect_n = rect_n
		self:_draw_gbuffer(batch, cam_wx, cam_wy, angle, ca, sa)
		self._gbuf_cached = true
		self._scene_cached_ver = self._terrain_ver
		self._scene_cached_vis = fog.vis_ver
		self._scene_cached_wx = cam_wx
		self._scene_cached_wy = cam_wy
		self._scene_cached_ang = angle
		self._scene_cached_vw = vw
		self._scene_cached_vh = vh
		self._scene_cached_ps = ps
	else
		rect_n = self._rect_n
	end

	-- 2. Half-res DROP shadows/AO (cached across 5.5 Hz idle breathing; refreshes on G-buffer/TOD/action/pose move)
	local drop_hit <const> = gbuf_hit
		and self._drop_cached
		and self._scene_cached_hour == self.hour
		and self._scene_cached_act == hero.action
		and self._scene_cached_fu == char_fu
		and self._scene_cached_fv == char_fv
		and self._scene_cached_gz == char_gz
		and self._scene_cached_dir == char_dir
		and self._scene_cached_sw == hero.swords

	if not drop_hit then
		if rect_n > 0 then
			batch:pass(self._drop.pass)
			batch:add(self._tex_drop)
			self:_add_drop_shadows(batch, ray_du, ray_dv, cam_wx, cam_wy, ca, sa, has_hero, hx_org, hy_org, h_zoom, char_fu, char_fv, char_gz, rect_n)
		end
		self._drop_cached = true
		self._scene_cached_hour = self.hour
		self._scene_cached_act = hero.action
		self._scene_cached_fu = char_fu
		self._scene_cached_fv = char_fv
		self._scene_cached_gz = char_gz
		self._scene_cached_dir = char_dir
		self._scene_cached_sw = hero.swords
	end

	-- 3..5. Chunked LAMP + LIT + HERO_LIT + half-res bloom (skips unexplored void between rooms!)
	if rect_n > 0 then
		local has_lamps <const> = self:_add_lamp_pools(batch, tt, clock, cam_wx, cam_wy, ca, sa, has_hero, hx_org, hy_org, h_zoom)

		local ao_str <const> = 0.45 + 0.35 * tt.bg_lum
		batch:pass(self._lit_buf.pass)
		batch:add(self._tex_lit)
		self:_add_param(batch, PUT, 0, cam_wx * 35.5, cam_wy * 35.5, tt.sh_str, ao_str)
		self:_add_param(batch, PUT, 1, sun_rx, sun_ry, sun_rz, tt.emi)
		self:_add_param(batch, PUT, 2, tt.lit[1], tt.lit[2], tt.lit[3], tt.bg_lum)
		self:_add_param(batch, PUT, 3, tt.shade[1], tt.shade[2], tt.shade[3], has_lamps and 0 or 1)
		self:_add_param(batch, PUT, 4, tt.sh_tint[1], tt.sh_tint[2], tt.sh_tint[3], 0)
		self:_add_param(batch, PUT, 6, clock, 0, 0, 0)
		self:_add_param(batch, PUT, 7, vw, vh, 0, 0)
		local rx0 <const>, ry0 <const>, rx1 <const>, ry1 <const> = self._rect_x0, self._rect_y0, self._rect_x1, self._rect_y1
		for i = 1, rect_n do
			batch:add(push(PUT, LIT, 0, spr, rx0[i], ry0[i], 0, rx1[i] - rx0[i], ry1[i] - ry0[i]))
		end

		if has_hero then
			local hx0 <const> = math_max(0, math_floor(hx_org))
			local hy0 <const> = math_max(0, math_floor(hy_org))
			local hx1 <const> = math_min(vw, math_ceil(hx_org + HERO_TW * h_zoom))
			local hy1 <const> = math_min(vh, math_ceil(hy_org + HERO_TH * h_zoom))
			if hx1 > hx0 and hy1 > hy0 then
				batch:pass(self._lit_buf.pass)
				batch:add(self._tex_hero_lit)
				self:_add_param(batch, PUT, 5, hx_org, hy_org, h_zoom, HERO_TW)
				batch:add(push(PUT, HERO_LIT, 0, spr, hx0, hy0, 0, hx1 - hx0, hy1 - hy0))
			end
		end

		self:_draw_bloom(batch, pv.hw, pv.hh, rect_n)
	end

	-- 6. Pure background clear + active-grid GRADE + entity overlay directly onto Swapchain Pass 1
	self:_draw_grade(batch, tt, 1.0, cam_wx * 40.0, cam_wy * 40.0, clock, vw, vh, pv.scale, pv.sx, pv.sy, ps, cam_wx, cam_wy, ca, sa, rect_n)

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
	self._fog_cached_ver = -1
	self._hero_cached = false
	self._hero_cached_act = nil
	self._hero_cached_dir = 0
	self._hero_cached_fi = 0
	self._hero_cached_sw = -1
	self._hero_cached_gz = 0
	self._hero_cached_ps = -1
	self._hero_cached_n = -1
	self._gbuf_cached = false
	self._drop_cached = false
	self._rect_n = 0
	self._scene_cached_ver = -1
	self._scene_cached_vis = -1
	self._scene_cached_wx = 1e9
	self._scene_cached_wy = 1e9
	self._scene_cached_ang = 1e9
	self._scene_cached_vw = -1
	self._scene_cached_vh = -1
	self._scene_cached_ps = -1
	self._scene_cached_hour = -1
	self._scene_cached_act = nil
	self._scene_cached_fu = 1e9
	self._scene_cached_fv = 1e9
	self._scene_cached_gz = 0
	self._scene_cached_dir = 0
	self._scene_cached_sw = -1
end

function Renderer:reset_play_state()
	self:_clear_scene_scratch()
	init_play_state(self)
end

function renderer_mod.new(win_w, win_h)
	local self <const> = setmetatable(table_create(0, 80), Renderer)
	self.ready = false
	self.world_ready = false
	self.unsupported = false
	self.win_w = win_w or 1280
	self.win_h = win_h or 720
	self._target_w = MAX_W
	self._target_h = MAX_H
	self._slice_step_ps = nil
	self.scale = 2
	self.vw = 640
	self.vh = 360
	self.hw = 320
	self.hh = 180
	self.fw = 160
	self.fh = 90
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
	self._user_zoomed = false
	self._play_view = {
		scale = 1.0, proj_scale = 1.0, vw = 1280, vh = 720,
		hw = 640, hh = 360, fw = 320, fh = 180,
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
	self._dummy = nil
	self._prev_terrain = table_create(MAP_W * MAP_H, 0)
	self._gbuf_str = table_create(1024, 0)
	self._last_gbuf_n = 0
	self._z_buckets = table_create(0, 16)
	self._z_list = table_create(16, 0)
	self._grid_x = table_create(GRID_NX + 1, 0)
	self._grid_y = table_create(GRID_NY + 1, 0)
	self._grid_mark = table_create(GRID_NX * GRID_NY, 0)
	self._grid_stamp = 0
	self._rect_x0 = table_create(32, 0)
	self._rect_y0 = table_create(32, 0)
	self._rect_x1 = table_create(32, 0)
	self._rect_y1 = table_create(32, 0)
	init_play_state(self)

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
