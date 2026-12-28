-- Desktop contextual pixel-art cursor badge (6 states: walk, attack, door, loot, talk, look).
-- Strictly omitted on touch_ui / mobile viewports and when hovering over HUD/modals.
local require <const> = require

local matquad <const> = require "soluna.material.quad"
local icons <const> = require "ui.pixel_icons"
local pui <const> = require "ui.pixel_ui"

global <const> none

local quad <const> = matquad.quad

local cursor_mod <const> = {}

function cursor_mod.draw(batch, hover_x, hover_y, tx, ty, session, prompt, touch_ui)
	if touch_ui or not hover_x or hover_x < 0 or not tx or not ty then
		return
	end
	local icon_name = nil
	local rim = pui.GOLD
	if prompt and prompt.targeting then
		icon_name = "eye"
		rim = pui.CYAN
	else
		local snap <const> = session.snap
		local w <const> = snap and snap.world
		if w and w.ready and w.entities then
			for i = 1, #w.entities do
				local e <const> = w.entities[i]
				if e.x == tx and e.y == ty then
					if e.kind == 1 then
						icon_name = "weapon"
						rim = pui.RED
					elseif e.kind == 2 or e.kind == 5 then
						icon_name = (e.kind == 2) and "pet" or "npc"
						rim = pui.JADE
					elseif e.kind == 3 then
						icon_name = "bag"
						rim = pui.GOLD_HI
					elseif e.kind == 4 then
						icon_name = "trap"
						rim = pui.AMBER
					end
					break
				end
			end
		end
		if not icon_name and w and w.terrain then
			local t <const> = (w.terrain[ty * 80 + tx + 1] or 0) & 0xff
			if t == 6 or t == 7 then -- NHRT_TERRAIN_OPEN_DOOR / CLOSED_DOOR
				icon_name = "door"
				rim = pui.GOLD_HI
			elseif t == 9 then -- NHRT_TERRAIN_STAIRS_UP
				icon_name = "stairs_up"
				rim = pui.JADE
			elseif t == 10 then -- NHRT_TERRAIN_STAIRS_DOWN
				icon_name = "stairs_down"
				rim = pui.AMBER
			elseif t == 11 then -- NHRT_TERRAIN_FOUNTAIN
				icon_name = "fountain"
				rim = pui.CYAN
			elseif t == 12 then -- NHRT_TERRAIN_ALTAR
				icon_name = "altar"
				rim = pui.GOLD_HI
			end
		end
	end
	if not icon_name then
		return
	end
	local bx <const> = hover_x + 14
	local by <const> = hover_y + 14
	batch:add(quad(22, 22, pui.INK), bx - 1, by - 1)
	batch:add(quad(20, 20, 0xee141b38), bx, by)
	batch:add(quad(20, 1, rim), bx, by)
	batch:add(quad(20, 1, rim), bx, by + 19)
	batch:add(quad(1, 20, rim), bx, by)
	batch:add(quad(1, 20, rim), bx + 19, by)
	icons.draw(batch, icon_name, bx, by, 20, 20, 1)
end

return cursor_mod
