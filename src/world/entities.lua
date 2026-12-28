-- 2.5D pixel-art world entity renderer (monsters, pets, NPCs, items, piles, containers,
-- corpses, statues, known traps) and rotated isometric tile diamond hover/getpos highlight.
-- Replaces all legacy ASCII letter squares ('f', '(', '!', '?', '^', ')') with crisp
-- hand-pixelled sprites from ui.pixel_icons (zero extra textures, zero steady-frame allocs).
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local font <const> = require "soluna.font"
local matquad <const> = require "soluna.material.quad"
local mattext <const> = require "soluna.material.text"
local lang <const> = require "core.language"
local coords <const> = require "world.coords"
local icons <const> = require "ui.pixel_icons"

global <const> none

local MAP_W <const> = coords.MAP_W
local project_rot <const> = coords.project_rot
local quad <const> = matquad.quad

-- Entity flag bits matching clibs/nhbridge/nh_runtime.h NHRT_EFLAG_*
local EF_PILE       <const> = 2
local EF_CONTAINER  <const> = 4
local EF_CORPSE     <const> = 8
local EF_STATUE     <const> = 16
local EF_SHOPKEEPER <const> = 32
local EF_PEACEFUL   <const> = 64
local EF_DETECTED   <const> = 128

-- Pre-cached short stack count labels ('x2'..'x99', '99+') to guarantee 0 frame allocs.
local COUNT_LABELS <const> = table_create(100, 0)
for i = 2, 99 do
	COUNT_LABELS[i] = "x" .. i
end
local COUNT_CAP_LABEL <const> = "99+"

local function draw_outline(batch, x, y, w, h, col)
	batch:add(quad(w, 1, col), x, y)
	batch:add(quad(w, 1, col), x, y + h - 1)
	batch:add(quad(1, h, col), x, y)
	batch:add(quad(1, h, col), x + w - 1, y)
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
			batch:add(quad(2, 2, shadow_col), px - 1, py)
		end
		batch:add(quad(2, 2, col), px - 1, py - 1)
	end
end

local function draw_rotated_tile(batch, tx, ty, vw, vh, cwx, cwy, ca, sa, ps, rim_col, shadow_col)
	local r <const> = 0.46
	local x0 <const>, y0 <const> = project_rot(tx - r, ty - r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x1 <const>, y1 <const> = project_rot(tx + r, ty - r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x2 <const>, y2 <const> = project_rot(tx + r, ty + r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	local x3 <const>, y3 <const> = project_rot(tx - r, ty + r, 0.04, vw, vh, cwx, cwy, ca, sa, ps)
	draw_pixel_edge(batch, x0, y0, x1, y1, rim_col, shadow_col)
	draw_pixel_edge(batch, x1, y1, x2, y2, rim_col, shadow_col)
	draw_pixel_edge(batch, x2, y2, x3, y3, rim_col, shadow_col)
	draw_pixel_edge(batch, x3, y3, x0, y0, rim_col, shadow_col)
end

-- Grounded pixel oval shadow beneath an entity badge.
local function draw_ground_shadow(batch, cx, by, w)
	local w2 <const> = math_max(6, w - 4)
	batch:add(quad(w, 2, 0x6004060c), cx - (w // 2), by)
	batch:add(quad(w2, 2, 0x4004060c), cx - (w2 // 2), by + 2)
end

local Entities <const> = {}
Entities.__index = Entities

function Entities:_get_count_block(color)
	local fid <const> = lang.mono_font_id()
	if fid ~= self._font_id then
		self._blocks = table_create(0, 8)
		self._font_id = fid
	end
	local blk = self._blocks[color]
	if not blk then
		blk = mattext.block(self._fontcobj, fid, 10, color, "CV")
		self._blocks[color] = blk
	end
	return blk
end

function Entities:draw(batch, world, view, curs_tx, curs_ty, active_vis, hover_tx, hover_ty)
	local sx <const>, sy <const>, scale <const> = view.sx, view.sy, view.scale
	local ps <const> = view.proj_scale or 1.0
	local eff_zoom <const> = scale * ps
	local vw <const>, vh <const> = view.vw, view.vh
	local cwx <const>, cwy <const> = view.cam_wx, view.cam_wy
	local ca <const>, sa <const> = view.ca, view.sa
	local vw_px <const>, vh_px <const> = vw * scale, vh * scale

	-- Hover tile rotated isometric diamond (warm gold), drawn beneath entities.
	if hover_tx and hover_ty and not (curs_tx == hover_tx and curs_ty == hover_ty) then
		batch:layer(scale, sx, sy)
		draw_rotated_tile(batch, hover_tx, hover_ty, vw, vh, cwx, cwy, ca, sa, ps, 0xd8f4ca5c, 0x80080a14)
		batch:layer()
	end

	local entities <const> = world.entities
	if entities and #entities > 0 then
		local world_vis <const> = world.vis
		local vis <const> = active_vis or world_vis
		local big <const> = eff_zoom >= 2.2
		local ico_scale <const> = big and 2 or 1
		local ent_sz <const> = big and 36 or 22
		local item_sz <const> = big and 30 or 20

		for i = 1, #entities do
			local e <const> = entities[i]
			local ex <const>, ey <const> = e.x, e.y
			local kind <const> = e.kind
			local idx <const> = ey * MAP_W + ex + 1
			local cell_vis <const> = vis[idx] or 0
			local wvis <const> = world_vis[idx] or 0
			local is_creature <const> = (kind == 1 or kind == 2 or kind == 5)
			local hide <const> = (wvis > 0 and cell_vis == 0 and kind ~= 6)
				or (is_creature and wvis == 2 and cell_vis < 2)
			if not hide then
				local z_off <const> = (kind == 3 or kind == 4) and 0.08 or 0.36
				local su <const>, sv <const> = project_rot(ex, ey, z_off, vw, vh, cwx, cwy, ca, sa, ps)
				local px <const> = sx + math_floor(su * scale)
				local py <const> = sy + math_floor(sv * scale)
				if px >= sx - 40 and px <= sx + vw_px + 40 and py >= sy - 40 and py <= sy + vh_px + 40 then
					local flags <const> = e.flags or 0
					local ch <const> = e.ch or 0
					if kind == 2 then
						-- Pet: emerald frame + pet pixel sprite + jade heart corner badge
						local r <const> = ent_sz // 2
						draw_ground_shadow(batch, px, py + r - 1, ent_sz - 2)
						batch:add(quad(ent_sz + 2, ent_sz + 2, 0xc8060a12), px - r - 1, py - r - 1)
						batch:add(quad(ent_sz, ent_sz, 0xe4122e24), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xff62e0a8)
						icons.draw(batch, icons.pet_key(ch), px - r, py - r, ent_sz, ent_sz, ico_scale)
						-- Tiny jade heart badge top-right
						icons.draw_mask(batch, "heart", px + r - 8, py - r - 1, 9, 8, 0xff62e0a8, 0xff080a14, 1)
					elseif kind == 5 or (kind == 1 and ((flags & (EF_PEACEFUL | EF_SHOPKEEPER)) ~= 0)) then
						-- Peaceful NPC / Shopkeeper: warm gold/teal frame
						local is_shk <const> = (flags & EF_SHOPKEEPER) ~= 0
						local r <const> = ent_sz // 2
						draw_ground_shadow(batch, px, py + r - 1, ent_sz - 2)
						batch:add(quad(ent_sz + 2, ent_sz + 2, 0xc8060a12), px - r - 1, py - r - 1)
						batch:add(quad(ent_sz, ent_sz, is_shk and 0xe42e2412 or 0xe414283c), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, is_shk and 0xfff4ca5c or 0xff7ae8ff)
						icons.draw(batch, is_shk and "shopkeeper" or "npc", px - r, py - r, ent_sz, ent_sz, ico_scale)
					elseif kind == 1 then
						-- Hostile monster: deep crimson frame + monster pixel sprite
						local r <const> = ent_sz // 2
						draw_ground_shadow(batch, px, py + r - 1, ent_sz - 2)
						batch:add(quad(ent_sz + 2, ent_sz + 2, 0xc8060a12), px - r - 1, py - r - 1)
						batch:add(quad(ent_sz, ent_sz, 0xe8321218), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xfff0646c)
						icons.draw(batch, "monster", px - r, py - r, ent_sz, ent_sz, ico_scale)
					elseif kind == 6 or ((flags & EF_DETECTED) ~= 0 and cell_vis < 2) then
						-- Unknown / Telepathy / Detected silhouette: violet arcane badge
						local r <const> = ent_sz // 2
						batch:add(quad(ent_sz + 2, ent_sz + 2, 0xb0060a12), px - r - 1, py - r - 1)
						batch:add(quad(ent_sz, ent_sz, 0xd8281844), px - r, py - r)
						draw_outline(batch, px - r, py - r, ent_sz, ent_sz, 0xffc888ff)
						icons.draw(batch, "unknown", px - r, py - r, ent_sz, ent_sz, ico_scale)
					elseif kind == 4 then
						-- Known trap: amber warning emblem (only revealed traps appear in world.entities)
						local seen <const> = cell_vis == 2
						local r <const> = item_sz // 2
						batch:add(quad(item_sz + 2, item_sz + 2, 0xb0080a12), px - r - 1, py - r - 1)
						batch:add(quad(item_sz, item_sz, seen and 0xd8321c0c or 0x9824160e), px - r, py - r)
						draw_outline(batch, px - r, py - r, item_sz, item_sz, seen and 0xffffa644 or 0xa8c87e34)
						local trap_alpha = nil
						if not seen then trap_alpha = 0xa8 end
						icons.draw(batch, "trap", px - r, py - r, item_sz, item_sz, ico_scale, trap_alpha)
					else
						-- Floor item / pile / container / corpse / statue (all 18 NetHack classes)
						local seen <const> = cell_vis == 2
						local r <const> = item_sz // 2
						local ico_name <const> = (e.oclass and e.oclass > 0)
							and icons.oclass_key(e.oclass, flags)
							or ((flags & EF_CONTAINER) ~= 0 and "chest"
								or ((flags & EF_CORPSE) ~= 0 and "corpse"
								or ((flags & EF_STATUE) ~= 0 and "statue" or icons.sym_key(ch))))
						if seen then
							draw_ground_shadow(batch, px, py + r - 1, item_sz - 4)
						end
						batch:add(quad(item_sz + 2, item_sz + 2, seen and 0xa8080a14 or 0x60080a14), px - r - 1, py - r - 1)
						batch:add(quad(item_sz, item_sz, seen and 0xd41a1d32 or 0x80141724), px - r, py - r)
						local rim <const> = ((flags & EF_CONTAINER) ~= 0)
							and (seen and 0xfff4ca5c or 0x889c7e3e)
							or (seen and 0xffd8b468 or 0x78687490)
						draw_outline(batch, px - r, py - r, item_sz, item_sz, rim)
						local item_alpha = nil
						if not seen then item_alpha = 0x90 end
						icons.draw(batch, ico_name, px - r, py - r, item_sz, item_sz, ico_scale, item_alpha)

						-- Stack / pile count corner badge ('x2'..'99+')
						local cnt <const> = e.count or 1
						local is_pile <const> = (flags & EF_PILE) ~= 0
						if cnt > 1 or is_pile then
							local lbl <const> = (cnt > 99) and COUNT_CAP_LABEL
								or ((cnt >= 2) and COUNT_LABELS[cnt] or "+")
							local bw <const> = (#lbl >= 3) and 20 or 14
							local bh <const> = 11
							local bx <const> = px + r - bw + 3
							local by <const> = py + r - bh + 3
							batch:add(quad(bw, bh, 0xee0d1226), bx, by)
							draw_outline(batch, bx, by, bw, bh, seen and 0xfff4ca5c or 0x90687490)
							local blk <const> = self:_get_count_block(seen and 0xffffeca2 or 0xff9aa5bc)
							batch:add(blk(lbl, bw, bh), bx, by)
						end
					end
				end
			end
		end
	end

	-- Rotated tile-aligned targeting cursor (; look / browse_map / travel), drawn above fog & entities.
	if curs_tx and curs_ty then
		batch:layer(scale, sx, sy)
		draw_rotated_tile(batch, curs_tx, curs_ty, vw, vh, cwx, cwy, ca, sa, ps, 0xff7ae8ff, 0xd00a1420)
		batch:layer()
	end
end

local entities_mod <const> = {}

function entities_mod.new()
	local self <const> = setmetatable(table_create(0, 3), Entities)
	self._fontcobj = font.cobj()
	self._font_id = nil
	self._blocks = table_create(0, 8)
	return self
end

return entities_mod
