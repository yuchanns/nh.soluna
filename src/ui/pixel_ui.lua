-- Locked Style C (Indigo-Gold Pixel Art) + Pointed Hexagonal Plaque (Shape 1) primitives.
-- Designed to draw strictly on an integer-scaled pixel layer (batch:layer(s, ox, oy))
-- with zero steady-frame table allocations.
local math_floor <const> = math.floor
local math_min <const> = math.min
local require <const> = require

local matquad <const> = require "soluna.material.quad"
local draw_mod <const> = require "ui.draw"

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

local pui <const> = {
	INK = C_INK,
	GOLD = C_GOLD,
	GOLD_HI = C_GOLD_HI,
	GOLD_DK = C_GOLD_DK,
	TXT = C_TXT,
	SUB = C_SUB,
	FLANK = C_FLANK,
	TRIM = C_TRIM,
	TROUGH = C_TROUGH,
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

-- Crisp 7x7 pixel cloud-scroll gold corner ornament (云纹金角) matching Style C.
local CLOUD_PTS <const> = {
	0, 0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6, 0,
	0, 1, 0, 2, 0, 3, 0, 4, 0, 5, 0, 6,
	6, 1, 6, 2, 5, 2, 4, 2, 3, 2, 2, 2, 2, 3, 2, 4, 3, 4, 4, 4,
	1, 6, 2, 6,
}
local CLOUD_N <const> = #CLOUD_PTS

local function draw_corner(batch, ox, oy, sx, sy)
	for i = 1, CLOUD_N, 2 do
		local dx <const> = CLOUD_PTS[i]
		local dy <const> = CLOUD_PTS[i + 1]
		local col <const> = (dx == 0 or dy == 0) and C_GOLD_HI or C_GOLD
		batch:add(quad(1, 1, col), ox + sx * dx, oy + sy * dy)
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

-- Locked Shape 1: Pointed Hexagonal Pixel Plaque (尖角六边像素牌匾)
-- Draws crisp 45-degree pixel-stepped pointed tips on left & right with zero anti-alias blur.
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
	local esc <const> = ctx:esc(text)
	if shadow then
		local sblk <const> = ctx:block(font_id, size, shadow, align or ALIGN_CV)
		batch:add(sblk(esc, w, h), x, y + 1)
	end
	local blk <const> = ctx:block(font_id, size, fg, align or ALIGN_CV)
	batch:add(blk(esc, w, h), x, y)
end

function pui.outlined_text(batch, ctx, font_id, size, text, x, y, w, h, fg, outline, align)
	local esc <const> = ctx:esc(text)
	local oblk <const> = ctx:block(font_id, size, outline or C_INK, align or ALIGN_CV)
	batch:add(oblk(esc, w, h), x - 1, y)
	batch:add(oblk(esc, w, h), x + 1, y)
	batch:add(oblk(esc, w, h), x, y - 1)
	batch:add(oblk(esc, w, h), x, y + 1)
	local blk <const> = ctx:block(font_id, size, fg, align or ALIGN_CV)
	batch:add(blk(esc, w, h), x, y)
end

return pui
