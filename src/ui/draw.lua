-- Shared Soluna UI drawing primitives, reactive font/block/width/height cache,
-- cross-font glyph fallback via mattext.styles, bracket escaper, and button helper
-- (zero steady-frame allocations, domain-agnostic).
local math_max <const> = math.max
local math_min <const> = math.min
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_gsub <const> = string.gsub
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create
local utf8_char <const> = utf8.char
local utf8_codes <const> = utf8.codes

local font <const> = require "soluna.font"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local lang <const> = require "core.language"
local S <const> = require "ui.signal"

global <const> none

local C_TEXT <const> = 0xfff8faff
local C_BTN_BG <const> = 0xff26325c
local C_BTN_HOV <const> = 0xff324276
local C_BTN_RIM <const> = 0xff90a6e0
local C_GOLD_HI <const> = 0xffffeca2

local MISSING_GLYPH <const> = "\xE2\x96\xA1" -- U+25A1 WHITE SQUARE (verified in Latin, ZhHans, and Ja fonts)
local STYLE_TAGS <const> = { "[s0]", "[s1]", "[s2]", "[s3]", "[s4]", "[s5]", "[s6]", "[s7]" }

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

local function new_font_caches()
	return {
		block = table_create(0, 32),
		layout = table_create(0, 16),
		mblock = table_create(0, 16),
		mlayout = table_create(0, 8),
		font_list = table_create(0, 4),
		styled = table_create(0, 4),
		styled_count = 0,
		height = table_create(0, 64),
		height_count = 0,
		width = table_create(0, 32),
		width_count = 0,
	}
end

local DrawCtx <const> = {}
DrawCtx.__index = DrawCtx

function DrawCtx:set_font_request_cb(cb)
	self._on_need_font_pack = cb
end

-- Reactive text measurement helpers: naturally subscribe callers inside S.memo / S.effect
-- to active font ID and loaded fallback font set (updating even when an async pack loads
-- without changing the primary font ID).
function DrawCtx:ui_text_width(text, size)
	local fid <const> = self.ui_font()
	if not fid or fid == 0 then
		return 0
	end
	return self:measure_width(fid, size, text)
end

function DrawCtx:mono_text_width(text, size)
	local fid <const> = self.mono_font()
	if not fid or fid == 0 then
		return 0
	end
	return self:measure_width(fid, size, text)
end

function DrawCtx:mono_text_height(text, size, width, max_h)
	local fid <const> = self.mono_font()
	if not fid or fid == 0 then
		return size + 2
	end
	return self:measure_height(fid, size, text, width, max_h)
end

function DrawCtx:_font_list(c, primary_font)
	local cached <const> = c.font_list[primary_font]
	if cached then
		return cached
	end
	local loaded <const> = lang.loaded_fonts()
	local list <const> = table_create(4, 0)
	list[1] = primary_font
	local n = 1
	for i = 1, #loaded do
		local fid <const> = loaded[i]
		if fid ~= primary_font and n < #STYLE_TAGS then
			n = n + 1
			list[n] = fid
		end
	end
	c.font_list[primary_font] = list
	return list
end

local function store_styled(c, font_id, raw, resolved, multi)
	if c.styled_count >= 256 then
		c.styled = table_create(0, 4)
		c.styled_count = 0
	end
	local sub = c.styled[font_id]
	if not sub then
		sub = table_create(0, 16)
		c.styled[font_id] = sub
	end
	sub[raw] = { text = resolved, multi = multi }
	c.styled_count = c.styled_count + 1
end

-- Resolves text against loaded fonts for `font_id` (cached per loaded font set).
-- Fast path for pure ASCII or full primary-font coverage returns (esc(text), false).
-- Characters missing from `font_id` use `[sN]` style switches to another already-loaded font,
-- or visible U+25A1 when no loaded font covers them (never rendering invisible blank text).
function DrawCtx:resolve_text(font_id, text)
	local c <const> = self._caches()
	if not text or text == "" then
		return "", false
	end
	if not string_find(text, "[\x80-\xFF]") then
		return self:esc(text), false
	end
	local sub <const> = c.styled[font_id]
	if sub then
		local hit <const> = sub[text]
		if hit then
			return hit.text, hit.multi
		end
	end

	local all_primary = true
	local ok_scan <const> = pcall(function()
		for _, cp in utf8_codes(text) do
			if not lang.font_has_glyph(font_id, cp) then
				all_primary = false
				break
			end
		end
	end)
	if not ok_scan or all_primary then
		local esc_txt <const> = self:esc(text)
		store_styled(c, font_id, text, esc_txt, false)
		return esc_txt, false
	end

	local fonts <const> = self:_font_list(c, font_id)
	local fn <const> = #fonts
	local parts <const> = table_create(16, 0)
	local pn = 0
	local cur_si = 0
	local used_alt = false
	local need_pack = nil

	pcall(function()
		for _, cp in utf8_codes(text) do
			local target_si = nil
			if lang.font_has_glyph(font_id, cp) then
				target_si = 0
			else
				for fi = 2, fn do
					if lang.font_has_glyph(fonts[fi], cp) then
						target_si = fi - 1
						break
					end
				end
			end
			if target_si ~= nil then
				if target_si ~= cur_si then
					pn = pn + 1
					parts[pn] = STYLE_TAGS[target_si + 1]
					cur_si = target_si
				end
				if target_si > 0 then
					used_alt = true
				end
				pn = pn + 1
				parts[pn] = (cp == 91) and "[[" or utf8_char(cp)
			else
				if cur_si ~= 0 then
					pn = pn + 1
					parts[pn] = STYLE_TAGS[1]
					cur_si = 0
				end
				pn = pn + 1
				parts[pn] = MISSING_GLYPH
				if not need_pack then
					need_pack = lang.suggest_font_pack(cp)
				end
			end
		end
	end)

	local resolved <const> = table_concat(parts, "", 1, pn)
	store_styled(c, font_id, text, resolved, used_alt)
	if need_pack and self._on_need_font_pack then
		self._on_need_font_pack(need_pack)
	end
	return resolved, used_alt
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

function DrawCtx:_layout_fn(c, font_id, size)
	local bkey <const> = (font_id * 64 + size) * 4 + ALIGN_LT
	local lfn = c.layout[bkey]
	if not lfn then
		local _, layout_fn = mattext.block(self._fontcobj, font_id, size, C_TEXT, "LT")
		lfn = layout_fn
		c.layout[bkey] = lfn
	end
	return lfn
end

function DrawCtx:_make_styles(c, font_id, size, color)
	local fonts <const> = self:_font_list(c, font_id)
	local specs <const> = table_create(#fonts, 0)
	for i = 1, #fonts do
		specs[i] = { font = fonts[i], size = size, color = color }
	end
	return mattext.styles(self._fontcobj, specs)
end

function DrawCtx:_multi_layout_fn(c, font_id, size)
	local bkey <const> = (font_id * 64 + size) * 4 + ALIGN_LT
	local lfn = c.mlayout[bkey]
	if not lfn then
		local _, layout_fn = mattext.block(self:_make_styles(c, font_id, size, C_TEXT), "LT")
		lfn = layout_fn
		c.mlayout[bkey] = lfn
	end
	return lfn
end

function DrawCtx:_multi_block(c, font_id, size, color, align_code)
	local a <const> = align_code or ALIGN_LT
	local key <const> = (((font_id * 64 + size) * 4 + a) * 4294967296) + color
	local blk = c.mblock[key]
	if not blk then
		blk = mattext.block(self:_make_styles(c, font_id, size, color), ALIGN_STR[a])
		c.mblock[key] = blk
	end
	return blk
end

-- Exact wrapped pixel height using Soluna's native mattext.block layout engine (cached).
function DrawCtx:measure_height(font_id, size, text, width, max_h)
	local c <const> = self._caches()
	if not text or text == "" then
		return size + 2
	end
	local w <const> = math_max(16, width)
	local mh <const> = max_h or 400
	local key <const> = ((font_id * 64 + size) * 4096 + w) * 4096 + mh
	local hcache <const> = c.height
	local sub = hcache[key]
	if sub then
		local hit <const> = sub[text]
		if hit then
			return hit
		end
	end

	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local lfn <const> = multi and self:_multi_layout_fn(c, font_id, size) or self:_layout_fn(c, font_id, size)
	local lay <const> = lfn(resolved, w, mh)
	local h <const> = math_max(size + 3, lay:height() + 2)

	if c.height_count >= 256 then
		c.height = table_create(0, 32)
		c.height_count = 0
		sub = nil
	end
	if not sub then
		sub = table_create(0, 16)
		c.height[key] = sub
	end
	sub[text] = h
	c.height_count = c.height_count + 1
	return h
end

-- Wrap a single-paragraph string into visual lines using Soluna's native mattext.block layout.
-- Returns (nil, single_h) when it fits on 1 line, or (lines_array, line_h) when wrapped.
function DrawCtx:wrap_lines(font_id, size, text, width)
	if not text or text == "" then
		return nil, size + 2
	end
	local c <const> = self._caches()
	local w <const> = math_max(16, width)
	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local lfn <const> = multi and self:_multi_layout_fn(c, font_id, size) or self:_layout_fn(c, font_id, size)
	local lay <const> = lfn(resolved, w, 16384)
	local lc <const> = lay.line_count and lay:line_count() or 1
	local lh <const> = math_max(size + 3, ((lay.line_height and lay:line_height()) or size) + 2)
	if lc <= 1 then
		return nil, math_max(lh, lay:height() + 2)
	end
	local bpos <const> = table_create(64, 0)
	local cp_n = 0
	local ok <const> = pcall(function()
		for p in utf8_codes(text) do
			cp_n = cp_n + 1
			bpos[cp_n] = p
		end
	end)
	if not ok or cp_n == 0 then
		return nil, math_max(lh, lay:height() + 2)
	end
	bpos[cp_n + 1] = #text + 1
	local out <const> = table_create(lc, 0)
	local out_n = 0
	local last_fin = 0
	for i = 1, lc do
		local ln <const> = lay:line(i)
		if ln and ln.finish > ln.start and ln.start < cp_n then
			local fin <const> = math_min(cp_n, ln.finish)
			local s_idx <const> = bpos[ln.start + 1]
			local e_idx <const> = (bpos[fin + 1] or (#text + 1)) - 1
			if s_idx and e_idx >= s_idx then
				out_n = out_n + 1
				out[out_n] = string_sub(text, s_idx, e_idx)
				last_fin = fin
			end
		end
	end
	if last_fin < cp_n and bpos[last_fin + 1] then
		out_n = out_n + 1
		out[out_n] = string_sub(text, bpos[last_fin + 1])
	end
	if out_n <= 1 then
		return nil, math_max(lh, lay:height() + 2)
	end
	return out, lh
end

-- Exact unwrapped single-line pixel width using Soluna's native mattext.block layout engine (cached).
function DrawCtx:measure_width(font_id, size, text)
	local c <const> = self._caches()
	if not text or text == "" then
		return 0
	end
	local key <const> = font_id * 64 + size
	local wcache <const> = c.width
	local sub = wcache[key]
	if sub then
		local hit <const> = sub[text]
		if hit then
			return hit
		end
	end

	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local lfn <const> = multi and self:_multi_layout_fn(c, font_id, size) or self:_layout_fn(c, font_id, size)
	local lay <const> = lfn(resolved, 4096, size * 4)
	local line1 <const> = lay:line(1)
	local w <const> = (line1 and line1.width) or 0

	if c.width_count >= 256 then
		c.width = table_create(0, 16)
		c.width_count = 0
		sub = nil
	end
	if not sub then
		sub = table_create(0, 16)
		c.width[key] = sub
	end
	sub[text] = w
	c.width_count = c.width_count + 1
	return w
end

function DrawCtx:block(font_id, size, color, align_code)
	local c <const> = self._caches()
	local a <const> = align_code or ALIGN_LT
	local key <const> = (((font_id * 64 + size) * 4 + a) * 4294967296) + color
	local blk = c.block[key]
	if not blk then
		blk = mattext.block(self._fontcobj, font_id, size, color, ALIGN_STR[a])
		c.block[key] = blk
	end
	return blk
end

function DrawCtx:make_text(font_id, size, color, align_code, text, w, h)
	local c <const> = self._caches()
	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local blk <const> = multi and self:_multi_block(c, font_id, size, color, align_code)
		or self:block(font_id, size, color, align_code)
	return blk(resolved, w, h)
end

function DrawCtx:button(batch, rect, label, hover_x, hover_y, ui_font, font_sz, active_bg, active_fg)
	local hovered <const> = pt_in(hover_x, hover_y, rect)
	local bg <const> = active_bg or (hovered and C_BTN_HOV or C_BTN_BG)
	local fg <const> = active_fg or C_TEXT
	batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
	draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and C_GOLD_HI or C_BTN_RIM)
	batch:add(self:make_text(ui_font, font_sz, fg, ALIGN_CV, label, rect.w, rect.h), rect.x, rect.y)
end

-- Convert vertical touch drag delta (pixels) into integer scroll steps for modals/drawers.
local function step_touch_drag(acc, dy, step_px)
	local sp <const> = step_px or 24
	local next_acc = (acc or 0) + (dy or 0)
	local steps = 0
	while next_acc <= -sp do
		steps = steps + 1
		next_acc = next_acc + sp
	end
	while next_acc >= sp do
		steps = steps - 1
		next_acc = next_acc - sp
	end
	return steps, next_acc
end

-- Pure tail-to-visible page layout helper for variable-height scrollable lists.
-- Intended strictly for reactive S.memo computations (never called in draw()).
local function measure_page(scroll, total, body_h, row_hs, items, height_fn, ctx, mono_font, fs, min_row_h, extra)
	local tail_h = 0
	local tail_start = total
	for i = total, 1, -1 do
		local rh <const> = height_fn(ctx, mono_font, fs, min_row_h, items[i], extra)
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
		local rh <const> = height_fn(ctx, mono_font, fs, min_row_h, items[i], extra)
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
	step_touch_drag = step_touch_drag,
}

function draw_mod.new()
	local self <const> = setmetatable(table_create(0, 8), DrawCtx)
	self._fontcobj = font.cobj()
	self._on_need_font_pack = nil
	self._esc_cache = table_create(0, 64)
	self._esc_count = 0

	S.root(function()
		self.mono_font = S.memo(function()
			return lang.mono_font_id()
		end)
		self.ui_font = S.memo(function()
			return lang.ui_font_id()
		end)
		self._caches = S.memo(function()
			local _ <const> = lang.loaded_fonts()
			return new_font_caches()
		end)
	end)
	return self
end

return draw_mod
