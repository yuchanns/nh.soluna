-- Data-driven Soluna sprite-bank loader for 8-view pixel-art horizontal slice models,
-- seamless top-down ground, and CreateScreen eye-level mountain-gate stage + 2D character sheets.
local assert <const> = assert
local error <const> = error
local math_max <const> = math.max
local pairs <const> = pairs
local require <const> = require
local table_create <const> = table.create

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local soluna <const> = require "soluna"
local lit <const> = require "ext.material.lit"

global <const> none

local sprites_mod <const> = {}

local MODEL_KIND <const> = {
	stone_lamp = 1,
	paper_lamp = 1,
	candle = 1,
	fountain = 2,
}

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

-- Load 8-view pixel-art world slice strips + seamless ground on demand when entering Play.
-- Separated from load_stage() so CreateScreen only decodes/packs character & stage assets.
function sprites_mod.load_world()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""
	local dir <const> = prefix .. "asset/world/slices/"
	local world_models_dl <const> = load_dl(dir .. "models.dl")
	local list <const> = world_models_dl.models

	local total_cells = 0
	for i = 1, #list do
		local views <const> = list[i].views
		assert(#views == 8, "Invalid slice views: " .. list[i].name)
		for v = 1, 8 do
			local len <const> = #views[v]
			assert(len % 7 == 0, "Invalid slice cell stride: " .. list[i].name)
			total_cells = total_cells + (len // 7)
		end
	end

	local bundle <const> = table_create(1 + total_cells, 0)
	bundle[1] = { name = "ground", filename = dir .. "ground.png" }
	local bn = 1
	for i = 1, #list do
		local md <const> = list[i]
		local n <const> = md.n
		local png_path <const> = dir .. md.name .. ".png"
		local views <const> = md.views
		for v = 1, 8 do
			local vc <const> = views[v]
			for j = 1, #vc, 7 do
				bn = bn + 1
				bundle[bn] = {
					name = "s" .. bn,
					filename = png_path,
					cx = vc[j],
					cy = vc[j + 1],
					cw = vc[j + 2],
					ch = vc[j + 3],
					x = n - vc[j + 4],
					y = n - vc[j + 5],
				}
			end
		end
	end

	local world_bank <const> = soluna.load_sprites(bundle)
	local slice_mat <const> = assert(soluna.material.lit_slices, "Missing lit_slices material")
	local models <const> = table_create(0, 64)
	local model_list <const> = table_create(#list, 0)
	local prev_map <const> = table_create(0, total_cells)

	lit.reset_models()
	local bi = 1
	for i = 1, #list do
		local md <const> = list[i]
		local name <const> = md.name
		local n <const> = md.n
		local layers <const> = md.layers
		local s_px <const> = md.s_px
		local oy_px <const> = md.oy_px
		local kind <const> = MODEL_KIND[name] or 0
		local mid <const> = lit.register_model(n, layers, md.lo, md.dz, md.z_min, md.z_max, oy_px, kind)

		local top_spr <const> = table_create(8, 0)
		local views <const> = md.views
		for v = 1, 8 do
			local vc <const> = views[v]
			local cn <const> = #vc // 7
			if cn > 0 then
				local sprs <const> = table_create(cn, 0)
				local lay <const> = table_create(cn, 0)
				for k = 1, cn do
					bi = bi + 1
					local sid <const> = assert(world_bank["s" .. bi], "Missing slice cell: " .. name)
					sprs[k] = sid
					lay[k] = vc[(k - 1) * 7 + 7]
					if k > 1 then
						prev_map[sid] = sprs[k - 1]
					end
				end
				lit.bind_view(mid, sprs, lay)
				top_spr[v] = sprs[cn]
			end
		end

		local half_span <const> = n * 0.65 * s_px
		local oy_scr <const> = oy_px * s_px
		local entry <const> = {
			layers = layers,
			s_px = s_px,
			cx_w = md.cx_w,
			cy_w = md.cy_w,
			cz_w = md.cz_w,
			top_spr = top_spr,
			rx = half_span + 6,
			ry = half_span + 6,
			top = half_span + math_max(0, oy_scr) + 6,
			bot = half_span + math_max(0, -oy_scr) + 6,
			footprint = { md.fp_x, md.fp_y },
			placements = table_create(64, 0),
			count = 0,
		}
		models[name] = entry
		model_list[i] = entry
	end

	local slice_step <const> = soluna.transform {
		match = slice_mat,
		map = prev_map,
	}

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
		slice_step = slice_step,
		slice_mat = slice_mat,
	}
end

-- Load CreateScreen mountain-gate stage + 2D character sheet into an isolated atlas batch.
function sprites_mod.load_stage()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""

	local char_dl <const> = load_dl(prefix .. "asset/char/jianxiu.dl")
	local stages_reg <const> = load_dl(prefix .. "asset/stage/stages.dl")
	local char_path <const> = prefix .. "asset/char/jianxiu.png"
	local char_n_path <const> = prefix .. "asset/char/jianxiu_n.png"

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

	local cell <const> = char_dl.cell
	local cols <const> = char_dl.cols
	local foot_x <const> = char_dl.foot_x
	local foot_y <const> = char_dl.foot_y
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
				local cx <const> = (cell_idx % cols) * cell
				local cy <const> = (cell_idx // cols) * cell
				cell_idx = cell_idx + 1
				local base_key <const> = "c" .. cell_idx
				n = n + 1
				bundle[n] = {
					name = base_key, filename = char_path,
					cx = cx, cy = cy, cw = cell, ch = cell,
					x = foot_x, y = foot_y,
				}
				n = n + 1
				bundle[n] = {
					name = base_key .. "n", filename = char_n_path,
					cx = cx, cy = cy, cw = cell, ch = cell,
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

	local sheets <const> = { base = {}, back = {}, front = {} }
	local idx = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		local dirs <const> = g.dirs
		local fcount <const> = g.frames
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
