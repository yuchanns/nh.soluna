-- Displayed entity badges (monsters, pets, items, traps), isometric getpos targeting
-- reticle with sightline guide, and desktop hover tile highlight.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_char <const> = string.char
local table_create <const> = table.create

local font <const> = require "soluna.font"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local lang <const> = require "core.language"
local palette <const> = require "nh.palette"
local coords <const> = require "world.coords"

global <const> none

local MAP_W <const> = coords.MAP_W
local project_rot <const> = coords.project_rot

local ASCII_GLYPHS <const> = table_create(126, 0)
for c = 33, 126 do
	ASCII_GLYPHS[c] = (c == 91) and "[[" or string_char(c)
end

local function draw_outline(batch, x, y, w, h, col)
	batch:add(matquad.quad(w, 1, col), x, y)
	batch:add(matquad.quad(w, 1, col), x, y + h - 1)
	batch:add(matquad.quad(1, h, col), x, y)
	batch:add(matquad.quad(1, h, col), x + w - 1, y)
end

-- Pixel-stepped line connecting two rotated isometric tile corners.
local function draw_pixel_edge(batch, x0, y0, x1, y1, col, shadow_col)
	local dx <const>, dy <const> = x1 - x0, y1 - y0
	local steps <const> = math_max(1, math_floor(math_max(math_abs(dx), math_abs(dy)) * 0.5 + 0.5))
	for i = 0, steps do
		local t <const> = i / steps
		local px <const> = math_floor(x0 + dx * t + 0.5)
		local py <const> = math_floor(y0 + dy * t + 0.5)
		if shadow_col then
			batch:add(matquad.quad(2, 2, shadow_col), px - 1, py)
		end
		batch:add(matquad.quad(2, 2, col), px - 1, py - 1)
	end
end

local function draw_rotated_tile(batch, tx, ty, vw, vh, cwx, cwy, ca, sa, ps, rim_col, shadow_col, rad)
	local r <const> = rad or 0.46
	local x0 <const>, y0 <const> = project_rot(tx - r, ty - r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x1 <const>, y1 <const> = project_rot(tx + r, ty - r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x2 <const>, y2 <const> = project_rot(tx + r, ty + r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x3 <const>, y3 <const> = project_rot(tx - r, ty + r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	draw_pixel_edge(batch, x0, y0, x1, y1, rim_col, shadow_col)
	draw_pixel_edge(batch, x1, y1, x2, y2, rim_col, shadow_col)
	draw_pixel_edge(batch, x2, y2, x3, y3, rim_col, shadow_col)
	draw_pixel_edge(batch, x3, y3, x0, y0, rim_col, shadow_col)
end

-- Dotted pixel sightline from hero to target tile during getpos aiming.
local function draw_sightline(batch, hx, hy, tx, ty, vw, vh, cwx, cwy, ca, sa, ps)
	local x0 <const>, y0 <const> = project_rot(hx, hy, 0.10, vw, vh, cwx, cwy, ca, sa, ps)
	local x1 <const>, y1 <const> = project_rot(tx, ty, 0.10, vw, vh, cwx, cwy, ca, sa, ps)
	local dx <const>, dy <const> = x1 - x0, y1 - y0
	local dist <const> = math_max(math_abs(dx), math_abs(dy))
	local n <const> = math_min(28, math_floor(dist / 7))
	if n < 2 then return end
	for i = 1, n - 1 do
		local t <const> = i / n
		local px <const> = math_floor(x0 + dx * t + 0.5)
		local py <const> = math_floor(y0 + dy * t + 0.5)
		batch:add(matquad.quad(2, 2, 0xc0080a14), px, py + 1)
		batch:add(matquad.quad(2, 2, 0xc8f4ca5c), px - 1, py - 1)
	end
end

-- Style C gold-and-cyan pixel targeting reticle with corner ticks and center crosshair.
local function draw_targeting_reticle(batch, tx, ty, vw, vh, cwx, cwy, ca, sa, ps)
	draw_rotated_tile(batch, tx, ty, vw, vh, cwx, cwy, ca, sa, ps, 0xff7ae8ff, 0xd8080a14, 0.47)
	draw_rotated_tile(batch, tx, ty, vw, vh, cwx, cwy, ca, sa, ps, 0xfff4ca5c, nil, 0.34)
	local cx <const>, cy <const> = project_rot(tx, ty, 0.06, vw, vh, cwx, cwy, ca, sa, ps)
	local ix <const>, iy <const> = math_floor(cx + 0.5), math_floor(cy + 0.5)
	-- Crosshair arms (pixel-crisp 1px ink shadow + bright gold-white core)
	batch:add(matquad.quad(5, 2, 0xd8080a14), ix - 7, iy)
	batch:add(matquad.quad(5, 2, 0xd8080a14), ix + 3, iy)
	batch:add(matquad.quad(2, 5, 0xd8080a14), ix, iy - 7)
	batch:add(matquad.quad(2, 5, 0xd8080a14), ix, iy + 3)
	batch:add(matquad.quad(5, 1, 0xffffeca2), ix - 7, iy)
	batch:add(matquad.quad(5, 1, 0xffffeca2), ix + 3, iy)
	batch:add(matquad.quad(1, 5, 0xffffeca2), ix, iy - 7)
	batch:add(matquad.quad(1, 5, 0xffffeca2), ix, iy + 3)
	-- Bright cyan center pip
	batch:add(matquad.quad(2, 2, 0xff7ae8ff), ix - 1, iy - 1)
end

local Entities <const> = {}
Entities.__index = Entities

local function entity_hidden(kind, ex, ey, world_vis, vis)
	local idx <const> = ey * MAP_W + ex + 1
	local cell_vis <const> = vis[idx] or 0
	local wvis <const> = world_vis[idx] or 0
	local hide <const> = (wvis > 0 and cell_vis == 0)
		or ((kind == 1 or kind == 2) and wvis == 2 and cell_vis < 2)
	return hide, cell_vis
end

local function entity_screen_box(kind, ex, ey, sx, sy, scale, vw, vh, cwx, cwy, ca, sa, ps, ent_sz, item_sz)
	local is_low <const> = (kind == 3 or kind == 4)
	local su <const>, sv <const> = project_rot(ex, ey, is_low and 0.06 or 0.35, vw, vh, cwx, cwy, ca, sa, ps)
	local px <const> = sx + math_floor(su * scale)
	local py <const> = sy + math_floor(sv * scale)
	local sz <const> = is_low and item_sz or ent_sz
	return px, py, sz
end

-- Screen-space hit-test matching the exact visible badges drawn by Entities:draw().
-- Prioritizes monsters/pets over items/traps, then closest center, then foreground py.
function Entities:pick_at(mx, my, world, view, active_vis)
	local entities <const> = world and world.entities or nil
	if not entities or #entities == 0 then
		return nil, nil
	end
	local sx <const>, sy <const>, scale <const> = view.sx, view.sy, view.scale
	local ps <const> = view.proj_scale or 1.0
	local eff_zoom <const> = scale * ps
	local vw <const>, vh <const> = view.vw, view.vh
	local cwx <const>, cwy <const> = view.cam_wx, view.cam_wy
	local ca <const>, sa <const> = view.ca, view.sa
	local world_vis <const> = world.vis
	local vis <const> = active_vis or world_vis
	local ent_sz <const> = eff_zoom >= 2 and 24 or 18
	local item_sz <const> = eff_zoom >= 2 and 18 or 14

	local best_x, best_y = nil, nil
	local best_tier = 0
	local best_d2 = 1e18
	local best_py = -1e9

	for i = 1, #entities do
		local e <const> = entities[i]
		local ex <const>, ey <const> = e.x, e.y
		local kind <const> = e.kind
		local hide <const> = entity_hidden(kind, ex, ey, world_vis, vis)
		if not hide then
			local px <const>, py <const>, sz <const> = entity_screen_box(
				kind, ex, ey, sx, sy, scale, vw, vh, cwx, cwy, ca, sa, ps, ent_sz, item_sz)
			local r <const> = sz // 2
			local x0 <const> = px - r
			local y0 <const> = py - r
			if mx >= x0 and mx < x0 + sz and my >= y0 and my < y0 + sz then
				local tier <const> = (kind == 1 or kind == 2) and 2 or 1
				local dx <const> = mx - px
				local dy <const> = my - py
				local d2 <const> = dx * dx + dy * dy
				if tier > best_tier
					or (tier == best_tier and (d2 < best_d2 or (d2 == best_d2 and py >= best_py))) then
					best_tier = tier
					best_d2 = d2
					best_py = py
					best_x = ex
					best_y = ey
				end
			end
		end
	end
	return best_x, best_y
end

function Entities:_get_block(size, color)
	local fid <const> = lang.mono_font_id()
	if fid ~= self._font_id then
		self._blocks = table_create(0, 16)
		self._font_id = fid
	end
	local key_b <const> = size * 4294967296 + color
	local blk = self._blocks[key_b]
	if not blk then
		blk = mattext.block(self._fontcobj, fid, size, color, "CV")
		self._blocks[key_b] = blk
	end
	return blk
end

function Entities:draw(batch, world, view, curs_tx, curs_ty, active_vis, hero_x, hero_y, hover_tx, hover_ty, hover_col)
	local sx <const>, sy <const>, scale <const> = view.sx, view.sy, view.scale
	local ps <const> = view.proj_scale or 1.0
	local eff_zoom <const> = scale * ps
	local vw <const>, vh <const> = view.vw, view.vh
	local cwx <const>, cwy <const> = view.cam_wx, view.cam_wy
	local ca <const>, sa <const> = view.ca, view.sa
	local vw_px <const>, vh_px <const> = vw * scale, vh * scale

	local entities <const> = world.entities
	if entities and #entities > 0 then
		local world_vis <const> = world.vis
		local vis <const> = active_vis or world_vis
		local color_for <const> = palette.color_for
		local ent_sz <const> = eff_zoom >= 2 and 24 or 18
		local item_sz <const> = eff_zoom >= 2 and 18 or 14
		local ent_font <const> = eff_zoom >= 2 and 16 or 12
		local item_font <const> = eff_zoom >= 2 and 13 or 10

		for i = 1, #entities do
			local e <const> = entities[i]
			local ex <const>, ey <const> = e.x, e.y
			local kind <const> = e.kind
			local hide <const>, cell_vis <const> = entity_hidden(kind, ex, ey, world_vis, vis)
			if not hide then
				local px <const>, py <const>, sz <const> = entity_screen_box(
					kind, ex, ey, sx, sy, scale, vw, vh, cwx, cwy, ca, sa, ps, ent_sz, item_sz)
				if px >= sx - 32 and px <= sx + vw_px + 32 and py >= sy - 32 and py <= sy + vh_px + 32 then
					local ch <const> = e.ch
					local glyph <const> = (ch and ch > 32 and ch < 127) and ASCII_GLYPHS[ch] or "?"
					local r <const> = sz // 2
					if kind == 2 then
						batch:add(matquad.quad(sz, 3, 0x70000000), px - r, py + r - 1)
						batch:add(matquad.quad(sz, sz, 0xd8102a22), px - r, py - r)
						draw_outline(batch, px - r, py - r, sz, sz, 0xff7ae8b8)
						local blk <const> = self:_get_block(ent_font, 0xff98f5c8)
						batch:add(blk(glyph, sz, sz), px - r, py - r)
					elseif kind == 1 then
						local fg <const> = color_for(e.color)
						batch:add(matquad.quad(sz, 3, 0x70000000), px - r, py + r - 1)
						batch:add(matquad.quad(sz, sz, 0xd82a1218), px - r, py - r)
						draw_outline(batch, px - r, py - r, sz, sz, 0xffe06c75)
						local blk <const> = self:_get_block(ent_font, fg)
						batch:add(blk(glyph, sz, sz), px - r, py - r)
					else
						local seen <const> = cell_vis == 2
						local bg, bd, fg
						if kind == 4 then
							bg = seen and 0xd82c180a or 0xc422140c
							bd = seen and 0xffffa644 or 0xd8e08a38
							fg = color_for(e.color)
						else
							bg = seen and 0xcc221c12 or 0x80181a24
							bd = seen and 0xffe5c07b or 0x886b7488
							fg = seen and color_for(e.color) or 0xff9aa5bc
						end
						batch:add(matquad.quad(sz, sz, bg), px - r, py - r)
						draw_outline(batch, px - r, py - r, sz, sz, bd)
						local blk <const> = self:_get_block(item_font, fg)
						batch:add(blk(glyph, sz, sz), px - r, py - r)
					end
				end
			end
		end
	end

	-- Desktop hovered tile highlight + rotated tile-aligned targeting reticle (; look / travel / getpos).
	local draw_hover <const> = hover_tx ~= nil and hover_ty ~= nil
		and (hover_tx ~= curs_tx or hover_ty ~= curs_ty)
	if draw_hover or (curs_tx and curs_ty) then
		batch:layer(scale, sx, sy)
		if draw_hover then
			draw_rotated_tile(batch, hover_tx, hover_ty, vw, vh, cwx, cwy, ca, sa, ps, hover_col or 0xa0f4ca5c, 0x80080a14, 0.44)
		end
		if curs_tx and curs_ty then
			if hero_x and hero_y and (math_abs(curs_tx - hero_x) + math_abs(curs_ty - hero_y) >= 1) then
				draw_sightline(batch, hero_x, hero_y, curs_tx, curs_ty, vw, vh, cwx, cwy, ca, sa, ps)
			end
			draw_targeting_reticle(batch, curs_tx, curs_ty, vw, vh, cwx, cwy, ca, sa, ps)
		end
		batch:layer()
	end
end

local entities_mod <const> = {}

function entities_mod.new()
	local self <const> = setmetatable(table_create(0, 3), Entities)
	self._fontcobj = font.cobj()
	self._font_id = nil
	self._blocks = table_create(0, 16)
	return self
end

return entities_mod
