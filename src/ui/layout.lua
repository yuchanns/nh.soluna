-- Reactive viewport signal source for declarative Yoga UI trees.
-- Exposes viewport dimensions and responsive breakpoint memos; all actual widget
-- geometry is computed by mounted ui.view Yoga trees (zero legacy pixel rect math).
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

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

local layout_mod <const> = {}

function layout_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 8), Layout)
	S.root(function()
		local vw_sig <const>, set_vw <const> = S.signal(0)
		local vh_sig <const>, set_vh <const> = S.signal(0)
		self.vw_sig = vw_sig
		self.vh_sig = vh_sig
		self._set_vw = set_vw
		self._set_vh = set_vh
		self.compact_w = S.memo(function() return vw_sig() < 620 end)
		self.compact_h = S.memo(function() return vh_sig() < 440 end)
		self.compact = S.memo(function() return self.compact_w() or self.compact_h() end)
	end)
	self:resize(w or 1280, h or 720)
	return self
end

return layout_mod
