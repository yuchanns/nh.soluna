-- Data-driven Soluna sprite-bank loader for world tiles and Jianxiu character sheets.
-- Reads native Soluna .dl manifests (asset/world/atlas.dl & asset/char/jianxiu.dl)
-- so zero generated coordinate tables live inside src/.
local error <const> = error
local pairs <const> = pairs
local require <const> = require
local table_create <const> = table.create

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local soluna <const> = require "soluna"

global <const> none

local sprites_mod <const> = {}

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

function sprites_mod.load()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""
	local atlas <const> = load_dl(prefix .. "asset/world/atlas.dl")
	local char_dl <const> = load_dl(prefix .. "asset/char/jianxiu.dl")
	local stages_reg <const> = load_dl(prefix .. "asset/stage/stages.dl")

	local tiles_path <const> = prefix .. "asset/world/tiles.png"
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

	local tile_frames <const> = atlas.frames
	local cell <const> = char_dl.cell
	local cols <const> = char_dl.cols
	local foot_x <const> = char_dl.foot_x
	local foot_y <const> = char_dl.foot_y
	local groups <const> = char_dl.groups

	-- Count total character cells across the compact group list
	local char_cells = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		char_cells = char_cells + (#g.dirs * g.frames)
	end

	local bundle <const> = table_create(#tile_frames + char_cells * 2 + stage_count, 0)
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

	local cell_idx = 0
	for gi = 1, #groups do
		local g <const> = groups[gi]
		local dirs <const> = g.dirs
		local fcount <const> = g.frames
		for di = 1, #dirs do
			for fi = 1, fcount do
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

	local bank <const> = soluna.load_sprites(bundle)

	local stage_pack <const> = {
		default = (stages_reg and stages_reg.default) or "mountain_gate",
		roles = (stages_reg and stages_reg.roles) or {},
		defs = stage_defs,
		sprites = table_create(0, stage_count),
	}
	for si = 1, stage_count do
		local sid <const> = stage_order[si]
		stage_pack.sprites[sid] = bank["st_" .. sid]
	end

	local tile_spr <const> = table_create(#tile_frames, 0)
	for i = 1, #tile_frames do
		tile_spr[i] = bank["t" .. i]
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
				fr[fi] = { bank[k], bank[k .. "n"] }
			end
			dst[d] = fr
		end
	end

	return {
		atlas = atlas,
		tile_spr = tile_spr,
		sheets = sheets,
		char_foot_x = foot_x,
		char_foot_y = foot_y,
		char_cell = cell,
		stages = stage_pack,
	}
end

return sprites_mod
