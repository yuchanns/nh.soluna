-- Background ltask service monitoring Web MEMFS atomic progress channels.
local pcall <const> = pcall
local require <const> = require
local string_gmatch <const> = string.gmatch
local table_create <const> = table.create
local tonumber <const> = tonumber

local ltask <const> = require "ltask"
local file <const> = require "soluna.file"

global <const> none

local <const> owner, watch_cjk = ...

local read_local <const> = file.local_load or file.load

local function poll_channel(path, previous, fields)
	local <const> ok, source = pcall(read_local, path)
	if not ok or not source or source == previous then
		return previous, false
	end
	local count = 0
	for value in string_gmatch(source, "([^\n]*)\n") do
		count = count + 1
		fields[count] = value
	end
	if count < 6 then
		return previous, false
	end
	local st <const> = fields[5]
	ltask.send(owner, "_resource_progress", {
		id = fields[1],
		current = fields[2],
		done = tonumber(fields[3]) or 0,
		total = tonumber(fields[4]) or 0,
		ready = (st == "ready"),
		error = (st == "failed") and fields[6] or nil,
	})
	return source, (st == "ready" or st == "failed")
end

ltask.fork(function()
	local prev_extlua
	local prev_nh
	local prev_world
	local prev_cjk
	local extlua_done = false
	local nh_done = false
	local world_done = false
	local cjk_done = not watch_cjk
	local fields <const> = table_create(6, 0)

	while not (extlua_done and nh_done and world_done and cjk_done) do
		if not extlua_done then
			prev_extlua, extlua_done = poll_channel("/progress_extlua", prev_extlua, fields)
		end
		if not nh_done then
			prev_nh, nh_done = poll_channel("/progress_nhdata", prev_nh, fields)
		end
		if not world_done then
			prev_world, world_done = poll_channel("/progress_world", prev_world, fields)
		end
		if not cjk_done then
			prev_cjk, cjk_done = poll_channel("/progress_cjk", prev_cjk, fields)
		end
		if not (extlua_done and nh_done and world_done and cjk_done) then
			ltask.sleep(10)
		end
	end

	ltask.quit()
end)

return {}
