-- Shared Soluna UI drawing primitives, cached mattext block/width/height measurer,
-- cross-font glyph fallback via mattext.styles, bracket escaper, and button helper
-- (zero steady-frame allocations, domain-agnostic).
local math_max <const> = math.max
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_gsub <const> = string.gsub
local table_concat <const> = table.concat
local table_create <const> = table.create
local utf8_char <const> = utf8.char
local utf8_codes <const> = utf8.codes

local font <const> = require "soluna.font"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local lang <const> = require "core.language"
local S <const> = require "ui.signal"
local theme <const> = require "ui.theme"

global <const> none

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

local DrawCtx <const> = {}
DrawCtx.__index = DrawCtx

function DrawCtx:set_font_request_cb(cb)
	self._on_need_font_pack = cb
end

local function reset_font_caches(self)
	self._block_cache = table_create(0, 32)
	self._layout_cache = table_create(0, 16)
	self._mblock_cache = table_create(0, 16)
	self._mlayout_cache = table_create(0, 8)
	self._font_list_cache = table_create(0, 4)
	self._styled_cache = table_create(0, 4)
	self._styled_count = 0
	self._height_cache = table_create(0, 64)
	self._height_count = 0
	self._width_cache = table_create(0, 32)
	self._width_count = 0
end

function DrawCtx:sync_fonts()
	self._cache_ready()
	return self.mono_font(), self.ui_font()
end

-- Reactive UI text width helper: automatically subscribes callers inside S.memo / S.effect
-- to lang.current(), lang.font_version(), and self.ui_font(), and ensures caches are fresh.
function DrawCtx:ui_text_width(text, size)
	self._cache_ready()
	local _ <const> = lang.current()
	local fid <const> = self.ui_font()
	if not fid or fid == 0 then
		return 0
	end
	return self:measure_width(fid, size, text)
end

function DrawCtx:dispose()
	if self._dispose then
		self._dispose()
		self._dispose = nil
	end
end

function DrawCtx:_font_list(primary_font)
	local cached <const> = self._font_list_cache[primary_font]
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
	self._font_list_cache[primary_font] = list
	return list
end

function DrawCtx:_store_styled(font_id, raw, resolved, multi)
	if self._styled_count >= 256 then
		self._styled_cache = table_create(0, 4)
		self._styled_count = 0
	end
	local sub = self._styled_cache[font_id]
	if not sub then
		sub = table_create(0, 16)
		self._styled_cache[font_id] = sub
	end
	sub[raw] = { text = resolved, multi = multi }
	self._styled_count = self._styled_count + 1
end

-- Resolves text against loaded fonts for `font_id` (cached per font/version).
-- Fast path for pure ASCII or full primary-font coverage returns (esc(text), false).
-- Characters missing from `font_id` use `[sN]` style switches to another already-loaded font,
-- or visible U+25A1 when no loaded font covers them (never rendering invisible blank text).
function DrawCtx:resolve_text(font_id, text)
	if not text or text == "" then
		return "", false
	end
	if not string_find(text, "[\x80-\xFF]") then
		return self:esc(text), false
	end
	local sub <const> = self._styled_cache[font_id]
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
		self:_store_styled(font_id, text, esc_txt, false)
		return esc_txt, false
	end

	local fonts <const> = self:_font_list(font_id)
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
	self:_store_styled(font_id, text, resolved, used_alt)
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

function DrawCtx:_make_styles(font_id, size, color)
	local fonts <const> = self:_font_list(font_id)
	local specs <const> = table_create(#fonts, 0)
	for i = 1, #fonts do
		specs[i] = { font = fonts[i], size = size, color = color }
	end
	return mattext.styles(self._fontcobj, specs)
end

function DrawCtx:_multi_layout_fn(font_id, size)
	local bkey <const> = (font_id * 64 + size) * 4 + ALIGN_LT
	local lfn = self._mlayout_cache[bkey]
	if not lfn then
		local _, layout_fn = mattext.block(self:_make_styles(font_id, size, theme.text), "LT")
		lfn = layout_fn
		self._mlayout_cache[bkey] = lfn
	end
	return lfn
end

function DrawCtx:_multi_block(font_id, size, color, align_code)
	local a <const> = align_code or ALIGN_LT
	local key <const> = (((font_id * 64 + size) * 4 + a) * 4294967296) + color
	local blk = self._mblock_cache[key]
	if not blk then
		blk = mattext.block(self:_make_styles(font_id, size, color), ALIGN_STR[a])
		self._mblock_cache[key] = blk
	end
	return blk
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

	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local lfn <const> = multi and self:_multi_layout_fn(font_id, size) or self:_layout_fn(font_id, size)
	local lay <const> = lfn(resolved, w, max_h or 400)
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

	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local lfn <const> = multi and self:_multi_layout_fn(font_id, size) or self:_layout_fn(font_id, size)
	local lay <const> = lfn(resolved, 4096, size * 4)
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

function DrawCtx:make_text(font_id, size, color, align_code, text, w, h)
	local resolved <const>, multi <const> = self:resolve_text(font_id, text)
	local blk <const> = multi and self:_multi_block(font_id, size, color, align_code)
		or self:block(font_id, size, color, align_code)
	return blk(resolved, w, h)
end

function DrawCtx:button(batch, rect, label, hover_x, hover_y, ui_font, font_sz, active_bg, active_fg)
	local hovered <const> = pt_in(hover_x, hover_y, rect)
	local bg <const> = active_bg or (hovered and theme.btn_hover or theme.btn_bg)
	local fg <const> = active_fg or theme.btn_fg
	batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
	draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and theme.cursor_frame or theme.hud_border)
	batch:add(self:make_text(ui_font, font_sz, fg, ALIGN_CV, label, rect.w, rect.h), rect.x, rect.y)
end

-- Shared tail-to-visible page layout for variable-height scrollable lists (zero closures/allocs).
-- Returns clamped scroll, visible row count, and max_scroll while filling row_hs[1..count].
local function measure_page(scroll, total, body_h, row_hs, items, height_fn, dlg, ctx, mono_font, fs, m, extra)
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
	local self <const> = setmetatable(table_create(0, 20), DrawCtx)
	self._fontcobj = font.cobj()
	self._on_need_font_pack = nil
	self._esc_cache = table_create(0, 64)
	self._esc_count = 0
	reset_font_caches(self)

	local _, dispose <const> = S.root(function()
		local mono_font <const> = S.memo(function()
			local _ <const> = lang.current()
			local _fv <const> = lang.font_version()
			return lang.mono_font_id()
		end)
		local ui_font <const> = S.memo(function()
			local _ <const> = lang.current()
			local _fv <const> = lang.font_version()
			return lang.ui_font_id()
		end)
		local cache_ver = 0
		local cache_ready <const> = S.memo(function()
			local _m <const> = mono_font()
			local _u <const> = ui_font()
			local _fv <const> = lang.font_version()
			reset_font_caches(self)
			cache_ver = cache_ver + 1
			return cache_ver
		end)
		self.mono_font = mono_font
		self.ui_font = ui_font
		self._cache_ready = cache_ready
	end)
	self._dispose = dispose
	self._cache_ready()
	return self
end

return draw_mod
