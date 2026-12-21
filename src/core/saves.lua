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
local ENOENT <const> = 2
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

local function format_meta_lines(meta)
	local lines <const> = table_create(15, 0)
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
	lines[15] = "save_size : " .. tostring(meta.save_size)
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

-- Shared external boundary parser for both slot meta.dl and .pending_capture.dl.
local function populate_meta_fields(out, parsed, fallback_id, fallback_time)
	out.id = parse_str(parsed.id, fallback_id)
	out.name = parse_str(parsed.name, "Player")
	out.nh_player = parse_str(parsed.nh_player, out.name)
	out.role = parse_str(parsed.role, "Wiz")
	out.race = parse_str(parsed.race, "Hum")
	out.gend = parse_int(parsed.gend, 1)
	out.align = parse_str(parsed.align, "Neu")
	out.tutorial = parsed.tutorial == true
	out.dlvl = parse_int(parsed.dlvl, 1)
	out.hp = parse_int(parsed.hp, 1)
	out.hpmax = parse_int(parsed.hpmax, 1)
	out.turns = parse_int(parsed.turns, 0)
	out.saved_at = parse_int(parsed.saved_at, fallback_time)
	out.save_file = parsed.save_file
	out.save_size = parse_int(parsed.save_size, 0)
end

local function read_meta(slot_dir, fallback_id)
	local parsed <const> = parse_datalist_file(slot_dir .. "/meta.dl")
	if not parsed or not is_safe_filename(parsed.save_file) then
		return nil
	end
	local save_path <const> = slot_dir .. "/" .. parsed.save_file
	local st <const> = stat_file(save_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	local slot <const> = table_create(0, 18)
	populate_meta_fields(slot, parsed, fallback_id, math_floor(st.modification or 0))
	slot.dir = slot_dir
	slot.save_path = save_path
	slot.corrupt = (slot.save_size <= 0 or st.size ~= slot.save_size)
	return slot
end

local function compare_slots(a, b)
	if a.saved_at ~= b.saved_at then
		return a.saved_at > b.saved_at
	end
	return a.id > b.id
end

-- Exact-path deletion: removes strictly the save payload, meta.dl, and .tmp owned by this slot.
-- Never enumerates directories (works on 0300 non-listable dirs and preserves unrelated files).
local function delete_slot_files(dir, save_file, nh_mod)
	if is_safe_filename(save_file) then
		os_remove(dir .. "/" .. save_file)
	end
	os_remove(dir .. "/meta.dl")
	os_remove(dir .. "/meta.dl.tmp")
	if nh_mod and nh_mod.remove_dir then
		-- rmdir removes the directory only when empty; unrelated files remain intact.
		pcall(nh_mod.remove_dir, dir)
	end
end

local function slot_is_committed(slot_dir, save_file, save_size)
	if save_size <= 0 or file_mode(slot_dir .. "/meta.dl") ~= "file" then
		return false
	end
	local st <const> = stat_file(slot_dir .. "/" .. save_file)
	return st ~= nil and st.mode == "file" and st.size == save_size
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

local function create_slot_dir(dir)
	-- Soluna's POSIX lfs.mkdir returns (nil, "... already exist") when mkdir()==0 and
	-- (nil, err, errno) on real errors; verify the directory exists after creating.
	if file_mode(dir) == "directory" then
		return true
	end
	local ok <const>, _, errno <const> = lfs.mkdir(dir)
	return (ok or errno == nil) and file_mode(dir) == "directory"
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
		-- Verify the slot directory allows create/unlink before launching so a read-only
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
	if not slot or not slot.dir or slot.dir == "" or not is_safe_filename(slot.save_file) then
		return false, "save_delete_failed"
	end
	delete_slot_files(slot.dir, slot.save_file, nh_mod)
	-- Verify both owned files were actually unlinked (works even on 0300 non-listable dirs).
	if file_mode(slot.dir .. "/" .. slot.save_file) ~= nil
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

-- Builds a single immutable capture snapshot (stable target slot ID + exact initial byte size)
-- shared between initial commit and any subsequent retry or crash-recovery breadcrumb.
function saves.prepare_capture(play_dir, run_meta, save_file)
	local active_path <const> = saves.active_path(play_dir, save_file)
	if not active_path then
		return nil
	end
	local st <const> = stat_file(active_path)
	if not st or st.mode ~= "file" or st.size <= 0 then
		return nil
	end
	local now <const> = os_time()
	local snap <const> = table_create(0, 15)
	snap.id = alloc_slot_id(slots_root(play_dir), now)
	snap.name = run_meta.name
	snap.nh_player = run_meta.nh_player
	snap.role = run_meta.role
	snap.race = run_meta.race
	snap.gend = run_meta.gend
	snap.align = run_meta.align
	snap.tutorial = run_meta.tutorial
	snap.dlvl = run_meta.dlvl
	snap.hp = run_meta.hp
	snap.hpmax = run_meta.hpmax
	snap.turns = run_meta.turns
	snap.saved_at = now
	snap.save_file = save_file
	snap.save_size = math_floor(st.size)
	return snap
end

-- Idempotently commits a capture snapshot into its stable target slot ID and verifies cleanup.
-- Never duplicates slots across retries, never overwrites snap.save_size with truncated sizes,
-- and never leaves a silently unremoved active file.
function saves.commit_capture(play_dir, snap, nh_mod)
	if not play_dir or not snap or not is_safe_filename(snap.id) or not is_safe_filename(snap.save_file) then
		return false, "save_capture_failed"
	end
	local active_path <const> = saves.active_path(play_dir, snap.save_file)
	if not active_path then
		return false, "save_capture_failed"
	end
	local root <const> = slots_root(play_dir)
	local slot_dir <const> = root .. "/" .. snap.id
	local already_committed <const> = slot_is_committed(slot_dir, snap.save_file, snap.save_size)

	if not already_committed then
		local st <const> = stat_file(active_path)
		if not st or st.mode ~= "file" then
			return false, "save_capture_failed"
		end
		if snap.save_size <= 0 or st.size ~= snap.save_size then
			return false, "save_corrupt"
		end
		if not saves.ensure_dirs(play_dir) or not create_slot_dir(slot_dir) then
			return false, "save_capture_failed"
		end

		local dst_save <const> = slot_dir .. "/" .. snap.save_file
		if not copy_file_verified(active_path, dst_save, snap.save_size) then
			delete_slot_files(slot_dir, snap.save_file, nh_mod)
			return false, "save_capture_failed"
		end
		if not write_datalist_atomic(slot_dir .. "/meta.dl", format_meta_lines(snap)) then
			delete_slot_files(slot_dir, snap.save_file, nh_mod)
			return false, "save_capture_failed"
		end
	end

	-- Cleanup phase: remove active original & breadcrumb and verify both are gone.
	local p_path <const> = pending_path(play_dir)
	os_remove(active_path)
	os_remove(p_path)
	saves.flush_web()
	if file_mode(active_path) ~= nil or file_mode(p_path) ~= nil then
		return false, "save_capture_failed"
	end
	return true, nil
end

-- Persists pending capture breadcrumb under save/ when writable; returns true if durable across restart.
function saves.save_pending(play_dir, snap)
	if not play_dir or not snap then
		return false
	end
	local ok <const> = write_datalist_atomic(pending_path(play_dir), format_meta_lines(snap))
	if ok then
		saves.flush_web()
	end
	return ok
end

local function load_pending_file(play_dir)
	if not play_dir or play_dir == "" then
		return nil
	end
	local parsed <const> = parse_datalist_file(pending_path(play_dir))
	if not parsed or not is_safe_filename(parsed.save_file) or not is_safe_filename(parsed.id) then
		return nil
	end
	local snap <const> = table_create(0, 15)
	populate_meta_fields(snap, parsed, parsed.id, os_time())
	return snap
end

-- Retries any pending capture (in-memory or persisted breadcrumb from prior run).
-- Returns (ok, remaining_pending_or_nil, reason_or_nil).
function saves.retry_pending(play_dir, pending_mem, nh_mod)
	local snap <const> = pending_mem or load_pending_file(play_dir)
	if not snap then
		return true, nil, nil
	end
	local active_path <const> = saves.active_path(play_dir, snap.save_file)
	local root <const> = slots_root(play_dir)
	local slot_dir <const> = root .. "/" .. snap.id
	if not slot_is_committed(slot_dir, snap.save_file, snap.save_size) then
		local st <const>, _, errno <const> = stat_file(active_path)
		if not st then
			-- Only discard breadcrumb if the active file is genuinely absent (ENOENT);
			-- preserve recovery state on temporary EACCES / permission failures.
			if errno == ENOENT then
				local p_path <const> = pending_path(play_dir)
				os_remove(p_path)
				if file_mode(p_path) ~= nil then
					return false, snap, "save_capture_failed"
				end
				return true, nil, nil
			end
			return false, snap, "save_capture_failed"
		end
	end
	local ok <const>, reason <const> = saves.commit_capture(play_dir, snap, nh_mod)
	if ok then
		return true, nil, nil
	end
	return false, snap, reason or "save_capture_failed"
end

return saves
