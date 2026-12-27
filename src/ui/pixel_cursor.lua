-- Desktop-only pixel contextual cursors & world hover tile highlight.
-- Pairs zero-latency native OS cursor (soluna.set_mouse_cursor) with a crisp 13x13
-- hand-pixelled Style C contextual badge drawn beside the pointer on desktop world hover.
-- Strictly hidden on touch_ui; zero steady-frame allocations; zero edits to 3rd/soluna.
local math_abs <const> = math.abs
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local soluna <const> = require "soluna"
local matquad <const> = require "soluna.material.quad"
local pui <const> = require "ui.pixel_ui"
local interact_mod <const> = require "ui.world_interact"

global <const> none

local quad <const> = matquad.quad
local set_mouse_cursor <const> = soluna and soluna.set_mouse_cursor or nil
local inspect_tile <const> = interact_mod.inspect_tile
local is_peaceful_entity <const> = interact_mod.is_peaceful_entity
local is_container_entity <const> = interact_mod.is_container_entity

-- Terrain enums matching clibs/nhbridge/nh_runtime.h
local T_FLOOR       <const> = 2
local T_CORRIDOR    <const> = 3
local T_OPEN_DOOR   <const> = 6
local T_CLOSED_DOOR <const> = 7
local T_STAIRS_UP   <const> = 9
local T_STAIRS_DOWN <const> = 10
local T_FOUNTAIN    <const> = 11
local T_ALTAR       <const> = 12
local T_SINK        <const> = 13
local T_THRONE      <const> = 14
local T_BRIDGE      <const> = 16
local T_ICE         <const> = 17

local HOVER_ATTACK   <const> = 0xd0ff5a6a
local HOVER_INTERACT <const> = 0xd0f4ca5c
local HOVER_INSPECT  <const> = 0xa87ae8ff
local HOVER_WALK     <const> = 0x787cf2ac
local HOVER_TARGET   <const> = 0xb87ae8ff

-- Crisp 9x9 pixel icon point lists (x, y in 0..8) rendered inside a 13x13 Style C badge.
local ICON_ATTACK <const> = {
	-- Diagonal crimson-gold pixel blade + hilt
	7, 1, 6, 2, 5, 3, 4, 4, 3, 5,
	6, 1, 7, 2,
	2, 4, 3, 5, 4, 6,
	1, 7, 2, 6,
}
local ICON_INTERACT <const> = {
	-- Pixel key / hand interact glyph (antique gold)
	2, 2, 3, 2, 4, 2,
	1, 3, 5, 3,
	2, 4, 3, 4, 4, 4,
	3, 5, 3, 6, 3, 7,
	4, 6, 5, 6, 4, 7,
}
local ICON_INSPECT <const> = {
	-- Pixel magnifying glass (sky cyan)
	2, 1, 3, 1, 4, 1,
	1, 2, 5, 2,
	1, 3, 5, 3,
	1, 4, 5, 4,
	2, 5, 3, 5, 4, 5,
	5, 6, 6, 7, 7, 7,
}
local ICON_WALK <const> = {
	-- Pixel directional boots/chevron (jade)
	4, 1, 5, 2, 6, 3, 7, 4, 6, 5, 5, 6, 4, 7,
	1, 4, 2, 4, 3, 4, 4, 4, 5, 4, 6, 4,
}
local ICON_TARGET <const> = {
	-- Pixel crosshair reticle (gold-cyan)
	4, 0, 4, 1, 4, 7, 4, 8,
	0, 4, 1, 4, 7, 4, 8, 4,
	2, 2, 6, 2, 2, 6, 6, 6,
	4, 4,
}

local BADGE_SPEC <const> = {
	attack   = { pts = ICON_ATTACK,   fg = pui.CRIMSON, rim = pui.CRIMSON_RIM, fill = pui.CRIMSON_BG },
	interact = { pts = ICON_INTERACT, fg = pui.GOLD_HI, rim = pui.GOLD,        fill = 0xf0222040 },
	inspect  = { pts = ICON_INSPECT,  fg = pui.CYAN,    rim = pui.CYAN_RIM,    fill = pui.CYAN_BG },
	walk     = { pts = ICON_WALK,     fg = pui.JADE,    rim = pui.JADE_RIM,    fill = pui.JADE_BG },
	target   = { pts = ICON_TARGET,   fg = pui.GOLD_HI, rim = pui.CYAN,        fill = 0xf012243c },
}

local function is_interactive_feature(terr, mon, item, trap)
	if mon and is_peaceful_entity(mon) then
		return true
	end
	if terr == T_CLOSED_DOOR or terr == T_OPEN_DOOR
		or terr == T_STAIRS_UP or terr == T_STAIRS_DOWN
		or terr == T_FOUNTAIN or terr == T_ALTAR
		or terr == T_SINK or terr == T_THRONE then
		return true
	end
	if trap or is_container_entity(item) or item then
		return true
	end
	return false
end

local function is_walkable_terrain(terr)
	return terr == T_FLOOR or terr == T_CORRIDOR or terr == T_OPEN_DOOR
		or terr == T_STAIRS_UP or terr == T_STAIRS_DOWN
		or terr == T_FOUNTAIN or terr == T_ALTAR or terr == T_SINK or terr == T_THRONE
		or terr == T_BRIDGE or terr == T_ICE
end

local PixelCursor <const> = {}
PixelCursor.__index = PixelCursor

function PixelCursor:_apply_os(name)
	if self._os_cursor ~= name then
		self._os_cursor = name
		if set_mouse_cursor then
			set_mouse_cursor(name)
		end
	end
end

function PixelCursor:reset(world)
	self.state = "default"
	self._badge = nil
	self._hx = -1
	self._hy = -1
	self:_apply_os("default")
	if world and world.set_hover_tile then
		world:set_hover_tile(nil, nil, nil)
	end
end

-- Resolves cursor state strictly from visible/explored state (zero leaks of unseen fog).
function PixelCursor:update(layout, world, session, prompt, hud, dialogs, hx, hy)
	if layout.touch_ui() or not hx or not hy or hx < 0 or hy < 0 then
		self:reset(world)
		return
	end
	self._hx = hx
	self._hy = hy

	-- 1. Active modal dialog
	if dialogs:is_open() then
		world:set_hover_tile(nil, nil, nil)
		local mk <const> = dialogs:active_kind()
		self.state = "default"
		self._badge = nil
		self:_apply_os(mk == "extcmd" and "ibeam" or "default")
		return
	end

	-- 2. Open HUD overlay, open context bubble, or pointer over HUD chrome
	if hud:is_overlay_open() or hud.interact:is_open() or hud:is_over_chrome(hx, hy) then
		world:set_hover_tile(nil, nil, nil)
		self.state = "default"
		self._badge = nil
		if prompt.kind == "line" then
			self:_apply_os("ibeam")
		else
			local hit <const> = hud:hit_test(hx, hy)
			local is_btn <const> = hit ~= nil and hit.kind ~= "consume" and hit.kind ~= "bubble_dismiss"
			self:_apply_os(is_btn and "pointing_hand" or "default")
		end
		return
	end

	-- 3. World canvas hover
	local snap <const> = session.snap
	local w <const> = snap and snap.world or nil
	local hero <const> = w and w.ready and w.hero or nil
	if not hero then
		world:set_hover_tile(nil, nil, nil)
		self.state = "default"
		self._badge = nil
		self:_apply_os("default")
		return
	end

	local tx <const>, ty <const> = world:screen_to_tile(hx, hy)
	if not tx or not ty then
		world:set_hover_tile(nil, nil, nil)
		self.state = "default"
		self._badge = nil
		self:_apply_os("default")
		return
	end

	-- Targeting (getpos) or Directional (getdir) mode
	if prompt.targeting or (prompt.kind == "yn" and prompt.is_dir) then
		self.state = "target"
		self._badge = "target"
		self:_apply_os("crosshair")
		world:set_hover_tile(tx, ty, HOVER_TARGET)
		return
	end

	if not prompt.command then
		world:set_hover_tile(nil, nil, nil)
		self.state = "default"
		self._badge = nil
		self:_apply_os(prompt.kind == "line" and "ibeam" or "default")
		return
	end

	local vis <const>, terr <const>, mon <const>, item <const>, trap <const> = inspect_tile(w, tx, ty)
	if vis == 0 then
		world:set_hover_tile(nil, nil, nil)
		self.state = "default"
		self._badge = nil
		self:_apply_os("default")
		return
	end

	local dist <const> = math_max(math_abs(tx - (hero.x or 0)), math_abs(ty - (hero.y or 0)))

	-- Hostile visible monster -> Attack (crimson blade)
	if mon and not is_peaceful_entity(mon) then
		self.state = "attack"
		self._badge = "attack"
		self:_apply_os("pointing_hand")
		world:set_hover_tile(tx, ty, HOVER_ATTACK)
		return
	end

	-- Adjacent or underfoot interactive feature -> Interact (gold key)
	local self_interact <const> = (dist == 0) and (w.underfoot_kind ~= nil and w.underfoot_kind ~= "none")
	if self_interact or (dist == 1 and is_interactive_feature(terr, mon, item, trap)) then
		self.state = "interact"
		self._badge = "interact"
		self:_apply_os("pointing_hand")
		world:set_hover_tile(tx, ty, HOVER_INTERACT)
		return
	end

	-- Distant visible peaceful NPC/pet or notable feature -> Inspect (cyan magnifier)
	if mon or terr == T_ALTAR or terr == T_FOUNTAIN or terr == T_THRONE
		or terr == T_SINK or terr == T_CLOSED_DOOR or trap or is_container_entity(item) then
		self.state = "inspect"
		self._badge = "inspect"
		self:_apply_os("pointing_hand")
		world:set_hover_tile(tx, ty, HOVER_INSPECT)
		return
	end

	-- Walkable explored floor -> Walk (jade chevron)
	if dist > 0 and is_walkable_terrain(terr) then
		self.state = "walk"
		self._badge = "walk"
		self:_apply_os("default")
		world:set_hover_tile(tx, ty, HOVER_WALK)
		return
	end

	world:set_hover_tile(nil, nil, nil)
	self.state = "default"
	self._badge = nil
	self:_apply_os("default")
end

function PixelCursor:draw(batch, vw, vh)
	local bname <const> = self._badge
	if not bname then
		return
	end
	local spec <const> = BADGE_SPEC[bname]
	if not spec then
		return
	end
	local hx <const>, hy <const> = self._hx, self._hy
	if hx < 0 or hy < 0 then
		return
	end
	local bw <const> = 13
	local bh <const> = 13
	local bx <const> = math_floor(math_max(2, math_min(vw - bw - 2, hx + 14)))
	local by <const> = math_floor(math_max(2, math_min(vh - bh - 2, hy + 14)))
	-- Crisp 13x13 Style C contextual pixel badge
	batch:add(quad(bw + 2, bh + 2, pui.INK), bx - 1, by - 1)
	batch:add(quad(bw, bh, spec.fill), bx, by)
	pui.outline_rect(batch, bx, by, bw, bh, spec.rim)
	local pts <const> = spec.pts
	local pn <const> = #pts
	local ox <const>, oy <const> = bx + 2, by + 2
	for i = 1, pn, 2 do
		batch:add(quad(1, 1, pui.INK), ox + pts[i], oy + pts[i + 1] + 1)
	end
	for i = 1, pn, 2 do
		batch:add(quad(1, 1, spec.fg), ox + pts[i], oy + pts[i + 1])
	end
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 6), PixelCursor)
	self.state = "default"
	self._badge = nil
	self._os_cursor = "default"
	self._hx = -1
	self._hy = -1
	return self
end

return mod
