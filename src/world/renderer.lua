-- Real-time 2D pixel-lit NetHack 5.0 world renderer with approved v5 scenic 3-state Fog-of-War,
-- 8-direction Jianxiu hero animation, live-vision entity markers, and responsive integer-scaled viewports.
local math_abs <const> = math.abs
local math_atan <const> = math.atan
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sin <const> = math.sin
local math_sqrt <const> = math.sqrt
local next <const> = next
local require <const> = require
local setmetatable <const> = setmetatable
local string_char <const> = string.char
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create

local soluna <const> = require "soluna"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local matclip <const> = require "soluna.material.clip"
local font <const> = require "soluna.font"
local lit <const> = require "ext.material.lit"
local palette <const> = require "nh.palette"
local lang <const> = require "core.language"
local layout <const> = require "world.layout"
local atlas <const> = require "world.atlas"
local jianxiu_atlas <const> = require "world.jianxiu_atlas"

global <const> none

local MAX_W <const> = 960
local MAX_H <const> = 960
local MAX_HW <const> = MAX_W // 2
local MAX_HH <const> = MAX_H // 2
local MAX_FW <const> = MAX_W // 4
local MAX_FH <const> = MAX_H // 4

local MIN_PLAY_W <const> = 320
local MIN_PLAY_H <const> = 240

local MAP_W <const> = 80
local MAP_H <const> = 21
local FOG_PAD <const> = 3

local RISE <const> = layout.RISE
local project <const> = layout.project
local unproject <const> = layout.unproject
local cell_key <const> = layout.key

local ANIM_N <const> = 36
local ANIM_FPS <const> = 12

-- Shader modes matching clibs/lit/lit.glsl & clibs/lit/lit.c
local DHI <const> = 1
local DLO <const> = 2
local ALB <const> = 3
local NRM <const> = 4
local EMI <const> = 5
local DROP <const> = 6
local LAMP <const> = 8
local LIT <const> = 9
local BRIGHT <const> = 10
local BLUR_H <const> = 11
local BLUR_V <const> = 12
local GRADE <const> = 13
local FOG_CELL <const> = 14
local FOG_BLUR_H <const> = 16
local FOG_BLUR_V <const> = 17

-- Per-draw flags matching clibs/lit/lit.glsl
local F_GATE <const> = 1
local F_TREE <const> = 2
local F_CHAR <const> = 4
local F_TILE <const> = 8
local F_LOW_PLANT <const> = 16
local F_FLOOR <const> = 32
local F_STAIR_GVEG <const> = 64
local F_CUSTOM <const> = 128

-- Per-cell flags for FOG_CELL matching clibs/lit/lit.glsl
local F_FOG_VIS <const> = 1
local F_FOG_EXP <const> = 2
local F_FOG_BLK <const> = 4
local F_FOG_TALL <const> = 8

local PUT <const> = 0
local MAX <const> = 1
local ADD <const> = 2

local ACTIONS <const> = {
	idle = { frames = 4, fps = 5.5 },
	walk = { frames = 8, fps = 10.0 },
	run = { frames = 8, fps = 14.0 },
}
local PARTS <const> = { "case", "slot1", "slot2", "slot3" }
local OCTANT <const> = { [0] = 3, 2, 1, 8, 7, 6, 5, 4 }

local TREES <const> = {
	maple = true, pine = true, pine_small = true, ginkgo = true,
}

local LOW_PLANTS <const> = {
	box = true, jade = true, bamboo = true,
	grass = true, grass_small = true, fern = true, herb = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
}

local GROUND_VEG <const> = {
	grass = true, grass_small = true, fern = true, herb = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
}

local CUSTOM_4STEP <const> = {
	maple = true, pine = true, pine_small = true, ginkgo = true, bamboo = true,
	box = true, jade = true, fern = true, herb = true, grass = true, grass_small = true,
	flowers_white = true, flowers_pink = true, flowers_red = true, flowers_lily = true,
	boulder_large = true, boulder_large_m = true,
	boulder_medium = true, boulder_medium_m = true,
	boulder_small = true, boulder_small_m = true,
	garden_rock = true, garden_rock_m = true,
}

local WALKABLE <const> = {
	room_lit = true, room_dark = true, corridor = true, doorway = true,
	open_door = true, broken_door = true, stairs_up = true, stairs_down = true,
	fountain = true,
}

local DOORWAY <const> = { doorway = true, open_door = true, broken_door = true }

local FOOT_OFFSETS <const> = {
	{ 0, 0 }, { 0.18, 0 }, { -0.18, 0 }, { 0, 0.18 }, { 0, -0.18 },
}

-- Locked v8.4 24h Time-of-Day lighting & approved scenic Fog-of-War presets
local TOD <const> = {
	{
		h = 3.5, sun = { -0.34, -0.14, 0.93 }, lit = { 0.35, 0.26, 0.47 }, shade = { 0.27, 0.20, 0.40 },
		sh_tint = { 0.46, 0.36, 0.64 }, sh_str = 0.10, max_d = 7.0, lamp_g = 1.50, win_g = 0.58, emi = 1.72,
		bloom = 0.72, expo = 1.06, gain = { 1.05, 0.97, 1.03 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.14, vig = 0.22, mist = 0.55, mist_tint = { 0.52, 0.40, 0.68 }, bg_lum = 0.20,
		fog_day = 0.0, fog_dusk = 0.0,
	},
	{
		h = 6.5, sun = { -0.44, -0.18, 0.88 }, lit = { 1.08, 0.94, 0.84 }, shade = { 0.84, 0.88, 1.04 },
		sh_tint = { 0.60, 0.68, 0.90 }, sh_str = 0.62, max_d = 9.5, lamp_g = 0.46, win_g = 0.32, emi = 1.05,
		bloom = 0.22, expo = 1.08, gain = { 1.04, 1.01, 1.00 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.04, vig = 0.08, mist = 0.92, mist_tint = { 0.98, 0.88, 0.84 }, bg_lum = 0.78,
		fog_day = 0.82, fog_dusk = 0.30,
	},
	{
		h = 11.5, sun = { -0.40, -0.18, 0.90 }, lit = { 1.13, 1.11, 1.05 }, shade = { 0.95, 1.00, 1.12 },
		sh_tint = { 0.70, 0.78, 0.96 }, sh_str = 0.64, max_d = 7.4, lamp_g = 0.02, win_g = 0.01, emi = 0.72,
		bloom = 0.10, expo = 1.13, gain = { 1.04, 1.04, 1.03 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.02, vig = 0.04, mist = 1.00, mist_tint = { 1.00, 1.00, 1.00 }, bg_lum = 1.0,
		fog_day = 1.0, fog_dusk = 0.0,
	},
	{
		h = 15.0, sun = { -0.52, -0.23, 0.82 }, lit = { 1.13, 1.11, 1.05 }, shade = { 0.95, 1.00, 1.12 },
		sh_tint = { 0.68, 0.76, 0.95 }, sh_str = 0.68, max_d = 9.0, lamp_g = 0.02, win_g = 0.01, emi = 0.72,
		bloom = 0.10, expo = 1.13, gain = { 1.04, 1.04, 1.03 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.02, vig = 0.04, mist = 1.00, mist_tint = { 1.00, 1.00, 1.00 }, bg_lum = 1.0,
		fog_day = 1.0, fog_dusk = 0.0,
	},
	{
		h = 18.5, sun = { -0.60, -0.26, 0.75 }, lit = { 1.06, 0.78, 0.58 }, shade = { 0.60, 0.56, 0.82 },
		sh_tint = { 0.48, 0.45, 0.76 }, sh_str = 0.76, max_d = 10.8, lamp_g = 0.96, win_g = 0.44, emi = 1.38,
		bloom = 0.44, expo = 1.06, gain = { 1.05, 0.98, 0.99 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.10, vig = 0.14, mist = 0.82, mist_tint = { 0.94, 0.68, 0.62 }, bg_lum = 0.62,
		fog_day = 0.52, fog_dusk = 1.0,
	},
	{
		h = 20.5, sun = { -0.34, -0.14, 0.93 }, lit = { 0.35, 0.26, 0.47 }, shade = { 0.27, 0.20, 0.40 },
		sh_tint = { 0.46, 0.36, 0.64 }, sh_str = 0.10, max_d = 7.0, lamp_g = 1.50, win_g = 0.58, emi = 1.72,
		bloom = 0.72, expo = 1.06, gain = { 1.05, 0.97, 1.03 }, lift = { 0.0, 0.0, 0.0 },
		sat = 1.14, vig = 0.22, mist = 0.55, mist_tint = { 0.52, 0.40, 0.68 }, bg_lum = 0.20,
		fog_day = 0.0, fog_dusk = 0.0,
	},
}

local TOD_PRESETS <const> = { 15.0, 18.5, 20.5, 6.5 }

local POOL_COL_LAMP_IN <const> = { 1.0, 0.58, 0.18 }
local POOL_COL_LAMP_OUT <const> = { 1.0, 0.68, 0.26 }
local POOL_COL_CANDLE_IN <const> = { 1.0, 0.54, 0.16 }
local POOL_COL_CANDLE_OUT <const> = { 1.0, 0.64, 0.24 }
local POOL_COL_SLAMP_IN <const> = { 1.0, 0.62, 0.22 }
local POOL_COL_SLAMP_OUT <const> = { 1.0, 0.70, 0.30 }
local POOL_COL_WIN <const> = { 1.0, 0.72, 0.30 }
local POOL_COL_FOUNTAIN <const> = { 0.18, 0.72, 1.0 }

local PASS_MODES <const> = { DHI, DLO, ALB, NRM, EMI }

-- Precomputed ASCII strings for entity badges (escapes '[' for mattext)
local ASCII_GLYPHS <const> = table_create(126, 0)
for c = 33, 126 do
	ASCII_GLYPHS[c] = (c == 91) and "[[" or string_char(c)
end

-- Precomputed 29-neighbor offsets within scenic_radius = 3.1 (d2 <= 9.61)
local SCENIC_OFFS <const> = table_create(29, 0)
do
	local n = 0
	for dy = -3, 3 do
		for dx = -3, 3 do
			local d2 <const> = dx * dx + dy * dy
			if d2 > 0 and d2 <= 10 then
				n = n + 1
				SCENIC_OFFS[n] = { dx, dy, d2 }
			end
		end
	end
end

local function rint(x)
	local f = math_floor(x)
	local d <const> = x - f
	if d > 0.5 or (d == 0.5 and f % 2 == 1) then
		f = f + 1
	end
	return f
end

local function is_floor_uid(uid)
	return string_sub(uid, 1, 6) == "floor_"
		or string_sub(uid, 1, 9) == "corridor_"
		or string_sub(uid, 1, 11) == "rock_ground"
		or uid == "flagstone"
		or uid == "gravel"
		or uid == "litter"
end

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function lerp3_into(dst, a, b, t)
	dst[1] = a[1] + (b[1] - a[1]) * t
	dst[2] = a[2] + (b[2] - a[2]) * t
	dst[3] = a[3] + (b[3] - a[3]) * t
end

local function face_dir(dx, dy, fallback)
	local su <const> = 35.5 * (dx - dy)
	local sv <const> = 17.75 * (dx + dy) * 2
	if su * su + sv * sv < 1e-8 then
		return fallback
	end
	return OCTANT[math_floor(math_atan(sv, su) / (math_pi * 0.25) + 0.5) % 8]
end

local function draw_outline(batch, x, y, w, h, col)
	batch:add(matquad.quad(w, 1, col), x, y)
	batch:add(matquad.quad(w, 1, col), x, y + h - 1)
	batch:add(matquad.quad(1, h, col), x, y)
	batch:add(matquad.quad(1, h, col), x + w - 1, y)
end

local Renderer <const> = {}
Renderer.__index = Renderer

function Renderer:_new_target(w, h)
	local pass, sprite = soluna.target(w, h)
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
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""
	local tiles_path <const> = prefix .. "asset/world/tiles.png"
	local char_path <const> = prefix .. "asset/char/jianxiu.png"
	local char_n_path <const> = prefix .. "asset/char/jianxiu_n.png"

	local tile_frames <const> = atlas.frames
	local char_frames <const> = jianxiu_atlas.frames
	local cell <const> = jianxiu_atlas.cell
	local foot_x <const> = jianxiu_atlas.foot_x
	local foot_y <const> = jianxiu_atlas.foot_y

	local bundle <const> = table_create(#tile_frames + #char_frames * 2, 0)
	local n = 0
	for i = 1, #tile_frames do
		local f <const> = tile_frames[i]
		n = n + 1
		bundle[n] = {
			name = "t" .. i,
			filename = tiles_path,
			cx = f[1], cy = f[2],
			cw = f[3] * 2, ch = f[4] * 2,
		}
	end
	for i = 1, #char_frames do
		local cf <const> = char_frames[i]
		local name <const>, cx <const>, cy <const> = cf[1], cf[2], cf[3]
		n = n + 1
		bundle[n] = {
			name = name, filename = char_path,
			cx = cx, cy = cy, cw = cell, ch = cell,
			x = foot_x, y = foot_y,
		}
		n = n + 1
		bundle[n] = {
			name = name .. "_n", filename = char_n_path,
			cx = cx, cy = cy, cw = cell, ch = cell,
			x = foot_x, y = foot_y,
		}
	end

	local sprites <const> = soluna.load_sprites(bundle)
	self._sprites = sprites

	-- Index tile frame sprite IDs into a fast integer array (zero per-frame string concat!)
	local tile_spr <const> = table_create(#tile_frames, 0)
	for i = 1, #tile_frames do
		tile_spr[i] = sprites["t" .. i]
	end
	self._tile_spr = tile_spr

	-- Pre-index Jianxiu character sprite IDs & normal sprite IDs by [layer][action][part][dir][frame]
	local function lookup_pair(prefix_name, action, frames_n)
		local dirs <const> = table_create(8, 0)
		for d = 1, 8 do
			local fr <const> = table_create(frames_n, 0)
			for f = 1, frames_n do
				local key_name <const> = prefix_name .. "_" .. action .. "_" .. d .. "_" .. f
				local sid <const> = sprites[key_name]
				if sid then
					fr[f] = { sid, sprites[key_name .. "_n"] }
				end
			end
			dirs[d] = fr
		end
		return dirs
	end

	local sheets <const> = { base = {}, back = {}, front = {} }
	for action, info in next, ACTIONS do
		sheets.base[action] = lookup_pair("base", action, info.frames)
		for li = 1, 2 do
			local layer_name <const> = (li == 1) and "back" or "front"
			local parts_tbl <const> = table_create(#PARTS, 0)
			for pi = 1, #PARTS do
				parts_tbl[pi] = lookup_pair("sb_" .. PARTS[pi] .. "_" .. layer_name, action, info.frames)
			end
			sheets[layer_name][action] = parts_tbl
		end
	end
	self._sheets = sheets

	-- Allocate fixed backing render targets ONCE (zero GPU target leaks across resizes!)
	if not self._dummy then
		self._dummy = self:_new_target(4, 4)
		self._dhi = self:_new_target(MAX_W, MAX_H)
		self._dlo = self:_new_target(MAX_W, MAX_H)
		self._alb = self:_new_target(MAX_W, MAX_H)
		self._nrm = self:_new_target(MAX_W, MAX_H)
		self._emi = self:_new_target(MAX_W, MAX_H)
		self._drop = self:_new_target(MAX_W, MAX_H)
		self._lamp = self:_new_target(MAX_W, MAX_H)
		self._lit_buf = self:_new_target(MAX_W, MAX_H)
		self._bloom_a = self:_new_target(MAX_HW, MAX_HH)
		self._bloom_b = self:_new_target(MAX_HW, MAX_HH)
		self._fog_a = self:_new_target(MAX_FW, MAX_FH)
		self._fog_b = self:_new_target(MAX_FW, MAX_FH)
		self._final = self:_new_target(MAX_W, MAX_H)

		self._gtargets = { self._dhi, self._dlo, self._alb, self._nrm, self._emi }
		self._tex_none = self:_texs {}
		self._tex_d1 = self:_texs { self._dhi }
		self._tex_d2 = self:_texs { self._dhi, self._dlo }
		self._gtex = { self._tex_none, self._tex_d1, self._tex_d2, self._tex_d2, self._tex_d2 }
		self._tex_drop = self:_texs { self._dhi, self._dlo, self._alb, self._emi }
		self._tex_lamp = self:_texs { self._dhi, self._dlo, self._alb, self._nrm, self._emi }
		self._tex_lit = self:_texs { self._dhi, self._dlo, self._alb, self._nrm, self._drop, self._emi, self._lamp }
		self._tex_bright = self:_texs { self._lit_buf, self._emi, self._alb }
		self._tex_blur_h = self:_texs { self._bloom_a }
		self._tex_blur_v = self:_texs { self._bloom_b }
		self._tex_fog_h = self:_texs { self._fog_a }
		self._tex_fog_v = self:_texs { self._fog_b }
		self._tex_grade = self:_texs { self._lit_buf, self._bloom_a, self._fog_a }
	end

	self.ready = true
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

	-- Choose largest crisp integer pixel scale that preserves a generous readable viewport
	-- across desktop (1280x720 -> 640x360@2x, 1600x900 -> 800x450@2x, 1920x1080 -> 640x360@3x),
	-- mobile landscape (844x390 -> 844x388@1x), and mobile portrait (390x844 -> 388x844@1x).
	local min_s <const> = math_max(1, math_floor((math_max(win_w, win_h) + MAX_W - 1) / MAX_W))
	local s = min_s
	while (win_w // (s + 1)) >= 480 and (win_h // (s + 1)) >= 320 do
		s = s + 1
	end
	local vw <const> = math_max(64, math_min(MAX_W, (win_w // s) & ~3))
	local vh <const> = math_max(64, math_min(MAX_H, (win_h // s) & ~3))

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
	if changed then
		self._cull_parts = nil
		self._frame_index = -1
	end
end

function Renderer:cycle_tod()
	local h <const> = self.hour
	local nx = TOD_PRESETS[1]
	for i = 1, #TOD_PRESETS do
		if math_abs(h - TOD_PRESETS[i]) < 0.05 then
			nx = TOD_PRESETS[i % #TOD_PRESETS + 1]
			break
		end
	end
	self.hour = nx
	return nx
end

function Renderer:screen_to_tile(mx, my)
	if not self.ready or self.unsupported or not self._scene then
		return nil, nil
	end
	local sx <const>, sy <const>, scale <const> = self.sx, self.sy, self.scale
	local pw <const>, ph <const> = self.vw * scale, self.vh * scale
	if mx < sx or mx >= sx + pw or my < sy or my >= sy + ph then
		return nil, nil
	end
	local u <const> = (mx - sx) / scale + self._cam_x
	local v <const> = (my - sy) / scale + self._cam_y
	local fx <const>, fy <const> = unproject(u, v)
	local tx <const>, ty <const> = math_floor(fx + 0.5), math_floor(fy + 0.5)
	if tx >= 0 and tx < MAP_W and ty >= 0 and ty < MAP_H then
		return tx, ty
	end
	return nil, nil
end

function Renderer:_build_scene(world)
	local l <const> = layout.build(atlas, world)
	local raw_items <const> = l.items
	local items <const> = table_create(#raw_items, 0)
	local pools <const> = table_create(32, 0)
	local x0, y0, x1, y1 = 1e9, 1e9, -1e9, -1e9
	local mods <const> = atlas.modules
	local frames <const> = atlas.frames
	local u0 <const> = 400 - (7.15 * 35.5 + 6.59 * -35.5)
	local v0 <const> = 225 - (7.15 * 17.75 + 6.59 * 17.75)

	for i = 1, #raw_items do
		local e <const> = raw_items[i]
		local uid <const>, x <const>, y <const>, z <const>, tick <const> = e[1], e[2], e[3], e[4], e[5]
		local m <const> = mods[uid]
		if m and m.prop ~= "mist" then
			local s <const> = x + y
			local phase <const> = (s >= 0 and math_floor(s) or -math_floor(-s)) % 4
			local sample <const> = (phase ~= 0 and m.phases and m.phases[phase]) or m
			local a <const> = sample.anchor
			local su <const> = u0 + (x * 35.5 + y * -35.5)
			local sv <const> = v0 + (x * 17.75 + y * 17.75 + z * -RISE)
			local u <const>, v <const> = su - a[1], sv - a[2]
			local f <const> = frames[sample.frames[1]]
			local flags = F_TILE
			local t <const> = m.terrain or ""
			if string_sub(t, -4) == "door" or t == "doorway" then
				flags = flags | F_GATE
			end
			if TREES[uid] then
				flags = flags | F_TREE
			end
			if LOW_PLANTS[uid] then
				flags = flags | F_LOW_PLANT
			end
			if is_floor_uid(uid) then
				flags = flags | F_FLOOR
			end
			if GROUND_VEG[uid] or string_sub(uid, 1, 7) == "stairs_" then
				flags = flags | F_STAIR_GVEG
			end
			if CUSTOM_4STEP[uid] then
				flags = flags | F_CUSTOM
			end

			-- Exact locked v8.4 light pool & 3D emitter positions
			if uid == "paper_lamp_ew" then
				local eu <const>, ev <const>, ez <const> = su - 12, sv - 51, z + 1.38
				pools[#pools + 1] = { u = su - 8, v = sv - 18, rx = 58, ry = 38, inten = 0.84, col = POOL_COL_LAMP_IN, z = z + 0.5, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
				pools[#pools + 1] = { u = su - 8, v = sv + 14, rx = 140, ry = 82, inten = 0.48, col = POOL_COL_LAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			elseif uid == "paper_lamp_ns" then
				local eu <const>, ev <const>, ez <const> = su + 9, sv - 42, z + 1.13
				pools[#pools + 1] = { u = su + 6, v = sv - 16, rx = 58, ry = 38, inten = 0.84, col = POOL_COL_LAMP_IN, z = z + 0.5, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
				pools[#pools + 1] = { u = su + 8, v = sv + 14, rx = 140, ry = 82, inten = 0.48, col = POOL_COL_LAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			elseif uid == "candle" then
				local eu <const>, ev <const>, ez <const> = su - 1, sv - 14, z + 0.30
				pools[#pools + 1] = { u = su, v = sv - 8, rx = 46, ry = 30, inten = 0.90, col = POOL_COL_CANDLE_IN, z = z, eu = eu, ev = ev, ez = ez, kind = 2, tick = tick }
				pools[#pools + 1] = { u = su, v = sv + 2, rx = 124, ry = 72, inten = 0.54, col = POOL_COL_CANDLE_OUT, z = 0.0, eu = eu, ev = ev, ez = ez, kind = 2, tick = tick }
			elseif uid == "stone_lamp" then
				local eu <const>, ev <const>, ez <const> = su, sv - 27, z + 0.64
				pools[#pools + 1] = { u = su, v = sv - 16, rx = 48, ry = 32, inten = 0.80, col = POOL_COL_SLAMP_IN, z = z + 0.35, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
				pools[#pools + 1] = { u = su, v = sv + 6, rx = 116, ry = 66, inten = 0.46, col = POOL_COL_SLAMP_OUT, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = tick }
			elseif uid == "facade_timber_ew" then
				local eu <const>, ev <const>, ez <const> = su - 4, sv - 36, z + 0.82
				pools[#pools + 1] = { u = su - 18, v = sv + 14, rx = 92, ry = 56, inten = 0.38, col = POOL_COL_WIN, z = 0.10, eu = eu, ev = ev, ez = ez, kind = 3, tick = 0 }
			elseif uid == "facade_timber_ns" then
				local eu <const>, ev <const>, ez <const> = su + 2, sv - 36, z + 0.82
				pools[#pools + 1] = { u = su + 18, v = sv + 12, rx = 92, ry = 56, inten = 0.38, col = POOL_COL_WIN, z = 0.10, eu = eu, ev = ev, ez = ez, kind = 3, tick = 0 }
			elseif uid == "fountain" then
				local eu <const>, ev <const>, ez <const> = su, sv - 22, z + 0.58
				pools[#pools + 1] = { u = su, v = sv + 4, rx = 104, ry = 62, inten = 0.50, col = POOL_COL_FOUNTAIN, z = z, eu = eu, ev = ev, ez = ez, kind = 1, tick = 0 }
			end

			local bx <const>, by <const> = rint(u), rint(v)
			local iw <const>, ih <const> = f[3], f[4]
			items[#items + 1] = {
				fids = sample.frames, z = z, tick = tick, flags = flags,
				bx = bx, by = by, w = iw, h = ih, cache = {},
			}
			if bx < x0 then x0 = bx end
			if by < y0 then y0 = by end
			if bx + iw > x1 then x1 = bx + iw end
			if by + ih > y1 then y1 = by + ih end
		end
	end

	self._scene = {
		cells = l.cells,
		items = items,
		pools = pools,
		x0 = x0, y0 = y0, x1 = x1, y1 = y1,
	}
	self._cull_parts = nil
	self._frame_index = -1
end

-- Build cached quarter-res FOG_CELL quad string (ONLY rebuilt when NetHack generation changes!).
function Renderer:_rebuild_fog(world)
	local terr <const> = world.terrain
	local vis <const> = world.vis
	local buf <const> = self._fog_buf
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push
	local n = 0

	for y = -FOG_PAD, MAP_H - 1 + FOG_PAD do
		local in_y <const> = (y >= 0 and y < MAP_H)
		for x = -FOG_PAD, MAP_W - 1 + FOG_PAD do
			local fl = 0
			local is_tall = false
			if in_y and x >= 0 and x < MAP_W then
				local idx <const> = y * MAP_W + x + 1
				local t <const> = (terr[idx] or 0) & 0xff
				local v <const> = vis[idx] or 0
				if t ~= 0 then
					if v == 2 then
						fl = F_FOG_VIS | F_FOG_EXP
						is_tall = (t == 1 or (t >= 5 and t <= 8) or t == 20)
					elseif v == 1 then
						fl = F_FOG_EXP
						is_tall = (t == 1 or (t >= 5 and t <= 8) or t == 20)
					else
						fl = F_FOG_BLK
					end
				end
			end

			-- Decorative impassable stone scenery: clear within ~3 tiles of explored playable areas
			-- without spilling into unvisited playable rooms/corridors (approved v5 scenic fog rule).
			if fl == 0 then
				local min_e = 999
				local min_v = 999
				local min_u = 999
				for oi = 1, #SCENIC_OFFS do
					local o <const> = SCENIC_OFFS[oi]
					local nx <const> = x + o[1]
					local ny <const> = y + o[2]
					if nx >= 0 and nx < MAP_W and ny >= 0 and ny < MAP_H then
						local nidx <const> = ny * MAP_W + nx + 1
						local nt <const> = (terr[nidx] or 0) & 0xff
						if nt ~= 0 then
							local nv <const> = vis[nidx] or 0
							local d2 <const> = o[3]
							if nv >= 1 then
								if d2 < min_e then min_e = d2 end
								if nv == 2 and d2 < min_v then min_v = d2 end
							else
								if d2 < min_u then min_u = d2 end
							end
						end
					end
				end
				if min_e <= 9.61 and not (min_u < 1.5625 and min_e > 3.24) then
					fl = F_FOG_EXP
					if min_v <= 5.5225 and min_u >= 2.25 then
						fl = fl | F_FOG_VIS
					end
				end
			end

			if fl ~= 0 then
				local su <const>, sv <const> = project(x, y, 0)
				n = n + 1
				if is_tall then
					buf[n] = push(MAX, FOG_CELL, fl | F_FOG_TALL, spr, su * 0.25 - 11.0, sv * 0.25 - 15.0, 0, 22, 21)
				else
					buf[n] = push(MAX, FOG_CELL, fl, spr, su * 0.25 - 11.0, sv * 0.25 - 6.0, 0, 22, 12)
				end
			end
		end
	end
	for i = n + 1, #buf do
		buf[i] = nil
	end
	self._fog_str = n > 0 and table_concat(buf, "", 1, n) or ""
end

function Renderer:sync_world(snap)
	if not self.ready or not snap or not snap.world or not snap.world.ready then
		return
	end
	local world <const> = snap.world
	local gen <const> = snap.generation or 0
	local level_changed <const> = (world.dnum ~= self._dnum or world.dlevel ~= self._dlevel)
	local terrain_changed <const> = level_changed or (world.terrain_ver ~= self._terrain_ver) or (self._scene == nil)

	if terrain_changed then
		self._dnum = world.dnum
		self._dlevel = world.dlevel
		self._terrain_ver = world.terrain_ver
		self:_build_scene(world)
	end

	local hero <const> = world.hero
	if hero then
		local tx <const>, ty <const> = hero.x or 0, hero.y or 0
		if level_changed or not self._has_hero then
			self._hx, self._hy = tx, ty
			self._tx, self._ty = tx, ty
			self._has_hero = true
			self._snap_cam = true
		elseif tx ~= self._tx or ty ~= self._ty then
			local dx <const>, dy <const> = tx - self._tx, ty - self._ty
			self._dir = face_dir(dx, dy, self._dir)
			if math_abs(dx) > 2 or math_abs(dy) > 2 then
				self._hx, self._hy = tx, ty
				self._snap_cam = true
			end
			self._tx, self._ty = tx, ty
			self._move_grace = 0.16
		end
	end

	if terrain_changed or gen ~= self._fog_gen then
		self._fog_gen = gen
		self:_rebuild_fog(world)
	end
end

function Renderer:_item_strings(it, fid)
	local c = it.cache[fid]
	if c then
		return c
	end
	local spr <const> = self._tile_spr[fid]
	local fl <const> = it.flags
	local bx <const>, by <const>, z <const> = it.bx, it.by, it.z
	local push <const> = lit.push
	c = {
		push(MAX, DHI, fl, spr, bx, by, z),
		push(MAX, DLO, fl, spr, bx, by, z),
		push(PUT, ALB, fl, spr, bx, by, z),
		push(PUT, NRM, fl, spr, bx, by, z),
		push(PUT, EMI, fl, spr, bx, by, z),
	}
	it.cache[fid] = c
	return c
end

function Renderer:_stale()
	return not self._cull_parts
		or math_abs(self._cam_x - self._cull_x) > 96
		or math_abs(self._cam_y - self._cull_y) > 96
end

function Renderer:_rebuild_cull(index)
	local cx <const>, cy <const> = self._cam_x, self._cam_y
	local vw <const>, vh <const> = self.vw, self.vh
	if self:_stale() then
		local gm <const> = 144
		local parts <const> = {}
		local run <const> = { {}, {}, {}, {}, {} }
		local function flush()
			if #run[1] == 0 then
				return
			end
			local c <const> = table_create(5, 0)
			for k = 1, 5 do
				c[k] = table_concat(run[k])
				run[k] = {}
			end
			parts[#parts + 1] = c
		end
		local items <const> = self._scene.items
		for i = 1, #items do
			local it <const> = items[i]
			local bx <const>, by <const> = it.bx, it.by
			if bx < cx + vw + gm and bx + it.w > cx - gm and by < cy + vh + gm and by + it.h > cy - gm then
				if #it.fids > 1 then
					flush()
					parts[#parts + 1] = it
				else
					local c <const> = self:_item_strings(it, it.fids[1])
					for k = 1, 5 do
						local r <const> = run[k]
						r[#r + 1] = c[k]
					end
				end
			end
		end
		flush()
		self._cull_x = cx
		self._cull_y = cy
		self._cull_parts = parts
		self._cull_ticks = {}
	end

	local cached = self._cull_ticks[index]
	local strs <const> = self._strs
	if cached then
		for k = 1, 5 do
			strs[k] = cached[k]
		end
	else
		local parts <const> = self._cull_parts
		local pn <const> = #parts
		local out <const> = {
			table_create(pn, 0), table_create(pn, 0), table_create(pn, 0),
			table_create(pn, 0), table_create(pn, 0),
		}
		for i = 1, pn do
			local p <const> = parts[i]
			local c = p
			if p.fids then
				c = self:_item_strings(p, p.fids[(index + p.tick) % #p.fids + 1])
			end
			for k = 1, 5 do
				out[k][i] = c[k]
			end
		end
		cached = table_create(5, 0)
		for k = 1, 5 do
			local s <const> = table_concat(out[k])
			cached[k] = s
			strs[k] = s
		end
		self._cull_ticks[index] = cached
	end
end

function Renderer:_eval_tod(h)
	h = h % 24
	local n <const> = #TOD
	local out <const> = self._tod
	for i = 1, n do
		local a <const> = TOD[i]
		local b <const> = TOD[i % n + 1]
		local h0 = a.h
		local h1 = b.h
		if h1 <= h0 then h1 = h1 + 24 end
		local hh = h
		if hh < h0 then hh = hh + 24 end
		if hh >= h0 and hh < h1 then
			local t <const> = (hh - h0) / (h1 - h0)
			lerp3_into(out.sun, a.sun, b.sun, t)
			local s <const> = out.sun
			local len <const> = math_sqrt(s[1] * s[1] + s[2] * s[2] + s[3] * s[3])
			s[1], s[2], s[3] = s[1] / len, s[2] / len, s[3] / len
			lerp3_into(out.lit, a.lit, b.lit, t)
			lerp3_into(out.shade, a.shade, b.shade, t)
			lerp3_into(out.sh_tint, a.sh_tint, b.sh_tint, t)
			lerp3_into(out.gain, a.gain, b.gain, t)
			lerp3_into(out.lift, a.lift, b.lift, t)
			lerp3_into(out.mist_tint, a.mist_tint, b.mist_tint, t)
			out.sh_str = lerp(a.sh_str, b.sh_str, t)
			out.max_d = lerp(a.max_d, b.max_d, t)
			out.lamp_g = lerp(a.lamp_g, b.lamp_g, t)
			out.win_g = lerp(a.win_g, b.win_g, t)
			out.emi = lerp(a.emi, b.emi, t)
			out.bloom = lerp(a.bloom, b.bloom, t)
			out.expo = lerp(a.expo, b.expo, t)
			out.sat = lerp(a.sat, b.sat, t)
			out.vig = lerp(a.vig, b.vig, t)
			out.mist = lerp(a.mist, b.mist, t)
			out.bg_lum = lerp(a.bg_lum, b.bg_lum, t)
			out.fog_day = lerp(a.fog_day, b.fog_day, t)
			out.fog_dusk = lerp(a.fog_dusk, b.fog_dusk, t)
			return out
		end
	end
	return out
end

function Renderer:_cell_surface_z(cx, cy, wx, wy)
	local c <const> = self._scene.cells[cell_key(cx, cy)]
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
	elseif c.trap then
		return 0.062
	end
	return 0.0
end

function Renderer:_ground_z(x, y)
	local ix <const>, iy <const> = math_floor(x), math_floor(y)
	local tx <const>, ty <const> = x - ix, y - iy
	local sum, wsum = 0.0, 0.0
	for dy = 0, 1 do
		for dx = 0, 1 do
			local cz <const> = self:_cell_surface_z(ix + dx, iy + dy, x, y)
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
		local cz <const> = self:_cell_surface_z(math_floor(ox + 0.5), math_floor(oy + 0.5), ox, oy)
		if cz and cz > gz_dep then
			gz_dep = cz
		end
	end
	return gz_vis, gz_dep
end

function Renderer:_collect_char_layers()
	local act <const> = self._action
	local info <const> = ACTIONS[act]
	local fi <const> = math_floor(self._anim_t * info.fps) % info.frames + 1
	local gz_vis <const>, gz_dep <const> = self:_ground_z(self._hx, self._hy)
	local u <const>, v <const> = project(self._hx, self._hy, gz_vis)
	local fu <const> = math_floor(u + 0.5) - self._cam_x
	local fv <const> = math_floor(v + 0.5) - self._cam_y

	local sheets <const> = self._sheets
	local dir <const> = self._dir
	local swords <const> = self._swords
	local list <const> = self._char_list
	local ln = 0

	local back_act <const> = sheets.back[act]
	for i = 1, swords + 1 do
		local pair <const> = back_act[i][dir][fi]
		if pair then
			ln = ln + 1
			list[ln] = pair
		end
	end
	local base_pair <const> = sheets.base[act][dir][fi]
	if base_pair then
		ln = ln + 1
		list[ln] = base_pair
	end
	local front_act <const> = sheets.front[act]
	for i = 1, swords + 1 do
		local pair <const> = front_act[i][dir][fi]
		if pair then
			ln = ln + 1
			list[ln] = pair
		end
	end
	return ln, fu, fv, gz_dep
end

function Renderer:_add_drop_shadows(batch, tt, char_fu, char_fv, char_gz)
	local vw <const>, vh <const> = self.vw, self.vh
	local sun <const> = tt.sun
	local dx_dz <const> = sun[1] / sun[3]
	local dy_dz <const> = sun[2] / sun[3]
	local ray_du <const> = 35.5 * (dx_dz - dy_dz)
	local ray_dv <const> = 17.75 * (dx_dz + dy_dz) - RISE
	local spr <const> = self._dummy.sprite
	self:_add_param(batch, PUT, 5, ray_du, ray_dv, 2.25, 0)
	self:_add_param(batch, PUT, 6, 0, 0, 0, 2)
	batch:add(lit.push(PUT, DROP, 0, spr, 0, 0, 0, vw, vh))

	if not char_fu then
		return
	end
	local dir <const> = self._dir
	local dy_foot <const> = (dir == 1 or dir == 2 or dir == 8) and 0 or -2
	local u <const>, v <const>, rx <const>, ry <const> = char_fu + 0.5, char_fv - 1 + dy_foot, 8.0, 3.2
	local x0 <const> = math_max(0, math_floor(u - rx - 2))
	local y0 <const> = math_max(0, math_floor(v - ry - 2))
	local x1 <const> = math_min(vw, math_floor(u + rx + 3))
	local y1 <const> = math_min(vh, math_floor(v + ry + 3))
	if x1 <= x0 or y1 <= y0 then
		return
	end
	self:_add_param(batch, MAX, 5, u, v, rx, ry)
	self:_add_param(batch, MAX, 6, char_gz or 0.0, 0.14, 0.62, 0)
	batch:add(lit.push(MAX, DROP, 0, spr, x0, y0, 0, x1 - x0, y1 - y0))
end

function Renderer:_add_lamp_pools(batch, tt, clock)
	local vw <const>, vh <const> = self.vw, self.vh
	local cx <const>, cy <const> = self._cam_x, self._cam_y
	local spr <const> = self._dummy.sprite
	local pools <const> = self._scene.pools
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
			local u <const>, v <const> = p.u - cx, p.v - cy
			local rx <const>, ry <const> = p.rx, p.ry
			local x0 <const> = math_max(0, math_floor(u - rx - 1))
			local y0 <const> = math_max(0, math_floor(v - ry - 1))
			local x1 <const> = math_min(vw, math_floor(u + rx + 2))
			local y1 <const> = math_min(vh, math_floor(v + ry + 2))
			if x1 > x0 and y1 > y0 then
				if not pushed_header then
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

function Renderer:_get_entity_block(size, color)
	local fid <const> = lang.mono_font_id()
	if fid ~= self._ent_font_id then
		self._ent_blocks = table_create(0, 16)
		self._ent_font_id = fid
	end
	local key_b <const> = size * 4294967296 + color
	local blk = self._ent_blocks[key_b]
	if not blk then
		blk = mattext.block(self._fontcobj, fid, size, color, "CV")
		self._ent_blocks[key_b] = blk
	end
	return blk
end

function Renderer:_draw_entities_and_cursor(batch, world, hover_tx, hover_ty)
	local sx <const>, sy <const>, scale <const> = self.sx, self.sy, self.scale
	local cx <const>, cy <const> = self._cam_x, self._cam_y
	local vw_px <const>, vh_px <const> = self.vw * scale, self.vh * scale

	-- Hovered tile marker
	if hover_tx and hover_ty then
		local su <const>, sv <const> = project(hover_tx, hover_ty, 0.02)
		local px <const> = sx + math_floor((su - cx) * scale)
		local py <const> = sy + math_floor((sv - cy) * scale)
		local hw <const> = 14 * scale
		local hh <const> = 7 * scale
		batch:add(matquad.quad(hw * 2, hh * 2, 0x38e5c07b), px - hw, py - hh)
		draw_outline(batch, px - hw, py - hh, hw * 2, hh * 2, 0xcce5c07b)
	end

	local entities <const> = world.entities
	if not entities or #entities == 0 then
		return
	end
	local vis <const> = world.vis
	local color_for <const> = palette.color_for
	local ent_sz <const> = scale >= 2 and 24 or 18
	local item_sz <const> = scale >= 2 and 18 or 14
	local ent_font <const> = scale >= 2 and 16 or 12
	local item_font <const> = scale >= 2 and 13 or 10

	for i = 1, #entities do
		local e <const> = entities[i]
		local ex <const>, ey <const> = e.x, e.y
		if ex >= 0 and ex < MAP_W and ey >= 0 and ey < MAP_H then
			local v <const> = vis[ey * MAP_W + ex + 1] or 0
			local kind <const> = e.kind
			-- Monsters & pets strictly gated to live NetHack vision (vis == 2);
			-- floor items visible in live vision and subtly remembered when explored (vis >= 1).
			local show <const> = (kind == 3) and (v >= 1) or (v == 2)
			if show then
				local su <const>, sv <const> = project(ex, ey, kind == 3 and 0.06 or 0.35)
				local px <const> = sx + math_floor((su - cx) * scale)
				local py <const> = sy + math_floor((sv - cy) * scale)
				if px >= sx - 32 and px <= sx + vw_px + 32 and py >= sy - 32 and py <= sy + vh_px + 32 then
					local ch <const> = e.ch
					local glyph <const> = (ch and ch > 32 and ch < 127) and ASCII_GLYPHS[ch] or "?"
					if kind == 2 then
						-- Pet (tame companion)
						local r <const> = ent_sz // 2
						batch:add(matquad.quad(ent_sz, 3, 0x70000000), px - r, py + r - 1)
						batch:add(matquad.quad(ent_sz, ent_sz, 0xd8102a22), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xff7ae8b8)
						local blk <const> = self:_get_entity_block(ent_font, 0xff98f5c8)
						batch:add(blk(glyph, ent_sz, ent_sz), px - r, py - r)
					elseif kind == 1 then
						-- Hostile / neutral monster
						local r <const> = ent_sz // 2
						local fg <const> = color_for(e.color)
						batch:add(matquad.quad(ent_sz, 3, 0x70000000), px - r, py + r - 1)
						batch:add(matquad.quad(ent_sz, ent_sz, 0xd82a1218), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xffe06c75)
						local blk <const> = self:_get_entity_block(ent_font, fg)
						batch:add(blk(glyph, ent_sz, ent_sz), px - r, py - r)
					else
						-- Floor item
						local r <const> = item_sz // 2
						local bg <const> = (v == 2) and 0xcc221c12 or 0x80181a24
						local bd <const> = (v == 2) and 0xffe5c07b or 0x886b7488
						local fg <const> = (v == 2) and color_for(e.color) or 0xff9aa5bc
						batch:add(matquad.quad(item_sz, item_sz, bg), px - r, py - r)
						draw_outline(batch, px - r, py - r, item_sz, item_sz, bd)
						local blk <const> = self:_get_entity_block(item_font, fg)
						batch:add(blk(glyph, item_sz, item_sz), px - r, py - r)
					end
				end
			end
		end
	end
end

function Renderer:draw(batch, snap, dt, clock, hover_tx, hover_ty)
	if not self.ready or self.unsupported or not self._scene or not snap or not snap.world or not snap.world.ready then
		return false
	end

	-- Smooth hero interpolation toward real NetHack tile
	local dx <const> = self._tx - self._hx
	local dy <const> = self._ty - self._hy
	local dist <const> = math_sqrt(dx * dx + dy * dy)
	local moving = false
	if dist > 0.01 then
		local step <const> = 9.0 * dt
		if step >= dist then
			self._hx, self._hy = self._tx, self._ty
		else
			self._hx = self._hx + dx / dist * step
			self._hy = self._hy + dy / dist * step
		end
		moving = true
	end
	if self._move_grace > 0 then
		self._move_grace = self._move_grace - dt
		moving = true
	end

	local next_act <const> = moving and "walk" or "idle"
	if next_act ~= self._action then
		self._action = next_act
		self._anim_t = 0
	else
		self._anim_t = self._anim_t + dt
	end

	-- Smooth follow camera centered in dynamic viewport (vw, vh)
	local vw <const>, vh <const> = self.vw, self.vh
	local sc <const> = self._scene
	local hu <const>, hv <const> = project(self._hx, self._hy, 0)
	local max_cx <const> = math_max(sc.x0, sc.x1 - vw)
	local max_cy <const> = math_max(sc.y0, sc.y1 - vh)
	local cam_tx <const> = math_max(sc.x0, math_min(max_cx, hu - vw * 0.5))
	local cam_ty <const> = math_max(sc.y0, math_min(max_cy, hv - vh * 0.5 - 12))
	if self._snap_cam then
		self._cam_fx = cam_tx
		self._cam_fy = cam_ty
		self._snap_cam = false
	else
		local k <const> = 1 - math_exp(-dt * 8.0)
		self._cam_fx = self._cam_fx + (cam_tx - self._cam_fx) * k
		self._cam_fy = self._cam_fy + (cam_ty - self._cam_fy) * k
	end
	self._cam_x = math_floor(self._cam_fx + 0.5)
	self._cam_y = math_floor(self._cam_fy + 0.5)

	local index <const> = math_floor(clock * ANIM_FPS) % ANIM_N
	if index ~= self._frame_index or self:_stale() then
		self._frame_index = index
		self:_rebuild_cull(index)
	end

	local tt <const> = self:_eval_tod(self.hour)
	local char_n <const>, char_fu <const>, char_fv <const>, char_gz <const> = self:_collect_char_layers()
	local ox <const>, oy <const> = -self._cam_x, -self._cam_y
	local spr <const> = self._dummy.sprite
	local push <const> = lit.push

	-- 1. G-buffer passes (DHI, DLO, ALB, NRM, EMI)
	local gtargets <const> = self._gtargets
	local gtex <const> = self._gtex
	local strs <const> = self._strs
	local clist <const> = self._char_list
	for k = 1, 5 do
		local mode <const> = PASS_MODES[k]
		local slot <const> = k <= 2 and MAX or PUT
		local pslot <const> = (mode == NRM) and 2 or 1
		batch:pass(gtargets[k].pass)
		batch:add(gtex[k])
		batch:add(strs[k], ox, oy)
		for i = 1, char_n do
			batch:add(push(slot, mode, F_CHAR, clist[i][pslot], char_fu, char_fv, char_gz))
		end
	end

	-- 2. Height-proportional 2D cast shadows + Contact AO + hero foot shadow
	batch:pass(self._drop.pass)
	batch:add(self._tex_drop)
	self:_add_drop_shadows(batch, tt, char_fu, char_fv, char_gz)

	-- 3. Multi-light 2D/3D warm pools with per-light shadow raymarching
	batch:pass(self._lamp.pass)
	batch:add(self._tex_lamp)
	self:_add_lamp_pools(batch, tt, clock)

	-- 4. LIT pass: locked v8.4 4-step hue-shifted ramps + shadows + warm pools
	local ao_str <const> = 0.45 + 0.35 * tt.bg_lum
	batch:pass(self._lit_buf.pass)
	batch:add(self._tex_lit)
	self:_add_param(batch, PUT, 0, self._cam_x, self._cam_y, tt.sh_str, ao_str)
	self:_add_param(batch, PUT, 1, tt.sun[1], tt.sun[2], tt.sun[3], tt.emi)
	self:_add_param(batch, PUT, 2, tt.lit[1], tt.lit[2], tt.lit[3], tt.bg_lum)
	self:_add_param(batch, PUT, 3, tt.shade[1], tt.shade[2], tt.shade[3], tt.mist)
	self:_add_param(batch, PUT, 4, tt.sh_tint[1], tt.sh_tint[2], tt.sh_tint[3], 0)
	self:_add_param(batch, PUT, 5, tt.mist_tint[1], tt.mist_tint[2], tt.mist_tint[3], 0)
	batch:add(push(PUT, LIT, 0, spr, 0, 0, 0, vw, vh))

	-- 5. Half-res emissive & water glint bloom
	local hw <const>, hh <const> = self.hw, self.hh
	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_bright)
	batch:add(push(PUT, BRIGHT, 0, spr, 0, 0, 0, hw, hh))

	batch:pass(self._bloom_b.pass)
	batch:add(self._tex_blur_h)
	batch:add(push(PUT, BLUR_H, 0, spr, 0, 0, 0, hw, hh))

	batch:pass(self._bloom_a.pass)
	batch:add(self._tex_blur_v)
	batch:add(push(PUT, BLUR_V, 0, spr, 0, 0, 0, hw, hh))

	-- 6. Quarter-res scenic 3-state Fog-of-War raster + isotropic world-space Gaussian blur
	local fw <const>, fh <const> = self.fw, self.fh
	batch:pass(self._fog_a.pass)
	batch:add(self._tex_none)
	if self._fog_str ~= "" then
		batch:add(self._fog_str, ox * 0.25, oy * 0.25)
	end

	batch:pass(self._fog_b.pass)
	batch:add(self._tex_fog_h)
	batch:add(push(PUT, FOG_BLUR_H, 0, spr, 0, 0, 0, fw, fh))

	batch:pass(self._fog_a.pass)
	batch:add(self._tex_fog_v)
	batch:add(push(PUT, FOG_BLUR_V, 0, spr, 0, 0, 0, fw, fh))

	-- 7. Final grade + bloom + TOD scenic Fog-of-War + 4x4 Bayer dither
	batch:pass(self._final.pass)
	batch:add(self._tex_grade)
	self:_add_param(batch, PUT, 0, tt.bloom, tt.expo, tt.sat, tt.vig)
	self:_add_param(batch, PUT, 1, tt.gain[1], tt.gain[2], tt.gain[3], 1.0)
	self:_add_param(batch, PUT, 2, tt.lift[1], tt.lift[2], tt.lift[3], tt.fog_day)
	self:_add_param(batch, PUT, 3, self._cam_x, self._cam_y, clock, tt.fog_dusk)
	self:_add_param(batch, PUT, 4, 0, 0, 0, 0)
	batch:add(push(PUT, GRADE, 0, spr, 0, 0, 0, vw, vh))

	-- 8. Blit active integer-scaled viewport cleanly into Swapchain Pass 1 + entity overlay
	batch:pass(1)
	batch:add(matquad.quad(self.win_w, self.win_h, 0xff111a27), 0, 0)
	batch:layer(self.scale, self.sx, self.sy)
	batch:add(matclip.rect(vw, vh))
	batch:add(self._final.sprite)
	batch:add(matclip.rect())
	batch:layer()

	batch:add(matclip.rect(vw * self.scale, vh * self.scale), self.sx, self.sy)
	self:_draw_entities_and_cursor(batch, snap.world, hover_tx, hover_ty)
	batch:add(matclip.rect())
	return true
end

local renderer_mod <const> = {}

function renderer_mod.new(win_w, win_h)
	local self <const> = setmetatable(table_create(0, 48), Renderer)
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
	self.hour = 15.0

	self._fontcobj = font.cobj()
	self._ent_font_id = nil
	self._ent_blocks = table_create(0, 16)
	self._sprites = nil
	self._tile_spr = nil
	self._sheets = nil
	self._dummy = nil
	self._scene = nil
	self._dnum = nil
	self._dlevel = nil
	self._terrain_ver = nil
	self._fog_gen = -1
	self._fog_str = ""
	self._fog_buf = table_create(2400, 0)
	self._strs = table_create(5, 0)
	self._char_list = table_create(12, 0)
	self._cull_parts = nil
	self._cull_ticks = nil
	self._cull_x = 1e9
	self._cull_y = 1e9
	self._frame_index = -1

	self._has_hero = false
	self._hx = 0
	self._hy = 0
	self._tx = 0
	self._ty = 0
	self._dir = 1
	self._action = "idle"
	self._anim_t = 0
	self._move_grace = 0
	self._swords = 3

	self._cam_fx = 0
	self._cam_fy = 0
	self._cam_x = 0
	self._cam_y = 0
	self._snap_cam = true

	self._tod = {
		sun = { 0, 0, 1 }, lit = { 1, 1, 1 }, shade = { 1, 1, 1 },
		sh_tint = { 1, 1, 1 }, gain = { 1, 1, 1 }, lift = { 0, 0, 0 },
		mist_tint = { 1, 1, 1 },
	}

	self:resize(self.win_w, self.win_h)
	return self
end

return renderer_mod
