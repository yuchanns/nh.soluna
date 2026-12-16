-- Shared Soluna UI drawing primitives, cached mattext block/width/height measurer,
-- bracket escaper, and button helper (zero steady-frame allocations, domain-agnostic).
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_gsub <const> = string.gsub
local table_create <const> = table.create

local font <const> = require "soluna.font"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"

global <const> none

local ALIGN_LT <const> = 0
local ALIGN_LV <const> = 1
local ALIGN_CV <const> = 2
local ALIGN_RV <const> = 3

local ALIGN_STR <const> = {
	[ALIGN_LT] = "LT",
	[ALIGN_LV] = "LV",
	[ALIGN_CV] = "CV",
	[ALIGN_RV] = "RV",
}

local function pt_in(px, py, r)
	return r ~= nil and px >= r.x and px < (r.x + r.w) and py >= r.y and py < (r.y + r.h)
end

local function draw_border(batch, x, y, w, h, color)
	batch:add(matquad.quad(w, 1, color), x, y)
	batch:add(matquad.quad(w, 1, color), x, y + h - 1)
	batch:add(matquad.quad(1, h, color), x, y)
	batch:add(matquad.quad(1, h, color), x + w - 1, y)
end

local DrawCtx <const> = {}
DrawCtx.__index = DrawCtx

function DrawCtx:sync_fonts()
	local m <const> = lang.mono_font_id()
	local u <const> = lang.ui_font_id()
	if m ~= self._mono_id or u ~= self._ui_id then
		self._block_cache = table_create(0, 32)
		self._layout_cache = table_create(0, 16)
		self._height_cache = table_create(0, 64)
		self._height_count = 0
		self._width_cache = table_create(0, 32)
		self._width_count = 0
		self._mono_id = m
		self._ui_id = u
	end
	return m, u
end

function DrawCtx:esc(s)
	if not s or s == "" then
		return ""
	end
	if not string_find(s, "[", 1, true) then
		return s
	end
	local cache <const> = self._esc_cache
	local hit <const> = cache[s]
	if hit then
		return hit
	end
	if self._esc_count >= 256 then
		self._esc_cache = table_create(0, 64)
		self._esc_count = 0
	end
	local out <const> = string_gsub(s, "%[", "[[")
	self._esc_cache[s] = out
	self._esc_count = self._esc_count + 1
	return out
end

function DrawCtx:_layout_fn(font_id, size)
	local bkey <const> = (font_id * 64 + size) * 4 + ALIGN_LT
	local lfn = self._layout_cache[bkey]
	if not lfn then
		local _, layout_fn = mattext.block(self._fontcobj, font_id, size, theme.text, "LT")
		lfn = layout_fn
		self._layout_cache[bkey] = lfn
	end
	return lfn
end

-- Exact wrapped pixel height using Soluna's native mattext.block layout engine (cached).
function DrawCtx:measure_height(font_id, size, text, width, max_h)
	if not text or text == "" then
		return size + 2
	end
	local w <const> = math_max(16, width)
	local key <const> = (font_id * 64 + size) * 4096 + w
	local hcache <const> = self._height_cache
	local sub = hcache[key]
	if sub then
		local hit <const> = sub[text]
		if hit then
			return hit
		end
	end

	local lfn <const> = self:_layout_fn(font_id, size)
	local lay <const> = lfn(self:esc(text), w, max_h or 400)
	local h <const> = math_max(size + 3, lay:height() + 2)

	if self._height_count >= 256 then
		self._height_cache = table_create(0, 32)
		self._height_count = 0
		sub = nil
	end
	if not sub then
		sub = table_create(0, 16)
		self._height_cache[key] = sub
	end
	sub[text] = h
	self._height_count = self._height_count + 1
	return h
end

-- Exact unwrapped single-line pixel width using Soluna's native mattext.block layout engine (cached).
function DrawCtx:measure_width(font_id, size, text)
	if not text or text == "" then
		return 0
	end
	local key <const> = font_id * 64 + size
	local wcache <const> = self._width_cache
	local sub = wcache[key]
	if sub then
		local hit <const> = sub[text]
		if hit then
			return hit
		end
	end

	local lfn <const> = self:_layout_fn(font_id, size)
	local lay <const> = lfn(self:esc(text), 4096, size * 4)
	local line1 <const> = lay:line(1)
	local w <const> = (line1 and line1.width) or 0

	if self._width_count >= 256 then
		self._width_cache = table_create(0, 16)
		self._width_count = 0
		sub = nil
	end
	if not sub then
		sub = table_create(0, 16)
		self._width_cache[key] = sub
	end
	sub[text] = w
	self._width_count = self._width_count + 1
	return w
end

function DrawCtx:block(font_id, size, color, align_code)
	local a <const> = align_code or ALIGN_LT
	local key <const> = (((font_id * 64 + size) * 4 + a) * 4294967296) + color
	local blk = self._block_cache[key]
	if not blk then
		blk = mattext.block(self._fontcobj, font_id, size, color, ALIGN_STR[a])
		self._block_cache[key] = blk
	end
	return blk
end

function DrawCtx:button(batch, rect, label, hover_x, hover_y, ui_font, font_sz, active_bg, active_fg)
	local hovered <const> = pt_in(hover_x, hover_y, rect)
	local bg <const> = active_bg or (hovered and theme.btn_hover or theme.btn_bg)
	local fg <const> = active_fg or theme.btn_fg
	batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
	draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and theme.cursor_frame or theme.hud_border)
	local blk <const> = self:block(ui_font, font_sz, fg, ALIGN_CV)
	batch:add(blk(self:esc(label), rect.w, rect.h), rect.x, rect.y)
end

-- Shared tail-to-visible page layout for variable-height scrollable lists (zero closures/allocs).
-- Returns clamped scroll, visible row count, and max_scroll while filling row_hs[1..count].
local function measure_page(scroll, total, body_h, row_hs, items, height_fn, dlg, ctx, mono_font, fs, m, extra)
	if total <= 0 then
		return 0, 0, 0
	end
	local tail_h = 0
	local tail_start = total
	for i = total, 1, -1 do
		local rh <const> = height_fn(dlg, ctx, mono_font, fs, m, items[i], extra)
		if tail_h > 0 and tail_h + rh > body_h then
			break
		end
		tail_h = tail_h + rh
		tail_start = i
	end
	local max_scroll <const> = math_max(0, tail_start - 1)
	if scroll < 0 then
		scroll = 0
	elseif scroll > max_scroll then
		scroll = max_scroll
	end

	local used = 0
	local count = 0
	for i = scroll + 1, total do
		local rh <const> = height_fn(dlg, ctx, mono_font, fs, m, items[i], extra)
		if count > 0 and used + rh > body_h then
			break
		end
		count = count + 1
		row_hs[count] = rh
		used = used + rh
	end
	return scroll, count, max_scroll
end

local draw_mod <const> = {
	ALIGN_LT = ALIGN_LT,
	ALIGN_LV = ALIGN_LV,
	ALIGN_CV = ALIGN_CV,
	ALIGN_RV = ALIGN_RV,
	pt_in = pt_in,
	border = draw_border,
	measure_page = measure_page,
}

function draw_mod.new()
	local self <const> = setmetatable(table_create(0, 12), DrawCtx)
	self._fontcobj = font.cobj()
	self._mono_id = nil
	self._ui_id = nil
	self._block_cache = table_create(0, 32)
	self._layout_cache = table_create(0, 16)
	self._height_cache = table_create(0, 32)
	self._height_count = 0
	self._width_cache = table_create(0, 16)
	self._width_count = 0
	self._esc_cache = table_create(0, 64)
	self._esc_count = 0
	return self
end

return draw_mod
