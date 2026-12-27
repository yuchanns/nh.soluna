-- NetHack 5.0 16-color ANSI/IBM palette and engine constants.
-- Indices match 3rd/nh/include/color.h (CLR_BLACK = 0 .. CLR_WHITE = 15).
global <const> none

local NH <const> = {
	[0]  = 0xff4c566a, -- CLR_BLACK
	[1]  = 0xffd15353, -- CLR_RED
	[2]  = 0xff52b76b, -- CLR_GREEN
	[3]  = 0xffb88346, -- CLR_BROWN
	[4]  = 0xff5582d6, -- CLR_BLUE
	[5]  = 0xffb267c9, -- CLR_MAGENTA
	[6]  = 0xff4cb8c4, -- CLR_CYAN
	[7]  = 0xffc8ced8, -- CLR_GRAY
	[8]  = 0xffd5dbe5, -- NO_COLOR
	[9]  = 0xfff08a3e, -- CLR_ORANGE
	[10] = 0xff7ae082, -- CLR_BRIGHT_GREEN
	[11] = 0xfff3d462, -- CLR_YELLOW
	[12] = 0xff7eb3ff, -- CLR_BRIGHT_BLUE
	[13] = 0xffe48ef5, -- CLR_BRIGHT_MAGENTA
	[14] = 0xff7cecf5, -- CLR_BRIGHT_CYAN
	[15] = 0xfff8fafc, -- CLR_WHITE
}

-- Terrain enums matching clibs/nhbridge/nh_runtime.h (enum nhrt_terrain)
local TERRAIN <const> = {
	STONE       = 0,
	WALL        = 1,
	ROOM_LIT    = 2,
	ROOM_DARK   = 3,
	CORRIDOR    = 4,
	DOORWAY     = 5,
	OPEN_DOOR   = 6,
	CLOSED_DOOR = 7,
	BROKEN_DOOR = 8,
	STAIRS_UP   = 9,
	STAIRS_DOWN = 10,
	FOUNTAIN    = 11,
	ALTAR       = 12,
	SINK        = 13,
	THRONE      = 14,
	POOL        = 15,
	LAVA        = 16,
	ICE         = 17,
	GRAVE       = 18,
	TREE        = 19,
	IRONBARS    = 20,
	DRAWBRIDGE  = 21,
}

local palette <const> = {
	NH = NH,
	TERRAIN = TERRAIN,
	-- NetHack menu selection modes from 3rd/nh/include/wintype.h
	PICK_NONE = 0,
	PICK_ONE  = 1,
	PICK_ANY  = 2,
}

function palette.color_for(idx)
	return NH[idx] or NH[8]
end

return palette
