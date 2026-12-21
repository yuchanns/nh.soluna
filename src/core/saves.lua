-- Per-slot save manager for nh.soluna (Native macOS/Linux/Windows + Web IDBFS).
-- Persisted saves live under <play_dir>/save/slots/<slot_id>/ (meta.dl + <save_file>).
-- Operates strictly on exact NetHack save filenames — never scans or deletes unrelated files.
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
local string_match <const> = string.match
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
local STAT_BUF <const> = table_create(0, 14)

local function active_save_dir(play_dir)
	if IS_WIN then
		return play_dir
	end
	return play_dir .. "/save"
end

local function slots_root(play_dir)
	return play_dir .. "/save/slots"
end

local function pending_path(play_dir)
	return play_dir .. "/save/.pending_capture.dl"
end

local function stat_file(path)
	return lfs.attributes(path, STAT_BUF)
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
	if type(name) ~= "string" or name == "" or name == "." or name == ".." then
		return false
	end
	return not string_match(name, "[/\\]")
end

local function copy_file_verified(src, dst, expected_size)
	local rf <close>, rerr = io_open(src, "rb")
	if not rf then
		return false, rerr
	end
	local data <const> = rf:read "a"
	if not data or #data == 0 or (expected_size and #data ~= expected_size) then
		return false, "size_mismatch"
	end
	local wf <close>, werr = io_open(dst, "wb")
	if not wf then
		return false, werr
	end
	local ok <const>, perr <const> = wf:write(data)
	if not ok then
		os_remove(dst)
		return false, perr
	end
	local cok <const>, cerr <const> = wf:close()
	if not cok then
		os_remove(dst)
		return false, cerr
	end
	local st <const> = stat_file(dst)
	if not st or st.mode ~= "file" or st.size ~= #data then
		os_remove(dst)
		return false, "verify_failed"
	end
	return true, nil
end

local function dl_quote(val)
	local s = tostring(val or "")
	s = string_gsub(s, "[\r\n]", " ")
	s = string_gsub(s, "\\", "\\\\")
	s = string_gsub(s, '"', '\\"')
	return '"' .. s .. '"'
end

local function write_datalist_atomic(final_path, lines)
	local body <const> = table_concat(lines, "\n") .. "\n"
	local tmp_path <const> = final_path .. ".tmp"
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
	if not os_rename(tmp_path, final_path) then
		os_remove(final_path)
		if not os_rename(tmp_path, final_path) then
			local fok <const>, ferr <const> = copy_file_verified(tmp_path, final_path, #body)
			os_remove(tmp_path)
			if not fok then
				return false, ferr
			end
		end
	end
	return true, nil
end

local function format_meta_lines(meta, include_id)
	local lines <const> = table_create(16, 0)
	local n = 0
	if include_id then
		n = n + 1; lines[n] = "id : " .. dl_quote(meta.id)
	end
	n = n + 1; lines[n] = "name : " .. dl_quote(meta.name)
	n = n + 1; lines[n] = "nh_player : " .. dl_quote(meta.nh_player)
	n = n + 1; lines[n] = "role : " .. dl_quote(meta.role)
	n = n + 1; lines[n] = "race : " .. dl_quote(meta.race)
	n = n + 1; lines[n] = "gend : " .. tostring(meta.gend)
	n = n + 1; lines[n] = "align : " .. dl_quote(meta.align)
	n = n + 1; lines[n] = "tutorial : " .. (meta.tutorial and "true" or "false")
	n = n + 1; lines[n] = "dlvl : " .. tostring(meta.dlvl)
	n = n + 1; lines[n] = "hp : " .. tostring(meta.hp)
	n = n + 1; lines[n] = "hpmax : " .. tostring(meta.hpmax)
	n = n + 1; lines[n] = "turns : " .. tostring(meta.turns)
	n = n + 1; lines[n] = "saved_at : " .. tostring(meta.saved_at)
	n = n + 1; lines[n] = "save_file : " .. dl_quote(meta.save_file)
	n = n + 1; lines[n] = "save_size : " .. tostring(meta.save_size)
	return lines
end

local function parse_datalist_file(path)
	local f <close> = io_open(path, "rb")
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
	return parsed
end

local function parse_int(val, fallback)
	local n <const> = tonumber(val)
	return n and math_floor(n) or fallback
end

local function parse_str(val, fallback)
	return (type(val) == "string" and val ~= "") and val or fallback
end

-- External boundary parser: validates and normalizes meta.dl once on load.
local function read_meta(slot_dir, fallback_id)
	local parsed <const> = parse_datalist_file(slot_dir .. "/meta.dl")
	if not parsed then
		return nil
	end
	local save_file <const> = parsed.save_file
	if not is_safe_filename(save_file) then
		return nil
	end
	local save_path <const> = slot_dir .. "/" .. save_file
	local st <const> = stat_file(save_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	local recorded_size <const> = parse_int(parsed.save_size, 0)
	local slot <const> = table_create(0, 18)
	slot.id = parse_str(parsed.id, fallback_id)
	slot.dir = slot_dir
	slot.save_file = save_file
	slot.save_path = save_path
	slot.save_size = recorded_size
	slot.corrupt = (recorded_size <= 0 or st.size ~= recorded_size)
	slot.name = parse_str(parsed.name, "Player")
	slot.nh_player = parse_str(parsed.nh_player, slot.name)
	slot.role = parse_str(parsed.role, "Wiz")
	slot.race = parse_str(parsed.race, "Hum")
	slot.gend = parse_int(parsed.gend, 1)
	slot.align = parse_str(parsed.align, "Neu")
	slot.tutorial = parsed.tutorial == true
	slot.dlvl = parse_int(parsed.dlvl, 1)
	slot.hp = parse_int(parsed.hp, 1)
	slot.hpmax = parse_int(parsed.hpmax, 1)
	slot.turns = parse_int(parsed.turns, 0)
	slot.saved_at = parse_int(parsed.saved_at, math_floor(st.modification or 0))
	return slot
end

local function compare_slots(a, b)
	if a.saved_at ~= b.saved_at then
		return a.saved_at > b.saved_at
	end
	return a.id > b.id
end

local function remove_dir_contents(dir, nh_mod)
	if file_mode(dir) == "directory" then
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
	end
	if nh_mod and nh_mod.remove_dir then
		pcall(nh_mod.remove_dir, dir)
	end
end

local function create_unique_slot_dir(root, now)
	for _ = 1, 64 do
		SLOT_SEQ = (SLOT_SEQ + 1) % 1000
		local candidate <const> = string_format("s_%d_%03d_%04d", now, SLOT_SEQ, math_random(0, 9999))
		local dir <const> = root .. "/" .. candidate
		if file_mode(dir) == nil then
			-- Soluna's POSIX lfs.mkdir returns (nil, "... already exist") when mkdir() returns 0
			-- and (nil, err, errno) on real OS failures; verify creation explicitly.
			local ok <const>, _, errno <const> = lfs.mkdir(dir)
			if (ok or errno == nil) and file_mode(dir) == "directory" then
				return candidate, dir
			end
			if errno ~= nil and file_mode(dir) == nil then
				return nil, nil
			end
		end
	end
	return nil, nil
end

function saves.flush_web()
	if IS_WASM then
		print("[NH-FLUSH]")
	end
end

function saves.ensure_dirs(play_dir)
	if not play_dir or play_dir == "" then
		return false
	end
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
	return ensure_dir(slots_root(play_dir))
end

function saves.active_path(play_dir, save_file)
	if not play_dir or play_dir == "" or not is_safe_filename(save_file) then
		return nil
	end
	return active_save_dir(play_dir) .. "/" .. save_file
end

function saves.remove_staged(play_dir, save_file)
	local p <const> = saves.active_path(play_dir, save_file)
	if p and file_mode(p) == "file" then
		os_remove(p)
		saves.flush_web()
	end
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

function saves.stage_for_resume(play_dir, slot, is_debug)
	if not play_dir or not slot or not slot.save_path or not is_safe_filename(slot.save_file) then
		return nil, "save_missing"
	end
	local st <const> = stat_file(slot.save_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil, "save_missing"
	end
	if slot.corrupt or slot.save_size <= 0 or st.size ~= slot.save_size then
		return nil, "save_corrupt"
	end
	if not is_debug then
		-- Verify the slot directory is writable before launching so a read-only
		-- Roguelike slot cannot be resumed repeatedly without being consumed.
		local probe <const> = slot.dir .. "/.rw_check"
		local pf <close> = io_open(probe, "wb")
		if not pf then
			return nil, "save_delete_failed"
		end
		pf:close()
		if not os_remove(probe) then
			return nil, "save_delete_failed"
		end
	end
	if not ensure_dir(play_dir) or not ensure_dir(active_save_dir(play_dir)) then
		return nil, "save_missing"
	end
	local dst <const> = active_save_dir(play_dir) .. "/" .. slot.save_file
	local ok <const> = copy_file_verified(slot.save_path, dst, slot.save_size)
	if not ok then
		os_remove(dst)
		return nil, "save_corrupt"
	end
	return dst, nil
end

function saves.delete_slot(slot, nh_mod)
	if not slot or not slot.dir or slot.dir == "" then
		return false, "save_delete_failed"
	end
	remove_dir_contents(slot.dir, nh_mod)
	-- Verify the save payload and metadata were actually removed before claiming success.
	if (slot.save_path and file_mode(slot.save_path) ~= nil)
		or file_mode(slot.dir .. "/meta.dl") ~= nil then
		return false, "save_delete_failed"
	end
	saves.flush_web()
	return true, nil
end

function saves.on_resumed_in_game(play_dir, slot, staged_path, is_debug, nh_mod)
	if not play_dir or not slot then
		return true, nil
	end
	if is_debug then
		-- In wizard (-D) mode, NetHack prompts "Do you want to keep the save file?"
		-- Answering 'y' leaves the staged copy intact; answering 'n' unlinks it.
		if staged_path and file_mode(staged_path) == "file" then
			os_remove(staged_path)
			saves.flush_web()
			return true, nil
		end
		return saves.delete_slot(slot, nh_mod)
	end
	-- Standard Roguelike mode: consume persisted slot once NetHack enters live play.
	if staged_path then
		os_remove(staged_path)
	end
	return saves.delete_slot(slot, nh_mod)
end

function saves.capture_saved_game(play_dir, run_meta, save_file, nh_mod)
	local active_path <const> = saves.active_path(play_dir, save_file)
	if not active_path then
		return nil, "save_capture_failed"
	end
	local st <const> = stat_file(active_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil, "save_capture_failed"
	end
	local expected_size <const> = math_floor(st.size)

	if not saves.ensure_dirs(play_dir) then
		return nil, "save_capture_failed"
	end
	local root <const> = slots_root(play_dir)
	local now <const> = run_meta.saved_at or os_time()
	local slot_id <const>, slot_dir <const> = create_unique_slot_dir(root, now)
	if not slot_id then
		return nil, "save_capture_failed"
	end

	-- Atomic commit: copy payload + verify size + write meta.dl BEFORE removing active_path.
	local dst_save <const> = slot_dir .. "/" .. save_file
	local cok <const> = copy_file_verified(active_path, dst_save, expected_size)
	if not cok then
		remove_dir_contents(slot_dir, nh_mod)
		return nil, "save_capture_failed"
	end

	local meta <const> = table_create(0, 15)
	meta.id = slot_id
	meta.name = run_meta.name
	meta.nh_player = run_meta.nh_player
	meta.role = run_meta.role
	meta.race = run_meta.race
	meta.gend = run_meta.gend
	meta.align = run_meta.align
	meta.tutorial = run_meta.tutorial
	meta.dlvl = run_meta.dlvl
	meta.hp = run_meta.hp
	meta.hpmax = run_meta.hpmax
	meta.turns = run_meta.turns
	meta.saved_at = now
	meta.save_file = save_file
	meta.save_size = expected_size

	local wok <const> = write_datalist_atomic(slot_dir .. "/meta.dl", format_meta_lines(meta, true))
	if not wok then
		remove_dir_contents(slot_dir, nh_mod)
		return nil, "save_capture_failed"
	end

	os_remove(active_path)
	os_remove(pending_path(play_dir))
	saves.flush_web()
	return slot_id, nil
end

function saves.record_pending_capture(play_dir, run_meta, save_file)
	local active_path <const> = saves.active_path(play_dir, save_file)
	if not active_path then
		return nil
	end
	local st <const> = stat_file(active_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	local pending <const> = table_create(0, 14)
	pending.name = run_meta.name
	pending.nh_player = run_meta.nh_player
	pending.role = run_meta.role
	pending.race = run_meta.race
	pending.gend = run_meta.gend
	pending.align = run_meta.align
	pending.tutorial = run_meta.tutorial
	pending.dlvl = run_meta.dlvl
	pending.hp = run_meta.hp
	pending.hpmax = run_meta.hpmax
	pending.turns = run_meta.turns
	pending.saved_at = os_time()
	pending.save_file = save_file
	pending.save_size = math_floor(st.size)
	-- Persist breadcrumb under save/ when writable so app restart preserves recovery metadata.
	write_datalist_atomic(pending_path(play_dir), format_meta_lines(pending, false))
	saves.flush_web()
	return pending
end

local function load_pending_file(play_dir)
	if not play_dir or play_dir == "" then
		return nil
	end
	local parsed <const> = parse_datalist_file(pending_path(play_dir))
	if not parsed or not is_safe_filename(parsed.save_file) then
		return nil
	end
	local p <const> = table_create(0, 14)
	p.name = parse_str(parsed.name, "Player")
	p.nh_player = parse_str(parsed.nh_player, p.name)
	p.role = parse_str(parsed.role, "Wiz")
	p.race = parse_str(parsed.race, "Hum")
	p.gend = parse_int(parsed.gend, 1)
	p.align = parse_str(parsed.align, "Neu")
	p.tutorial = parsed.tutorial == true
	p.dlvl = parse_int(parsed.dlvl, 1)
	p.hp = parse_int(parsed.hp, 1)
	p.hpmax = parse_int(parsed.hpmax, 1)
	p.turns = parse_int(parsed.turns, 0)
	p.saved_at = parse_int(parsed.saved_at, os_time())
	p.save_file = parsed.save_file
	p.save_size = parse_int(parsed.save_size, 0)
	return p
end

-- Retries any pending uncaptured save (in-memory or persisted breadcrumb from prior run).
-- Returns (ok, remaining_pending_or_nil). Never deletes the active original file on failure.
function saves.retry_pending(play_dir, pending_mem, nh_mod)
	local p <const> = pending_mem or load_pending_file(play_dir)
	if not p then
		return true, nil
	end
	local active_path <const> = saves.active_path(play_dir, p.save_file)
	local st <const> = active_path and stat_file(active_path) or nil
	if not st or st.mode ~= "file" or st.size <= 0 then
		os_remove(pending_path(play_dir))
		return true, nil
	end
	local slot_id <const> = saves.capture_saved_game(play_dir, p, p.save_file, nh_mod)
	if slot_id then
		return true, nil
	end
	return false, p
end

return saves
