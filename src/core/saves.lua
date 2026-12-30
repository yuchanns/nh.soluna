-- Per-slot save manager for nh.soluna (Native macOS/Linux/Windows + Web IDBFS).
-- Persisted saves live under <save_dir>/slots/<slot_id>/ (meta.dl + <save_file>).
local io_open <const> = io.open
local os_remove <const> = os.remove
local os_rename <const> = os.rename
local os_time <const> = os.time
local pcall <const> = pcall
local require <const> = require
local string_format <const> = string.format
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create
local table_sort <const> = table.sort
local tostring <const> = tostring
local type <const> = type

local soluna <const> = require "soluna"
local file <const> = require "soluna.file"
local lfs <const> = require "soluna.lfs"
local datalist <const> = require "soluna.datalist"

global <const> none

local saves <const> = {}

local dl_quote <const> = datalist.quote
local IS_WIN <const> = (soluna.platform == "windows")
local SLOT_SEQ = 0
local STAT_BUF <const> = table_create(0, 14)

local function active_save_dir(play_dir)
	return IS_WIN and play_dir or (play_dir .. "/save")
end

local function slots_root(save_dir)
	return save_dir .. "/slots"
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
	local data <const> = file.local_load(src)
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

local function move_file(src, dst)
	if os_rename(src, dst) then
		return true
	end
	if not copy_file(src, dst) then
		return false
	end
	os_remove(src)
	return true
end

local function write_meta(slot_dir, id, run_meta, now, save_file)
	local lines <const> = table_create(13, 0)
	lines[1] = "id : " .. dl_quote(id)
	lines[2] = "name : " .. dl_quote(run_meta.name)
	lines[3] = "nh_player : " .. dl_quote(run_meta.nh_player)
	lines[4] = "role : " .. dl_quote(run_meta.role)
	lines[5] = "race : " .. dl_quote(run_meta.race)
	lines[6] = "gend : " .. tostring(run_meta.gend)
	lines[7] = "align : " .. dl_quote(run_meta.align)
	lines[8] = "dlvl : " .. tostring(run_meta.dlvl)
	lines[9] = "hp : " .. tostring(run_meta.hp)
	lines[10] = "hpmax : " .. tostring(run_meta.hpmax)
	lines[11] = "turns : " .. tostring(run_meta.turns)
	lines[12] = "saved_at : " .. tostring(now)
	lines[13] = "save_file : " .. dl_quote(save_file)
	local path <const> = slot_dir .. "/meta.dl"
	local f <close> = io_open(path, "wb")
	if not f then
		return false
	end
	if not f:write(table_concat(lines, "\n"), "\n") or not f:close() then
		os_remove(path)
		return false
	end
	return true
end

local function read_meta(slot_dir)
	local raw <const> = file.local_load(slot_dir .. "/meta.dl")
	if not raw or raw == "" then
		return nil
	end
	local ok <const>, slot <const> = pcall(datalist.parse, raw)
	if not ok or type(slot) ~= "table" or not is_safe_filename(slot.save_file) then
		return nil
	end
	local save_path <const> = slot_dir .. "/" .. slot.save_file
	local st <const> = lfs.attributes(save_path, STAT_BUF)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	slot.dir = slot_dir
	slot.save_path = save_path
	return slot
end

local function compare_slots(a, b)
	if a.saved_at ~= b.saved_at then
		return a.saved_at > b.saved_at
	end
	return a.id > b.id
end

local function alloc_slot_id(root, now)
	repeat
		SLOT_SEQ = SLOT_SEQ + 1
		local candidate <const> = string_format("s_%d_%04d", now, SLOT_SEQ)
		if file_mode(root .. "/" .. candidate) == nil then
			return candidate
		end
	until false
end

function saves.list(save_dir)
	local out <const> = table_create(8, 0)
	if not save_dir or save_dir == "" then
		return out
	end
	local root <const> = slots_root(save_dir)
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
				local slot <const> = read_meta(slot_dir)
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

local function write_history_meta(slot_dir, hist)
	if not hist or #hist == 0 then
		return true
	end
	local n <const> = #hist
	local lines <const> = table_create(n, 0)
	local out_n = 0
	for i = 1, n do
		local e <const> = hist[i]
		if e and type(e.text) == "string" and e.text ~= "" then
			out_n = out_n + 1
			local cn <const> = (type(e.custom_names) == "string" and e.custom_names ~= "") and (", n : " .. dl_quote(e.custom_names)) or ""
			lines[out_n] = "{ t : " .. tostring(e.turn or -1)
				.. ", f : " .. tostring(e.flags or 0)
				.. cn
				.. ", m : " .. dl_quote(e.text) .. " }"
		end
	end
	if out_n == 0 then
		return true
	end
	local path <const> = slot_dir .. "/history.dl"
	local f <close> = io_open(path, "wb")
	if not f then
		return false
	end
	if not f:write(table_concat(lines, "\n"), "\n") or not f:close() then
		os_remove(path)
		return false
	end
	return true
end

function saves.load_history(slot)
	if not slot or not slot.dir then
		return nil
	end
	local raw <const> = file.local_load(slot.dir .. "/history.dl")
	if not raw or raw == "" then
		return nil
	end
	local ok <const>, list <const> = pcall(datalist.parse, raw)
	if not ok or type(list) ~= "table" or #list == 0 then
		return nil
	end
	return list
end

function saves.capture(play_dir, save_dir, run_meta, save_file, nh_mod, hist_entries)
	if not play_dir or not save_dir or not run_meta or not is_safe_filename(save_file) then
		return nil
	end
	local src <const> = active_save_dir(play_dir) .. "/" .. save_file
	if file_mode(src) ~= "file" then
		return nil
	end
	local root <const> = slots_root(save_dir)
	if not ensure_dir(root) then
		return nil
	end
	local now <const> = os_time()
	local id <const> = alloc_slot_id(root, now)
	local slot_dir <const> = root .. "/" .. id
	if not ensure_dir(slot_dir) then
		return nil
	end
	local dst <const> = slot_dir .. "/" .. save_file
	if not move_file(src, dst) then
		if nh_mod and nh_mod.remove_dir then
			pcall(nh_mod.remove_dir, slot_dir)
		end
		return nil
	end
	if not write_meta(slot_dir, id, run_meta, now, save_file) then
		move_file(dst, src)
		if nh_mod and nh_mod.remove_dir then
			pcall(nh_mod.remove_dir, slot_dir)
		end
		return nil
	end
	local hist_ok <const> = write_history_meta(slot_dir, hist_entries)
	return {
		id = id,
		name = run_meta.name,
		nh_player = run_meta.nh_player,
		role = run_meta.role,
		race = run_meta.race,
		gend = run_meta.gend,
		align = run_meta.align,
		dlvl = run_meta.dlvl,
		hp = run_meta.hp,
		hpmax = run_meta.hpmax,
		turns = run_meta.turns,
		saved_at = now,
		save_file = save_file,
		dir = slot_dir,
		save_path = dst,
		history_meta_failed = (not hist_ok) or nil,
	}
end

function saves.stage(play_dir, slot)
	if not play_dir or not slot or not slot.save_path or not is_safe_filename(slot.save_file) then
		return nil
	end
	if file_mode(slot.save_path) ~= "file" then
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
	if not slot or not slot.dir or not slot.save_path then
		return false
	end
	os_remove(slot.save_path)
	os_remove(slot.dir .. "/meta.dl")
	os_remove(slot.dir .. "/history.dl")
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
		return false
	end
	if is_debug then
		-- In wizard (-D) mode, NetHack asks "Do you want to keep the save file?"
		-- Answering 'y' leaves the active copy intact; answering 'n' deletes it.
		if remove_active_copy(staged_path) then
			return false
		end
		return saves.delete(slot, nh_mod)
	end
	-- Standard Roguelike mode: consume the persisted slot once live play begins.
	remove_active_copy(staged_path)
	return saves.delete(slot, nh_mod)
end

return saves
