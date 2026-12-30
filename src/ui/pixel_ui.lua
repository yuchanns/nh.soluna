-- Indigo-gold pixel-art UI and pointed hexagonal plaque primitives.
-- Designed to draw strictly on an integer-scaled pixel layer (batch:layer(s, ox, oy))
-- with zero steady-frame table allocations.
local math_floor <const> = math.floor
local math_min <const> = math.min
local require <const> = require

local matquad <const> = require "soluna.material.quad"
local draw_mod <const> = require "ui.draw"
local icons <const> = require "ui.pixel_icons"

global <const> none

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV

local C_INK       <const> = 0xff080a14
local C_BODY      <const> = 0xeb141b38
local C_BODY_LO   <const> = 0xf00f152d
local C_GOLD      <const> = 0xfff4ca5c
local C_GOLD_HI   <const> = 0xffffeca2
local C_GOLD_DK   <const> = 0xff9c7226
local C_TROUGH    <const> = 0xf00a0e1e
local C_TRIM      <const> = 0xf0586898
local C_TXT       <const> = 0xfff8faff
local C_SUB       <const> = 0xffa4b4e0
local C_FLANK     <const> = 0xfff8ecc6
local C_OFF_BEAD  <const> = 0xdc7c8cbe

local C_SEC_FILL  <const> = 0xff26325c
local C_SEC_HOV   <const> = 0xff324276
local C_SEC_RIM   <const> = 0xff90a6e0
local C_SEC_SH    <const> = 0xff10162e
local C_SEC_SPARK <const> = 0xdca4b8e8

local C_PRI_FILL  <const> = 0xffa42834
local C_PRI_HOV   <const> = 0xffbe3240
local C_PRI_TXT   <const> = 0xfffff6dc
local C_PRI_INNER <const> = 0xa0eec456

local C_GEND_ON   <const> = 0xff2e3e7a
local C_GEND_DIS  <const> = 0xb0101424
local C_GEND_DIS_F <const> = 0x80465278

local C_DIM       <const> = 0xff7c8db8
local C_BACKDROP  <const> = 0xb8060812
local C_JADE      <const> = 0xff62e0a8
local C_JADE_BG   <const> = 0xff163a2e
local C_CYAN      <const> = 0xff7ae8ff
local C_CYAN_BG   <const> = 0xff143046
local C_AMBER     <const> = 0xffffb84d
local C_AMBER_BG  <const> = 0xff3b2812
local C_RED       <const> = 0xfff0646c
local C_RED_BG    <const> = 0xff461620
local C_VIOLET    <const> = 0xffc888ff
local C_VIOLET_BG <const> = 0xff2c1a48

local C_PARCH_HI  <const> = 0xffefe1be
local C_PARCH_LO  <const> = 0xffe7d4a8
local C_PARCH_RIM <const> = 0xffb89658
local C_PARCH_INK <const> = 0xff261a10
local C_PARCH_SUB <const> = 0xff6b5234
local C_WOOD_HI   <const> = 0xff7a4e28
local C_WOOD_LO   <const> = 0xff4c2e16
local C_SEAL      <const> = 0xffb82428

local pui <const> = {
	INK = C_INK,
	BODY = C_BODY,
	BODY_LO = C_BODY_LO,
	GOLD = C_GOLD,
	GOLD_HI = C_GOLD_HI,
	GOLD_DK = C_GOLD_DK,
	TXT = C_TXT,
	SUB = C_SUB,
	DIM = C_DIM,
	FLANK = C_FLANK,
	TRIM = C_TRIM,
	TROUGH = C_TROUGH,
	BACKDROP = C_BACKDROP,
	PRI_FILL = C_PRI_FILL,
	PRI_HOV = C_PRI_HOV,
	PRI_TXT = C_PRI_TXT,
	SEC_FILL = C_SEC_FILL,
	SEC_HOV = C_SEC_HOV,
	SEC_RIM = C_SEC_RIM,
	JADE = C_JADE,
	JADE_BG = C_JADE_BG,
	CYAN = C_CYAN,
	CYAN_BG = C_CYAN_BG,
	AMBER = C_AMBER,
	AMBER_BG = C_AMBER_BG,
	RED = C_RED,
	RED_BG = C_RED_BG,
	VIOLET = C_VIOLET,
	VIOLET_BG = C_VIOLET_BG,
	PARCH_HI = C_PARCH_HI,
	PARCH_LO = C_PARCH_LO,
	PARCH_RIM = C_PARCH_RIM,
	PARCH_INK = C_PARCH_INK,
	PARCH_SUB = C_PARCH_SUB,
	SEAL = C_SEAL,
}

local function rect_fill(batch, x, y, w, h, col)
	if w > 0 and h > 0 then
		batch:add(quad(w, h, col), x, y)
	end
end

local function rect_outline(batch, x, y, w, h, col)
	if w <= 0 or h <= 0 then return end
	batch:add(quad(w, 1, col), x, y)
	batch:add(quad(w, 1, col), x, y + h - 1)
	batch:add(quad(1, h, col), x, y)
	batch:add(quad(1, h, col), x + w - 1, y)
end

-- Crisp 7x7 pixel cloud-scroll gold corner ornament (云纹金角) packed into 7 disjoint rects
-- (exact 25-pixel match with 0 pixel diff, cutting 100 1x1 quads -> 28 rects per ornate panel).
local CLOUD_RECTS <const> = {
	0, 0, 7, 1, C_GOLD_HI,
	0, 1, 1, 6, C_GOLD_HI,
	6, 1, 1, 2, C_GOLD,
	2, 2, 4, 1, C_GOLD,
	2, 3, 1, 2, C_GOLD,
	3, 4, 2, 1, C_GOLD,
	1, 6, 2, 1, C_GOLD,
}
local CLOUD_RN <const> = #CLOUD_RECTS

local function draw_corner(batch, ox, oy, sx, sy)
	for i = 1, CLOUD_RN, 5 do
		local rx <const> = CLOUD_RECTS[i]
		local ry <const> = CLOUD_RECTS[i + 1]
		local rw <const> = CLOUD_RECTS[i + 2]
		local rh <const> = CLOUD_RECTS[i + 3]
		local col <const> = CLOUD_RECTS[i + 4]
		local px <const> = sx > 0 and (ox + rx) or (ox - rx - rw + 1)
		local py <const> = sy > 0 and (oy + ry) or (oy - ry - rh + 1)
		batch:add(quad(rw, rh, col), px, py)
	end
end

function pui.indigo_panel(batch, x, y, w, h, ornate, hovered)
	-- Deep outer ink shadow
	rect_fill(batch, x - 1, y - 1, w + 2, h + 2, C_INK)
	-- Midnight indigo upper + subtly deeper lower band
	local split <const> = math_floor(h * 0.56)
	rect_fill(batch, x + 2, y + 2, w - 4, split - 2, C_BODY)
	rect_fill(batch, x + 2, y + split, w - 4, h - split - 2, C_BODY_LO)
	-- Outer bright gold / inner antique-gold bevel
	rect_outline(batch, x, y, w, h, hovered and C_GOLD_HI or C_GOLD)
	rect_outline(batch, x + 1, y + 1, w - 2, h - 2, C_GOLD_DK)
	if ornate then
		draw_corner(batch, x, y, 1, 1)
		draw_corner(batch, x + w - 1, y, -1, 1)
		draw_corner(batch, x, y + h - 1, 1, -1)
		draw_corner(batch, x + w - 1, y + h - 1, -1, -1)
	end
end

function pui.trough(batch, x, y, w, h, active, hovered)
	rect_fill(batch, x, y, w, h, C_TROUGH)
	local rim <const> = active and C_GOLD_HI or (hovered and C_GOLD or C_TRIM)
	rect_outline(batch, x, y, w, h, rim)
end

-- Pointed hexagonal pixel-art plaque with 45-degree stepped tips.
function pui.hex_plaque(batch, ctx, font_id, font_sz, x, y, w, h, label, primary, hovered)
	local tip <const> = math_min(6, (h - 2) // 2)
	local mid_y <const> = y + (h // 2)
	local fill <const> = primary and (hovered and C_PRI_HOV or C_PRI_FILL)
		or (hovered and C_SEC_HOV or C_SEC_FILL)
	local rim <const> = primary and C_GOLD_HI or (hovered and C_GOLD_HI or C_SEC_RIM)
	local bot_sh <const> = primary and C_GOLD_DK or C_SEC_SH
	local fg <const> = primary and C_PRI_TXT or C_TXT
	local spark <const> = primary and C_GOLD_HI or C_SEC_SPARK

	for row = 0, h - 1 do
		local py <const> = y + row
		local dist <const> = (py < mid_y) and (mid_y - py) or (py - mid_y)
		local inset <const> = (dist * tip) // math_floor(h * 0.5)
		local rx0 <const> = x + inset
		local rx1 <const> = x + w - 1 - inset
		local rw <const> = rx1 - rx0 + 1
		if rw > 0 then
			-- 1px outer ink silhouette
			batch:add(quad(rw + 2, 1, C_INK), rx0 - 1, py)
			if row == 0 then
				batch:add(quad(rw, 1, rim), rx0, py)
			elseif row == h - 1 then
				batch:add(quad(rw, 1, bot_sh), rx0, py)
			else
				batch:add(quad(rw, 1, fill), rx0, py)
				batch:add(quad(1, 1, rim), rx0, py)
				batch:add(quad(1, 1, py > mid_y and bot_sh or rim), rx1, py)
				if primary and row == 2 and rw > 6 then
					batch:add(quad(rw - 6, 1, C_PRI_INNER), rx0 + 3, py)
				elseif primary and row == h - 3 and rw > 6 then
					batch:add(quad(rw - 6, 1, C_PRI_INNER), rx0 + 3, py)
				end
			end
		end
	end
	-- Top & bottom 1px ink caps
	local cap_in <const> = tip
	local cap_w <const> = w - cap_in * 2
	if cap_w > 0 then
		batch:add(quad(cap_w, 1, C_INK), x + cap_in, y - 1)
		batch:add(quad(cap_w, 1, C_INK), x + cap_in, y + h)
	end
	-- Subtle pixel spark dots inside the pointed ears
	if w >= 24 then
		batch:add(quad(1, 1, spark), x + tip + 1, mid_y)
		batch:add(quad(1, 1, spark), x + w - tip - 2, mid_y)
	end
	pui.shadow_text(batch, ctx, font_id, font_sz, label, x, y, w, h, fg, C_INK, ALIGN_CV)
end

function pui.tri(batch, cx, cy, dir, col, shadow)
	for dy = -3, 3 do
		local span <const> = 3 - (dy < 0 and -dy or dy)
		local len <const> = span + 1
		local lx <const> = (dir == "left") and (cx - span + 1) or (cx - 1)
		if shadow then
			batch:add(quad(len, 1, shadow), lx, cy + dy + 1)
		end
		batch:add(quad(len, 1, col), lx, cy + dy)
	end
end

-- Crisp 9x9 hand-pixelled die icon (5 pips)
local DIE_PIPS <const> = { 2, 2, 6, 2, 4, 4, 2, 6, 6, 6 }
function pui.dice(batch, x, y, hovered)
	rect_fill(batch, x, y, 9, 9, hovered and 0xff263464 or 0xff182244)
	rect_outline(batch, x, y, 9, 9, hovered and C_GOLD_HI or C_GOLD)
	batch:add(quad(7, 1, 0xff788cc6), x + 1, y + 1)
	for i = 1, 10, 2 do
		batch:add(quad(1, 1, C_GOLD_HI), x + DIE_PIPS[i], y + DIE_PIPS[i + 1])
	end
end

-- Crisp hand-pixelled ♂ / ♀ gender seals (100% pixel art, zero font fallback issues)
local MALE_PTS <const> = {
	-3, 0, -2, 0, -1, 0,
	-4, 1, 0, 1,
	-4, 2, 0, 2,
	-4, 3, 0, 3,
	-3, 4, -2, 4, -1, 4,
	0, 0, 1, -1, 2, -2, 3, -3,
	1, -3, 2, -3, 3, -2, 3, -1,
}
local FEMALE_PTS <const> = {
	-1, -4, 0, -4, 1, -4,
	-2, -3, 2, -3,
	-2, -2, 2, -2,
	-2, -1, 2, -1,
	-1, 0, 0, 0, 1, 0,
	0, 1, 0, 2, 0, 3, 0, 4,
	-2, 2, -1, 2, 1, 2, 2, 2,
}

function pui.gender_seal(batch, x, y, w, h, is_female, active, allowed, hovered)
	local fill, rim, fg, sh
	if not allowed then
		fill, rim, fg, sh = C_GEND_DIS, 0x80364266, C_GEND_DIS_F, nil
	elseif active then
		fill, rim, fg, sh = C_GEND_ON, C_GOLD_HI, C_GOLD_HI, C_INK
	else
		fill, rim, fg, sh = hovered and 0xff182246 or C_TROUGH, hovered and C_GOLD or C_TRIM, hovered and C_TXT or C_SUB, nil
	end
	rect_fill(batch, x, y, w, h, fill)
	rect_outline(batch, x, y, w, h, rim)
	if active and allowed then
		batch:add(quad(w - 2, 1, C_GOLD_DK), x + 1, y + h - 2)
		batch:add(quad(1, h - 2, C_GOLD_DK), x + w - 2, y + 1)
	end
	local cx <const> = x + (w // 2)
	local cy <const> = y + (h // 2)
	local pts <const> = is_female and FEMALE_PTS or MALE_PTS
	local pn <const> = #pts
	if sh then
		for i = 1, pn, 2 do
			batch:add(quad(1, 1, sh), cx + pts[i], cy + pts[i + 1] + 1)
		end
	end
	for i = 1, pn, 2 do
		batch:add(quad(1, 1, fg), cx + pts[i], cy + pts[i + 1])
	end
end

-- Curved pixel turn arrows around the carved circular stone dais
function pui.curved_turn_arrows(batch, cx, cy, rx, ry, hov_l, hov_r)
	for s = -1, 1, 2 do
		local hov <const> = (s < 0) and hov_l or hov_r
		local c_main <const> = hov and C_GOLD_HI or C_GOLD
		for k = 0, 7 do
			local t <const> = k / 7.0
			local ax <const> = math_floor(cx + s * (rx * (0.48 + 0.52 * (1.0 - t * 0.48))) + 0.5)
			local ay <const> = math_floor(cy + ry * (0.28 + 0.72 * t) + 0.5)
			batch:add(quad(2, 2, C_INK), ax, ay + 1)
			batch:add(quad(2, 1, k < 3 and C_GOLD_HI or c_main), ax, ay)
		end
		local tx <const> = math_floor(cx + s * rx + 0.5)
		local ty <const> = math_floor(cy + ry * 0.28 + 0.5)
		for dy = -2, 2 do
			local sp <const> = 2 - (dy < 0 and -dy or dy)
			local lx <const> = (s < 0) and (tx - sp) or tx
			batch:add(quad(sp + 1, 1, C_INK), lx, ty + dy + 1)
			batch:add(quad(sp + 1, 1, C_GOLD_HI), lx, ty + dy)
		end
	end
end

function pui.rosary(batch, cx, y, total, active_idx, step)
	local x0 <const> = cx - ((total - 1) * step) // 2
	for i = 1, total do
		local dx <const> = x0 + (i - 1) * step
		if i == active_idx then
			for dy = -2, 2 do
				local sp <const> = 2 - (dy < 0 and -dy or dy)
				batch:add(quad(sp * 2 + 3, 1, C_INK), dx - sp - 1, y + dy)
				batch:add(quad(sp * 2 + 1, 1, C_GOLD_HI), dx - sp, y + dy)
			end
		else
			batch:add(quad(5, 5, C_INK), dx - 2, y - 2)
			batch:add(quad(3, 3, C_OFF_BEAD), dx - 1, y - 1)
		end
	end
end

function pui.divider_v(batch, x, y0, y1)
	batch:add(quad(1, y1 - y0, C_TRIM), x, y0)
	local my <const> = (y0 + y1) // 2
	batch:add(quad(3, 3, C_GOLD), x - 1, my - 1)
end

function pui.divider_h(batch, x0, x1, y)
	batch:add(quad(x1 - x0, 1, C_TRIM), x0, y)
	local mx <const> = (x0 + x1) // 2
	batch:add(quad(3, 3, C_GOLD), mx - 1, y - 1)
end

function pui.choice_dots(batch, cx, y, total, active_pos)
	if total <= 1 then return end
	local x0 <const> = cx - ((total - 1) * 6) // 2
	for i = 1, total do
		local dx <const> = x0 + (i - 1) * 6
		batch:add(quad(3, 3, i == active_pos and C_GOLD_HI or C_TRIM), dx - 1, y)
	end
end

function pui.shadow_text(batch, ctx, font_id, size, text, x, y, w, h, fg, shadow, align)
	local a <const> = align or ALIGN_CV
	if shadow then
		batch:add(ctx:make_text(font_id, size, shadow, a, text, w, h), x, y + 1)
	end
	batch:add(ctx:make_text(font_id, size, fg, a, text, w, h), x, y)
end

function pui.outlined_text(batch, ctx, font_id, size, text, x, y, w, h, fg, outline, align)
	local a <const> = align or ALIGN_CV
	local oobj <const> = ctx:make_text(font_id, size, outline or C_INK, a, text, w, h)
	batch:add(oobj, x - 1, y)
	batch:add(oobj, x + 1, y)
	batch:add(oobj, x, y - 1)
	batch:add(oobj, x, y + 1)
	batch:add(ctx:make_text(font_id, size, fg, a, text, w, h), x, y)
end

-- Draw Style C button quad chrome only (returns fg, shadow) for 2-pass quad/text batching.
function pui.btn_chrome(batch, r, primary, hovered, active, disabled)
	if not r or r.w <= 0 or r.h <= 0 then return nil, nil end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	local fill, rim, bsh, fg
	if disabled then
		fill, rim, bsh, fg = 0xd0121628, 0xa03b4668, C_INK, C_DIM
	elseif primary then
		fill = hovered and C_PRI_HOV or C_PRI_FILL
		rim = hovered and C_GOLD_HI or C_GOLD
		bsh = C_GOLD_DK
		fg = C_PRI_TXT
	elseif active then
		fill = hovered and 0xff324486 or C_GEND_ON
		rim = C_GOLD_HI
		bsh = C_GOLD_DK
		fg = C_GOLD_HI
	else
		fill = hovered and C_SEC_HOV or C_SEC_FILL
		rim = hovered and C_GOLD_HI or C_SEC_RIM
		bsh = C_SEC_SH
		fg = C_TXT
	end
	rect_fill(batch, x, y, w, h, fill)
	rect_outline(batch, x, y, w, h, rim)
	if w > 4 and h > 4 then
		batch:add(quad(w - 2, 1, bsh), x + 1, y + h - 2)
		if primary or active then
			batch:add(quad(w - 4, 1, C_PRI_INNER), x + 2, y + 1)
		end
	end
	local tsh = C_INK
	if disabled then tsh = nil end
	return fg, tsh
end

-- Unified Style C button with optional pixel icon and calibrated text centering.
function pui.btn(batch, ctx, font_id, font_sz, r, label, primary, hovered, active, disabled, icon_name)
	local fg <const>, tsh <const> = pui.btn_chrome(batch, r, primary, hovered, active, disabled)
	if not fg then return end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	if icon_name and label and label ~= "" then
		local ico_w <const> = 16
		local gap <const> = 4
		local tw <const> = ctx:measure_width(font_id, font_sz, label)
		local tot <const> = math_min(w - 6, ico_w + gap + tw)
		local sx <const> = x + ((w - tot) // 2)
		icons.draw(batch, icon_name, sx, y, ico_w, h, 1, disabled and 0x70 or nil)
		local tx <const> = sx + ico_w + gap
		local avail <const> = x + w - tx - 2
		if avail > 4 then
			pui.shadow_text(batch, ctx, font_id, font_sz, label, tx, y, avail, h, fg, tsh, draw_mod.ALIGN_LV)
		end
	elseif icon_name then
		icons.draw(batch, icon_name, x, y, w, h, 1, disabled and 0x70 or nil)
	elseif label and label ~= "" then
		pui.shadow_text(batch, ctx, font_id, font_sz, label, x + 2, y, w - 4, h, fg, tsh, ALIGN_CV)
	end
end

-- Geometrically pixel-centered icon-only button (mask or full-color sprite).
function pui.icon_btn(batch, r, icon_name, is_mask, hovered, active, disabled, fg_col)
	if not r or r.w <= 0 or r.h <= 0 then return end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	local fill = disabled and 0xd0121628 or (active and C_GEND_ON or (hovered and C_SEC_HOV or C_SEC_FILL))
	local rim = disabled and 0xa03b4668 or (active and C_GOLD_HI or (hovered and C_GOLD_HI or C_TRIM))
	rect_fill(batch, x, y, w, h, fill)
	rect_outline(batch, x, y, w, h, rim)
	if w > 4 and h > 4 then
		batch:add(quad(w - 2, 1, C_SEC_SH), x + 1, y + h - 2)
	end
	if is_mask then
		local col <const> = fg_col or (disabled and C_DIM or (active and C_GOLD_HI or (hovered and C_GOLD_HI or C_TXT)))
		local msh = C_INK
		if disabled then msh = nil end
		icons.draw_mask(batch, icon_name, x, y, w, h, col, msh, 1)
	else
		icons.draw(batch, icon_name, x, y, w, h, 1, disabled and 0x70 or nil)
	end
end

-- Geometrically pixel-centered close ('x') button — zero font baseline drift.
function pui.icon_close(batch, r, hovered, on_parchment)
	if not r or r.w <= 0 or r.h <= 0 then return end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	local fill, rim, fg, sh
	if on_parchment then
		fill = hovered and 0xffc69a62 or 0xffd8be8e
		rim = hovered and C_SEAL or C_PARCH_RIM
		fg = hovered and C_PRI_TXT or C_PARCH_INK
		sh = nil
	else
		fill = hovered and C_PRI_HOV or 0xff222a4e
		rim = hovered and C_GOLD_HI or C_GOLD_DK
		fg = hovered and C_PRI_TXT or C_GOLD_HI
		sh = C_INK
	end
	rect_fill(batch, x, y, w, h, fill)
	rect_outline(batch, x, y, w, h, rim)
	local mask_name <const> = (w >= 26 and h >= 26) and "close" or "close_sm"
	icons.draw_mask(batch, mask_name, x, y, w, h, fg, sh, 1)
end

-- Crisp Style C progress bar (HP / MP / Carry / Decay).
function pui.bar(batch, x, y, w, h, frac, fill_col, bg_col, rim_col)
	if w <= 2 or h <= 2 then return end
	rect_fill(batch, x, y, w, h, bg_col or C_TROUGH)
	rect_outline(batch, x, y, w, h, rim_col or C_TRIM)
	local f = frac or 0
	if f < 0 then f = 0 elseif f > 1 then f = 1 end
	local fw <const> = math_floor((w - 2) * f + 0.5)
	if fw > 0 then
		rect_fill(batch, x + 1, y + 1, fw, h - 2, fill_col)
		if h >= 5 then
			-- Crisp 1px top highlight gleam
			rect_fill(batch, x + 1, y + 1, fw, 1, 0x38ffffff)
		end
	end
end

-- Compact status/tag badge pill.
function pui.badge(batch, ctx, font_id, font_sz, x, y, w, h, label, bg, rim, fg)
	if w <= 2 or h <= 2 then return end
	rect_fill(batch, x, y, w, h, bg or C_TROUGH)
	rect_outline(batch, x, y, w, h, rim or C_TRIM)
	if label and label ~= "" then
		pui.shadow_text(batch, ctx, font_id, font_sz, label, x + 1, y, w - 2, h, fg or C_TXT, C_INK, ALIGN_CV)
	end
end

-- Visual ON/OFF toggle pill (for Options menu).
function pui.toggle(batch, x, y, w, h, on, hovered)
	if w < 18 or h < 10 then return end
	local bg <const> = on and C_JADE_BG or C_TROUGH
	local rim <const> = hovered and C_GOLD_HI or (on and C_JADE or C_TRIM)
	rect_fill(batch, x, y, w, h, bg)
	rect_outline(batch, x, y, w, h, rim)
	local knob_w <const> = math_floor(h - 4)
	local kx <const> = on and (x + w - knob_w - 2) or (x + 2)
	rect_fill(batch, kx, y + 2, knob_w, h - 4, on and C_JADE or C_SUB)
	rect_outline(batch, kx, y + 2, knob_w, h - 4, C_INK)
end

-- Imperial gold vertical scrollbar.
function pui.scrollbar(batch, x, y, w, h, scroll, count, total)
	if not total or total <= 0 or count >= total or h < 12 then return end
	rect_fill(batch, x, y, w, h, 0xc00a0e1e)
	rect_outline(batch, x, y, w, h, 0xb048567c)
	local thumb_h <const> = math_floor(h * count / total)
	local th <const> = thumb_h < 14 and 14 or (thumb_h > h - 2 and (h - 2) or thumb_h)
	local max_sc <const> = total - count
	local frac <const> = max_sc > 0 and (scroll / max_sc) or 0
	local ty <const> = y + 1 + math_floor((h - 2 - th) * frac + 0.5)
	rect_fill(batch, x + 1, ty, w - 2, th, C_GOLD)
	if w >= 4 then
		rect_fill(batch, x + 1, ty, 1, th, C_GOLD_HI)
	end
end

-- Warm parchment scroll frame with protruding wooden/gold rollers & vermilion seal.
function pui.parchment_scroll(batch, ctx, font_id, r, seal_text, hide_seal)
	if not r or r.w <= 16 or r.h <= 24 then return end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	local roller_h <const> = 10
	local overhang <const> = 10
	-- Drop shadow behind scroll
	rect_fill(batch, x + 3, y + 4, w, h, 0x7004060c)
	-- Warm uniform parchment body with subtle aged top/bottom inner vignette (no harsh 55% split!)
	rect_fill(batch, x, y + roller_h - 2, w, h - (roller_h - 2) * 2, C_PARCH_HI)
	rect_fill(batch, x + 1, y + roller_h, w - 2, 10, 0x30c8a468)
	rect_fill(batch, x + 1, y + h - roller_h - 10, w - 2, 10, 0x38b89050)
	rect_outline(batch, x, y + roller_h - 2, w, h - (roller_h - 2) * 2, C_PARCH_RIM)
	if w > 12 and h > 32 then
		rect_outline(batch, x + 5, y + roller_h + 3, w - 10, h - (roller_h + 3) * 2, 0x70b89658)
	end
	-- Top & bottom wooden rollers with gold end caps
	for k = 1, 2 do
		local ry <const> = (k == 1) and y or (y + h - roller_h)
		local rx <const> = x - overhang
		local rw <const> = w + overhang * 2
		rect_fill(batch, rx - 1, ry - 1, rw + 2, roller_h + 2, C_INK)
		rect_fill(batch, rx, ry, rw, roller_h // 2, C_WOOD_HI)
		rect_fill(batch, rx, ry + roller_h // 2, rw, roller_h - roller_h // 2, C_WOOD_LO)
		rect_fill(batch, rx, ry + 1, rw, 1, 0x40ffe8b0)
		-- Gold end caps
		rect_fill(batch, rx, ry, 7, roller_h, C_GOLD)
		rect_fill(batch, rx + rw - 7, ry, 7, roller_h, C_GOLD)
		rect_outline(batch, rx, ry, 7, roller_h, C_GOLD_DK)
		rect_outline(batch, rx + rw - 7, ry, 7, roller_h, C_GOLD_DK)
		batch:add(quad(5, 2, C_GOLD_HI), rx + 1, ry + 1)
		batch:add(quad(5, 2, C_GOLD_HI), rx + rw - 6, ry + 1)
	end
	-- Vermilion ink seal stamp bottom-left (rendered cleanly inside Yoga seal_slot on Mockup 6B)
	if not hide_seal and seal_text and seal_text ~= "" and w >= 320 and h >= 170 then
		local sw <const> = 54
		local sh <const> = 18
		local sx <const> = x + 14
		local sy <const> = y + h - roller_h - sh - 9
		rect_fill(batch, sx, sy, sw, sh, 0x1cb82428)
		rect_outline(batch, sx, sy, sw, sh, C_SEAL)
		if font_id and font_id > 0 then
			batch:add(ctx:make_text(font_id, 10, C_SEAL, ALIGN_CV, seal_text, sw - 2, sh), sx + 1, sy)
		end
	end
end

-- Carved stone tombstone stele (death) or imperial gold ascension plaque (victory).
function pui.tombstone_stele(batch, x, y, w, h, is_ascended)
	if w < 40 or h < 40 then return end
	local arch <const> = math_min(22, w // 6)
	local body_hi <const> = is_ascended and 0xff3c2e14 or 0xff3b4358
	local body_lo <const> = is_ascended and 0xff261d0c or 0xff252b3b
	local rim <const> = is_ascended and C_GOLD_HI or 0xff94a2be
	local rim_dk <const> = is_ascended and C_GOLD_DK or 0xff161a26
	for row = 0, arch - 1 do
		local frac <const> = (arch - row) / arch
		local inset <const> = math_floor(arch * frac * frac)
		local rw <const> = w - inset * 2
		if rw > 4 then
			batch:add(quad(rw + 2, 1, C_INK), x + inset - 1, y + row)
			batch:add(quad(rw, 1, row == 0 and rim or body_hi), x + inset, y + row)
			batch:add(quad(2, 1, rim), x + inset, y + row)
			batch:add(quad(2, 1, rim_dk), x + inset + rw - 2, y + row)
		end
	end
	local by <const> = y + arch
	local bh <const> = h - arch
	local split <const> = math_floor(bh * 0.5)
	rect_fill(batch, x - 1, by, w + 2, bh + 1, C_INK)
	rect_fill(batch, x, by, w, split, body_hi)
	rect_fill(batch, x, by + split, w, bh - split, body_lo)
	batch:add(quad(2, bh, rim), x, by)
	batch:add(quad(2, bh, rim_dk), x + w - 2, by)
	batch:add(quad(w, 2, rim_dk), x, y + h - 2)
	-- Base plinth
	rect_fill(batch, x - 6, y + h - 6, w + 12, 8, rim_dk)
	rect_outline(batch, x - 6, y + h - 6, w + 12, 8, rim)
end

return pui
