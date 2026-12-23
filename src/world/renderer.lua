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
local math_sqrt <const> = math.sqrt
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
local STAGE_MAX_W <const> = 960
local STAGE_MAX_H <const> = 960
local MAX_W <const> = 1280
local MAX_H <const> = 960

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
local FOG_MARGIN <const> = 16 -- quarter-res px overscan (~64 logical px) so camera pans skip fog rebuilds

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
	local blit_s <const> = math_max(1.0, z, win_w / max_w, win_h / max_h)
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
		self._scene_cached = false
		self._fog_cached_ver = -1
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
		local fw <const>, fh <const> = tw // 4, th // 4
		local ftw <const>, fth <const> = fw + FOG_MARGIN * 2, fh + FOG_MARGIN * 2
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
		self._drop = self:_new_target(hw, hh)
		self._lit_buf = self:_new_target(tw, th)
		self._bloom_a = self:_new_target(hw, hh)
		self._bloom_b = self:_new_target(hw, hh)
		self._fog_a = self:_new_target(ftw, fth)
		self._fog_b = self:_new_target(ftw, fth)

		self._tex_none = self:_texs {}
		self._tex_drop = self:_texs { self._dep, self._dummy, self._dummy, self._fog_a }
		self._tex_lamp = self:_texs { self._dep, self._dummy, self._nrm, self._dummy, self._fog_a }
		self._tex_lit = self:_texs { self._dep, self._alb, self._nrm, self._drop, self._emi, self._bloom_a }
		self._tex_bright = self:_texs { self._lit_buf, self._emi, self._dummy, self._dep }
		self._tex_blur_h = self:_texs { self._bloom_a }
		self._tex_blur_v = self:_texs { self._bloom_b }
		self._tex_fog_h = self:_texs { self._fog_a }
		self._tex_fog_v = self:_texs { self._fog_b }
		self._tex_grade = self:_texs { self._lit_buf, self._bloom_a, self._fog_a }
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

	-- Keep CreateScreen/stage viewport within min(STAGE_MAX, allocated target) bounds.
	local smw <const> = math_min(STAGE_MAX_W, self._target_w)
	local smh <const> = math_min(STAGE_MAX_H, self._target_h)
	local max_s <const> = math_max(1, math_min(win_w // MIN_PLAY_W, win_h // MIN_PLAY_H))
	local fit_s <const> = math_max(1, math_floor((win_w + smw - 1) / smw), math_floor((win_h + smh - 1) / smh))
	local s = math_min(fit_s, max_s)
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
		self._scene_cached = false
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
			self._scene = scene_mod.build(self._models, self._ground_idx, world)
		end
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self:_copy_terrain(world.terrain)
		self._scene_cached = false
	end

	local vis_ver <const> = world.vis_ver or 0
	local vis_changed <const> = terrain_changed or (vis_ver ~= self._last_world_vis_ver)
	self._last_world_vis_ver = vis_ver
	self._terrain_ref = world.terrain

	if self._hero:sync(world.hero, level_changed, world.vis, vis_changed) then
		self._snap_cam = true
		self._scene_cached = false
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

function Renderer:_draw_gbuffer(batch, clock, cam_wx, cam_wy, angle, ca, sa, ray_du, ray_dv, char_n, char_fu, char_fv, char_gz)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local sc <const> = self._scene
	local fog <const> = self._fog
	if not fog.has_exp then
		batch:pass(self._gpass)
		batch:add(self._tex_none)
		return
	end
	self:_sync_slice_steps(ps)
	local ex0 <const>, ex1 <const> = fog.exp_x0 - 4, fog.exp_x1 + 4
	local ey0 <const>, ey1 <const> = fog.exp_y0 - 4, fog.exp_y1 + 4

	local ground_cols <const> = sc.ground_cols
	local prop_cols <const> = sc.prop_cols
	local center_col <const> = math_floor(cam_wx)
	local span <const> = math_min(MAP_W + 8, math_ceil(math_sqrt(vw * vw + vh * vh) / (50.0 * ps)) + 6)
	local col_lo <const> = math_max(-4, math_max(center_col - span, ex0))
	local col_hi <const> = math_min(MAP_W + 3, math_min(center_col + span, ex1))

	local sL <const> = (ray_du < 0 and -ray_du or 0) * ps
	local sR <const> = (ray_du > 0 and ray_du or 0) * ps
	local sT <const> = (ray_dv < 0 and -ray_dv or 0) * ps
	local sB <const> = (ray_dv > 0 and ray_dv or 0) * ps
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

	for col_i = col_lo, col_hi do
		local gcol <const> = ground_cols[col_i]
		if gcol then
			for i = 1, #gcol do
				local o <const> = gcol[i]
				if o.y >= ey0 and o.y <= ey1 and fog:is_near_exp(o.x, o.y) then
					local sx <const>, sy <const> = project_rot(o.x, o.y, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
					if sx > -gm_x and sx < vw + gm_x and sy > -gm_y and sy < vh + gm_y then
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
		end

		local pcol <const> = prop_cols[col_i]
		if pcol then
			for i = 1, #pcol do
				local b <const> = pcol[i]
				if b.y >= ey0 and b.y <= ey1 and fog:is_near_exp(b.x, b.y) then
					local sx <const>, sy <const> = project_rot(b.x, b.y, b.z, vw, vh, cam_wx, cam_wy, ca, sa, ps)
					local m <const> = b.model
					local sh_h <const> = m.sh_h
					if sx > -16 - sL * sh_h - m.rx * ps
						and sx < vw + 16 + sR * sh_h + m.rx * ps
						and sy > -16 - sT * sh_h - (m.ry + m.bot) * ps
						and sy < vh + 16 + sB * sh_h + (m.ry + m.top) * ps
						and slice_budget >= m.layers then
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

	local cut_y <const> = char_fv + math_min(char_gz, 0) * RISE * ps
	batch:pass(self._gpass)
	batch:add(self._tex_none)
	self:_add_param(batch, GBUF, 7, ca, sa, ps, 0)
	self:_add_param(batch, GBUF, 6, clock, char_fu, cut_y, 0)
	self:_add_param(batch, GBUF, 5, math_max(0, char_gz), 0, 0, 0)
	if gn > 0 then
		for i = gn + 1, self._last_gbuf_n do
			gbuf_str[i] = nil
		end
		self._last_gbuf_n = gn
		batch:add(table_concat(gbuf_str, "", 1, gn))
	end

	-- Original 8-direction pixel-art Jianxiu + modular pixel-art swordbox layers (GBUF + GNRM)
	local clist <const> = self._hero.layers
	for i = 1, char_n do
		batch:add(push(GBUF, G, F_CHAR, clist[i][1], char_fu, char_fv, char_gz))
	end
	if char_n > 0 then
		self:_add_param(batch, GNRM, 7, ca, sa, ps, 0)
	end
	for i = 1, char_n do
		batch:add(push(GNRM, G_NRM, F_CHAR, clist[i][2], char_fu, char_fv, char_gz))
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

function Renderer:_explored_rect(vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local fog <const> = self._fog
	if not fog.has_exp then
		return 0, 0, 0, 0, 0, 0, 0, 0
	end
	local x0 <const>, x1 <const> = fog.exp_x0 - 1, fog.exp_x1 + 1
	local y0 <const>, y1 <const> = fog.exp_y0 - 1, fog.exp_y1 + 1
	local u00 <const>, v00 <const> = project_rot(x0, y0, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local u10 <const>, v10 <const> = project_rot(x1, y0, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local u01 <const>, v01 <const> = project_rot(x0, y1, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local u11 <const>, v11 <const> = project_rot(x1, y1, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local min_u <const> = math_min(u00, u10, u01, u11)
	local max_u <const> = math_max(u00, u10, u01, u11)
	local min_v <const> = math_min(v00, v10, v01, v11)
	local max_v <const> = math_max(v00, v10, v01, v11)
	-- Pad covers exact quarter-res FOG_BLUR support (+-192*ps X, +-96*ps Y) + tall wall/roof lift (36*ps).
	local pad_x <const> = 196.0 * ps + 8.0
	local pad_top <const> = 132.0 * ps + 8.0
	local pad_bot <const> = 100.0 * ps + 8.0
	local raw_x0 <const> = min_u - pad_x
	local raw_y0 <const> = min_v - pad_top
	local raw_x1 <const> = max_u + pad_x
	local raw_y1 <const> = max_v + pad_bot
	local lx0 <const> = math_max(0, (math_floor(raw_x0) // 4) * 4)
	local ly0 <const> = math_max(0, (math_floor(raw_y0) // 4) * 4)
	local lx1 <const> = math_min(vw, ((math_ceil(raw_x1) + 3) // 4) * 4)
	local ly1 <const> = math_min(vh, ((math_ceil(raw_y1) + 3) // 4) * 4)
	return lx0, ly0, lx1, ly1, raw_x0, raw_y0, raw_x1, raw_y1
end

function Renderer:_add_drop_shadows(batch, ray_du, ray_dv, char_fu, char_fv, char_gz, hx0, hy0, hw_r, hh_r, fog_ox, fog_oy, fw_m, fh_m)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local ps <const> = pv.proj_scale or 1.0
	local spr <const> = self._dummy.sprite
	self:_add_param(batch, PUT, 3, fog_ox, fog_oy, fw_m, fh_m)
	if char_fu then
		local dir <const> = self._hero.dir
		local dy_foot <const> = (dir == 1 or dir == 2 or dir == 8) and 0 or -2
		local u <const>, v <const> = char_fu + 0.5 * ps, char_fv + (-1 + dy_foot) * ps
		self:_add_param(batch, PUT, 4, u, v, char_gz or 0.0, ps)
	else
		self:_add_param(batch, PUT, 4, 0, 0, 0, 0)
	end
	self:_add_param(batch, PUT, 5, ray_du * ps, ray_dv * ps, 2.25, 0)
	self:_add_param(batch, PUT, 6, 0, 0, 1, 2)
	self:_add_param(batch, PUT, 7, vw, vh, 0, 0)
	batch:add(lit.push(PUT, DROP, 0, spr, hx0, hy0, 0, hw_r, hh_r))
end

function Renderer:_add_lamp_pools(batch, tt, clock, cam_wx, cam_wy, ca, sa, fog_ox, fog_oy, fw_m, fh_m)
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
						self:_add_param(batch, ADD, 3, fog_ox, fog_oy, fw_m, fh_m)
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
	self._scene_cached = false
	return stage_mod.draw(self, batch, params, clock, out_slots)
end

function Renderer:_draw_bloom(batch, hw, hh, bx, by, bw_r, bh_r)
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local bw <const>, bh <const> = hw or self.hw, hh or self.hh
	local rx <const>, ry <const> = bx or 0, by or 0
	local rw <const>, rh <const> = bw_r or bw, bh_r or bh
	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_bright)
	self:_add_param(batch, PUT, 7, bw * 2, bh * 2, 0, 0)
	batch:add(push(PUT, BRIGHT, 0, spr, rx, ry, 0, rw, rh))

	batch:pass(self._bloom_b.pass)
	batch:add(self._tex_blur_h)
	self:_add_param(batch, PUT, 7, bw, bh, 0, 0)
	batch:add(push(PUT, BLUR_H, 0, spr, rx, ry, 0, rw, rh))

	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_blur_v)
	batch:add(push(PUT, BLUR_V, 0, spr, rx, ry, 0, rw, rh))
end

function Renderer:_draw_grade(batch, tt, fog_on, fog_cx, fog_cy, clock, vw, vh, scale, sx, sy, fog_ox, fog_oy, fw_m, fh_m)
	local spr <const> = self._dummy.sprite
	local gw <const> = math_floor(vw * scale + 0.5)
	local gh <const> = math_floor(vh * scale + 0.5)
	batch:pass(1)
	if sx > 0 or sy > 0 or sx + gw < self.win_w or sy + gh < self.win_h then
		batch:add(matquad.quad(self.win_w, self.win_h, 0xff111a27), 0, 0)
	end
	batch:add(self._tex_grade)
	self:_add_param(batch, PUT, 0, tt.bloom, tt.expo, tt.sat, tt.vig)
	self:_add_param(batch, PUT, 1, tt.gain[1], tt.gain[2], tt.gain[3], fog_on)
	self:_add_param(batch, PUT, 2, tt.lift[1], tt.lift[2], tt.lift[3], tt.fog_day)
	self:_add_param(batch, PUT, 3, fog_cx, fog_cy, clock, tt.fog_dusk)
	self:_add_param(batch, PUT, 4, vw, vh, scale, 0)
	self:_add_param(batch, PUT, 5, fog_ox or 0, fog_oy or 0, fw_m or 0, fh_m or 0)
	batch:add(lit.push(PUT, GRADE, 0, spr, sx, sy, 0, gw, gh))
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
	local lx0 <const>, ly0 <const>, lx1 <const>, ly1 <const>, raw_x0 <const>, raw_y0 <const>, raw_x1 <const>, raw_y1 <const> =
		self:_explored_rect(vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local has_rect <const> = (lx1 > lx0 and ly1 > ly0)
	local hx0 <const>, hy0 <const> = lx0 // 2, ly0 // 2
	local hw_r <const>, hh_r <const> = (lx1 - lx0) // 2, (ly1 - ly0) // 2

	-- 0. Quarter-res overscanned scenic 3-state Fog-of-War (reuses pan offset on pure translation!)
	local fog <const> = self._fog
	local fw_m <const>, fh_m <const> = pv.fw + FOG_MARGIN * 2, pv.fh + FOG_MARGIN * 2
	local fog_miss = fog.vis_ver ~= self._fog_cached_ver
		or math_abs(angle - self._fog_cached_ang) > 0.001
		or vw ~= self._fog_cached_vw or vh ~= self._fog_cached_vh
		or math_abs(ps - self._fog_cached_ps) > 1e-5
	local shift_qx, shift_qy = 0.0, 0.0
	if not fog_miss then
		local au <const>, av <const> = project_rot(self._fog_cached_wx, self._fog_cached_wy, 0, vw, vh, cam_wx, cam_wy, ca, sa, ps)
		shift_qx = (au - vw * 0.5) * 0.25
		shift_qy = (av - vh * 0.5) * 0.25
		fog_miss = math_abs(shift_qx) > (FOG_MARGIN - 1) or math_abs(shift_qy) > (FOG_MARGIN - 1)
	end
	local fog_ox, fog_oy
	if fog_miss then
		local fog_str <const> = fog.has_exp and fog:emit(spr, vw, vh, cam_wx, cam_wy, ca, sa, ps, FOG_MARGIN) or ""
		batch:pass(self._fog_a.pass)
		batch:add(self._tex_none)
		self:_add_param(batch, MAX, 7, ca, sa, ps, 0)
		if fog_str ~= "" then
			batch:add(fog_str)
		end

		if fog.has_exp and fog_str ~= "" then
			local fx0 <const> = math_max(0, math_floor(raw_x0 * 0.25) + FOG_MARGIN)
			local fy0 <const> = math_max(0, math_floor(raw_y0 * 0.25) + FOG_MARGIN)
			local fx1 <const> = math_min(fw_m, math_ceil(raw_x1 * 0.25) + FOG_MARGIN)
			local fy1 <const> = math_min(fh_m, math_ceil(raw_y1 * 0.25) + FOG_MARGIN)
			if fx1 > fx0 and fy1 > fy0 then
				local vpad <const> = math_ceil(24.0 * ps) + 2
				local fy0_h <const> = math_max(0, fy0 - vpad)
				local fy1_h <const> = math_min(fh_m, fy1 + vpad)

				batch:pass(self._fog_b.pass)
				batch:add(self._tex_fog_h)
				self:_add_param(batch, PUT, 7, fw_m, fh_m, ps, 0)
				batch:add(push(PUT, FOG_BLUR_H, 0, spr, fx0, fy0_h, 0, fx1 - fx0, fy1_h - fy0_h))

				batch:pass(self._fog_a.pass)
				batch:add(self._tex_fog_v)
				batch:add(push(PUT, FOG_BLUR_V, 0, spr, fx0, fy0, 0, fx1 - fx0, fy1 - fy0))
			end
		end

		self._fog_cached_ver = fog.vis_ver
		self._fog_cached_wx = cam_wx
		self._fog_cached_wy = cam_wy
		self._fog_cached_ang = angle
		self._fog_cached_vw = vw
		self._fog_cached_vh = vh
		self._fog_cached_ps = ps
		fog_ox = FOG_MARGIN
		fog_oy = FOG_MARGIN
	else
		fog_ox = FOG_MARGIN - shift_qx
		fog_oy = FOG_MARGIN - shift_qy
	end

	-- 1..2. 3D Slice G-buffer + half-res DROP shadows/AO (cached across steady frames)
	local scene_hit <const> = self._scene_cached
		and self._scene_cached_ver == self._terrain_ver
		and self._scene_cached_vis == fog.vis_ver
		and self._scene_cached_wx == cam_wx
		and self._scene_cached_wy == cam_wy
		and self._scene_cached_ang == angle
		and self._scene_cached_vw == vw
		and self._scene_cached_vh == vh
		and self._scene_cached_ps == ps
		and self._scene_cached_hour == self.hour
		and self._scene_cached_fu == char_fu
		and self._scene_cached_fv == char_fv
		and self._scene_cached_gz == char_gz
		and self._scene_cached_act == hero.action
		and self._scene_cached_dir == char_dir
		and self._scene_cached_fi == char_fi
		and self._scene_cached_sw == hero.swords

	if not scene_hit then
		self:_draw_gbuffer(batch, clock, cam_wx, cam_wy, angle, ca, sa, ray_du, ray_dv, char_n, char_fu, char_fv, char_gz)

		if has_rect then
			batch:pass(self._drop.pass)
			batch:add(self._tex_drop)
			self:_add_drop_shadows(batch, ray_du, ray_dv, char_fu, char_fv, char_gz, hx0, hy0, hw_r, hh_r, fog_ox, fog_oy, fw_m, fh_m)
		end

		self._scene_cached = true
		self._scene_cached_ver = self._terrain_ver
		self._scene_cached_vis = fog.vis_ver
		self._scene_cached_wx = cam_wx
		self._scene_cached_wy = cam_wy
		self._scene_cached_ang = angle
		self._scene_cached_vw = vw
		self._scene_cached_vh = vh
		self._scene_cached_ps = ps
		self._scene_cached_hour = self.hour
		self._scene_cached_fu = char_fu
		self._scene_cached_fv = char_fv
		self._scene_cached_gz = char_gz
		self._scene_cached_act = hero.action
		self._scene_cached_dir = char_dir
		self._scene_cached_fi = char_fi
		self._scene_cached_sw = hero.swords
	end

	-- 3..5. Cropped LAMP + LIT + half-res bloom (skipped entirely if nothing explored is visible)
	if has_rect then
		local has_lamps <const> = self:_add_lamp_pools(batch, tt, clock, cam_wx, cam_wy, ca, sa, fog_ox, fog_oy, fw_m, fh_m)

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
		batch:add(push(PUT, LIT, 0, spr, lx0, ly0, 0, lx1 - lx0, ly1 - ly0))

		self:_draw_bloom(batch, pv.hw, pv.hh, hx0, hy0, hw_r, hh_r)
	end

	-- 6. Final grade + bloom + TOD scenic Fog-of-War + Bayer dither directly onto Swapchain Pass 1 + entity overlay
	self:_draw_grade(batch, tt, 1.0, cam_wx * 40.0, cam_wy * 40.0, clock, vw, vh, pv.scale, pv.sx, pv.sy, fog_ox, fog_oy, fw_m, fh_m)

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
	self._fog_cached_wx = 1e9
	self._fog_cached_wy = 1e9
	self._fog_cached_ang = 1e9
	self._fog_cached_vw = -1
	self._fog_cached_vh = -1
	self._fog_cached_ps = -1
	self._scene_cached = false
	self._scene_cached_ver = -1
	self._scene_cached_vis = -1
	self._scene_cached_wx = 1e9
	self._scene_cached_wy = 1e9
	self._scene_cached_ang = 1e9
	self._scene_cached_vw = -1
	self._scene_cached_vh = -1
	self._scene_cached_ps = -1
	self._scene_cached_hour = -1
	self._scene_cached_fu = 1e9
	self._scene_cached_fv = 1e9
	self._scene_cached_gz = 0
	self._scene_cached_dir = 0
	self._scene_cached_act = nil
	self._scene_cached_fi = 0
	self._scene_cached_sw = -1
end

function Renderer:reset_play_state()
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
	init_play_state(self)

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
