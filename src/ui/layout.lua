-- Single-source responsive viewport layout calculator shared by HUD draw, modals draw,
-- hit-testing, and prompt scroll bounds (zero draw-time state mutation).
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local setmetatable <const> = setmetatable
local table_create <const> = table.create

global <const> none

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local Layout <const> = {}
Layout.__index = Layout

function Layout:_calc_modal_box(kind)
	local w <const>, h <const> = self.w, self.h
	local compact <const> = (w < 540 or h < 380)
	local mw, mh, row_h, extra_top
	if kind == "menu" then
		mw = clamp(math_floor(w * (compact and 0.94 or 0.72)), math_min(296, w - 16), 820)
		mh = clamp(math_floor(h * (compact and 0.88 or 0.76)), math_min(212, h - 16), 600)
		row_h = compact and 22 or 25
		extra_top = 0
	elseif kind == "text" then
		mw = clamp(math_floor(w * (compact and 0.94 or 0.78)), math_min(296, w - 16), 900)
		mh = clamp(math_floor(h * (compact and 0.88 or 0.78)), math_min(212, h - 16), 620)
		row_h = compact and 18 or 21
		extra_top = 0
	elseif kind == "extcmd" then
		mw = clamp(math_floor(w * (compact and 0.94 or 0.62)), math_min(296, w - 16), 720)
		mh = clamp(math_floor(h * (compact and 0.88 or 0.72)), math_min(212, h - 16), 540)
		row_h = compact and 22 or 25
		extra_top = 38 -- query input bar + gap
	elseif kind == "debug" then
		mw = clamp(math_floor(w * (compact and 0.94 or 0.56)), math_min(296, w - 16), 620)
		mh = clamp(math_floor(h * (compact and 0.88 or 0.66)), math_min(212, h - 16), 460)
		row_h = compact and 24 or 28
		extra_top = 0
	else
		mw = clamp(math_floor(w * 0.72), math_min(280, w - 16), 440)
		mh = math_min(148, h - 16)
		row_h = 22
		extra_top = 0
	end
	local mx <const> = math_floor((w - mw) * 0.5)
	local my <const> = math_floor((h - mh) * 0.5)
	local header_h <const> = mh < 260 and 30 or 38
	local footer_h <const> = compact and 36 or 46
	local body_y <const> = my + header_h + 6 + extra_top
	local body_h <const> = math_max(row_h, mh - header_h - footer_h - 12 - extra_top)
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))
	local m <const> = self.modals[kind]
	m.compact = compact
	m.x = mx
	m.y = my
	m.w = mw
	m.h = mh
	m.header_h = header_h
	m.footer_h = footer_h
	m.body_y = body_y
	m.body_h = body_h
	m.row_h = row_h
	m.vis_rows = vis_rows
end

function Layout:resize(w, h)
	if w and w > 0 then self.w = w end
	if h and h > 0 then self.h = h end

	local compact_w <const> = (self.w < 640)
	local compact_h <const> = (self.h < 460)
	self.compact_w = compact_w
	self.compact_h = compact_h

	local top_h <const> = compact_w and 32 or 36
	self.top_rect.x = 0
	self.top_rect.y = 0
	self.top_rect.w = self.w
	self.top_rect.h = top_h

	-- Explicit 4-mode bottom HUD height so 320x240 (compact_w AND compact_h) never clips line 2
	local bot_h
	if compact_w and compact_h then
		bot_h = 40
	elseif compact_w then
		bot_h = 52
	elseif compact_h then
		bot_h = 38
	else
		bot_h = 66
	end
	self.bot_rect.x = 0
	self.bot_rect.y = self.h - bot_h
	self.bot_rect.w = self.w
	self.bot_rect.h = bot_h

	self:_calc_modal_box("menu")
	self:_calc_modal_box("text")
	self:_calc_modal_box("extcmd")
	self:_calc_modal_box("debug")
	self:_calc_modal_box("exited")
end

function Layout:modal(kind)
	return self.modals[kind]
end

function Layout:visible_modal_rows(kind)
	local m <const> = kind and self.modals[kind] or nil
	return m and m.vis_rows or 12
end

local layout_mod <const> = {}

function layout_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 10), Layout)
	self.w = w or 1280
	self.h = h or 720
	self.compact_w = false
	self.compact_h = false
	self.top_rect = { x = 0, y = 0, w = self.w, h = 36 }
	self.bot_rect = { x = 0, y = self.h - 66, w = self.w, h = 66 }
	self.modals = {
		menu = table_create(0, 10),
		text = table_create(0, 10),
		extcmd = table_create(0, 10),
		debug = table_create(0, 10),
		exited = table_create(0, 10),
	}
	self:resize(self.w, self.h)
	return self
end

return layout_mod
