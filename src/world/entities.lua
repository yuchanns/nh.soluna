-- Displayed entity badges (monsters, pets, items, traps), hovered-tile highlight, and getpos cursor.
local math_floor <const> = math.floor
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
local project <const> = coords.project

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

local Entities <const> = {}
Entities.__index = Entities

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

function Entities:draw(batch, world, view, hover_tx, hover_ty, curs_tx, curs_ty)
	local sx <const>, sy <const>, scale <const> = view.sx, view.sy, view.scale
	local cx <const>, cy <const> = view.cam_x, view.cam_y
	local vw_px <const>, vh_px <const> = view.vw * scale, view.vh * scale

	if hover_tx and hover_ty and not (hover_tx == curs_tx and hover_ty == curs_ty) then
		local su <const>, sv <const> = project(hover_tx, hover_ty, 0.02)
		local px <const> = sx + math_floor((su - cx) * scale)
		local py <const> = sy + math_floor((sv - cy) * scale)
		local hw <const> = 14 * scale
		local hh <const> = 7 * scale
		batch:add(matquad.quad(hw * 2, hh * 2, 0x38e5c07b), px - hw, py - hh)
		draw_outline(batch, px - hw, py - hh, hw * 2, hh * 2, 0xcce5c07b)
	end

	local entities <const> = world.entities
	if entities and #entities > 0 then
		local vis <const> = world.vis
		local color_for <const> = palette.color_for
		local ent_sz <const> = scale >= 2 and 24 or 18
		local item_sz <const> = scale >= 2 and 18 or 14
		local ent_font <const> = scale >= 2 and 16 or 12
		local item_font <const> = scale >= 2 and 13 or 10

		for i = 1, #entities do
			local e <const> = entities[i]
			local ex <const>, ey <const> = e.x, e.y
			local kind <const> = e.kind
			local su <const>, sv <const> = project(ex, ey, (kind == 3 or kind == 4) and 0.06 or 0.35)
			local px <const> = sx + math_floor((su - cx) * scale)
			local py <const> = sy + math_floor((sv - cy) * scale)
			if px >= sx - 32 and px <= sx + vw_px + 32 and py >= sy - 32 and py <= sy + vh_px + 32 then
				local ch <const> = e.ch
				local glyph <const> = (ch and ch > 32 and ch < 127) and ASCII_GLYPHS[ch] or "?"
				if kind == 2 then
					local r <const> = ent_sz // 2
					batch:add(matquad.quad(ent_sz, 3, 0x70000000), px - r, py + r - 1)
					batch:add(matquad.quad(ent_sz, ent_sz, 0xd8102a22), px - r, py - r)
					draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xff7ae8b8)
					local blk <const> = self:_get_block(ent_font, 0xff98f5c8)
					batch:add(blk(glyph, ent_sz, ent_sz), px - r, py - r)
				elseif kind == 1 then
					local r <const> = ent_sz // 2
					local fg <const> = color_for(e.color)
					batch:add(matquad.quad(ent_sz, 3, 0x70000000), px - r, py + r - 1)
					batch:add(matquad.quad(ent_sz, ent_sz, 0xd82a1218), px - r, py - r)
					draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xffe06c75)
					local blk <const> = self:_get_block(ent_font, fg)
					batch:add(blk(glyph, ent_sz, ent_sz), px - r, py - r)
				elseif kind == 4 then
					local v <const> = vis[ey * MAP_W + ex + 1] or 0
					local r <const> = item_sz // 2
					local bg <const> = (v == 2) and 0xd82c180a or 0xc422140c
					local bd <const> = (v == 2) and 0xffffa644 or 0xd8e08a38
					local fg <const> = color_for(e.color)
					batch:add(matquad.quad(item_sz, item_sz, bg), px - r, py - r)
					draw_outline(batch, px - r, py - r, item_sz, item_sz, bd)
					local blk <const> = self:_get_block(item_font, fg)
					batch:add(blk(glyph, item_sz, item_sz), px - r, py - r)
				else
					local v <const> = vis[ey * MAP_W + ex + 1] or 0
					local r <const> = item_sz // 2
					local bg <const> = (v == 2) and 0xcc221c12 or 0x80181a24
					local bd <const> = (v == 2) and 0xffe5c07b or 0x886b7488
					local fg <const> = (v == 2) and color_for(e.color) or 0xff9aa5bc
					batch:add(matquad.quad(item_sz, item_sz, bg), px - r, py - r)
					draw_outline(batch, px - r, py - r, item_sz, item_sz, bd)
					local blk <const> = self:_get_block(item_font, fg)
					batch:add(blk(glyph, item_sz, item_sz), px - r, py - r)
				end
			end
		end
	end

	-- Keyboard targeting cursor (; look / browse_map / travel), drawn above fog & entities.
	if curs_tx and curs_ty then
		local su <const>, sv <const> = project(curs_tx, curs_ty, 0.04)
		local px <const> = sx + math_floor((su - cx) * scale)
		local py <const> = sy + math_floor((sv - cy) * scale)
		local hw <const> = 16 * scale
		local hh <const> = 8 * scale
		batch:add(matquad.quad(hw * 2, hh * 2, 0x3861e8ff), px - hw, py - hh)
		draw_outline(batch, px - hw - 1, py - hh - 1, hw * 2 + 2, hh * 2 + 2, 0xff0a1420)
		draw_outline(batch, px - hw, py - hh, hw * 2, hh * 2, 0xff7ae8ff)
		draw_outline(batch, px - hw + 1, py - hh + 1, hw * 2 - 2, hh * 2 - 2, 0xffe0fbff)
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
