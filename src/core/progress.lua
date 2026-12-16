-- Ordered multi-stage loading progress tracker (modeled after geometry-wars-online).
global pairs, ipairs, setmetatable

local progress = {}
progress.__index = progress

function progress.new()
	return setmetatable({}, progress)
end

function progress:update(id, fields)
	local stage
	for _, entry in ipairs(self) do
		if entry.id == id then
			stage = entry
			break
		end
	end
	if not stage then
		stage = { id = id, done = 0, total = 0, current = "", label = "", ready = false }
		self[#self + 1] = stage
	end
	for k, v in pairs(fields) do
		stage[k] = v
	end
	return stage
end

function progress:get(id)
	for _, entry in ipairs(self) do
		if entry.id == id then
			return entry
		end
	end
	return nil
end

function progress:current()
	for _, entry in ipairs(self) do
		if entry.error or not entry.ready then
			return entry
		end
	end
	return self[#self]
end

function progress:complete()
	for _, entry in ipairs(self) do
		if not entry.ready then
			return false
		end
	end
	return #self > 0
end

return progress
