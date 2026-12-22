-- Multi-pass GPU lighting, bloom, and scenic Fog-of-War renderer for NetHack 5.0.
-- Delegates scene generation, fog rastering, hero animation, TOD presets, sprite loading,
-- and entity badges to dedicated world/* modules.
local math_abs <const> = math.abs
local math_ceil <const> = math.ceil
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_sin <const> = math.sin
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

local STAGE_MAX_W <const> = 960
local STAGE_MAX_H <const> = 960
local MAX_W <const> = 1600
local MAX_H <const> = 1200
local MAX_HW <const> = MAX_W // 2
local MAX_HH <const> = MAX_H // 2
local MAX_FW <const> = MAX_W // 4
local MAX_FH <const> = MAX_H // 4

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
local project <const> = coords.project
local unproject <const> = coords.unproject

local ANIM_N <const> = 36
local ANIM_FPS <const> = 12

-- Shader pass modes matching clibs/lit/lit.glsl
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
local PUT <const> = 0
local MAX <const> = 1
local ADD <const> = 2
local GBUF <const> = 3
local GNRM <const> = 4

local function play_zoom_bounds(win_w, win_h)
	local min_s <const> = math_max(PLAY_ZOOM_MIN, win_w / MAX_W, win_h / MAX_H)
	local max_s <const> = math_max(min_s, math_min(PLAY_ZOOM_MAX, win_w / MIN_ZOOM_W, win_h / MIN_ZOOM_H))
	return min_s, max_s
end

local function default_play_zoom(win_w, win_h)
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	local s
	if win_w < 640 then
		s = math_floor((win_w / 520) * 4.0 + 0.5) * 0.25
	else
		-- Half-integer steps (1.0, 1.5, 2.0, ...) keep pixel art crisp on 1x/2x displays
		-- while framing ~15-20 tiles across so surrounding corridors and fog stay visible.
		s = math_max(1.0, math_floor((win_w / 1280) * 2.0 + 0.5) * 0.5)
	end
	return math_max(min_s, math_min(max_s, s))
end

local Renderer <const> = {}
Renderer.__index = Renderer

function Renderer:_apply_play_zoom(zoom)
	local win_w <const>, win_h <const> = self.win_w, self.win_h
	local min_s <const>, max_s <const> = play_zoom_bounds(win_w, win_h)
	local s <const> = math_max(min_s, math_min(max_s, zoom))
	local vw <const> = math_min(MAX_W, math_max(MIN_ZOOM_W, ((math_ceil(win_w / s - 1e-6) + 3) // 4) * 4))
	local vh <const> = math_min(MAX_H, math_max(MIN_ZOOM_H, ((math_ceil(win_h / s - 1e-6) + 3) // 4) * 4))
	local pv <const> = self._play_view
	local changed <const> = (vw ~= pv.vw or vh ~= pv.vh or math_abs(s - pv.scale) > 1e-5)
	self._play_zoom = s
	pv.scale = s
	pv.vw = vw
	pv.vh = vh
	pv.hw = vw // 2
	pv.hh = vh // 2
	pv.fw = vw // 4
	pv.fh = vh // 4
	pv.sx = math_floor((win_w - vw * s) * 0.5)
	pv.sy = math_floor((win_h - vh * s) * 0.5)
	if changed then
		self._cull_parts = nil
		self._frame_index = -1
		self._snap_cam = true
		self._scene_cached = false
	end
end

function Renderer:adjust_zoom(dy)
	if not dy or dy == 0 or self.unsupported then
		return self._play_zoom
	end
	local steps <const> = math_max(-4, math_min(4, dy))
	local raw <const> = self._play_zoom * (PLAY_ZOOM_STEP ^ steps)
	-- Gentle snap near clean half-integer scales (0.5, 1.0, 1.5, 2.0, ...) for crisp pixel art.
	local nearest_half <const> = math_floor(raw * 2.0 + 0.5) * 0.5
	local next_z <const> = math_abs(raw - nearest_half) <= 0.03 and nearest_half or raw
	self._user_zoomed = true
	self:_apply_play_zoom(next_z)
	return self._play_zoom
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

function Renderer:load_assets()
	if self.ready then
		return true
	end
	local pack <const> = sprites_mod.load()
	self._atlas = pack.atlas
	self._tile_spr = pack.tile_spr
	self._sheets = pack.sheets
	self._stages = pack.stages
	self._tod_data = tod_mod.load()

	if not self._dummy then
		self._dummy = self:_new_target(4, 4)
		-- G-buffer depth (0 = empty), _lamp (ADD), and _fog_a (MAX cells) require clear; depth-gated
		-- G attachments and fullscreen PUT passes use 'dontcare'. Separate _final preserves the
		-- G-buffer and _drop so steady frames skip the G-buffer and DROP passes.
		local gpass <const>, gdep <const>, galb <const>, gnrm <const>, gemi <const> = soluna.target {
			width = MAX_W,
			height = MAX_H,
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
		self._drop = self:_new_target(MAX_W, MAX_H, "dontcare")
		self._lamp = self:_new_target(MAX_W, MAX_H)
		self._lit_buf = self:_new_target(MAX_W, MAX_H, "dontcare")
		self._bloom_a = self:_new_target(MAX_HW, MAX_HH, "dontcare")
		self._bloom_b = self:_new_target(MAX_HW, MAX_HH, "dontcare")
		self._fog_a = self:_new_target(MAX_FW, MAX_FH)
		self._fog_b = self:_new_target(MAX_FW, MAX_FH, "dontcare")
		self._final = self:_new_target(MAX_W, MAX_H, "dontcare")

		self._tex_none = self:_texs {}
		self._tex_drop = self:_texs { self._dep, self._alb, self._emi, self._fog_a }
		self._tex_lamp = self:_texs { self._dep, self._alb, self._nrm, self._emi, self._fog_a }
		self._tex_lit = self:_texs { self._dep, self._alb, self._nrm, self._drop, self._emi, self._lamp }
		self._tex_bright = self:_texs { self._lit_buf, self._emi, self._alb, self._dep }
		self._tex_blur_h = self:_texs { self._bloom_a }
		self._tex_blur_v = self:_texs { self._bloom_b }
		self._tex_fog_h = self:_texs { self._fog_a }
		self._tex_fog_v = self:_texs { self._fog_b }
		self._tex_grade = self:_texs { self._lit_buf, self._bloom_a, self._fog_a }
	end

	self.ready = true
	self._set_ready(true)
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

	-- Preserve minimum playable logical dimensions (320x240) across extreme aspect ratios
	-- (e.g. 961x320, 1024x300, 1280x360, 375x1024) by capping integer scale before centering.
	-- Keep CreateScreen/stage viewport pinned to STAGE_MAX_W/H (960x960) integer scaling.
	local max_s <const> = math_max(1, math_min(win_w // MIN_PLAY_W, win_h // MIN_PLAY_H))
	local fit_s <const> = math_max(1, math_floor((math_max(win_w, win_h) + STAGE_MAX_W - 1) / STAGE_MAX_W))
	local s = math_min(fit_s, max_s)
	while (win_w // (s + 1)) >= 480 and (win_h // (s + 1)) >= 320 do
		s = s + 1
	end
	local vw <const> = math_max(MIN_PLAY_W, math_min(STAGE_MAX_W, (win_w // s) & ~3))
	local vh <const> = math_max(MIN_PLAY_H, math_min(STAGE_MAX_H, (win_h // s) & ~3))

	local changed <const> = (vw ~= self.vw or vh ~= self.vh or s ~= self.scale)
	self.scale = s
	self.vw = vw
	self.vh = vh
	self.hw = vw // 2
	self.hh = vh // 2
	self.fw = vw // 4
	self.fh = vh // 4
	self.sx = (win_w - vw * s) // 2
	self.sy = (win_h - vh * s) // 2
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	self._set_scale(s)
	self._set_sx(self.sx)
	self._set_sy(self.sy)
	S.end_batch()
	if changed then
		self._cull_parts = nil
		self._frame_index = -1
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
	local u <const> = (mx - sx) / scale + pv.cam_x
	local v <const> = (my - sy) / scale + pv.cam_y
	local fx <const>, fy <const> = unproject(u, v)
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
	if not self.ready or not snap or not snap.world or not snap.world.ready then
		return
	end
	local world <const> = snap.world
	local level_changed <const> = (world.dnum ~= self._dnum or world.dlevel ~= self._dlevel)
	local terrain_changed <const> = level_changed or (world.terrain_ver ~= self._terrain_ver) or (self._scene == nil)

	if terrain_changed then
		local patched = false
		if not level_changed and self._scene then
			patched = scene_mod.try_update_doors(self._scene, self._atlas, world, self._prev_terrain)
		end
		if not patched then
			self._scene = scene_mod.build(self._atlas, world)
		end
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self:_copy_terrain(world.terrain)
		self._cull_parts = nil
		self._frame_index = -1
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

function Renderer:_item_string(it, fid)
	local cache = it.cache
	if cache then
		local c <const> = cache[fid]
		if c then
			return c
		end
	else
		cache = {}
		it.cache = cache
	end
	local spr <const> = self._tile_spr[fid]
	local fl <const> = it.flags
	local bx <const>, by <const>, z <const> = it.bx, it.by, it.z
	local c <const> = lit.push(GBUF, G, fl, spr, bx, by, z)
	cache[fid] = c
	return c
end

function Renderer:_stale()
	return not self._cull_parts
		or self._fog.vis_ver ~= self._cull_vis_ver
		or math_abs(self.cam_x - self._cull_x) > 96
		or math_abs(self.cam_y - self._cull_y) > 96
end

local function flush_run(parts, run, run_n)
	if run_n == 0 then
		return 0
	end
	parts[#parts + 1] = table_concat(run, "", 1, run_n)
	for j = 1, run_n do
		run[j] = nil
	end
	return 0
end

function Renderer:_rebuild_cull(index)
	local pv <const> = self._play_view
	local cx <const>, cy <const> = pv.cam_x, pv.cam_y
	local vw <const>, vh <const> = pv.vw, pv.vh
	if self:_stale() then
		local gm <const> = 144
		local min_x = cx - gm
		local max_x = cx + vw + gm
		local min_y = cy - gm
		local max_y = cy + vh + gm
		local fog <const> = self._fog
		if fog.has_exp then
			min_x = math_max(min_x, fog.exp_u0 - 288)
			max_x = math_min(max_x, fog.exp_u1 + 248)
			min_y = math_max(min_y, fog.exp_v0 - 304)
			max_y = math_min(max_y, fog.exp_v1 + 144)
		end
		local parts <const> = {}
		local run <const> = self._cull_run
		local run_n = 0
		local items <const> = self._scene.items
		for i = 1, #items do
			local it <const> = items[i]
			local bx <const>, by <const> = it.bx, it.by
			if bx < max_x and bx + it.w > min_x and by < max_y and by + it.h > min_y then
				if #it.fids > 1 then
					run_n = flush_run(parts, run, run_n)
					parts[#parts + 1] = it
				else
					run_n = run_n + 1
					run[run_n] = self:_item_string(it, it.fids[1])
				end
			end
		end
		flush_run(parts, run, run_n)
		self._cull_x = cx
		self._cull_y = cy
		self._cull_vis_ver = fog.vis_ver
		self._cull_parts = parts
		self._cull_ticks = {}
	end

	local cached <const> = self._cull_ticks[index]
	if cached then
		self._gstr = cached
		return
	end
	local parts <const> = self._cull_parts
	local pn <const> = #parts
	local out <const> = self._cull_out
	for i = 1, pn do
		local p <const> = parts[i]
		out[i] = p.fids and self:_item_string(p, p.fids[(index + p.tick) % #p.fids + 1]) or p
	end
	for i = pn + 1, self._cull_out_n do
		out[i] = nil
	end
	local str <const> = pn > 0 and table_concat(out, "", 1, pn) or ""
	self._cull_out_n = pn
	self._cull_ticks[index] = str
	self._gstr = str
end

function Renderer:_add_drop_shadows(batch, tt, char_fu, char_fv, char_gz)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local sun <const> = tt.sun
	local dx_dz <const> = sun[1] / sun[3]
	local dy_dz <const> = sun[2] / sun[3]
	local ray_du <const> = 35.5 * (dx_dz - dy_dz)
	local ray_dv <const> = 17.75 * (dx_dz + dy_dz) - RISE
	local spr <const> = self._dummy.sprite
	self:_add_param(batch, PUT, 5, ray_du, ray_dv, 2.25, 0)
	self:_add_param(batch, PUT, 6, 0, 0, 1, 2)
	batch:add(lit.push(PUT, DROP, 0, spr, 0, 0, 0, vw, vh))

	if not char_fu then return end
	local dir <const> = self._hero.dir
	local dy_foot <const> = (dir == 1 or dir == 2 or dir == 8) and 0 or -2
	local u <const>, v <const>, rx <const>, ry <const> = char_fu + 0.5, char_fv - 1 + dy_foot, 8.0, 3.2
	local x0 <const> = math_max(0, math_floor(u - rx - 2))
	local y0 <const> = math_max(0, math_floor(v - ry - 2))
	local x1 <const> = math_min(vw, math_floor(u + rx + 3))
	local y1 <const> = math_min(vh, math_floor(v + ry + 3))
	if x1 <= x0 or y1 <= y0 then return end
	self:_add_param(batch, MAX, 5, u, v, rx, ry)
	self:_add_param(batch, MAX, 6, char_gz or 0.0, 0.14, 0.62, 0)
	batch:add(lit.push(MAX, DROP, 0, spr, x0, y0, 0, x1 - x0, y1 - y0))
end

function Renderer:_add_lamp_pools(batch, tt, clock)
	local pv <const> = self._play_view
	local vw <const>, vh <const> = pv.vw, pv.vh
	local cx <const>, cy <const> = pv.cam_x, pv.cam_y
	local spr <const> = self._dummy.sprite
	local pools <const> = self._scene.pools
	local fog <const> = self._fog
	local has_exp <const> = fog.has_exp
	local fu0 <const>, fu1 <const> = fog.exp_u0 - 200, fog.exp_u1 + 200
	local fv0 <const>, fv1 <const> = fog.exp_v0 - 200, fog.exp_v1 + 200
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
		if inten > 0.005 then
			local rx <const>, ry <const> = p.rx, p.ry
			if not has_exp or (p.u + rx >= fu0 and p.u - rx <= fu1 and p.v + ry >= fv0 and p.v - ry <= fv1) then
				local u <const>, v <const> = p.u - cx, p.v - cy
				local x0 <const> = math_max(0, math_floor(u - rx - 1))
				local y0 <const> = math_max(0, math_floor(v - ry - 1))
				local x1 <const> = math_min(vw, math_floor(u + rx + 2))
				local y1 <const> = math_min(vh, math_floor(v + ry + 2))
				if x1 > x0 and y1 > y0 then
					if not pushed_header then
						batch:pass(self._lamp.pass)
						batch:add(self._tex_lamp)
						self:_add_param(batch, ADD, 4, vw, vh, 0, 0)
						pushed_header = true
					end
					local col <const> = p.col
					self:_add_param(batch, ADD, 5, u, v, rx, ry)
					self:_add_param(batch, ADD, 6, col[1], col[2], col[3], inten)
					self:_add_param(batch, ADD, 7, p.z, p.eu - cx, p.ev - cy, p.ez)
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

function Renderer:_draw_bloom(batch, hw, hh)
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local bw <const>, bh <const> = hw or self.hw, hh or self.hh
	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_bright)
	batch:add(push(PUT, BRIGHT, 0, spr, 0, 0, 0, bw, bh))

	batch:pass(self._bloom_b.pass)
	batch:add(self._tex_blur_h)
	batch:add(push(PUT, BLUR_H, 0, spr, 0, 0, 0, bw, bh))

	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_blur_v)
	batch:add(push(PUT, BLUR_V, 0, spr, 0, 0, 0, bw, bh))
end

function Renderer:_blit_final(batch, scale, sx, sy, vw, vh)
	batch:pass(1)
	batch:add(matquad.quad(self.win_w, self.win_h, 0xff111a27), 0, 0)
	batch:layer(scale or self.scale, sx or self.sx, sy or self.sy)
	batch:add(matclip.rect(vw or self.vw, vh or self.vh))
	batch:add(self._final.sprite)
	batch:add(matclip.rect())
	batch:layer()
end

function Renderer:hero_nav_state()
	local hero <const> = self._hero
	return hero:remaining_dist(), hero.tx, hero.ty
end

function Renderer:draw(batch, snap, dt, clock, key_held, want_run)
	if not self.ready or self.unsupported or not self._scene or not snap or not snap.world or not snap.world.ready then
		return false
	end

	local hero <const> = self._hero
	hero:update(dt, key_held, want_run)

	local vis_seq <const> = hero.active_vis_seq
	if vis_seq ~= self._applied_vis_seq and hero.active_vis and self._terrain_ref then
		self._applied_vis_seq = vis_seq
		self._fog_seq = self._fog_seq + 1
		self._fog.vis_ver = self._fog_seq
		self._fog:rebuild(self._terrain_ref, hero.active_vis, self._dummy.sprite)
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
	local hu <const>, hv <const> = project(curs_tx or hero.x, curs_ty or hero.y, 0)
	local max_cx <const> = math_max(sc.x0, sc.x1 - vw)
	local max_cy <const> = math_max(sc.y0, sc.y1 - vh)
	local cam_tx <const> = math_max(sc.x0, math_min(max_cx, hu - vw * 0.5))
	local cam_ty <const> = math_max(sc.y0, math_min(max_cy, hv - vh * 0.5 - 12))
	if self._snap_cam then
		self._cam_fx = cam_tx
		self._cam_fy = cam_ty
		self._snap_cam = false
	else
		local k <const> = 1 - math_exp(-dt * 10.0)
		self._cam_fx = self._cam_fx + (cam_tx - self._cam_fx) * k
		self._cam_fy = self._cam_fy + (cam_ty - self._cam_fy) * k
	end
	local cam_x <const> = math_floor(self._cam_fx + 0.5)
	local cam_y <const> = math_floor(self._cam_fy + 0.5)
	self.cam_x = cam_x
	self.cam_y = cam_y
	pv.cam_x = cam_x
	pv.cam_y = cam_y

	local index <const> = math_floor(clock * ANIM_FPS) % ANIM_N
	if index ~= self._frame_index or self:_stale() then
		self._frame_index = index
		self:_rebuild_cull(index)
	end

	local tt <const> = self._tod
	if self._tod_hour ~= self.hour then
		tod_mod.eval(self._tod_data, self.hour, tt)
		self._tod_hour = self.hour
	end
	local char_n <const>, char_fu <const>, char_fv <const>, char_gz <const>, char_fi <const> =
		hero:collect_layers(self._sheets, sc.cells, cam_x, cam_y)
	local ox <const>, oy <const> = -cam_x, -cam_y
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push

	-- 0. Quarter-res scenic 3-state Fog-of-War (cached across unchanged vis/camera/viewport)
	local fog <const> = self._fog
	if fog.vis_ver ~= self._fog_cached_ver or cam_x ~= self._fog_cached_x or cam_y ~= self._fog_cached_y
		or vw ~= self._fog_cached_vw or vh ~= self._fog_cached_vh then
		local fw <const>, fh <const> = pv.fw, pv.fh
		batch:pass(self._fog_a.pass)
		batch:add(self._tex_none)
		if fog.str ~= "" then
			batch:add(fog.str, ox * 0.25, oy * 0.25)
		end

		batch:pass(self._fog_b.pass)
		batch:add(self._tex_fog_h)
		batch:add(push(PUT, FOG_BLUR_H, 0, spr, 0, 0, 0, fw, fh))

		batch:pass(self._fog_a.pass)
		batch:add(self._tex_fog_v)
		batch:add(push(PUT, FOG_BLUR_V, 0, spr, 0, 0, 0, fw, fh))

		self._fog_cached_ver = fog.vis_ver
		self._fog_cached_x = cam_x
		self._fog_cached_y = cam_y
		self._fog_cached_vw = vw
		self._fog_cached_vh = vh
	end

	-- 1..2. G-buffer + DROP shadows/AO: cached across unchanged
	-- geometry, camera, viewport, wind tick, sun hour, fog visibility, and hero pose/position.
	local scene_hit <const> = self._scene_cached
		and self._scene_cached_ver == self._terrain_ver
		and self._scene_cached_vis == fog.vis_ver
		and self._scene_cached_x == cam_x
		and self._scene_cached_y == cam_y
		and self._scene_cached_vw == vw
		and self._scene_cached_vh == vh
		and self._scene_cached_idx == index
		and self._scene_cached_hour == self.hour
		and self._scene_cached_fu == char_fu
		and self._scene_cached_fv == char_fv
		and self._scene_cached_gz == char_gz
		and self._scene_cached_act == hero.action
		and self._scene_cached_dir == hero.dir
		and self._scene_cached_fi == char_fi
		and self._scene_cached_sw == hero.swords

	if not scene_hit then
		local clist <const> = hero.layers
		batch:pass(self._gpass)
		batch:add(self._gstr, ox, oy)
		for i = 1, char_n do
			batch:add(push(GBUF, G, F_CHAR, clist[i][1], char_fu, char_fv, char_gz))
		end
		for i = 1, char_n do
			batch:add(push(GNRM, G_NRM, F_CHAR, clist[i][2], char_fu, char_fv, char_gz))
		end

		batch:pass(self._drop.pass)
		batch:add(self._tex_drop)
		self:_add_drop_shadows(batch, tt, char_fu, char_fv, char_gz)

		self._scene_cached = true
		self._scene_cached_ver = self._terrain_ver
		self._scene_cached_vis = fog.vis_ver
		self._scene_cached_x = cam_x
		self._scene_cached_y = cam_y
		self._scene_cached_vw = vw
		self._scene_cached_vh = vh
		self._scene_cached_idx = index
		self._scene_cached_hour = self.hour
		self._scene_cached_fu = char_fu
		self._scene_cached_fv = char_fv
		self._scene_cached_gz = char_gz
		self._scene_cached_act = hero.action
		self._scene_cached_dir = hero.dir
		self._scene_cached_fi = char_fi
		self._scene_cached_sw = hero.swords
	end

	-- 3. Multi-light warm pools with per-light 3D shadow raymarching (skipped when 0 lamps visible)
	local has_lamps <const> = self:_add_lamp_pools(batch, tt, clock)

	-- 4. LIT pass: 4-step hue-shifted material ramps + shadows + warm pools
	local ao_str <const> = 0.45 + 0.35 * tt.bg_lum
	batch:pass(self._lit_buf.pass)
	batch:add(self._tex_lit)
	self:_add_param(batch, PUT, 0, cam_x, cam_y, tt.sh_str, ao_str)
	self:_add_param(batch, PUT, 1, tt.sun[1], tt.sun[2], tt.sun[3], tt.emi)
	self:_add_param(batch, PUT, 2, tt.lit[1], tt.lit[2], tt.lit[3], tt.bg_lum)
	self:_add_param(batch, PUT, 3, tt.shade[1], tt.shade[2], tt.shade[3], has_lamps and 0 or 1)
	self:_add_param(batch, PUT, 4, tt.sh_tint[1], tt.sh_tint[2], tt.sh_tint[3], 0)
	batch:add(push(PUT, LIT, 0, spr, 0, 0, 0, vw, vh))

	-- 5. Half-res emissive & water glint bloom
	self:_draw_bloom(batch, pv.hw, pv.hh)

	-- 6. Final grade + bloom + TOD scenic Fog-of-War + Bayer dither
	batch:pass(self._final.pass)
	batch:add(self._tex_grade)
	self:_add_param(batch, PUT, 0, tt.bloom, tt.expo, tt.sat, tt.vig)
	self:_add_param(batch, PUT, 1, tt.gain[1], tt.gain[2], tt.gain[3], 1.0)
	self:_add_param(batch, PUT, 2, tt.lift[1], tt.lift[2], tt.lift[3], tt.fog_day)
	self:_add_param(batch, PUT, 3, cam_x, cam_y, clock, tt.fog_dusk)
	batch:add(push(PUT, GRADE, 0, spr, 0, 0, 0, vw, vh))

	-- 7. Blit active play-zoom viewport into Swapchain Pass 1 + entity overlay
	self:_blit_final(batch, pv.scale, pv.sx, pv.sy, vw, vh)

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
	self._gstr = ""
	self._cull_out_n = 0
	self._cull_parts = nil
	self._cull_ticks = nil
	self._cull_x = 1e9
	self._cull_y = 1e9
	self._cull_vis_ver = -1
	self._fog_cached_ver = -1
	self._fog_cached_x = 1e9
	self._fog_cached_y = 1e9
	self._fog_cached_vw = -1
	self._fog_cached_vh = -1
	self._scene_cached = false
	self._scene_cached_ver = -1
	self._scene_cached_vis = -1
	self._scene_cached_x = 1e9
	self._scene_cached_y = 1e9
	self._scene_cached_vw = -1
	self._scene_cached_vh = -1
	self._scene_cached_idx = -1
	self._scene_cached_hour = -1
	self._scene_cached_fu = 1e9
	self._scene_cached_fv = 1e9
	self._scene_cached_gz = 0
	self._scene_cached_act = nil
	self._scene_cached_dir = 0
	self._scene_cached_fi = 0
	self._scene_cached_sw = -1
	self._frame_index = -1
	self._cam_fx = 0
	self._cam_fy = 0
	self._snap_cam = true
end

function Renderer:reset_play_state()
	init_play_state(self)
end

function renderer_mod.new(win_w, win_h)
	local self <const> = setmetatable(table_create(0, 70), Renderer)
	self.ready = false
	self.unsupported = false
	self.win_w = win_w or 1280
	self.win_h = win_h or 720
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
	self.cam_x = 0
	self.cam_y = 0
	self.hour = 15.0
	self._play_zoom = 1.0
	self._user_zoomed = false
	self._play_view = {
		scale = 1.0, vw = 1280, vh = 720,
		hw = 640, hh = 360, fw = 320, fh = 180,
		sx = 0, sy = 0, cam_x = 0, cam_y = 0,
	}

	self._atlas = nil
	self._tile_spr = nil
	self._sheets = nil
	self._stages = nil
	self._tod_data = nil
	self._tod = tod_mod.new_state()
	self._tod_hour = nil
	self._dummy = nil
	self._prev_terrain = table_create(MAP_W * MAP_H, 0)
	self._cull_run = table_create(256, 0)
	self._cull_out = table_create(64, 0)
	init_play_state(self)

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
