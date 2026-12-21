-- Generic responsive viewport geometry calculator.
-- Purely dimension-driven: dialogs supply their own layout specs so adding or replacing
-- a dialog never touches this module.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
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
	if self.w == vw and self.h == vh then
		return
	end
	self.w = vw
	self.h = vh
	self.compact_w = (vw < 620)
	self.compact_h = (vh < 440)

	local top_h <const> = self.compact_w and 30 or 38
	local bot_h
	if self.compact_w and self.compact_h then
		bot_h = 40
	elseif self.compact_w then
		bot_h = 52
	elseif self.compact_h then
		bot_h = 42
	else
		bot_h = 66
	end

	local tr <const> = self.top_rect
	tr.x, tr.y, tr.w, tr.h = 0, 0, vw, top_h

	local br <const> = self.bot_rect
	br.x, br.y, br.w, br.h = 0, vh - bot_h, vw, bot_h

	self._spec_cache = table_create(0, 8)
	S.begin_batch()
	self._set_vw(vw)
	self._set_vh(vh)
	S.end_batch()
end

-- Computes modal box geometry from a dialog-provided spec { max_w, max_h, row_h, extra_top }.
function Layout:modal_rect(spec)
	local cache <const> = self._spec_cache
	local m = cache[spec]
	if m then
		return m
	end

	local vw <const>, vh <const> = self.w, self.h
	local compact <const> = self.compact_w or self.compact_h
	local pad_x <const> = compact and 10 or 40
	local pad_y <const> = compact and 14 or 48
	local max_w <const> = (spec and spec.max_w) or 680
	local max_h <const> = (spec and spec.max_h) or 520
	local mw <const> = math_min(max_w, math_max(200, vw - pad_x * 2))
	local mh <const> = math_min(max_h, math_max(140, vh - pad_y * 2))
	local mx <const> = math_floor((vw - mw) * 0.5)
	local my <const> = math_floor((vh - mh) * 0.5)
	local header_h <const> = compact and 28 or 38
	local footer_h <const> = compact and 34 or 42
	local extra_top <const> = (spec and spec.extra_top) or 0
	local row_h <const> = (spec and (compact and spec.compact_row_h or spec.row_h)) or (compact and 22 or 26)
	local body_y <const> = my + header_h + 6 + extra_top
	local body_h <const> = math_max(row_h, mh - header_h - footer_h - 12 - extra_top)
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))

	m = {
		x = mx, y = my, w = mw, h = mh,
		header_h = header_h,
		footer_h = footer_h,
		body_y = body_y,
		body_h = body_h,
		row_h = row_h,
		vis_rows = vis_rows,
		compact = compact,
	}
	cache[spec] = m
	return m
end

local layout_mod <const> = {}

function layout_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 12), Layout)
	self.w = 0
	self.h = 0
	self.compact_w = false
	self.compact_h = false
	self.top_rect = { x = 0, y = 0, w = 0, h = 0 }
	self.bot_rect = { x = 0, y = 0, w = 0, h = 0 }
	self._spec_cache = table_create(0, 8)
	local vw_sig <const>, set_vw <const> = S.signal(0)
	local vh_sig <const>, set_vh <const> = S.signal(0)
	self.vw_sig = vw_sig
	self.vh_sig = vh_sig
	self._set_vw = set_vw
	self._set_vh = set_vh
	self:resize(w or 1280, h or 720)
	return self
end

return layout_mod
