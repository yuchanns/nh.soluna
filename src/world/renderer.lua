-- 5-pass 3D voxel-slice renderer using one minimal 2-attachment MRT target (_scene_pass),
-- two half-res Bloom targets (_bloom_a/_bloom_b), and one Swapchain composite pass (lit_post):
--   Pass 1 (_scene_pass, colors=2 RGBA8 + depth): shaded HDR-headroom color0 + packed material/flags
--     in color0.a, 16-bit depth + 2-byte octahedral normal in color1 (sun/hemisphere/normals/point lights/
--     32x24 culling/world shadows/AO/light occlusion).
--   Passes 2-4 (_bloom_a -> _bloom_b -> _bloom_a, half-res colors=1 RGBA8): 2x2 emissive/water/highlight
--     extract + 11-tap bilinear separable Gaussian blur at DPI-invariant half-CSS resolution (skipped when bloom_enabled == false).
--   Pass 5 (Swapchain Pass 1, lit_post): specular highlight bevels, screen-space contact & roof-overhang
--     AO, post-rotation pixel-art contour ink / interior creases / roof ridges, linear additive Bloom,
--     TOD tone grading, scenic Fog-of-War, and Bayer dithering (followed by entities & HUD).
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
local math_sqrt <const> = math.sqrt
local os_date <const> = os.date
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local table_concat <const> = table.concat
local table_create <const> = table.create
local type <const> = type

local soluna <const> = require "soluna"
local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"
local sprites_mod <const> = require "world.sprites"
local tod_mod <const> = require "world.tod"
local scene_mod <const> = require "world.scene"
local fog_mod <const> = require "world.fog"
local shadow_mod <const> = require "world.shadow"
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
local MIN_TARGET_W <const> = 160
local MIN_TARGET_H <const> = 120
local MAX_WORLD_DPR <const> = 2.0
local MIN_WORLD_SCALE <const> = 0.5
local STATIC_ANIM_INTERVAL <const> = 0.20
local MIN_ZOOM_W <const> = 240
local MIN_ZOOM_H <const> = 180
local PLAY_ZOOM_MIN <const> = 0.5
local PLAY_ZOOM_MAX <const> = 6.0
local PLAY_ZOOM_STEP <const> = 1.06
local PLAY_ZOOM_SPEED <const> = 16.0
local PLAY_ZOOM_EPS <const> = 0.0008
local MAP_W <const> = coords.MAP_W
local MAP_H <const> = coords.MAP_H
-- Match C cell_sig (clibs/nhbridge/nh_runtime.c): terrain | orient<<8 | room<<16.
local CELL_SIG_MASK <const> = 0x00ffffff
local project_rot <const> = coords.project_rot
local unproject_rot <const> = coords.unproject_rot

-- Shader draw mode & flags matching clibs/lit/lit.glsl
local G <const> = 1
local F_CHAR <const> = 4
local F_GROUND_TILE <const> = 2048
local F_GROUND_SOIL <const> = 4096
local F_GROUND_SIDE <const> = 8192

local SLICE_MAX_BUDGET <const> = 65000
local MAX_LIGHTS <const> = lit.max_lights
local MIN_LIGHT_PEAK <const> = 0.025
local FOG_FADE_DUR <const> = 0.20
local INV_GAMMA <const> = 1.0 / 2.2
-- Camera-up world projection factor per unit z: RISE / 35.5 = sqrt(3/2).
local UP_Z_SCALE <const> = coords.RISE / 35.5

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

local function default_play_zoom(win_w, win_h, min_s, max_s)
	local short_s <const> = math_min(win_w, win_h)
	local long_s <const> = math_max(win_w, win_h)
	local s
	if short_s < 600 then
		s = math_floor((short_s / 520) * 4.0 + 0.5) * 0.25
	else
		s = math_max(1.0, math_floor((long_s / 1280) * 2.0 + 0.5) * 0.5)
	end
	return math_max(min_s, math_min(max_s, s))
end

local function wrap_angle(a)
	return ((a + math_pi) % TWO_PI) - math_pi
end

local function resolve_world_scale()
	local settings <const> = soluna.settings()
	local ws <const> = settings.world_scale
	if type(ws) == "number" and ws > 0.0 then
		return math_max(MIN_WORLD_SCALE, math_min(1.0, ws))
	end
	local dpr <const> = settings.dpr
	if type(dpr) == "number" and dpr > MAX_WORLD_DPR then
		return math_max(MIN_WORLD_SCALE, math_min(1.0, MAX_WORLD_DPR / dpr))
	end
	return 1.0
end

local function startup_target_size(win_w, win_h, world_scale)
	local ws <const> = world_scale or 1.0
	local sw <const> = ws >= 1.0 - 1e-5 and win_w or math_ceil(win_w * ws - 1e-6)
	local sh <const> = ws >= 1.0 - 1e-5 and win_h or math_ceil(win_h * ws - 1e-6)
	return math_min(MAX_W, math_max(MIN_TARGET_W, ((sw + 3) // 4) * 4)),
		math_min(MAX_H, math_max(MIN_TARGET_H, ((sh + 3) // 4) * 4))
end

local Renderer <const> = {}
Renderer.__index = Renderer

function Renderer:_set_play_zoom(zoom)
	self._play_zoom = zoom
	local pv <const> = self._play_view
	pv.proj_scale = zoom / pv.scale
end

function Renderer:_apply_play_zoom(zoom)
	local z <const> = math_max(self._zoom_min, math_min(self._zoom_max, zoom))
	self._target_zoom = z
	self:_set_play_zoom(z)
end

function Renderer:_update_play_viewport()
	local win_w <const>, win_h <const> = self.win_w, self.win_h
	local tw <const>, th <const> = self._target_w, self._target_h
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	self._zoom_min = min_s
	self._zoom_max = max_s
	-- Cap effective world pixel density via _world_scale while keeping Swapchain HUD/UI at native high_dpi;
	-- transpose target axes on portrait<->landscape rotation without reallocating offscreen targets.
	local min_blit <const> = 1.0 / self._world_scale
	local blit_n <const> = math_max(min_blit, win_w / tw, win_h / th)
	local blit_r <const> = math_max(min_blit, win_w / th, win_h / tw)
	local rot <const> = blit_r < blit_n - 1e-5
	local max_w <const> = rot and th or tw
	local max_h <const> = rot and tw or th
	local blit_s <const> = rot and blit_r or blit_n
	local vw <const> = blit_s <= 1.0 + 1e-5 and win_w or math_min(max_w, math_max(1, math_ceil(win_w / blit_s - 1e-6)))
	local vh <const> = blit_s <= 1.0 + 1e-5 and win_h or math_min(max_h, math_max(1, math_ceil(win_h / blit_s - 1e-6)))
	local pv <const> = self._play_view
	pv.rot = rot
	pv.scale = blit_s
	pv.vw = vw
	pv.vh = vh
	local dx <const> = (win_w - vw * blit_s) * 0.5
	local dy <const> = (win_h - vh * blit_s) * 0.5
	pv.sx = dx < 0 and math_ceil(dx) or math_floor(dx)
	pv.sy = dy < 0 and math_ceil(dy) or math_floor(dy)
	if self._user_zoomed then
		self._target_zoom = math_max(min_s, math_min(max_s, self._target_zoom))
		self:_set_play_zoom(math_max(min_s, math_min(max_s, self._play_zoom)))
	else
		self:_apply_play_zoom(default_play_zoom(win_w, win_h, min_s, max_s))
	end
end

function Renderer:adjust_zoom(dy)
	if not dy or dy == 0 or self.unsupported then
		return self._target_zoom
	end
	local steps <const> = math_max(-6, math_min(6, dy))
	local next_z <const> = math_max(self._zoom_min, math_min(self._zoom_max, self._target_zoom * (PLAY_ZOOM_STEP ^ steps)))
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
	self._set_cam_rotated(math_abs(self.cam_angle) > 0.02)
end

function Renderer:reset_camera_angle()
	self._target_angle = 0.0
end

function Renderer:recenter_camera()
	self._target_angle = 0.0
	self._user_zoomed = false
	if not self.unsupported then
		self._target_zoom = default_play_zoom(self.win_w, self.win_h, self._zoom_min, self._zoom_max)
	end
end

function Renderer:hero_screen_pos()
	return self._hero_screen_x, self._hero_screen_y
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
		local expo_s <const> = tt.expo ^ INV_GAMMA
		local sun <const> = tt.sun
		local inv_sz <const> = sun[3] > 1e-4 and (1.0 / sun[3]) or 1.0
		local sun_dx <const> = sun[1] * inv_sz
		local sun_dy <const> = sun[2] * inv_sz
		local sh_len <const> = math_sqrt(sun_dx * sun_dx + sun_dy * sun_dy)
		local hsd_s <const> = sh_len > 1e-4 and (math_max(sh_len * 0.92, 0.18) / sh_len) or 0.0
		self._tod_hour = hour
		self._expo_s = expo_s
		self._bg_col = outer_fog_argb(tt)
		self._tod_sun_dx = sun_dx
		self._tod_sun_dy = sun_dy
		self._tod_hsd_x = -sun_dx * hsd_s
		self._tod_hsd_y = -sun_dy * hsd_s
	end
	return tt
end

function Renderer:_emit_env(batch, spr, sun_x, sun_y, sun_z, tt, clock, ex, ey, sw, sh, scale, light_n, light_ips, fog_u0, fog_v0, fog_dux, fog_dvx, fog_duy, fog_dvy, fog_blend, fog_zmul, hx, hy, hz, hfx, hfy, sdx, sdy, target_rot)
	local env <const> = lit.env
	local gain <const> = tt.gain
	local lift <const> = tt.lift
	local sh_tint <const> = tt.sh_tint
	local inv_sw <const> = sw > 1 and (1.0 / sw) or 1.0
	local inv_sh <const> = sh > 1 and (1.0 / sh) or 1.0
	local inv_sc <const> = scale > 1e-4 and (1.0 / scale) or 1.0
	local ao_str <const> = 0.45 + 0.35 * tt.bg_lum
	local bloom_active <const> = self.bloom_enabled and tt.bloom > 0.001
	local bloom_gain <const> = bloom_active and (tt.bloom * 1.8) or 0.0
	batch:add(env(0, sun_x, sun_y, spr))
	batch:add(env(1, sun_z, tt.emi, spr))
	batch:add(env(2, tt.lit[1], tt.lit[2], spr))
	batch:add(env(3, tt.lit[3], light_n, spr))
	batch:add(env(4, tt.shade[1], tt.shade[2], spr))
	batch:add(env(5, tt.shade[3], light_ips, spr))
	batch:add(env(6, gain[1] - lift[1], gain[2] - lift[2], spr))
	batch:add(env(7, gain[3] - lift[3], self._expo_s, spr))
	batch:add(env(8, lift[1], lift[2], spr))
	batch:add(env(9, lift[3], tt.sat, spr))
	batch:add(env(10, tt.vig * 1.6, clock, spr))
	batch:add(env(11, tt.fog_day, tt.fog_dusk, spr))
	batch:add(env(12, ex, ey, spr))
	batch:add(env(13, inv_sw, inv_sh, spr))
	batch:add(env(14, bloom_gain, 0.0, spr))
	local fx_mask <const> = (self.shadow_mask & 31) | ((self.post_mask & 15) << 5) | (target_rot and 512 or 0) | (self.deep_fog_cull and 1024 or 0)
	batch:add(env(15, inv_sc, fx_mask, spr))
	batch:add(env(16, fog_u0, fog_v0, spr))
	batch:add(env(17, fog_dux, fog_dvx, spr))
	batch:add(env(18, fog_duy, fog_dvy, spr))
	batch:add(env(19, fog_blend, fog_zmul, spr))
	batch:add(env(20, sh_tint[1], sh_tint[2], spr))
	batch:add(env(21, sh_tint[3], tt.sh_str, spr))
	batch:add(env(22, hx, hy, spr))
	batch:add(env(23, hz, ao_str, spr))
	batch:add(env(24, hfx, hfy, spr))
	batch:add(env(25, sdx, sdy, spr))
end

function Renderer:_emit_play_lights(batch, spr, tt, clock, vw, vh, cam_wx, cam_wy, ca, sa, ps, fog_s)
	local stats <const> = self.cull_stats
	stats.lights_sub = 0
	stats.lights_cull = self._fc_lights_cull
	local lamp_g <const>, win_g <const> = tt.lamp_g, tt.win_g
	if lamp_g <= MIN_LIGHT_PEAK and win_g <= MIN_LIGHT_PEAK then
		return 0, false
	end
	local fog <const> = self._fog
	local fog_fading <const> = fog.fading
	local vp <const> = self._vis_pools
	local light_push <const> = lit.light
	local ln = 0
	local has_flicker = false
	for i = 1, self._vis_pool_n do
		local p <const> = vp[i]
		local cov <const> = fog_fading and fog:light_cov(p.ex, p.ey, fog_s) or 1.0
		if cov > 0.001 then
			local kind <const> = p.kind
			local g <const> = (kind == 3) and win_g or lamp_g
			if g >= MIN_LIGHT_PEAK then
				local u <const>, v <const> = project_rot(p.wx, p.wy, p.wz, vw, vh, cam_wx, cam_wy, ca, sa, ps)
				local rx <const>, ry <const> = p.rx * ps, p.ry * ps
				if u + rx > 0 and u - rx < vw and v + ry > 0 and v - ry < vh then
					local flk = 1.0
					if kind == 2 then
						flk = 1.0 + 0.06 * math_sin(clock * 14 + p.tick) + 0.04 * math_sin(clock * 27)
					elseif kind == 1 then
						flk = 1.0 + 0.025 * math_sin(clock * 6 + p.tick)
					end
					local base_inten <const> = p.inten * g * flk
					if base_inten >= MIN_LIGHT_PEAK then
						if kind == 1 or kind == 2 then
							has_flicker = true
						end
						local inten <const> = base_inten * cov
						local col <const> = p.col
						local eu <const>, ev <const> = project_rot(p.ex, p.ey, p.ez, vw, vh, cam_wx, cam_wy, ca, sa, ps)
						local pa <const>, pb <const> = light_push(
							ln, spr, u, v, 1.0 / rx, 1.0 / ry,
							eu, ev, p.wz, p.ez,
							col[1] * inten, col[2] * inten, col[3] * inten
						)
						batch:add(pa)
						batch:add(pb)
						ln = ln + 1
						if ln >= MAX_LIGHTS then
							break
						end
					end
				end
			end
		end
	end
	stats.lights_sub = ln
	return ln, has_flicker
end

function Renderer:_ensure_char_nrm(batch, clist, n)
	local sent <const> = self._nrm_sent
	for i = 1, n do
		local nspr <const> = clist[i][2]
		if nspr and not sent[nspr] then
			batch:add(lit.nrm(nspr))
			sent[nspr] = true
		end
	end
end

function Renderer:_clear_nrm_sent()
	local sent <const> = self._nrm_sent
	for k in pairs(sent) do
		sent[k] = nil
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
	self._slice_step = wpack.slice_step
	self._slice_mat = wpack.slice_mat
	self:_clear_nrm_sent()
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
	self:_clear_nrm_sent()

	if not self._scene_pass then
		local tw <const>, th <const> = startup_target_size(self.win_w, self.win_h, self._world_scale)
		self._target_w = tw
		self._target_h = th
		self._scene_cache_valid = false
		local scene_pass <const>, scene_col <const>, scene_geo <const> = soluna.target {
			width = tw,
			height = th,
			colors = 2,
			color0 = "clear",
			color1 = "clear",
			depth = 0,
		}
		self._scene_pass = scene_pass
		self._scene_col = scene_col
		self._scene_geo = scene_geo
		local bw <const>, bh <const> = math_max(1, tw // 2), math_max(1, th // 2)
		local ba_pass <const>, ba_col <const> = soluna.target {
			width = bw,
			height = bh,
			colors = 1,
			color0 = "dontcare",
			depth = 0,
		}
		local bb_pass <const>, bb_col <const> = soluna.target {
			width = bw,
			height = bh,
			colors = 1,
			color0 = "dontcare",
			depth = 0,
		}
		self._bloom_a_pass = ba_pass
		self._bloom_a = ba_col
		self._bloom_b_pass = bb_pass
		self._bloom_b = bb_col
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
	self._scene_cache_valid = false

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

	-- Adapt offscreen stage target orientation/scale without altering CreateScreen's logical Yoga UI layout.
	local tw <const>, th <const> = self._target_w, self._target_h
	local cap_s <const> = self._world_scale
	local fit_n <const> = math_min(cap_s, tw / vw, th / vh)
	local fit_r <const> = math_min(cap_s, th / vw, tw / vh)
	local stg_rot <const> = fit_r > fit_n + 1e-5
	local eff_tw <const> = stg_rot and th or tw
	local eff_th <const> = stg_rot and tw or th
	local stg_rt_s <const> = stg_rot and fit_r or fit_n
	self._stage_rot = stg_rot
	self._stage_rt_s = stg_rt_s
	self._stage_rt_w = stg_rt_s >= 1.0 - 1e-5 and vw or math_min(eff_tw, math_max(1, math_ceil(vw * stg_rt_s - 1e-6)))
	self._stage_rt_h = stg_rt_s >= 1.0 - 1e-5 and vh or math_min(eff_th, math_max(1, math_ceil(vh * stg_rt_s - 1e-6)))

	self.scale = s
	self.vw = vw
	self.vh = vh
	local sdx <const> = (win_w - vw * s) * 0.5
	local sdy <const> = (win_h - vh * s) * 0.5
	self.sx = sdx < 0 and math_ceil(sdx) or math_floor(sdx)
	self.sy = sdy < 0 and math_ceil(sdy) or math_floor(sdy)
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	self._set_scale(s)
	self._set_sx(self.sx)
	self._set_sy(self.sy)
	S.end_batch()
	self:_update_play_viewport()
end

function Renderer:sync_local_hour(clock)
	if self._tod_override ~= nil then
		return
	end
	local now <const> = clock or 0
	if self._last_tod_poll ~= nil and (now - self._last_tod_poll) < 1.0 then
		return
	end
	self._last_tod_poll = now
	local dt <const> = os_date("*t")
	local h <const> = (dt and dt.hour) or 15
	if self.hour ~= h then
		self.hour = h
	end
	if self._last_sig_hour ~= h then
		self._last_sig_hour = h
		self._set_tod_hour(h)
	end
end

function Renderer:cycle_tod()
	if not self._tod_data then
		return self.hour
	end
	local next_h <const> = tod_mod.cycle(self._tod_data, self.hour)
	self._tod_override = next_h
	self.hour = next_h
	local ih <const> = math_floor(next_h)
	self._last_sig_hour = ih
	self._set_tod_hour(ih)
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

-- Shared world picking: matches visible drawn entity badges (z=0.35 / 0.06) first,
-- then falls back to ground-plane tile unprojection (preserving hero self-clicks).
function Renderer:pick_world_tile(mx, my, snap_world)
	if not self.ready or self.unsupported or not self._scene then
		return nil, nil
	end
	local pv <const> = self._play_view
	local sx <const>, sy <const>, scale <const> = pv.sx, pv.sy, pv.scale
	local pw <const>, ph <const> = pv.vw * scale, pv.vh * scale
	if mx < sx or mx >= sx + pw or my < sy or my >= sy + ph then
		return nil, nil
	end
	if snap_world and snap_world.ready and self._entities then
		local active_vis <const> = self._fog and self._fog.vis or nil
		local ex <const>, ey <const> = self._entities:pick_at(mx, my, snap_world, pv, active_vis)
		if ex and ey then
			return ex, ey
		end
	end
	return self:screen_to_tile(mx, my)
end

function Renderer:play_view()
	return self._play_view
end

function Renderer:tile_to_screen(tx, ty, z)
	if not self.ready or self.unsupported or not self._scene then
		return nil, nil
	end
	local pv <const> = self._play_view
	local u <const>, v <const> = project_rot(tx, ty, z or 0, pv.vw, pv.vh, pv.cam_wx, pv.cam_wy, pv.ca, pv.sa, pv.proj_scale)
	return pv.sx + u * pv.scale, pv.sy + v * pv.scale
end

function Renderer:set_hover_tile(tx, ty, col)
	self._hover_tx = tx
	self._hover_ty = ty
	self._hover_col = col
end

local function has_many_struct_diffs(prev, cur, limit)
	local diff = 0
	for i = 1, MAP_W * MAP_H do
		local a <const> = prev[i] & CELL_SIG_MASK
		local b <const> = cur[i] & CELL_SIG_MASK
		if a ~= b then
			local na <const> = ((a & 0xff) == 3) and (a - 1) or a
			local nb <const> = ((b & 0xff) == 3) and (b - 1) or b
			if na ~= nb then
				diff = diff + 1
				if diff > limit then
					return true
				end
			end
		end
	end
	return false
end

local function clear_arr(t, n)
	for i = 1, n do
		t[i] = nil
	end
end

function Renderer:_clear_scene_scratch()
	local model_list <const> = self._model_list
	if model_list then
		for i = 1, #model_list do
			local m <const> = model_list[i]
			m.count = 0
			local pl <const> = m.placements
			clear_arr(pl, #pl)
		end
	end
	local z_buckets <const> = self._z_buckets
	if z_buckets then
		for _, zl in pairs(z_buckets) do
			zl.n = 0
			clear_arr(zl, #zl)
		end
	end
	local z_list <const> = self._z_list
	if z_list then
		clear_arr(z_list, #z_list)
	end
	local vp <const> = self._vis_pools
	if vp then
		clear_arr(vp, self._vis_pool_n)
		self._vis_pool_n = 0
	end
	local pool <const> = self._vis_chunk_pool
	if pool then
		for i = 1, #pool do
			local e <const> = pool[i]
			e.ch = nil
			clear_arr(e.sm_g, e.sm_gn); clear_arr(e.sm_st, e.sm_gn); e.sm_gn = 0; e.sm_has_dyn = false
			clear_arr(e.vis_sm_g, e.vis_sm_gn); e.vis_sm_gn = 0
			clear_arr(e.st_g, e.st_gn); e.st_gn = 0
			clear_arr(e.dy_g, e.dy_gn); e.dy_gn = 0
			clear_arr(e.ag_g, e.ag_gn); e.ag_gn = 0
			clear_arr(e.st_p, e.st_pn); e.st_pn = 0
			clear_arr(e.dy_p, e.dy_pn); e.dy_pn = 0
			clear_arr(e.ag_p, e.ag_pn); e.ag_pn = 0
			e.has_any = false
		end
	end
	self._vis_chunk_n = 0
	self._fc_scene = nil
	self._fc_ver = -1
	self._fc_cull = nil
	self._fc_angle = nil
	self._fc_empty_base = 0
	self._fc_lights_cull = 0
end

function Renderer:sync_world(snap)
	if not self.ready or not self.world_ready or not snap or not snap.world or not snap.world.ready then
		return
	end
	local world <const> = snap.world
	local level_changed <const> = (world.dnum ~= self._dnum or world.dlevel ~= self._dlevel)
	local terrain_changed <const> = level_changed or (world.terrain_ver ~= self._terrain_ver) or (self._scene == nil)

	local prev_terrain <const> = self._terrain_ref
	local map_reset = level_changed
	if terrain_changed then
		local patched = false
		if not level_changed and self._scene and prev_terrain then
			patched = scene_mod.try_update_doors(self._scene, self._models, world, prev_terrain)
		end
		if not patched then
			if not level_changed and prev_terrain and has_many_struct_diffs(prev_terrain, world.terrain, 16) then
				map_reset = true
			end
			self:_clear_scene_scratch()
			self._scene = scene_mod.build(self._models, self._ground_idx, world)
		end
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self._shd_geom_ver = self._shd_geom_ver + 1
		self._fc_ver = -1
	end

	local vis_ver <const> = world.vis_ver or 0
	local vis_changed <const> = terrain_changed or (vis_ver ~= self._last_world_vis_ver)
	self._last_world_vis_ver = vis_ver
	self._terrain_ref = world.terrain

	if self._hero:sync(world.hero, map_reset, world.vis, vis_changed) then
		self._snap_cam = true
		self._fog_pending_snap = true
	end

	if terrain_changed then
		self._applied_vis_seq = -1
		if map_reset then
			self._fog_pending_snap = true
		end
	end
end

local function quantize_cov(cov)
	if cov <= 0.0 then
		return -1
	end
	if cov >= 1.0 then
		return 0
	end
	local q <const> = math_floor(cov * 16.0 + 0.5)
	if q <= 0 then
		return -1
	end
	return q >= 16 and 0 or q
end

function Renderer:_add_bucket_prop(z_buckets, z_list, zn, bz, fade_q, item)
	local key <const> = fade_q == 0 and bz or (bz + fade_q * 100.0)
	local list = z_buckets[key]
	if not list then
		list = { n = 0, z = bz, fade_q = fade_q }
		z_buckets[key] = list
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

local function alloc_vis_chunk_entry()
	return {
		ch = nil,
		sm_g = table_create(16, 0), sm_st = table_create(16, 0), sm_gn = 0, sm_has_dyn = false,
		vis_sm_g = table_create(16, 0), vis_sm_gn = 0,
		st_g = table_create(16, 0), st_gn = 0,
		dy_g = table_create(16, 0), dy_gn = 0,
		ag_g = table_create(16, 0), ag_gn = 0,
		st_p = table_create(32, 0), st_pn = 0,
		dy_p = table_create(32, 0), dy_pn = 0,
		ag_p = table_create(32, 0), ag_pn = 0,
		st_g_cull = 0, dy_g_cull = 0,
		st_p_cull = 0, dy_p_cull = 0,
		st_c_cull = 0, dy_c_cull = 0,
		st_sl_cull = 0, dy_sl_cull = 0,
		has_any = false,
	}
end

-- Stage 1 static fog filter: runs ONLY when scene, fog._exp_ver, or deep_fog_cull changes.
-- Pre-filters lights (100% angle-independent), statically resolved grounds/props, and empty chunks;
-- isolates only height-shifted fog-fringe grounds/props into dy_g/dy_p for Stage 2 angle filtering.
function Renderer:_sync_fog_cache(sc, fog, use_cull)
	local ever <const> = fog._exp_ver
	if self._fc_scene == sc and self._fc_ver == ever and self._fc_cull == use_cull then
		return self._vis_chunk_n
	end
	self._fc_scene = sc
	self._fc_ver = ever
	self._fc_cull = use_cull
	self._fc_angle = nil

	-- Tier 4 (Point lights): camera-angle independent; filtered once per _exp_ver.
	local pools <const> = sc.pools
	local vp <const> = self._vis_pools
	local vpn = 0
	local lcull = 0
	for i = 1, #pools do
		local p <const> = pools[i]
		if fog:is_exp(p.ex, p.ey) then
			if use_cull and not fog:light_visible(p.wx, p.wy, p.rx, p.ry) then
				lcull = lcull + 1
			else
				vpn = vpn + 1
				vp[vpn] = p
			end
		end
	end
	for i = vpn + 1, self._vis_pool_n do
		vp[i] = nil
	end
	self._vis_pool_n = vpn
	self._fc_lights_cull = lcull

	local chunks <const> = sc.chunks
	local rim_chunks <const> = fog.rim_chunks
	local rim_cn <const> = fog.rim_chunk_n
	local pool <const> = self._vis_chunk_pool
	local n = 0
	local empty = 0

	for rci = 1, rim_cn do
		local ch <const> = chunks[rim_chunks[rci]]
		if not ch or (use_cull and not fog:chunk_possible(ch)) then
			empty = empty + 1
		else
			local idx <const> = n + 1
			local e = pool[idx]
			if not e then
				e = alloc_vis_chunk_entry()
				pool[idx] = e
			end
			local sm_g <const>, sm_st <const> = e.sm_g, e.sm_st
			local st_g <const>, dy_g <const> = e.st_g, e.dy_g
			local st_p <const>, dy_p <const> = e.st_p, e.dy_p
			local sm_gn, sm_has_dyn = 0, false
			local st_gn, dy_gn = 0, 0
			local st_pn, dy_pn = 0, 0
			local g_cull, p_cull, c_cull, sl_cull = 0, 0, 0, 0

			-- Preserve exact ch.grounds order for cliff sides + orthogonally adjacent soil tiles (equal depth 15526).
			local grounds <const> = ch.grounds
			for i = 1, #grounds do
				local o <const> = grounds[i]
				if fog:is_ground_rim(o.x, o.y) then
					if o.cliff_mask ~= 0 or o.cliff_adj then
						if not use_cull or fog:ground_flat_visible(o.x, o.y) then
							sm_gn = sm_gn + 1
							sm_g[sm_gn] = o
							sm_st[sm_gn] = true
						elseif not fog:ground_360_possible(o.x, o.y) then
							g_cull = g_cull + 1
						else
							sm_gn = sm_gn + 1
							sm_g[sm_gn] = o
							sm_st[sm_gn] = false
							sm_has_dyn = true
						end
					elseif not use_cull then
						st_gn = st_gn + 1
						st_g[st_gn] = o
					elseif not o.soil then
						if fog:ground_flat_visible(o.x, o.y) then
							st_gn = st_gn + 1
							st_g[st_gn] = o
						else
							g_cull = g_cull + 1
						end
					elseif fog:ground_flat_visible(o.x, o.y) then
						st_gn = st_gn + 1
						st_g[st_gn] = o
					elseif not fog:ground_360_possible(o.x, o.y) then
						g_cull = g_cull + 1
					else
						dy_gn = dy_gn + 1
						dy_g[dy_gn] = o
					end
				end
			end

			local props <const> = ch.props
			for i = 1, #props do
				local b <const> = props[i]
				if fog:is_near_exp(b.x, b.y) then
					if not use_cull then
						st_pn = st_pn + 1
						st_p[st_pn] = b
					else
						local m <const> = b.model
						local rad <const> = m.rad_w + 0.06
						if fog:box_visible(b.x, b.y, rad) then
							st_pn = st_pn + 1
							st_p[st_pn] = b
						elseif not fog:prop_360_possible(b.x, b.y, rad, b.z + m.z_lo, b.z + m.z_hi) then
							if m.cull_tier == 2 then
								c_cull = c_cull + 1
							else
								p_cull = p_cull + 1
							end
							sl_cull = sl_cull + m.layers
						else
							dy_pn = dy_pn + 1
							dy_p[dy_pn] = b
						end
					end
				end
			end

			if sm_gn == 0 and st_gn == 0 and dy_gn == 0 and st_pn == 0 and dy_pn == 0 then
				empty = empty + 1
			else
				for i = sm_gn + 1, e.sm_gn do sm_g[i] = nil; sm_st[i] = nil end
				for i = st_gn + 1, e.st_gn do st_g[i] = nil end
				for i = dy_gn + 1, e.dy_gn do dy_g[i] = nil end
				for i = st_pn + 1, e.st_pn do st_p[i] = nil end
				for i = dy_pn + 1, e.dy_pn do dy_p[i] = nil end
				e.ch = ch
				e.sm_gn = sm_gn
				e.sm_has_dyn = sm_has_dyn
				e.st_gn = st_gn
				e.dy_gn = dy_gn
				e.st_pn = st_pn
				e.dy_pn = dy_pn
				e.st_g_cull = g_cull
				e.st_p_cull = p_cull
				e.st_c_cull = c_cull
				e.st_sl_cull = sl_cull
				e.dy_g_cull = 0
				e.dy_p_cull = 0
				e.dy_c_cull = 0
				e.dy_sl_cull = 0
				if not sm_has_dyn then
					for i = 1, e.vis_sm_gn do e.vis_sm_g[i] = nil end
					e.vis_sm_gn = 0
				end
				if dy_gn == 0 then
					for i = 1, e.ag_gn do e.ag_g[i] = nil end
					e.ag_gn = 0
				end
				if dy_pn == 0 then
					for i = 1, e.ag_pn do e.ag_p[i] = nil end
					e.ag_pn = 0
				end
				e.has_any = (sm_gn + st_gn + st_pn) > 0
				n = idx
			end
		end
	end

	for i = n + 1, self._vis_chunk_n do
		local e <const> = pool[i]
		e.ch = nil
		clear_arr(e.sm_g, e.sm_gn); clear_arr(e.sm_st, e.sm_gn); e.sm_gn = 0; e.sm_has_dyn = false
		clear_arr(e.vis_sm_g, e.vis_sm_gn); e.vis_sm_gn = 0
		clear_arr(e.st_g, e.st_gn); e.st_gn = 0
		clear_arr(e.dy_g, e.dy_gn); e.dy_gn = 0
		clear_arr(e.ag_g, e.ag_gn); e.ag_gn = 0
		clear_arr(e.st_p, e.st_pn); e.st_pn = 0
		clear_arr(e.dy_p, e.dy_pn); e.dy_pn = 0
		clear_arr(e.ag_p, e.ag_pn); e.ag_pn = 0
		e.has_any = false
	end
	self._vis_chunk_n = n
	self._fc_empty_base = empty
	return n
end

-- Stage 2 dynamic angle filter: runs ONLY when _exp_ver or cam_angle changes; tests ONLY fog-fringe items.
function Renderer:_sync_angle_fringe(fog, angle, ca, sa)
	if self._fc_angle == angle then
		return
	end
	self._fc_angle = angle
	if not self._fc_cull then
		return
	end
	local up_x <const> = -UP_Z_SCALE * (ca + sa)
	local up_y <const> = -UP_Z_SCALE * (ca - sa)
	local pool <const> = self._vis_chunk_pool
	for i = 1, self._vis_chunk_n do
		local e <const> = pool[i]
		local g_cull = 0
		local vis_sm_n = e.sm_gn
		if e.sm_has_dyn then
			local sm_g <const>, sm_st <const>, vis_sm_g <const> = e.sm_g, e.sm_st, e.vis_sm_g
			vis_sm_n = 0
			for k = 1, e.sm_gn do
				local o <const> = sm_g[k]
				if sm_st[k] or fog:ground_dyn_visible(o.x, o.y, o.soil, o.cliff_mask ~= 0, up_x, up_y) then
					vis_sm_n = vis_sm_n + 1
					vis_sm_g[vis_sm_n] = o
				else
					g_cull = g_cull + 1
				end
			end
			for k = vis_sm_n + 1, e.vis_sm_gn do vis_sm_g[k] = nil end
			e.vis_sm_gn = vis_sm_n
		end

		local dy_gn <const> = e.dy_gn
		local ag_gn = 0
		if dy_gn > 0 then
			local dy_g <const>, ag_g <const> = e.dy_g, e.ag_g
			for k = 1, dy_gn do
				local o <const> = dy_g[k]
				if fog:ground_dyn_visible(o.x, o.y, o.soil, false, up_x, up_y) then
					ag_gn = ag_gn + 1
					ag_g[ag_gn] = o
				else
					g_cull = g_cull + 1
				end
			end
			for k = ag_gn + 1, e.ag_gn do ag_g[k] = nil end
			e.ag_gn = ag_gn
		end
		e.dy_g_cull = g_cull

		local dy_pn <const> = e.dy_pn
		local ag_pn = 0
		local p_cull, c_cull, sl_cull = 0, 0, 0
		if dy_pn > 0 then
			local dy_p <const>, ag_p <const> = e.dy_p, e.ag_p
			for k = 1, dy_pn do
				local b <const> = dy_p[k]
				local m <const> = b.model
				if fog:prop_dyn_visible(b.x, b.y, m.rad_w + 0.06, b.z + m.z_lo, b.z + m.z_hi, up_x, up_y) then
					ag_pn = ag_pn + 1
					ag_p[ag_pn] = b
				else
					if m.cull_tier == 2 then
						c_cull = c_cull + 1
					else
						p_cull = p_cull + 1
					end
					sl_cull = sl_cull + m.layers
				end
			end
			for k = ag_pn + 1, e.ag_pn do ag_p[k] = nil end
			e.ag_pn = ag_pn
		end
		e.dy_p_cull = p_cull
		e.dy_c_cull = c_cull
		e.dy_sl_cull = sl_cull
		e.has_any = (vis_sm_n + e.st_gn + ag_gn + e.st_pn + ag_pn) > 0
	end
end

function Renderer:_emit_bloom(batch, act_tw, act_th)
	local bloom_active <const> = self.bloom_enabled and self._tod.bloom > 0.001
	if not bloom_active then
		return
	end
	local bw <const> = math_max(1, act_tw // 2)
	local bh <const> = math_max(1, act_th // 2)
	local bloom <const> = lit.bloom
	batch:pass(self._bloom_a_pass)
	batch:add(matclip.rect(bw, bh), 0, 0)
	batch:add(bloom(self._scene_col, 0, bw, bh, act_tw, act_th))
	batch:add(matclip.rect())

	batch:pass(self._bloom_b_pass)
	batch:add(matclip.rect(bw, bh), 0, 0)
	batch:add(bloom(self._bloom_a, 1, bw, bh, bw, bh))
	batch:add(matclip.rect())

	batch:pass(self._bloom_a_pass)
	batch:add(matclip.rect(bw, bh), 0, 0)
	batch:add(bloom(self._bloom_b, 2, bw, bh, bw, bh))
	batch:add(matclip.rect())
end

function Renderer:_render_world_passes(batch, vw, vh, ps, sc, fog, tt, rim_cn, fb, fog_fading, fog_vis_ver, fog_exp_ver, sun_dx, sun_dy, hero, rot, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, char_fi, clock)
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
	local ground_str <const> = self._ground_str
	local grn = 0
	local push <const> = lit.push
	local gpush <const> = lit.ground_push
	local gspr <const> = self._ground_spr

	local z_buckets <const> = self._z_buckets
	local z_list <const> = self._z_list
	local zn = 0
	local slice_budget = SLICE_MAX_BUDGET

	local fog_s <const> = fb * fb * (3.0 - 2.0 * fb)
	local use_cull <const> = self.deep_fog_cull

	local vc_n <const> = self:_sync_fog_cache(sc, fog, use_cull)
	self:_sync_angle_fringe(fog, angle, ca, sa)
	local vis_chunks <const> = self._vis_chunk_pool
	local empty_frust = 0
	local drawn_chunks = 0
	local g_sub, g_cull = 0, 0
	local p_sub, p_cull = 0, 0
	local c_sub, c_cull = 0, 0
	local sl_sub, sl_cull = 0, 0

	for vci = 1, vc_n do
		local e <const> = vis_chunks[vci]
		g_cull = g_cull + e.st_g_cull + e.dy_g_cull
		p_cull = p_cull + e.st_p_cull + e.dy_p_cull
		c_cull = c_cull + e.st_c_cull + e.dy_c_cull
		sl_cull = sl_cull + e.st_sl_cull + e.dy_sl_cull
		if not e.has_any then
			empty_frust = empty_frust + 1
		else
			local ch <const> = e.ch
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
				local ch_emitted = 0
				local sml <const> = e.sm_has_dyn and e.vis_sm_g or e.sm_g
				local sml_n <const> = e.sm_has_dyn and e.vis_sm_gn or e.sm_gn
				for i = 1, sml_n do
					local o <const> = sml[i]
					local gfade_q <const> = fog_fading and quantize_cov(fog:ground_cov(o.x, o.y, fog_s)) or 0
					if gfade_q >= 0 then
						local sx <const>, sy <const> = project_rot(o.x, o.y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
						if inside or (sx > -gm_x and sx < vw + gm_x and sy > -gm_y and sy < vh + gm_y) then
							local cm <const> = o.cliff_mask
							local fbits <const> = gfade_q << 4
							if o.soil then
								gn = gn + 1
								gbuf_str[gn] = push(G, F_GROUND_SOIL | fbits, gspr, sx, sy, 0, o.tid, o.wpack)
							elseif gfade_q == 0 then
								grn = grn + 1
								ground_str[grn] = gpush(G, F_GROUND_TILE, gspr, sx, sy, 0, o.tid, o.wpack)
							else
								gn = gn + 1
								gbuf_str[gn] = push(G, F_GROUND_TILE | fbits, gspr, sx, sy, 0, o.tid, o.wpack)
							end
							if cm ~= 0 then
								if (cm & side_x_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(G, side_x_flag | fbits, gspr, sx, sy, 0, 0, 0)
								end
								if (cm & side_y_bit) ~= 0 then
									gn = gn + 1
									gbuf_str[gn] = push(G, side_y_flag | fbits, gspr, sx, sy, 0, 0, 0)
								end
							end
							g_sub = g_sub + 1
							ch_emitted = ch_emitted + 1
						end
					end
				end
				for pass_g = 1, 2 do
					local gl <const> = pass_g == 1 and e.st_g or e.ag_g
					local gl_n <const> = pass_g == 1 and e.st_gn or e.ag_gn
					for i = 1, gl_n do
						local o <const> = gl[i]
						local gfade_q <const> = fog_fading and quantize_cov(fog:ground_cov(o.x, o.y, fog_s)) or 0
						if gfade_q >= 0 then
							local sx <const>, sy <const> = project_rot(o.x, o.y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
							if inside or (sx > -gm_x and sx < vw + gm_x and sy > -gm_y and sy < vh + gm_y) then
								local gbase_flag <const> = o.soil and F_GROUND_SOIL or F_GROUND_TILE
								if gfade_q == 0 then
									grn = grn + 1
									ground_str[grn] = gpush(G, gbase_flag, gspr, sx, sy, 0, o.tid, o.wpack)
								else
									gn = gn + 1
									gbuf_str[gn] = push(G, gbase_flag | (gfade_q << 4), gspr, sx, sy, 0, o.tid, o.wpack)
								end
								g_sub = g_sub + 1
								ch_emitted = ch_emitted + 1
							end
						end
					end
				end

				for pass_p = 1, 2 do
					local pl <const> = pass_p == 1 and e.st_p or e.ag_p
					local pl_n <const> = pass_p == 1 and e.st_pn or e.ag_pn
					for i = 1, pl_n do
						local b <const> = pl[i]
						local pfade_q <const> = fog_fading and quantize_cov(fog:prop_cov(b.x, b.y, fog_s)) or 0
						if pfade_q >= 0 then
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
									b.fade_q = pfade_q
									local mc <const> = m.count + 1
									m.count = mc
									m.placements[mc] = b
									ch_emitted = ch_emitted + 1
									if m.cull_tier == 2 then
										c_sub = c_sub + 1
									else
										p_sub = p_sub + 1
									end
									sl_sub = sl_sub + m.layers
								end
							end
						end
					end
				end
				if ch_emitted == 0 then
					empty_frust = empty_frust + 1
				else
					drawn_chunks = drawn_chunks + 1
				end
			end
		end
	end

	local stats <const> = self.cull_stats
	stats.rim_chunks = rim_cn
	stats.active_chunks = vc_n
	stats.empty_chunks = self._fc_empty_base + empty_frust
	stats.drawn_chunks = drawn_chunks
	stats.ground_sub = g_sub
	stats.ground_cull = g_cull
	stats.prop_sub = p_sub
	stats.prop_cull = p_cull
	stats.canopy_sub = c_sub
	stats.canopy_cull = c_cull
	stats.slices_sub = sl_sub
	stats.slices_cull = sl_cull

	local has_water = false
	local model_list <const> = self._model_list
	for mi = 1, #model_list do
		local m <const> = model_list[mi]
		local mc <const> = m.count
		if mc > 0 then
			if m.has_water then
				has_water = true
			end
			local pl <const> = m.placements
			for i = 1, mc do
				local b <const> = pl[i]
				zn = self:_add_bucket_prop(z_buckets, z_list, zn, b.z, b.fade_q, b)
			end
			m.count = 0
		end
	end

	-- Pass 1 (_scene_pass): MRT color0 (shaded HDR + meta) + color1 (16-bit depth + octahedral normal)
	local act_tw <const> = rot and vh or vw
	local act_th <const> = rot and vw or vh
	batch:pass(self._scene_pass)
	batch:add(matclip.rect(act_tw, act_th), 0, 0)

	if fog_vis_ver ~= self._fog_uploaded_ver then
		fog:emit_chunks(batch, gspr)
		self._fog_uploaded_ver = fog_vis_ver
	end

	local sun <const> = tt.sun
	if self._shd_geom_ver ~= self._shd_uploaded_geom_ver then
		shadow_mod.emit_geom(batch, gspr, sc)
		shadow_mod.emit_sun(batch, gspr, sun_dx, sun_dy)
		self._shd_uploaded_geom_ver = self._shd_geom_ver
		self._shd_release_pending = false
		self._shd_sun_dx = sun_dx
		self._shd_sun_dy = sun_dy
	elseif self._shd_sun_dx ~= sun_dx or self._shd_sun_dy ~= sun_dy then
		shadow_mod.emit_sun(batch, gspr, sun_dx, sun_dy)
		self._shd_sun_dx = sun_dx
		self._shd_sun_dy = sun_dy
	end

	local sun_rx <const> = ca * sun[1] - sa * sun[2]
	local sun_ry <const> = sa * sun[1] + ca * sun[2]
	local light_n <const>, has_flicker <const> = self:_emit_play_lights(batch, gspr, tt, clock, vw, vh, cam_wx, cam_wy, ca, sa, ps, fog_s)
	local inv_x <const> = 1.0 / (71.0 * ps)
	local inv_y <const> = 1.0 / (35.5 * ps)
	local su <const> = 2.0 / 196.0
	local sv <const> = 2.0 / 76.0
	local fog_dux <const> = (ca - sa) * inv_x * su
	local fog_dvx <const> = (-sa - ca) * inv_x * sv
	local fog_duy <const> = (ca + sa) * inv_y * su
	local fog_dvy <const> = (ca - sa) * inv_y * sv
	local fog_u0 <const> = (cam_wx + 9.0) * su - (vw * 0.5) * fog_dux - (vh * 0.5) * fog_duy
	local fog_v0 <const> = (cam_wy + 9.0) * sv - (vw * 0.5) * fog_dvx - (vh * 0.5) * fog_dvy
	local hdir <const> = hero.dir
	local dy_foot <const> = (hdir == 1 or hdir == 2 or hdir == 8) and 0 or -2
	local foot_u <const> = char_fu + 0.5 * ps
	local foot_v <const> = char_fv + (-1 + dy_foot) * ps
	self:_emit_env(batch, gspr, sun_rx, sun_ry, sun[3], tt, clock, cam_wx * 35.5, cam_wy * 35.5, vw, vh, 1, light_n, 1.0 / ps, fog_u0, fog_v0, fog_dux, fog_dvx, fog_duy, fog_dvy, fog_s, coords.RISE * ps, hero.x, hero.y, char_gz, foot_u, foot_v, self._tod_hsd_x, self._tod_hsd_y, rot)
	self:_add_param(batch, gspr, ca, sa, ps, rot and 1.0 or 0.0)
	if gn > 0 then
		for i = gn + 1, self._last_gbuf_n do
			gbuf_str[i] = nil
		end
		self._last_gbuf_n = gn
		batch:add(table_concat(gbuf_str, "", 1, gn))
	end

	if char_n > 0 then
		local clist <const> = self._hero.layers
		self:_ensure_char_nrm(batch, clist, char_n)
		for i = 1, char_n do
			batch:add(push(G, F_CHAR, clist[i][1], char_fu, char_fv, char_gz, clist[i][2]))
		end
	end

	local slice_step <const> = self._slice_step
	local slice_mat <const> = self._slice_mat
	for zi = 1, zn do
		local list <const> = z_list[zi]
		local d <const> = ((list.z + 2.0) / 6.5 + list.fade_q) * 0.0625
		batch:depth(d)
		local s <const> = batch:mark()
		for i = 1, list.n do
			local b <const> = list[i]
			local m <const> = b.model
			batch:layer(ps, angle + b.rot, b.sx, b.sy)
			batch:add(m.slices[m.layers] | slice_mat)
			batch:layer()
		end
		local e <const> = batch:mark()
		local cur_s, cur_e = s, e
		while true do
			local ns <const> = batch:mark()
			if batch:transform(cur_s, cur_e, slice_step) == 0 then
				break
			end
			cur_s, cur_e = ns, batch:mark()
		end
		list.n = 0
	end
	if zn > 0 then
		batch:depth()
	end
	if grn > 0 then
		for i = grn + 1, self._last_ground_n do
			ground_str[i] = nil
		end
		self._last_ground_n = grn
		batch:add(table_concat(ground_str, "", 1, grn))
	end
	batch:add(matclip.rect())

	-- Passes 2-4: Half-res Bloom (BRIGHT -> BLUR_H -> BLUR_V)
	self:_emit_bloom(batch, act_tw, act_th)

	self._sc_scene = sc
	self._sc_terrain_ver = self._terrain_ver
	self._sc_shd_geom_ver = self._shd_geom_ver
	self._sc_shd_sun_dx = sun_dx
	self._sc_shd_sun_dy = sun_dy
	self._sc_fog_vis_ver = fog_vis_ver
	self._sc_fog_exp_ver = fog_exp_ver
	self._sc_fog_blend = fb
	self._sc_fog_fading = fog_fading
	self._sc_hour = self.hour
	self._sc_shadow_mask = self.shadow_mask
	self._sc_post_mask = self.post_mask
	self._sc_bloom = self.bloom_enabled
	self._sc_deep_fog_cull = self.deep_fog_cull
	self._sc_vw = vw
	self._sc_vh = vh
	self._sc_rot = rot
	self._sc_ps = ps
	self._sc_cam_wx = cam_wx
	self._sc_cam_wy = cam_wy
	self._sc_angle = angle
	self._sc_hx = hero.x
	self._sc_hy = hero.y
	self._sc_hgz = char_gz
	self._sc_hdir = hdir
	self._sc_hact = hero.action
	self._sc_hfi = char_fi
	self._sc_hswords = hero.swords
	self._sc_hn = char_n
	self._sc_hfu = char_fu
	self._sc_hfv = char_fv
	self._sc_has_water = has_water
	self._sc_has_flicker = has_flicker
	self._sc_clock = clock
	self._scene_cache_valid = true
	stats.scene_cached = false
	batch:pass(1)
end

function Renderer:_draw_world(batch, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, char_fi, clock)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local sc <const> = self._scene
	local fog <const> = self._fog
	local tt <const> = self:_eval_tod(self.hour)
	local rim_cn <const> = fog.rim_chunk_n
	if rim_cn == 0 then
		self._scene_cache_valid = false
		self.cull_stats.scene_cached = false
		batch:add(matquad.quad(self.win_w, self.win_h, self._bg_col), 0, 0)
		return
	end

	local fb <const> = self._fog_blend
	local fog_fading <const> = fog.fading
	local fog_vis_ver <const> = fog.vis_ver
	local fog_exp_ver <const> = fog._exp_ver
	local sun_dx <const>, sun_dy <const> = self._tod_sun_dx, self._tod_sun_dy
	local hero <const> = self._hero
	local rot <const> = pv.rot

	-- Reuse persistent offscreen _scene_col/_scene_geo/_bloom_a (0 extra VRAM) to skip Passes 1-4
	-- whenever all world, fog, shadow, camera, hero, and animated-pass inputs are unchanged.
	-- While idle, hero breathing ticks at 5.5 Hz (every 182 ms), naturally pacing water/flicker
	-- in phase without extra out-of-phase misses; STATIC_ANIM_INTERVAL (0.20 s) acts as backstop.
	local can_reuse <const> = self._scene_cache_valid
		and self._sc_scene == sc
		and self._sc_terrain_ver == self._terrain_ver
		and self._sc_shd_geom_ver == self._shd_geom_ver
		and self._sc_shd_geom_ver == self._shd_uploaded_geom_ver
		and not self._shd_release_pending
		and self._sc_shd_sun_dx == sun_dx and self._sc_shd_sun_dy == sun_dy
		and self._shd_sun_dx == sun_dx and self._shd_sun_dy == sun_dy
		and self._sc_fog_vis_ver == fog_vis_ver
		and fog_vis_ver == self._fog_uploaded_ver
		and self._sc_fog_exp_ver == fog_exp_ver
		and self._sc_fog_blend == fb
		and self._sc_fog_fading == fog_fading
		and self._sc_hour == self.hour
		and self._sc_shadow_mask == self.shadow_mask
		and self._sc_post_mask == self.post_mask
		and self._sc_bloom == self.bloom_enabled
		and self._sc_deep_fog_cull == self.deep_fog_cull
		and self._sc_vw == vw and self._sc_vh == vh
		and self._sc_rot == rot and self._sc_ps == ps
		and self._sc_cam_wx == cam_wx and self._sc_cam_wy == cam_wy
		and self._sc_angle == angle
		and self._sc_hx == hero.x and self._sc_hy == hero.y and self._sc_hgz == char_gz
		and self._sc_hdir == hero.dir and self._sc_hact == hero.action
		and self._sc_hfi == char_fi and self._sc_hswords == hero.swords
		and self._sc_hn == char_n and self._sc_hfu == char_fu and self._sc_hfv == char_fv
		and ((not self._sc_has_water and not self._sc_has_flicker)
			or (clock >= self._sc_clock and (clock - self._sc_clock) < STATIC_ANIM_INTERVAL))

	if can_reuse then
		self.cull_stats.scene_cached = true
	else
		self:_render_world_passes(
			batch, vw, vh, ps, sc, fog, tt, rim_cn, fb, fog_fading, fog_vis_ver, fog_exp_ver,
			sun_dx, sun_dy, hero, rot, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, char_fi, clock
		)
	end

	-- Pass 5 (Swapchain Pass 1): cross-pixel outlines, creases, bevels, SS-AO, Bloom, scenic fog & tone grade
	local bscale <const> = pv.scale
	local sx <const>, sy <const> = pv.sx, pv.sy
	local pw <const>, ph <const> = math_ceil(vw * bscale - 1e-6), math_ceil(vh * bscale - 1e-6)
	if sx > 0 or sy > 0 or sx + pw < self.win_w or sy + ph < self.win_h then
		batch:add(matquad.quad(self.win_w, self.win_h, self._bg_col), 0, 0)
	end
	local cx0 <const> = math_max(0, sx)
	local cy0 <const> = math_max(0, sy)
	local cx1 <const> = math_min(self.win_w, sx + pw)
	local cy1 <const> = math_min(self.win_h, sy + ph)
	if cx1 > cx0 and cy1 > cy0 then
		local clipped <const> = (cx0 > 0 or cy0 > 0 or cx1 < self.win_w or cy1 < self.win_h)
		if clipped then
			batch:add(matclip.rect(cx1 - cx0, cy1 - cy0), cx0, cy0)
		end
		batch:add(lit.post_geo(self._scene_geo))
		batch:add(lit.post_bloom(self._bloom_a))
		batch:add(lit.post(self._scene_col, sx, sy, vw, vh, bscale))
		if clipped then
			batch:add(matclip.rect())
		end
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
	if self._snap_cam or self._cam_moving or self._fog_blend < 1.0 or self._fog.fading then
		return true
	end
	local hero <const> = self._hero
	if hero.action ~= "idle" or hero:remaining_dist() > 1e-4 then
		return true
	end
	if math_abs(wrap_angle(self._target_angle - self.cam_angle)) >= 0.0005 then
		return true
	end
	return self._target_zoom ~= self._play_zoom
end

function Renderer:draw(batch, snap, dt, clock, key_held, want_run)
	if not self.ready or not self.world_ready or self.unsupported or not self._scene or not snap or not snap.world or not snap.world.ready then
		return false
	end

	self:sync_local_hour(clock)

	local hero <const> = self._hero
	hero:update(dt, key_held, want_run)

	if self._fog_blend < 1.0 then
		self._fog_blend = math_min(1.0, self._fog_blend + dt * (1.0 / FOG_FADE_DUR))
	end
	local vis_seq <const> = hero.active_vis_seq
	if vis_seq ~= self._applied_vis_seq and hero.active_vis and self._terrain_ref then
		self._applied_vis_seq = vis_seq
		local snap <const> = self._fog_pending_snap
		local prev_b <const> = self._fog_blend
		local prev_s <const> = prev_b * prev_b * (3.0 - 2.0 * prev_b)
		self._fog_seq = self._fog_seq + 1
		self._fog.vis_ver = self._fog_seq
		self._fog:rebuild(self._terrain_ref, hero.active_vis, snap, prev_s)
		self._fog_pending_snap = false
		self._fog_blend = snap and 1.0 or 0.0
	elseif self._fog_blend >= 1.0 and self._fog.fading then
		self._fog:finish_fade()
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
	if zdiff ~= 0.0 then
		if math_abs(zdiff) < PLAY_ZOOM_EPS * self._target_zoom then
			self:_set_play_zoom(self._target_zoom)
		elseif dt > 0.0 then
			self:_set_play_zoom(self._play_zoom + zdiff * (1.0 - math_exp(-dt * PLAY_ZOOM_SPEED)))
		end
	end

	local cam_wx <const>, cam_wy <const> = self._cam_wx, self._cam_wy
	local angle <const> = self.cam_angle
	local ca <const>, sa <const> = math_cos(angle), math_sin(angle)
	pv.cam_wx = cam_wx
	pv.cam_wy = cam_wy
	pv.cam_angle = angle
	pv.ca = ca
	pv.sa = sa

	local ps <const> = pv.proj_scale or 1.0
	local char_n <const>, char_fu <const>, char_fv <const>, char_gz <const>, char_fi <const> =
		hero:collect_layers(self._sheets, sc.cells, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	self._hero_screen_x = pv.sx + char_fu * pv.scale
	self._hero_screen_y = pv.sy + char_fv * pv.scale
	self._set_cam_rotated(math_abs(angle) > 0.02)

	-- Pass 1 (_scene_pass) -> Pass 2 (Swapchain lit_post), then entities & HUD on Swapchain Pass 1
	self:_draw_world(batch, cam_wx, cam_wy, angle, ca, sa, char_n, char_fu, char_fv, char_gz, char_fi, clock)

	local cx0 <const> = math_max(0, pv.sx)
	local cy0 <const> = math_max(0, pv.sy)
	local cx1 <const> = math_min(self.win_w, pv.sx + math_ceil(vw * pv.scale - 1e-6))
	local cy1 <const> = math_min(self.win_h, pv.sy + math_ceil(vh * pv.scale - 1e-6))
	if cx1 > cx0 and cy1 > cy0 then
		batch:add(matclip.rect(cx1 - cx0, cy1 - cy0), cx0, cy0)
		self._entities:draw(batch, snap.world, pv, curs_tx, curs_ty, self._fog.vis,
			hero.x, hero.y, self._hover_tx, self._hover_ty, self._hover_col)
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
	self._fog_uploaded_ver = -1
	self._fog_blend = 1.0
	self._fog_pending_snap = true
	self._shd_geom_ver = 0
	self._shd_uploaded_geom_ver = -1
	self._shd_release_pending = false
	self._shd_sun_dx = nil
	self._shd_sun_dy = nil
	self._fog = fog_mod.new()
	self._hero = hero_mod.new()
	self._entities = entities_mod.new()
	self.cam_angle = 0.0
	self._target_angle = 0.0
	self._cam_wx = 0.0
	self._cam_wy = 0.0
	self._snap_cam = true
	self._cam_moving = false
	self._scene_cache_valid = false
	self._sc_scene = nil
	self._tod_override = nil
	self._last_tod_poll = nil
	self._hero_screen_x = nil
	self._hero_screen_y = nil
	self._hover_tx = nil
	self._hover_ty = nil
	self._hover_col = nil
end

function Renderer:reset_play_state()
	local had_shd <const> = (self._shd_uploaded_geom_ver >= 0) or self._shd_release_pending
	lit.fog_release()
	self:_clear_scene_scratch()
	init_play_state(self)
	self.hour = 15.0
	self._last_sig_hour = 15
	S.begin_batch()
	self._set_tod_hour(15)
	self._set_cam_rotated(false)
	S.end_batch()
	self._shd_release_pending = had_shd
	self._user_zoomed = false
	if not self.unsupported then
		self:_apply_play_zoom(default_play_zoom(self.win_w, self.win_h, self._zoom_min, self._zoom_max))
	end
end

function renderer_mod.new(win_w, win_h)
	local self <const> = setmetatable(table_create(0, 88), Renderer)
	self.ready = false
	self.world_ready = false
	self.unsupported = false
	self.win_w = win_w or 1280
	self.win_h = win_h or 720
	self._world_scale = resolve_world_scale()
	self._target_w, self._target_h = startup_target_size(self.win_w, self.win_h, self._world_scale)
	self._scene_pass = nil
	self._scene_col = nil
	self._scene_geo = nil
	self._bloom_a_pass = nil
	self._bloom_a = nil
	self._bloom_b_pass = nil
	self._bloom_b = nil
	self._stage_rot = false
	self._stage_rt_s = 1.0
	self._stage_rt_w = 640
	self._stage_rt_h = 360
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
	local tod_hour_sig <const>, set_tod_hour <const> = S.signal(15)
	local cam_rot_sig <const>, set_cam_rot <const> = S.signal(false)
	self.vw_sig = vw_sig
	self.vh_sig = vh_sig
	self.scale_sig = scale_sig
	self.sx_sig = sx_sig
	self.sy_sig = sy_sig
	self.ready_sig = ready_sig
	self.tod_hour_sig = tod_hour_sig
	self.cam_rotated_sig = cam_rot_sig
	self._set_vw = set_vw
	self._set_vh = set_vh
	self._set_scale = set_scale
	self._set_sx = set_sx
	self._set_sy = set_sy
	self._set_ready = set_ready
	self._set_tod_hour = set_tod_hour
	self._set_cam_rotated = set_cam_rot
	self._last_sig_hour = 15
	self.hour = 15.0
	self.shadow_mask = 31
	self.post_mask = 15
	self.bloom_enabled = true
	self.deep_fog_cull = true
	self._vis_chunk_pool = table_create(64, 0)
	self._vis_chunk_n = 0
	self._fc_scene = nil
	self._fc_ver = -1
	self._fc_cull = nil
	self._fc_angle = nil
	self._fc_empty_base = 0
	self._fc_lights_cull = 0
	self.cull_stats = {
		rim_chunks = 0, active_chunks = 0, empty_chunks = 0, drawn_chunks = 0,
		ground_sub = 0, ground_cull = 0, prop_sub = 0, prop_cull = 0,
		canopy_sub = 0, canopy_cull = 0, slices_sub = 0, slices_cull = 0,
		lights_sub = 0, lights_cull = 0, scene_cached = false,
	}
	self._zoom_min = PLAY_ZOOM_MIN
	self._zoom_max = PLAY_ZOOM_MAX
	self._play_zoom = 1.0
	self._target_zoom = 1.0
	self._user_zoomed = false
	self._play_view = {
		rot = false, scale = 1.0, proj_scale = 1.0, vw = 1280, vh = 720,
		sx = 0, sy = 0, cam_wx = 0, cam_wy = 0, cam_angle = 0, ca = 1, sa = 0,
	}

	self._ground_spr = nil
	self._ground_idx = nil
	self._models = nil
	self._model_list = nil
	self._slice_step = nil
	self._slice_mat = nil
	self._sheets = nil
	self._stages = nil
	self._tod_data = nil
	self._tod = tod_mod.new_state()
	self._tod_hour = nil
	self._expo_s = 1.0
	self._bg_col = 0xff111a27
	self._nrm_sent = table_create(0, 64)
	self._gbuf_str = table_create(256, 0)
	self._last_gbuf_n = 0
	self._ground_str = table_create(1024, 0)
	self._last_ground_n = 0
	self._z_buckets = table_create(0, 16)
	self._z_list = table_create(16, 0)
	self._vis_pools = table_create(32, 0)
	self._vis_pool_n = 0
	init_play_state(self)

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
