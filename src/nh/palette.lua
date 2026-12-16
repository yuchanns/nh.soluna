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

local palette <const> = {
	NH = NH,
	-- NetHack glyph flags from 3rd/nh/include/display.h
	MG_DETECT  = 0x00008,
	MG_PET     = 0x00010,
	MG_RIDDEN  = 0x00020,
	MG_OBJPILE = 0x00080,
	-- NetHack menu selection modes from 3rd/nh/include/wintype.h
	PICK_NONE = 0,
	PICK_ONE  = 1,
	PICK_ANY  = 2,
}

function palette.color_for(idx)
	return NH[idx] or NH[8]
end

return palette
