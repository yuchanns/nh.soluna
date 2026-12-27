-- Reactive viewport signal source for declarative Yoga UI trees.
-- Exposes viewport dimensions and responsive breakpoint memos; all actual widget
-- geometry is computed by mounted ui.view Yoga trees (zero legacy pixel rect math).
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local soluna <const> = require "soluna"
local S <const> = require "ui.signal"

global <const> none

local Layout <const> = {}
Layout.__index = Layout

function Layout:resize(w, h)
	local vw <const> = math_max(1, w or 1280)
	local vh <const> = math_max(1, h or 720)
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	S.end_batch()
end

function Layout:set_touch_ui(enabled)
	self._set_touch_ui(enabled == true)
end

local layout_mod <const> = {}

function layout_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 14), Layout)
	local init_touch <const> = soluna.settings().touch_ui == true
	S.root(function()
		local vw_sig <const>, set_vw <const> = S.signal(0)
		local vh_sig <const>, set_vh <const> = S.signal(0)
		local touch_sig <const>, set_touch <const> = S.signal(init_touch)
		self.vw_sig = vw_sig
		self.vh_sig = vh_sig
		self.touch_ui = touch_sig
		self._set_vw = set_vw
		self._set_vh = set_vh
		self._set_touch_ui = set_touch
		self.narrow_w = S.memo(function() return vw_sig() < 540 end)
		self.compact_w = S.memo(function() return vw_sig() < 620 end)
		self.compact_h = S.memo(function() return vh_sig() < 440 end)
		self.compact = S.memo(function() return self.compact_w() or self.compact_h() end)
		self.mobile_portrait = S.memo(function() return vw_sig() < 540 and vh_sig() > vw_sig() end)
	end)
	self:resize(w or 1280, h or 720)
	return self
end

return layout_mod
