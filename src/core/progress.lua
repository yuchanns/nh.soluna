-- Ordered multi-stage loading progress tracker.
local pairs <const> = pairs
local setmetatable <const> = setmetatable
local table_create <const> = table.create

global <const> none

local progress <const> = {}
progress.__index = progress

function progress.new()
	return setmetatable(table_create(4, 0), progress)
end

function progress:update(id, fields)
	local stage
	for i = 1, #self do
		local entry <const> = self[i]
		if entry.id == id then
			stage = entry
			break
		end
	end
	if not stage then
		stage = table_create(0, 7)
		stage.id = id
		stage.done = 0
		stage.total = 0
		stage.current = ""
		stage.label = ""
		stage.ready = false
		self[#self + 1] = stage
	end
	for k, v in pairs(fields) do
		stage[k] = v
	end
	return stage
end

function progress:get(id)
	for i = 1, #self do
		local entry <const> = self[i]
		if entry.id == id then
			return entry
		end
	end
	return nil
end

function progress:current()
	for i = 1, #self do
		local entry <const> = self[i]
		if entry.error or not entry.ready then
			return entry
		end
	end
	return self[#self]
end

function progress:complete()
	local n <const> = #self
	if n == 0 then
		return false
	end
	for i = 1, n do
		if not self[i].ready then
			return false
		end
	end
	return true
end

return progress
