-- Data-driven Soluna sprite-bank loader for 3D voxel slice models, seamless top-down ground,
-- and CreateScreen eye-level mountain-gate stage + 2D character sheets.
local assert <const> = assert
local error <const> = error
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_sqrt <const> = math.sqrt
local pairs <const> = pairs
local require <const> = require
local table_create <const> = table.create

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local soluna <const> = require "soluna"
local lit <const> = require "ext.material.lit"
local coords <const> = require "world.coords"

global <const> none

local HALF <const> = coords.HALF
local HALF_Y <const> = coords.HALF_Y
local RISE <const> = coords.RISE

local sprites_mod <const> = {}

function sprites_mod.sample_frame(anim, t)
	local ends <const> = anim.ends
	if ends then
		local u <const> = t % anim.total
		local n <const> = anim.frames
		for i = 1, n do
			if u < ends[i] then
				return i
			end
		end
		return n
	end
	return math_floor(t * anim.fps) % anim.frames + 1
end

local function load_dl(path)
	local raw <const> = file.load(path)
	if not raw then
		error("Missing asset manifest: " .. path)
	end
	return datalist.parse(raw)
end

local function ensure_dir_table(tbl, action, part)
	if part then
		local act = tbl[action]
		if not act then
			act = table_create(4, 0)
			tbl[action] = act
		end
		local pt = act[part]
		if not pt then
			pt = table_create(8, 0)
			act[part] = pt
		end
		return pt
	end
	local act = tbl[action]
	if not act then
		act = table_create(8, 0)
		tbl[action] = act
	end
	return act
end

local function register_slice_set(models_dl, bank, models, model_list, by_scale, scale_groups)
	local list <const> = models_dl.models
	for i = 1, #list do
		local md <const> = list[i]
		local name <const> = md.name
		local slices <const> = assert(bank[name], "Missing slice sprite: " .. name)
		local scale <const> = md.scale
		local z_scale <const> = md.z_scale
		local layers <const> = md.layers
		local z0 <const> = md.z
		local rise <const> = RISE / z_scale
		local rw <const> = math_max(md.ox, md.w - md.ox) / scale
		local rh <const> = math_max(md.oy, md.h - md.oy) / scale
		local r <const> = math_sqrt(rw * rw + rh * rh) * 1.41421356
		local g = by_scale[z_scale]
		if not g then
			g = { rise = rise, prev_map = {}, list = table_create(256, 0), n = 0 }
			by_scale[z_scale] = g
			scale_groups[#scale_groups + 1] = g
		end
		lit.register(slices[1], layers, z0, scale, z_scale)
		for k = 2, #slices do
			g.prev_map[slices[k]] = slices[k - 1]
		end
		local entry <const> = {
			name = name,
			slices = slices,
			layers = layers,
			rise = rise,
			z = z0,
			rx = HALF * r + 4,
			ry = HALF_Y * r + 4,
			top = math_max(0, (z0 + layers) * rise) + 4,
			bot = math_max(0, -z0 * rise) + 4,
			footprint = { md.fp_x or 1.0, md.fp_y or 1.0 },
			group = g,
			placements = table_create(64, 0),
			count = 0,
		}
		models[name] = entry
		model_list[#model_list + 1] = entry
	end
end

-- Load world voxel slice strips + seamless ground on demand when entering Play.
-- Separated from load_stage() so CreateScreen only decodes/packs character & stage assets.
function sprites_mod.load_world()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""

	local world_bank <const> = soluna.load_sprites(prefix .. "asset/world/slices/sprites.dl")
	local world_models_dl <const> = load_dl(prefix .. "asset/world/slices/models.dl")

	local slice_mat <const> = assert(soluna.material.lit_slices, "Missing lit_slices material")
	local models <const> = table_create(0, 64)
	local model_list <const> = table_create(64, 0)
	local by_scale <const> = table_create(0, 4)
	local scale_groups <const> = table_create(4, 0)

	lit.reset_models()
	register_slice_set(world_models_dl, world_bank, models, model_list, by_scale, scale_groups)

	for i = 1, #scale_groups do
		local g <const> = scale_groups[i]
		g.step = soluna.transform {
			match = slice_mat,
			map = g.prev_map,
			y = math_floor(g.rise * 256 + 0.5) / 256,
		}
		g.prev_map = nil
	end

	local ground_idx <const> = table_create(0, 16)
	local gtiles <const> = world_models_dl.ground_tiles
	for i = 1, #gtiles do
		ground_idx[gtiles[i]] = i - 1
	end

	return {
		ground_spr = assert(world_bank.ground, "Missing ground sprite"),
		ground_idx = ground_idx,
		models = models,
		model_list = model_list,
		scale_groups = scale_groups,
		slice_mat = slice_mat,
	}
end

-- Load CreateScreen mountain-gate stage + 2D character sheet into an isolated atlas batch.
function sprites_mod.load_stage()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""

	local char_dl <const> = load_dl(prefix .. "asset/char/qingyou.dl")
	local stages_reg <const> = load_dl(prefix .. "asset/stage/stages.dl")
	local char_path <const> = prefix .. "asset/char/qingyou.png"
	local char_n_path <const> = prefix .. "asset/char/qingyou_n.png"

	local stage_defs <const> = table_create(0, 4)
	local stage_order <const> = table_create(4, 0)
	local stage_count = 0
	if stages_reg and stages_reg.stages then
		for sid, rel_dl in pairs(stages_reg.stages) do
			local def <const> = load_dl(prefix .. rel_dl)
			stage_count = stage_count + 1
			stage_order[stage_count] = sid
			stage_defs[sid] = def
		end
	end

	local cell_w <const> = char_dl.cell_w or char_dl.cell
	local cell_h <const> = char_dl.cell_h or char_dl.cell
	local cols <const> = char_dl.cols
	local foot_x <const> = char_dl.foot_x
	local foot_y <const> = char_dl.foot_y
	local scale <const> = char_dl.scale or 1.0
	local groups <const> = char_dl.groups
	local char_cells = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		char_cells = char_cells + (#g.dirs * g.frames)
	end

	local bundle <const> = table_create(char_cells * 2 + stage_count, 0)
	local n = 0
	local cell_idx = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		local dirs <const> = g.dirs
		local fcount <const> = g.frames
		for di = 1, #dirs do
			for _ = 1, fcount do
				local cx <const> = (cell_idx % cols) * cell_w
				local cy <const> = (cell_idx // cols) * cell_h
				cell_idx = cell_idx + 1
				local base_key <const> = "c" .. cell_idx
				n = n + 1
				bundle[n] = {
					name = base_key, filename = char_path,
					cx = cx, cy = cy, cw = cell_w, ch = cell_h,
					x = foot_x, y = foot_y,
				}
				n = n + 1
				bundle[n] = {
					name = base_key .. "n", filename = char_n_path,
					cx = cx, cy = cy, cw = cell_w, ch = cell_h,
					x = foot_x, y = foot_y,
				}
			end
		end
	end

	for si = 1, stage_count do
		local sid <const> = stage_order[si]
		local def <const> = stage_defs[sid]
		n = n + 1
		bundle[n] = {
			name = "st_" .. sid,
			filename = prefix .. def.file,
			cx = 0, cy = 0,
			cw = def.w * 2, ch = def.h * 2,
		}
	end

	local stage_bank <const> = soluna.load_sprites(bundle)

	local stage_pack <const> = {
		default = (stages_reg and stages_reg.default) or "mountain_gate",
		roles = (stages_reg and stages_reg.roles) or {},
		defs = stage_defs,
		sprites = table_create(0, stage_count),
	}
	for si = 1, stage_count do
		local sid <const> = stage_order[si]
		stage_pack.sprites[sid] = stage_bank["st_" .. sid]
	end

	local actions <const> = table_create(0, 4)
	local sheets <const> = {
		base = {}, back = {}, front = {},
		actions = actions,
		scale = scale,
		scale_q = math_floor(scale * 256 + 0.5),
		scale2_q = math_floor(scale * 512 + 0.5),
	}
	local idx = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		local dirs <const> = g.dirs
		local fcount <const> = g.frames
		if g.layer == "base" and not actions[g.action] then
			local ms <const> = g.ms
			if ms and #ms == fcount then
				local ends <const> = table_create(fcount, 0)
				local acc = 0.0
				for i = 1, fcount do
					acc = acc + ms[i] * 0.001
					ends[i] = acc
				end
				actions[g.action] = { frames = fcount, ends = ends, total = acc }
			else
				local fps <const> = g.fps or 8.0
				actions[g.action] = { frames = fcount, fps = fps, total = fcount / fps }
			end
		end
		local dst <const> = ensure_dir_table(sheets[g.layer], g.action, g.part)
		for di = 1, #dirs do
			local d <const> = dirs[di]
			local fr <const> = table_create(fcount, 0)
			for fi = 1, fcount do
				idx = idx + 1
				local k <const> = "c" .. idx
				fr[fi] = { stage_bank[k], stage_bank[k .. "n"] }
			end
			dst[d] = fr
		end
	end

	return {
		sheets = sheets,
		stages = stage_pack,
	}
end

return sprites_mod
