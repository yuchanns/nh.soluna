-- Short-lived background ltask service monitoring Web MEMFS atomic progress channels.
-- Runs in either "core" mode (extlua + nhdata + world) or on-demand "lang_<name>" mode,
-- exiting immediately once all watched channels reach ready or failed.
local pcall <const> = pcall
local require <const> = require
local string_gmatch <const> = string.gmatch
local table_create <const> = table.create
local tonumber <const> = tonumber

local ltask <const> = require "ltask"
local file <const> = require "soluna.file"

global <const> none

local owner <const>, mode <const> = ...

local read_local <const> = file.local_load or file.load

local function poll_channel(path, previous, fields)
	local ok <const>, source <const> = pcall(read_local, path)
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
	local fields <const> = table_create(6, 0)
	if mode == "core" then
		local prev_extlua, prev_nh, prev_world
		local extlua_done, nh_done, world_done = false, false, false
		while not (extlua_done and nh_done and world_done) do
			if not extlua_done then
				prev_extlua, extlua_done = poll_channel("/progress_extlua", prev_extlua, fields)
			end
			if not nh_done then
				prev_nh, nh_done = poll_channel("/progress_nhdata", prev_nh, fields)
			end
			if not world_done then
				prev_world, world_done = poll_channel("/progress_world", prev_world, fields)
			end
			if not (extlua_done and nh_done and world_done) then
				ltask.sleep(10)
			end
		end
	else
		local path <const> = "/progress_" .. mode
		local prev
		local done = false
		while not done do
			prev, done = poll_channel(path, prev, fields)
			if not done then
				ltask.sleep(10)
			end
		end
	end
	ltask.quit()
end)

return {}
