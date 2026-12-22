-- Reactive ordered multi-stage loading progress tracker.
-- Publishes active stage transitions via ui.signal so LoadingScreen derives localized
-- labels and progress fraction automatically without manual language refresh callbacks.
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local table_remove <const> = table.remove

local S <const> = require "ui.signal"

global <const> none

local progress <const> = {}
progress.__index = progress

local function pick_current(self)
	local stages <const> = self._stages
	local n <const> = #stages
	local first_pending = nil
	for i = 1, n do
		local entry <const> = stages[i]
		if entry.error then
			return entry
		end
		if not first_pending and not entry.ready then
			first_pending = entry
		end
	end
	return first_pending or stages[n]
end

local function publish_current(self)
	local cur <const> = pick_current(self)
	if not cur then
		self._set_current(nil)
		return
	end
	-- Publish a fresh snapshot table so S.signal always propagates field updates.
	self._set_current({
		id = cur.id,
		label_key = cur.label_key,
		label = cur.label,
		current = cur.current,
		done = cur.done,
		total = cur.total,
		ready = cur.ready,
		error = cur.error,
	})
end

function progress.new()
	local self <const> = setmetatable(table_create(0, 4), progress)
	self._stages = table_create(4, 0)
	local cur_sig <const>, set_cur <const> = S.signal(nil)
	self.current_sig = cur_sig
	self._set_current = set_cur
	return self
end

function progress:update(id, fields)
	local stages <const> = self._stages
	local stage
	for i = 1, #stages do
		local entry <const> = stages[i]
		if entry.id == id then
			stage = entry
			break
		end
	end
	if not stage then
		stage = table_create(0, 8)
		stage.id = id
		stage.done = 0
		stage.total = 0
		stage.current = ""
		stage.label_key = nil
		stage.label = nil
		stage.ready = false
		stage.error = nil
		stages[#stages + 1] = stage
	end
	for k, v in pairs(fields) do
		stage[k] = v
	end
	publish_current(self)
	return stage
end

function progress:remove(id)
	local stages <const> = self._stages
	for i = 1, #stages do
		if stages[i].id == id then
			table_remove(stages, i)
			publish_current(self)
			return true
		end
	end
	return false
end

function progress:reset()
	local stages <const> = self._stages
	for i = #stages, 1, -1 do
		stages[i] = nil
	end
	publish_current(self)
end

return progress
