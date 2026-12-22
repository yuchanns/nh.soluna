-- Minimal global state machine for screen/mode transitions (inspired by cloudwu/deepfuture flow).
-- Each state owns its own enter/leave/frame/input handlers so transitions cleanly switch
-- active behavior and prevent input or simulation ticks from leaking across states.
local error <const> = error
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local tostring <const> = tostring

global <const> none

local Flow <const> = {}
Flow.__index = Flow

function Flow:name()
	return self._name
end

function Flow:current()
	return self._state
end

function Flow:switch(name, arg)
	local next_state <const> = self._states[name]
	if not next_state then
		error("flow: unknown state '" .. tostring(name) .. "'", 2)
	end
	local prev_name <const> = self._name
	local prev_state <const> = self._state
	if prev_state and prev_state.leave then
		prev_state.leave(name)
	end
	self._name = name
	self._state = next_state
	if next_state.enter then
		next_state.enter(arg, prev_name)
	end
end

local flow_mod <const> = {}

function flow_mod.new(states)
	local self <const> = setmetatable(table_create(0, 3), Flow)
	self._states = states
	self._name = nil
	self._state = nil
	return self
end

return flow_mod
