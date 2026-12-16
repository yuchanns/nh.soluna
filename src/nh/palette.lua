-- Authentic NetHack 5.0 16-color ANSI/IBM terminal palette + dark terminal UI chrome.
-- Indices match 3rd/nh/include/color.h (CLR_BLACK = 0 .. CLR_WHITE = 15).
local palette = {}

palette.NH = {
	[0]  = 0xff4c566a, -- CLR_BLACK (visible dark slate on obsidian terminal bg)
	[1]  = 0xffd15353, -- CLR_RED
	[2]  = 0xff52b76b, -- CLR_GREEN
	[3]  = 0xffb88346, -- CLR_BROWN
	[4]  = 0xff5582d6, -- CLR_BLUE
	[5]  = 0xffb267c9, -- CLR_MAGENTA
	[6]  = 0xff4cb8c4, -- CLR_CYAN
	[7]  = 0xffc8ced8, -- CLR_GRAY
	[8]  = 0xffd5dbe5, -- NO_COLOR (default crisp terminal foreground)
	[9]  = 0xfff08a3e, -- CLR_ORANGE
	[10] = 0xff7ae082, -- CLR_BRIGHT_GREEN
	[11] = 0xfff3d462, -- CLR_YELLOW
	[12] = 0xff7eb3ff, -- CLR_BRIGHT_BLUE
	[13] = 0xffe48ef5, -- CLR_BRIGHT_MAGENTA
	[14] = 0xff7cecf5, -- CLR_BRIGHT_CYAN
	[15] = 0xfff8fafc, -- CLR_WHITE
}

-- NetHack glyph flags from 3rd/nh/include/display.h
palette.MG_DETECT  = 0x00008
palette.MG_PET     = 0x00010
palette.MG_RIDDEN  = 0x00020
palette.MG_OBJPILE = 0x00080

-- NetHack menu selection modes from 3rd/nh/include/wintype.h
palette.PICK_NONE = 0
palette.PICK_ONE  = 1
palette.PICK_ANY  = 2

-- Terminal UI chrome (0xAARRGGBB)
palette.UI = {
	bg           = 0xff0d1117,
	panel        = 0xff141a23,
	panel_border = 0xff2b3545,
	map_bg       = 0xff0a0e14,
	map_border   = 0xff242e3d,
	status_bg    = 0xff121821,
	text         = 0xffe6edf3,
	text_dim     = 0xff8b949e,
	text_muted   = 0xff626d7a,
	accent       = 0xfff3d462,
	live_bg      = 0xff163826,
	live_fg      = 0xff6ee79c,
	paused_bg    = 0xff3d2a14,
	paused_fg    = 0xfff6be5c,
	modal_bg     = 0xff121720,
	modal_dim    = 0xb806090e,
	row_hover    = 0xff1f2a3a,
	row_selected = 0xff243b55,
	pet_bg       = 0xff1a3029,
	detect_bg    = 0xff2d213d,
	cursor_bg    = 0xff2d4363,
	cursor_frame = 0xff7eb3ff,
	btn_bg       = 0xff1c2430,
	btn_hover    = 0xff293547,
	btn_fg       = 0xffdce4ee,
	bar_bg       = 0xff1e2736,
	bar_fill     = 0xff58a6ff,
	bar_live     = 0xff52b76b,
	err_fg       = 0xffff7b72,
}

function palette.color_for(idx)
	return palette.NH[idx] or palette.NH[8]
end

return palette
