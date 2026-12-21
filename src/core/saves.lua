-- Per-slot save manager for nh.soluna (Native macOS/Linux/Windows + Web IDBFS).
-- Persisted saves live under <play_dir>/save/slots/<slot_id>/ (meta.dl + <save_file>),
-- keeping NetHack's active save directory strictly for the currently running session.
local io_open <const> = io.open
local math_floor <const> = math.floor
local math_random <const> = math.random
local os_remove <const> = os.remove
local os_rename <const> = os.rename
local os_time <const> = os.time
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local string_format <const> = string.format
local string_gsub <const> = string.gsub
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create
local table_sort <const> = table.sort
local tonumber <const> = tonumber
local tostring <const> = tostring
local type <const> = type

local soluna <const> = require "soluna"
local lfs <const> = require "soluna.lfs"
local datalist <const> = require "soluna.datalist"

global <const> none

local saves <const> = {}

local IS_WIN <const> = (soluna.platform == "windows")
local IS_WASM <const> = (soluna.platform == "wasm")
local SLOT_SEQ = 0

local function active_save_dir(play_dir)
	if IS_WIN then
		return play_dir
	end
	return play_dir .. "/save"
end

local function slots_root(play_dir)
	return play_dir .. "/save/slots"
end

local function ensure_dir(dir)
	if not dir or dir == "" or not (lfs and lfs.mkdir) then
		return
	end
	pcall(lfs.mkdir, dir)
end

local function file_mode(path)
	if not (lfs and lfs.attributes) then
		return nil
	end
	local ok <const>, mode <const> = pcall(lfs.attributes, path, "mode")
	return ok and mode or nil
end

local function file_size(path)
	if not (lfs and lfs.attributes) then
		return 0
	end
	local ok <const>, sz <const> = pcall(lfs.attributes, path, "size")
	return (ok and type(sz) == "number") and sz or 0
end

local function file_mtime(path)
	if not (lfs and lfs.attributes) then
		return 0
	end
	local ok <const>, mt <const> = pcall(lfs.attributes, path, "modification")
	return (ok and type(mt) == "number") and mt or 0
end

local function is_safe_filename(name)
	if type(name) ~= "string" or name == "" or name == "." or name == ".." then
		return false
	end
	if string_match(name, "[/\\]") then
		return false
	end
	return true
end

local function is_active_save_name(name)
	if not is_safe_filename(name) then
		return false
	end
	if IS_WIN then
		local low <const> = string_lower(name)
		return string_sub(low, -19) == ".nethack-saved-game"
			or string_sub(low, -21) == ".nethack-saved-game.z"
	end
	if name == "slots" or string_sub(name, 1, 1) == "." then
		return false
	end
	if string_match(name, "%.tmp$") or string_match(name, "%.e$") or string_match(name, "%.nhbak$") then
		return false
	end
	return true
end

local function copy_file(src, dst)
	local rf <close>, rerr = io_open(src, "rb")
	if not rf then
		return false, rerr
	end
	local data <const> = rf:read "a"
	if not data or #data == 0 then
		return false, "empty_source"
	end
	local wf <close>, werr = io_open(dst, "wb")
	if not wf then
		return false, werr
	end
	local ok <const>, perr <const> = wf:write(data)
	if not ok then
		return false, perr
	end
	local cok <const>, cerr <const> = wf:close()
	if not cok then
		return false, cerr
	end
	return true
end

local function move_file(src, dst)
	os_remove(dst)
	if os_rename(src, dst) then
		return true
	end
	local ok <const>, err <const> = copy_file(src, dst)
	if not ok then
		return false, err
	end
	os_remove(src)
	return true
end

local function dl_quote(val)
	local s = tostring(val or "")
	s = string_gsub(s, "[\r\n]", " ")
	s = string_gsub(s, "\\", "\\\\")
	s = string_gsub(s, '"', '\\"')
	return '"' .. s .. '"'
end

local function write_meta(slot_dir, meta)
	local lines <const> = table_create(16, 0)
	lines[1] = "id : " .. dl_quote(meta.id)
	lines[2] = "name : " .. dl_quote(meta.name)
	lines[3] = "nh_player : " .. dl_quote(meta.nh_player)
	lines[4] = "role : " .. dl_quote(meta.role)
	lines[5] = "race : " .. dl_quote(meta.race)
	lines[6] = "gend : " .. tostring(math_floor(tonumber(meta.gend) or 1))
	lines[7] = "align : " .. dl_quote(meta.align)
	lines[8] = "tutorial : " .. (meta.tutorial and "true" or "false")
	lines[9] = "dlvl : " .. tostring(math_floor(tonumber(meta.dlvl) or 1))
	lines[10] = "hp : " .. tostring(math_floor(tonumber(meta.hp) or 1))
	lines[11] = "hpmax : " .. tostring(math_floor(tonumber(meta.hpmax) or 1))
	lines[12] = "turns : " .. tostring(math_floor(tonumber(meta.turns) or 0))
	lines[13] = "saved_at : " .. tostring(math_floor(tonumber(meta.saved_at) or os_time()))
	lines[14] = "save_file : " .. dl_quote(meta.save_file)
	lines[15] = "mode : " .. dl_quote(meta.mode or "roguelike")
	local body <const> = table_concat(lines, "\n") .. "\n"

	local tmp_path <const> = slot_dir .. "/meta.dl.tmp"
	local final_path <const> = slot_dir .. "/meta.dl"
	local f <close>, err = io_open(tmp_path, "wb")
	if not f then
		return false, err
	end
	local ok <const>, werr <const> = f:write(body)
	if not ok then
		os_remove(tmp_path)
		return false, werr
	end
	local cok <const>, cerr <const> = f:close()
	if not cok then
		os_remove(tmp_path)
		return false, cerr
	end
	os_remove(final_path)
	if not os_rename(tmp_path, final_path) then
		local fok <const>, ferr <const> = copy_file(tmp_path, final_path)
		os_remove(tmp_path)
		if not fok then
			return false, ferr
		end
	end
	return true
end

local function read_meta(slot_dir, fallback_id)
	local meta_path <const> = slot_dir .. "/meta.dl"
	local f <close> = io_open(meta_path, "rb")
	if not f then
		return nil
	end
	local raw <const> = f:read "a"
	if not raw or raw == "" then
		return nil
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" then
		return nil
	end
	local save_file <const> = parsed.save_file
	if not is_safe_filename(save_file) then
		return nil
	end
	local save_path <const> = slot_dir .. "/" .. save_file
	if file_mode(save_path) ~= "file" or file_size(save_path) <= 0 then
		return nil
	end
	local slot <const> = table_create(0, 17)
	slot.id = (type(parsed.id) == "string" and parsed.id ~= "") and parsed.id or fallback_id
	slot.dir = slot_dir
	slot.save_file = save_file
	slot.save_path = save_path
	slot.name = (type(parsed.name) == "string" and parsed.name ~= "") and parsed.name or "Player"
	slot.nh_player = (type(parsed.nh_player) == "string" and parsed.nh_player ~= "") and parsed.nh_player or slot.name
	slot.role = (type(parsed.role) == "string" and parsed.role ~= "") and parsed.role or "Wiz"
	slot.race = (type(parsed.race) == "string" and parsed.race ~= "") and parsed.race or "Hum"
	slot.gend = math_floor(tonumber(parsed.gend) or 1)
	slot.align = (type(parsed.align) == "string" and parsed.align ~= "") and parsed.align or "Neu"
	slot.tutorial = parsed.tutorial == true
	slot.dlvl = math_floor(tonumber(parsed.dlvl) or 1)
	slot.hp = math_floor(tonumber(parsed.hp) or 1)
	slot.hpmax = math_floor(tonumber(parsed.hpmax) or 1)
	slot.turns = math_floor(tonumber(parsed.turns) or 0)
	slot.saved_at = math_floor(tonumber(parsed.saved_at) or file_mtime(save_path))
	slot.mode = (type(parsed.mode) == "string" and parsed.mode ~= "") and parsed.mode or "roguelike"
	return slot
end

local function compare_slots(a, b)
	if a.saved_at ~= b.saved_at then
		return a.saved_at > b.saved_at
	end
	return a.id > b.id
end

function saves.flush_web()
	if IS_WASM then
		print("[NH-FLUSH]")
	end
end

function saves.ensure_dirs(play_dir)
	if not play_dir or play_dir == "" then
		return
	end
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
	ensure_dir(slots_root(play_dir))
end

function saves.sweep_active(play_dir)
	if not play_dir or play_dir == "" or not (lfs and lfs.dir) then
		return
	end
	local adir <const> = active_save_dir(play_dir)
	if file_mode(adir) ~= "directory" then
		return
	end
	local ok <const>, iter, state, init = pcall(lfs.dir, adir)
	if not ok then
		return
	end
	for name in iter, state, init do
		if is_active_save_name(name) or (not IS_WIN and string_match(name, "%.tmp$")) then
			local full <const> = adir .. "/" .. name
			if file_mode(full) == "file" then
				os_remove(full)
			end
		end
	end
end

function saves.list(play_dir)
	local out <const> = table_create(8, 0)
	if not play_dir or play_dir == "" or not (lfs and lfs.dir) then
		return out
	end
	local root <const> = slots_root(play_dir)
	if file_mode(root) ~= "directory" then
		return out
	end
	local ok <const>, iter, state, init = pcall(lfs.dir, root)
	if not ok then
		return out
	end
	local n = 0
	for name in iter, state, init do
		if name ~= "." and name ~= ".." then
			local slot_dir <const> = root .. "/" .. name
			if file_mode(slot_dir) == "directory" then
				local slot <const> = read_meta(slot_dir, name)
				if slot then
					n = n + 1
					out[n] = slot
				end
			end
		end
	end
	if n > 1 then
		table_sort(out, compare_slots)
	end
	return out
end

function saves.stage_for_resume(play_dir, slot)
	if not play_dir or not slot or not slot.save_path or not is_safe_filename(slot.save_file) then
		return false, "save_missing"
	end
	if file_mode(slot.save_path) ~= "file" or file_size(slot.save_path) <= 0 then
		return false, "save_missing"
	end
	saves.ensure_dirs(play_dir)
	saves.sweep_active(play_dir)
	local dst <const> = active_save_dir(play_dir) .. "/" .. slot.save_file
	local ok <const> = copy_file(slot.save_path, dst)
	if not ok then
		os_remove(dst)
		return false, "save_missing"
	end
	return true, nil
end

function saves.delete_slot(slot, nh_mod)
	if not slot or not slot.dir or slot.dir == "" then
		return false
	end
	local dir <const> = slot.dir
	if lfs and lfs.dir and file_mode(dir) == "directory" then
		local ok <const>, iter, state, init = pcall(lfs.dir, dir)
		if ok then
			for name in iter, state, init do
				if name ~= "." and name ~= ".." then
					local full <const> = dir .. "/" .. name
					if file_mode(full) == "file" then
						os_remove(full)
					end
				end
			end
		end
	else
		if slot.save_path then
			os_remove(slot.save_path)
		end
		os_remove(dir .. "/meta.dl")
		os_remove(dir .. "/meta.dl.tmp")
	end
	if nh_mod and nh_mod.remove_dir then
		pcall(nh_mod.remove_dir, dir)
	end
	saves.flush_web()
	return true
end

function saves.on_resumed_in_game(play_dir, slot, is_debug, nh_mod)
	if not play_dir or not slot then
		return
	end
	local staged <const> = active_save_dir(play_dir) .. "/" .. slot.save_file
	if is_debug then
		-- In wizard (-D) mode, NetHack prompts "Do you want to keep the save file?"
		-- Answering 'y' leaves the staged file intact; answering 'n' unlinks it.
		local kept <const> = (file_mode(staged) == "file")
		if kept then
			os_remove(staged)
			return
		end
		saves.delete_slot(slot, nh_mod)
		return
	end
	-- Standard Roguelike mode: consume persisted slot once the run enters live play.
	os_remove(staged)
	saves.delete_slot(slot, nh_mod)
end

local function find_newest_active_save(play_dir)
	local adir <const> = active_save_dir(play_dir)
	if not (lfs and lfs.dir) or file_mode(adir) ~= "directory" then
		return nil, nil
	end
	local ok <const>, iter, state, init = pcall(lfs.dir, adir)
	if not ok then
		return nil, nil
	end
	local best_name = nil
	local best_path = nil
	local best_mtime = -1
	for name in iter, state, init do
		if is_active_save_name(name) then
			local full <const> = adir .. "/" .. name
			if file_mode(full) == "file" and file_size(full) > 0 then
				local mt <const> = file_mtime(full)
				if mt >= best_mtime then
					best_mtime = mt
					best_name = name
					best_path = full
				end
			end
		end
	end
	return best_name, best_path
end

local function new_slot_id(root, now)
	for _ = 1, 16 do
		SLOT_SEQ = (SLOT_SEQ + 1) % 1000
		local candidate <const> = string_format("s_%d_%03d_%04d", now, SLOT_SEQ, math_random(0, 9999))
		if file_mode(root .. "/" .. candidate) == nil then
			return candidate
		end
	end
	return string_format("s_%d_%04d", now, math_random(1000, 9999))
end

function saves.capture_saved_game(play_dir, run_meta)
	if not play_dir or play_dir == "" then
		return nil, "no_play_dir"
	end
	local save_file <const>, active_path <const> = find_newest_active_save(play_dir)
	if not save_file or not active_path then
		return nil, "no_active_save"
	end
	saves.ensure_dirs(play_dir)
	local root <const> = slots_root(play_dir)
	local now <const> = os_time()
	local slot_id <const> = new_slot_id(root, now)
	local slot_dir <const> = root .. "/" .. slot_id
	ensure_dir(slot_dir)

	local dst_save <const> = slot_dir .. "/" .. save_file
	local mv_ok <const>, mv_err <const> = move_file(active_path, dst_save)
	if not mv_ok then
		return nil, mv_err
	end

	local meta <const> = table_create(0, 15)
	meta.id = slot_id
	meta.name = (run_meta and run_meta.name) or "Player"
	meta.nh_player = (run_meta and run_meta.nh_player) or meta.name
	meta.role = (run_meta and run_meta.role) or "Wiz"
	meta.race = (run_meta and run_meta.race) or "Hum"
	meta.gend = (run_meta and run_meta.gend) or 1
	meta.align = (run_meta and run_meta.align) or "Neu"
	meta.tutorial = (run_meta and run_meta.tutorial) == true
	meta.dlvl = (run_meta and run_meta.dlvl) or 1
	meta.hp = (run_meta and run_meta.hp) or 1
	meta.hpmax = (run_meta and run_meta.hpmax) or 1
	meta.turns = (run_meta and run_meta.turns) or 0
	meta.saved_at = now
	meta.save_file = save_file
	meta.mode = (run_meta and run_meta.mode) or "roguelike"

	local wok <const>, werr <const> = write_meta(slot_dir, meta)
	if not wok then
		os_remove(dst_save)
		return nil, werr
	end

	saves.sweep_active(play_dir)
	saves.flush_web()
	return slot_id, nil
end

return saves
