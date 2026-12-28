-- Indigo-gold pixel-art UI and pointed hexagonal plaque primitives.
-- Designed to draw strictly on an integer-scaled pixel layer (batch:layer(s, ox, oy))
-- with zero steady-frame table allocations.
local math_floor <const> = math.floor
local math_max <const> = math.max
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

local C_HP_TOP      <const> = 0xffe44a58
local C_HP_BOT      <const> = 0xffa81e2c
local C_HP_LOW      <const> = 0xffff5868
local C_MP_TOP      <const> = 0xff4c88e8
local C_MP_BOT      <const> = 0xff224c9e

local C_JADE        <const> = 0xff6ee7a0
local C_JADE_BG     <const> = 0xee123026
local C_JADE_RIM    <const> = 0xff46b87c
local C_AMBER       <const> = 0xfff6c458
local C_AMBER_BG    <const> = 0xee3a2612
local C_AMBER_RIM   <const> = 0xffd89638
local C_CRIMSON     <const> = 0xffff6a7a
local C_CRIMSON_BG  <const> = 0xf24a121c
local C_CRIMSON_RIM <const> = 0xffe64656
local C_VIOLET      <const> = 0xffdca0ff
local C_VIOLET_BG   <const> = 0xee2c163a
local C_VIOLET_RIM  <const> = 0xffb26cd8
local C_CYAN        <const> = 0xff6ce2ff
local C_CYAN_BG     <const> = 0xee122c3c
local C_CYAN_RIM    <const> = 0xff46a8d0
local C_MUTED       <const> = 0xff7080aa
local C_DIS_BG      <const> = 0xd8101628
local C_DIS_RIM     <const> = 0xa038466a
local C_POPOVER     <const> = 0xf6101630
local C_KEY_TAG     <const> = 0xdcdce6ff
local C_BTN_BG      <const> = 0xeb1c264a
local C_BTN_HOV     <const> = 0xf22a3a6c
local C_BTN_RIM     <const> = 0xff6e84bc
local C_SUBTLE_BG   <const> = 0xd8121934
local C_SUBTLE_HOV  <const> = 0xe8202c56

local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local pui <const> = {
	INK = C_INK,
	BODY = C_BODY,
	BODY_LO = C_BODY_LO,
	GOLD = C_GOLD,
	GOLD_HI = C_GOLD_HI,
	GOLD_DK = C_GOLD_DK,
	TXT = C_TXT,
	SUB = C_SUB,
	FLANK = C_FLANK,
	TRIM = C_TRIM,
	TROUGH = C_TROUGH,
	HP_TOP = C_HP_TOP,
	HP_BOT = C_HP_BOT,
	HP_LOW = C_HP_LOW,
	MP_TOP = C_MP_TOP,
	MP_BOT = C_MP_BOT,
	JADE = C_JADE,
	JADE_BG = C_JADE_BG,
	JADE_RIM = C_JADE_RIM,
	AMBER = C_AMBER,
	AMBER_BG = C_AMBER_BG,
	AMBER_RIM = C_AMBER_RIM,
	CRIMSON = C_CRIMSON,
	CRIMSON_BG = C_CRIMSON_BG,
	CRIMSON_RIM = C_CRIMSON_RIM,
	VIOLET = C_VIOLET,
	VIOLET_BG = C_VIOLET_BG,
	VIOLET_RIM = C_VIOLET_RIM,
	CYAN = C_CYAN,
	CYAN_BG = C_CYAN_BG,
	CYAN_RIM = C_CYAN_RIM,
	MUTED = C_MUTED,
	POPOVER = C_POPOVER,
	PRI_FILL = C_PRI_FILL,
	PRI_TXT = C_PRI_TXT,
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

-- Crisp 7x7 pixel cloud-scroll gold corner ornament (云纹金角).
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

-- Shared portrait-less Style C speaker nameplate width helper (for declarative Yoga layout).
function pui.speaker_nameplate_width(ctx, ui_font, card_w, label)
	if not label or label == "" or not card_w or card_w < 60 or not ui_font or ui_font <= 0 then
		return 0
	end
	return math_min(card_w - 28, math_max(54, ctx:measure_width(ui_font, 11, label) + 16))
end

-- Style C portrait-less speaker nameplate tab drawn directly from its declarative Yoga rect
-- (plate_rect spans the 13px protruding top cap incl. 1px ink border; bottom 5px overlaps card border).
function pui.speaker_nameplate(batch, ctx, ui_font, plate_rect, label)
	if not label or label == "" or not plate_rect or plate_rect.w < 4 or plate_rect.h <= 0 then
		return
	end
	local tab_w <const> = plate_rect.w - 2
	local tab_x <const> = plate_rect.x + 1
	local tab_y <const> = plate_rect.y + 1
	rect_fill(batch, plate_rect.x, plate_rect.y, plate_rect.w, 18, C_INK)
	rect_fill(batch, tab_x, tab_y, tab_w, 16, C_BODY)
	batch:add(quad(tab_w, 1, C_GOLD_HI), tab_x, tab_y)
	batch:add(quad(tab_w, 1, C_GOLD_DK), tab_x, tab_y + 15)
	batch:add(quad(1, 16, C_GOLD), tab_x, tab_y)
	batch:add(quad(1, 16, C_GOLD), tab_x + tab_w - 1, tab_y)
	pui.shadow_text(batch, ctx, ui_font, 11, label, tab_x + 6, tab_y, tab_w - 12, 16, C_GOLD_HI, C_INK, ALIGN_CV)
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

pui.fill_rect = rect_fill
pui.outline_rect = rect_outline

function pui.btn(batch, ctx, r, label, hover_x, hover_y, ui_font, font_sz, style, enabled, corner_key)
	if not r or r.w <= 0 or r.h <= 0 then
		return
	end
	local en <const> = enabled ~= false
	local hov <const> = en and pt_in(hover_x, hover_y, r)
	local fill, rim, fg, inner
	if not en then
		fill, rim, fg = C_DIS_BG, C_DIS_RIM, C_MUTED
	elseif style == "primary" then
		fill = hov and C_PRI_HOV or C_PRI_FILL
		rim = hov and C_GOLD_HI or C_GOLD
		fg = C_PRI_TXT
		inner = C_PRI_INNER
	elseif style == "gold" then
		fill = hov and 0xff3a4d92 or C_GEND_ON
		rim = C_GOLD_HI
		fg = C_GOLD_HI
		inner = C_GOLD_DK
	elseif style == "amber" then
		fill = hov and 0xf24e3318 or C_AMBER_BG
		rim = hov and C_GOLD_HI or C_AMBER_RIM
		fg = C_AMBER
	elseif style == "violet" then
		fill = hov and 0xf23d1f52 or C_VIOLET_BG
		rim = hov and C_GOLD_HI or C_VIOLET_RIM
		fg = C_VIOLET
	elseif style == "danger" then
		fill = hov and 0xf6661a28 or C_CRIMSON_BG
		rim = hov and C_GOLD_HI or C_CRIMSON_RIM
		fg = C_CRIMSON
	elseif style == "subtle" then
		fill = hov and C_SUBTLE_HOV or C_SUBTLE_BG
		rim = hov and C_GOLD or C_TRIM
		fg = hov and C_TXT or C_SUB
	else
		fill = hov and C_BTN_HOV or C_BTN_BG
		rim = hov and C_GOLD_HI or C_BTN_RIM
		fg = C_TXT
	end
	local x <const>, y <const>, w <const>, h <const> = r.x, r.y, r.w, r.h
	rect_fill(batch, x - 1, y - 1, w + 2, h + 2, C_INK)
	rect_fill(batch, x + 1, y + 1, w - 2, h - 2, fill)
	rect_outline(batch, x, y, w, h, rim)
	if inner and w > 4 and h > 4 then
		rect_outline(batch, x + 1, y + 1, w - 2, h - 2, inner)
	elseif en and w > 4 and h > 4 then
		batch:add(quad(w - 2, 1, C_SEC_SH), x + 1, y + h - 2)
	end
	if label and label ~= "" then
		local ty <const> = (corner_key and h >= 32) and (y - 3) or y
		pui.shadow_text(batch, ctx, ui_font, font_sz, label, x + 2, ty, w - 4, h, fg, en and C_INK or nil, ALIGN_CV)
	end
	if corner_key and corner_key ~= "" and w >= 24 and h >= 22 then
		local kf <const> = (style == "primary") and C_GOLD_HI or C_KEY_TAG
		batch:add(ctx:make_text(ui_font, 10, kf, ALIGN_RV, corner_key, w - 6, 12), x + 2, y + h - 14)
	end
end

function pui.bar(batch, ctx, x, y, w, h, cur, maxv, fill_top, fill_bot, text, ui_font, font_sz, warn_rim)
	if w <= 2 or h <= 2 then
		return
	end
	rect_fill(batch, x, y, w, h, C_TROUGH)
	local inner_w <const> = w - 2
	local inner_h <const> = h - 2
	if maxv > 0 and cur > 0 and inner_w > 0 and inner_h > 0 then
		local ratio = cur / maxv
		if ratio > 1 then ratio = 1 end
		local fw <const> = math_floor(inner_w * ratio + 0.5)
		if fw > 0 then
			local top_h <const> = (inner_h >= 4) and math_floor(inner_h * 0.42) or 1
			rect_fill(batch, x + 1, y + 1, fw, top_h, fill_top)
			if inner_h > top_h then
				rect_fill(batch, x + 1, y + 1 + top_h, fw, inner_h - top_h, fill_bot)
			end
		end
	end
	rect_outline(batch, x, y, w, h, warn_rim or C_TRIM)
	if text and text ~= "" then
		pui.shadow_text(batch, ctx, ui_font, font_sz, text, x + 2, y, w - 4, h, C_TXT, C_INK, ALIGN_CV)
	end
end

function pui.badge(batch, ctx, x, y, w, h, label, bg, rim, fg, ui_font, font_sz, hovered)
	if w <= 2 or h <= 2 then
		return
	end
	rect_fill(batch, x - 1, y - 1, w + 2, h + 2, C_INK)
	rect_fill(batch, x + 1, y + 1, w - 2, h - 2, bg)
	rect_outline(batch, x, y, w, h, hovered and C_GOLD_HI or rim)
	if label and label ~= "" then
		pui.shadow_text(batch, ctx, ui_font, font_sz, label, x + 2, y, w - 4, h, fg, C_INK, ALIGN_CV)
	end
end

function pui.icon_menu(batch, cx, cy, col)
	local c <const> = col or C_TXT
	batch:add(quad(10, 2, C_INK), cx - 5, cy - 3)
	batch:add(quad(10, 1, c), cx - 5, cy - 4)
	batch:add(quad(10, 2, C_INK), cx - 5, cy)
	batch:add(quad(10, 1, c), cx - 5, cy - 1)
	batch:add(quad(10, 2, C_INK), cx - 5, cy + 3)
	batch:add(quad(10, 1, c), cx - 5, cy + 2)
end

-- Crisp 9x9 hand-pixelled diagonal quill/edit icon (100% pixel art, zero font dependency).
local EDIT_PTS <const> = {
	2, -4, 3, -3,
	1, -3, 2, -2,
	0, -2, 1, -1,
	-1, -1, 0, 0,
	-2, 0, -1, 1,
	-3, 1, -2, 2,
	-4, 2, -3, 3, -4, 3,
}
function pui.icon_edit(batch, cx, cy, col)
	local c <const> = col or C_GOLD_HI
	for i = 1, #EDIT_PTS, 2 do
		local px <const>, py <const> = cx + EDIT_PTS[i], cy + EDIT_PTS[i + 1]
		batch:add(quad(1, 1, C_INK), px, py + 1)
		batch:add(quad(1, 1, c), px, py)
	end
end

function pui.icon_pause(batch, cx, cy, col)
	local c <const> = col or C_TXT
	batch:add(quad(2, 8, C_INK), cx - 3, cy - 3)
	batch:add(quad(2, 8, c), cx - 3, cy - 4)
	batch:add(quad(2, 8, C_INK), cx + 1, cy - 3)
	batch:add(quad(2, 8, c), cx + 1, cy - 4)
end

function pui.icon_play(batch, cx, cy, col)
	local c <const> = col or C_AMBER
	for dy = -4, 4 do
		local span <const> = 4 - (dy < 0 and -dy or dy)
		local len <const> = span + 1
		batch:add(quad(len, 1, C_INK), cx - 2, cy + dy + 1)
		batch:add(quad(len, 1, c), cx - 2, cy + dy)
	end
end

-- Crisp pixel sun / dusk / crescent moon glyph matching calendar.c (06:00 dawn, 22:00 night).
function pui.icon_shichen(batch, cx, cy, hour)
	local h <const> = (hour or 12) % 24
	if h >= 6 and h < 18 then
		-- Daytime pixel sun
		batch:add(quad(4, 4, C_INK), cx - 2, cy - 1)
		batch:add(quad(4, 4, C_GOLD_HI), cx - 2, cy - 2)
		batch:add(quad(1, 2, C_GOLD), cx, cy - 5)
		batch:add(quad(1, 2, C_GOLD), cx, cy + 3)
		batch:add(quad(2, 1, C_GOLD), cx - 5, cy)
		batch:add(quad(2, 1, C_GOLD), cx + 3, cy)
		batch:add(quad(1, 1, C_GOLD), cx - 3, cy - 3)
		batch:add(quad(1, 1, C_GOLD), cx + 3, cy - 3)
		batch:add(quad(1, 1, C_GOLD), cx - 3, cy + 3)
		batch:add(quad(1, 1, C_GOLD), cx + 3, cy + 3)
	elseif h >= 18 and h < 22 then
		-- Dusk setting sun over horizon bar
		batch:add(quad(6, 3, 0xffff9642), cx - 3, cy - 2)
		batch:add(quad(4, 1, C_GOLD_HI), cx - 2, cy - 3)
		batch:add(quad(10, 1, C_GOLD), cx - 5, cy + 2)
		batch:add(quad(6, 1, C_GOLD_DK), cx - 3, cy + 4)
	else
		-- Night crescent moon
		local mc <const> = 0xffd8e6ff
		batch:add(quad(4, 1, mc), cx - 1, cy - 4)
		batch:add(quad(3, 1, mc), cx - 3, cy - 3)
		batch:add(quad(2, 1, mc), cx - 4, cy - 2)
		batch:add(quad(2, 3, mc), cx - 4, cy - 1)
		batch:add(quad(2, 1, mc), cx - 4, cy + 2)
		batch:add(quad(3, 1, mc), cx - 3, cy + 3)
		batch:add(quad(4, 1, mc), cx - 1, cy + 4)
		batch:add(quad(1, 1, C_GOLD_HI), cx + 3, cy - 2)
	end
end

return pui
