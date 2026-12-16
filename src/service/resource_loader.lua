-- Background ltask service monitoring Web MEMFS asset progress and readiness.
local pcall <const> = pcall
local require <const> = require
local string_gmatch <const> = string.gmatch
local table_create <const> = table.create
local tonumber <const> = tonumber

local ltask <const> = require "ltask"
local file <const> = require "soluna.file"

global <const> none

local <const> owner, cjk_path = ...

local read_local <const> = file.local_load or file.load
local exist_local <const> = file.local_exist or file.exist

local function has_file(path)
	if not path or path == "" or not exist_local then
		return false
	end
	return exist_local(path) == true
end

local function poll_progress(path, previous, fields)
	local <const> ok, source = pcall(read_local, path)
	if not ok or not source or source == previous then
		return previous, nil
	end
	local count = 0
	for value in string_gmatch(source, "([^\n]*)\n") do
		count = count + 1
		fields[count] = value
	end
	if count < 7 then
		return previous, nil
	end
	local st <const> = fields[6]
	ltask.send(owner, "_resource_progress", {
		id = fields[1],
		label = fields[2],
		current = fields[3],
		done = tonumber(fields[4]) or 0,
		total = tonumber(fields[5]) or 0,
		ready = (st == "ready"),
		error = (st == "failed") and fields[7] or nil,
	})
	return source, st
end

ltask.fork(function()
	local prev_extlua
	local prev_nh
	local extlua_done = false
	local nh_done = false
	local cjk_done = (not cjk_path or cjk_path == "")
	local fields <const> = table_create(7, 0)

	while not (extlua_done and nh_done and cjk_done) do
		if not extlua_done then
			local st
			prev_extlua, st = poll_progress("/progress_extlua", prev_extlua, fields)
			if st == "failed" then
				extlua_done = true
			elseif has_file("/runtime/.ready") then
				extlua_done = true
				ltask.send(owner, "_extlua_ready")
			elseif has_file("/runtime/.failed") then
				extlua_done = true
				ltask.send(owner, "_extlua_failed")
			end
		end

		if not nh_done then
			local st
			prev_nh, st = poll_progress("/progress_nhdata", prev_nh, fields)
			if st == "failed" then
				nh_done = true
			elseif has_file("/asset/nhdata/.ready") then
				nh_done = true
				ltask.send(owner, "_nhdata_ready")
			end
		end

		if not cjk_done then
			if has_file(cjk_path) then
				cjk_done = true
				ltask.send(owner, "_font_ready", "schinese")
			elseif has_file("/asset/font/.failed") then
				cjk_done = true
			end
		end

		if extlua_done and nh_done and cjk_done then
			ltask.quit()
			return
		end
		ltask.sleep(10)
	end

	ltask.quit()
end)

return {}
