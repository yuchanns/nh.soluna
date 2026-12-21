-- Per-slot save manager for nh.soluna (Native macOS/Linux/Windows + Web IDBFS).
-- Persisted saves live under <play_dir>/save/slots/<slot_id>/ (meta.dl + <save_file>).
local io_open <const> = io.open
local math_floor <const> = math.floor
local math_random <const> = math.random
local os_remove <const> = os.remove
local os_rename <const> = os.rename
local os_time <const> = os.time
local pcall <const> = pcall
local require <const> = require
local string_format <const> = string.format
local string_gsub <const> = string.gsub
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
local SLOT_SEQ = 0
local STAT_BUF <const> = table_create(0, 14)

local function active_save_dir(play_dir)
	return IS_WIN and play_dir or (play_dir .. "/save")
end

local function slots_root(play_dir)
	return play_dir .. "/save/slots"
end

local function file_mode(path)
	return lfs.attributes(path, "mode")
end

local function ensure_dir(dir)
	if file_mode(dir) == "directory" then
		return true
	end
	lfs.mkdir(dir)
	return file_mode(dir) == "directory"
end

local function is_safe_filename(name)
	return type(name) == "string" and name ~= "" and name ~= "." and name ~= ".."
		and not string_match(name, "[/\\]")
end

local function copy_file(src, dst)
	local rf <close> = io_open(src, "rb")
	if not rf then
		return false
	end
	local data <const> = rf:read "a"
	if not data or #data == 0 then
		return false
	end
	local wf <close> = io_open(dst, "wb")
	if not wf then
		return false
	end
	if not wf:write(data) or not wf:close() then
		os_remove(dst)
		return false
	end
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
	local lines <const> = table_create(14, 0)
	lines[1] = "id : " .. dl_quote(meta.id)
	lines[2] = "name : " .. dl_quote(meta.name)
	lines[3] = "nh_player : " .. dl_quote(meta.nh_player)
	lines[4] = "role : " .. dl_quote(meta.role)
	lines[5] = "race : " .. dl_quote(meta.race)
	lines[6] = "gend : " .. tostring(meta.gend)
	lines[7] = "align : " .. dl_quote(meta.align)
	lines[8] = "tutorial : " .. (meta.tutorial and "true" or "false")
	lines[9] = "dlvl : " .. tostring(meta.dlvl)
	lines[10] = "hp : " .. tostring(meta.hp)
	lines[11] = "hpmax : " .. tostring(meta.hpmax)
	lines[12] = "turns : " .. tostring(meta.turns)
	lines[13] = "saved_at : " .. tostring(meta.saved_at)
	lines[14] = "save_file : " .. dl_quote(meta.save_file)
	local body <const> = table_concat(lines, "\n") .. "\n"
	local final_path <const> = slot_dir .. "/meta.dl"
	local tmp_path <const> = final_path .. ".tmp"
	local f <close> = io_open(tmp_path, "wb")
	if not f then
		return false
	end
	if not f:write(body) or not f:close() then
		os_remove(tmp_path)
		return false
	end
	if not os_rename(tmp_path, final_path) then
		os_remove(final_path)
		if not os_rename(tmp_path, final_path) then
			os_remove(tmp_path)
			return false
		end
	end
	return true
end

local function parse_int(val, fallback)
	local n <const> = tonumber(val)
	return n and math_floor(n) or fallback
end

local function parse_str(val, fallback)
	return (type(val) == "string" and val ~= "") and val or fallback
end

local function read_meta(slot_dir, fallback_id)
	local f <close> = io_open(slot_dir .. "/meta.dl", "rb")
	if not f then
		return nil
	end
	local raw <const> = f:read "a"
	if not raw or raw == "" then
		return nil
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" or not is_safe_filename(parsed.save_file) then
		return nil
	end
	local save_path <const> = slot_dir .. "/" .. parsed.save_file
	local st <const> = lfs.attributes(save_path, STAT_BUF)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	local name <const> = parse_str(parsed.name, "Player")
	return {
		id = parse_str(parsed.id, fallback_id),
		name = name,
		nh_player = parse_str(parsed.nh_player, name),
		role = parse_str(parsed.role, "Wiz"),
		race = parse_str(parsed.race, "Hum"),
		gend = parse_int(parsed.gend, 1),
		align = parse_str(parsed.align, "Neu"),
		tutorial = parsed.tutorial == true,
		dlvl = parse_int(parsed.dlvl, 1),
		hp = parse_int(parsed.hp, 1),
		hpmax = parse_int(parsed.hpmax, 1),
		turns = parse_int(parsed.turns, 0),
		saved_at = parse_int(parsed.saved_at, math_floor(st.modification or 0)),
		save_file = parsed.save_file,
		dir = slot_dir,
		save_path = save_path,
	}
end

local function compare_slots(a, b)
	if a.saved_at ~= b.saved_at then
		return a.saved_at > b.saved_at
	end
	return a.id > b.id
end

local function alloc_slot_id(root, now)
	for _ = 1, 8 do
		SLOT_SEQ = (SLOT_SEQ + 1) % 1000
		local candidate <const> = string_format("s_%d_%03d_%04d", now, SLOT_SEQ, math_random(0, 9999))
		if file_mode(root .. "/" .. candidate) == nil then
			return candidate
		end
	end
	SLOT_SEQ = (SLOT_SEQ + 1) % 1000
	return string_format("s_%d_%03d_%04d", now, SLOT_SEQ, math_random(0, 9999))
end

function saves.list(play_dir)
	local out <const> = table_create(8, 0)
	if not play_dir or play_dir == "" then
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

function saves.capture(play_dir, run_meta, save_file, nh_mod)
	if not play_dir or not run_meta or not is_safe_filename(save_file) then
		return false
	end
	local src <const> = active_save_dir(play_dir) .. "/" .. save_file
	if file_mode(src) ~= "file" then
		return false
	end
	local root <const> = slots_root(play_dir)
	if not ensure_dir(play_dir) or not ensure_dir(play_dir .. "/save") or not ensure_dir(root) then
		return false
	end
	local now <const> = os_time()
	local id <const> = alloc_slot_id(root, now)
	local slot_dir <const> = root .. "/" .. id
	if not ensure_dir(slot_dir) then
		return false
	end
	local dst <const> = slot_dir .. "/" .. save_file
	if not copy_file(src, dst) then
		if nh_mod and nh_mod.remove_dir then
			pcall(nh_mod.remove_dir, slot_dir)
		end
		return false
	end
	local meta <const> = {
		id = id,
		name = run_meta.name,
		nh_player = run_meta.nh_player,
		role = run_meta.role,
		race = run_meta.race,
		gend = run_meta.gend,
		align = run_meta.align,
		tutorial = run_meta.tutorial,
		dlvl = run_meta.dlvl,
		hp = run_meta.hp,
		hpmax = run_meta.hpmax,
		turns = run_meta.turns,
		saved_at = now,
		save_file = save_file,
	}
	if not write_meta(slot_dir, meta) then
		os_remove(dst)
		if nh_mod and nh_mod.remove_dir then
			pcall(nh_mod.remove_dir, slot_dir)
		end
		return false
	end
	os_remove(src)
	return true
end

function saves.stage(play_dir, slot)
	if not play_dir or not slot or not slot.save_path or not is_safe_filename(slot.save_file) then
		return nil
	end
	if file_mode(slot.save_path) ~= "file" then
		return nil
	end
	if not ensure_dir(play_dir) or not ensure_dir(active_save_dir(play_dir)) then
		return nil
	end
	local dst <const> = active_save_dir(play_dir) .. "/" .. slot.save_file
	if not copy_file(slot.save_path, dst) then
		return nil
	end
	return dst
end

function saves.remove_staged(staged_path)
	if staged_path and file_mode(staged_path) == "file" then
		os_remove(staged_path)
	end
end

function saves.delete(slot, nh_mod)
	if not slot or not slot.dir or not is_safe_filename(slot.save_file) then
		return false
	end
	os_remove(slot.dir .. "/" .. slot.save_file)
	os_remove(slot.dir .. "/meta.dl")
	os_remove(slot.dir .. "/meta.dl.tmp")
	if nh_mod and nh_mod.remove_dir then
		pcall(nh_mod.remove_dir, slot.dir)
	end
	return true
end

-- Remove a staged active save (matching either raw or .Z form if NetHack recompressed it).
local function remove_active_copy(staged_path)
	if not staged_path then
		return false
	end
	local removed = false
	if file_mode(staged_path) == "file" then
		os_remove(staged_path)
		removed = true
	end
	local alt
	if string_sub(staged_path, -2) == ".Z" then
		alt = string_sub(staged_path, 1, -3)
	else
		alt = staged_path .. ".Z"
	end
	if file_mode(alt) == "file" then
		os_remove(alt)
		removed = true
	end
	return removed
end

function saves.on_resumed(slot, staged_path, is_debug, nh_mod)
	if not slot then
		return
	end
	if is_debug then
		-- In wizard (-D) mode, NetHack asks "Do you want to keep the save file?"
		-- Answering 'y' leaves the active copy intact; answering 'n' deletes it.
		if remove_active_copy(staged_path) then
			return
		end
		saves.delete(slot, nh_mod)
		return
	end
	-- Standard Roguelike mode: consume the persisted slot once live play begins.
	remove_active_copy(staged_path)
	saves.delete(slot, nh_mod)
end

return saves
