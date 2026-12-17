-- Character Creation Screen (Stage 2):
-- Renders the live lit.glsl Blender mountain-gate stage + naturally spaced 8-dir hero carousel
-- + locked Style C (Indigo-Gold Pixel Art) UI + Shape 1 pointed hexagonal plaques across
-- Desktop Landscape, Mobile Portrait, Mobile Landscape, and compact 320x240 viewports.
local math_abs <const> = math.abs
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local soluna_app <const> = require "soluna.app"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"

global <const> none

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local DUSK_START_HOUR <const> = 18.5
local STAGE_TOD_SPEED <const> = 0.08 -- calm live 24h cycle (~5 min full day while lingering)
local SWIPE_THRESHOLD <const> = 28

-- Pre-indexed localization keys for zero steady-frame string concatenations.
local ROLE_NAME_KEY <const> = {
	Arc = "cc.role.Arc", Bar = "cc.role.Bar", Cav = "cc.role.Cav",
	Hea = "cc.role.Hea", Kni = "cc.role.Kni", Mon = "cc.role.Mon",
	Pri = "cc.role.Pri", Rog = "cc.role.Rog", Ran = "cc.role.Ran",
	Sam = "cc.role.Sam", Tou = "cc.role.Tou", Val = "cc.role.Val",
	Wiz = "cc.role.Wiz",
}
local ROLE_DESC_KEY <const> = {
	Arc = "cc.desc.Arc", Bar = "cc.desc.Bar", Cav = "cc.desc.Cav",
	Hea = "cc.desc.Hea", Kni = "cc.desc.Kni", Mon = "cc.desc.Mon",
	Pri = "cc.desc.Pri", Rog = "cc.desc.Rog", Ran = "cc.desc.Ran",
	Sam = "cc.desc.Sam", Tou = "cc.desc.Tou", Val = "cc.desc.Val",
	Wiz = "cc.desc.Wiz",
}
local RACE_KEY <const> = {
	Hum = "cc.race.Hum", Elf = "cc.race.Elf", Dwa = "cc.race.Dwa",
	Gno = "cc.race.Gno", Orc = "cc.race.Orc",
}
local ALIGN_KEY <const> = {
	Law = "cc.align.Law", Neu = "cc.align.Neu", Cha = "cc.align.Cha",
}

local CreateScreen <const> = {}
CreateScreen.__index = CreateScreen

local function hit_clear(self)
	self._hit_n = 0
end

local function hit_add(self, kind, id, x, y, w, h, arg)
	local n <const> = self._hit_n + 1
	self._hit_n = n
	local r = self._hits[n]
	if not r then
		r = table_create(0, 7)
		self._hits[n] = r
	end
	r.kind = kind
	r.id = id
	r.x = x
	r.y = y
	r.w = w
	r.h = h
	r.arg = arg
	return r
end

local function hit_find(self, lx, ly)
	if not lx or not ly then
		return nil
	end
	for i = self._hit_n, 1, -1 do
		local r <const> = self._hits[i]
		if pt_in(lx, ly, r) then
			return r
		end
	end
	return nil
end

local function set_ime_box(self, rect)
	if not soluna_app.set_ime_rect then
		return
	end
	if not rect then
		pcall(soluna_app.set_ime_rect, nil)
		return
	end
	local w <const> = self.world
	local s <const> = w.scale or 1
	pcall(soluna_app.set_ime_rect, {
		x = w.sx + rect.x * s,
		y = w.sy + rect.y * s,
		width = rect.w * s,
		height = rect.h * s,
		text_color = 0xfff8faff,
	})
end

function CreateScreen:set_editing(active)
	local next_ed <const> = active == true
	if self.editing_name == next_ed then
		return
	end
	self.editing_name = next_ed
	if next_ed then
		set_ime_box(self, self._name_rect)
	else
		set_ime_box(self, nil)
	end
end

function CreateScreen:sync_saves(saves)
	self.saves = saves
	self.latest_save = (saves and saves[1]) or nil
end

function CreateScreen:on_lang_changed()
	if self.roles then
		self.roles:sync_default_name_on_lang()
	end
end

function CreateScreen:on_resize()
	if self.editing_name then
		set_ime_box(self, self._name_rect)
	end
end

function CreateScreen:on_focus_lost()
	self._dragging = false
	self:set_editing(false)
end

function CreateScreen:deactivate()
	self._dragging = false
	self:set_editing(false)
	hit_clear(self)
end

function CreateScreen:cycle_tod()
	self.stage_hour = self.world:cycle_tod_hour(self.stage_hour)
end

function CreateScreen:_to_logical(mx, my)
	local w <const> = self.world
	local s <const> = w.scale or 1
	return (mx - w.sx) / s, (my - w.sy) / s
end

function CreateScreen:on_mouse_move(mx, my)
	local lx <const>, ly <const> = self:_to_logical(mx, my)
	self.hover_x = lx
	self.hover_y = ly
	if self._dragging and self._drag_x0 then
		local dx <const> = lx - self._drag_x0
		if math_abs(dx) >= SWIPE_THRESHOLD then
			self.roles:step_role(dx > 0 and -1 or 1)
			self._drag_x0 = lx
			self._drag_moved = true
		end
	end
end

function CreateScreen:on_mouse_scroll(dy)
	if not self.roles or dy == 0 then
		return
	end
	self.roles:step_role(dy > 0 and -1 or 1)
end

function CreateScreen:_activate_hit(h)
	local roles <const> = self.roles
	if h.kind == "name_box" then
		self:set_editing(true)
		return true
	end
	self:set_editing(false)

	if h.kind == "role_step" then
		roles:step_role(h.arg)
	elseif h.kind == "role_pick" then
		roles:set_role(h.arg)
	elseif h.kind == "turn" then
		self.center_dir = ((self.center_dir - 1 + h.arg) % 8) + 1
	elseif h.kind == "name_dice" then
		roles:roll_name()
	elseif h.kind == "race_step" then
		roles:step_race(h.arg)
	elseif h.kind == "align_step" then
		roles:step_align(h.arg)
	elseif h.kind == "gend" then
		roles:set_gend(h.arg)
	elseif h.kind == "random_all" then
		roles:randomize_all()
	elseif h.kind == "lang" then
		if self.on_toggle_lang then
			self.on_toggle_lang()
		end
	elseif h.kind == "resume" then
		if self.latest_save and self.on_resume then
			self.on_resume(self.latest_save)
		end
	elseif h.kind == "tutorial" then
		if self.on_launch then
			self.on_launch(roles:build_launch_config(true))
		end
	elseif h.kind == "start" then
		if self.on_launch then
			self.on_launch(roles:build_launch_config(false))
		end
	else
		return false
	end
	return true
end

function CreateScreen:on_pointer_down(mx, my)
	if mx and my then
		local lx <const>, ly <const> = self:_to_logical(mx, my)
		self.hover_x = lx
		self.hover_y = ly
	end
	local lx <const>, ly <const> = self.hover_x, self.hover_y
	local h <const> = hit_find(self, lx, ly)
	if h then
		self._dragging = false
		self:_activate_hit(h)
		return
	end
	self:set_editing(false)
	-- Start horizontal swipe gesture on the open stage area
	self._dragging = true
	self._drag_x0 = lx
	self._drag_moved = false
end

function CreateScreen:on_pointer_up()
	self._dragging = false
	self._drag_x0 = nil
end

function CreateScreen:on_key_down(keycode, was_down)
	local roles <const> = self.roles
	if not roles then
		return
	end
	if self.editing_name then
		if keycode == input_mod.K_BACKSPACE then
			roles:backspace_name()
			return
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_ESCAPE then
			self:set_editing(false)
			return
		end
		return
	end
	if was_down then
		return
	end
	if keycode == input_mod.K_LEFT then
		roles:step_role(-1)
	elseif keycode == input_mod.K_RIGHT then
		roles:step_role(1)
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		if self.on_launch then
			self.on_launch(roles:build_launch_config(false))
		end
	elseif keycode == input_mod.K_TAB then
		self:set_editing(true)
	end
end

function CreateScreen:on_char(codepoint)
	local roles <const> = self.roles
	if not roles then
		return
	end
	if self.editing_name then
		roles:append_name_cp(codepoint)
		return
	end
	-- Convenient keyboard shortcuts when not typing name
	if codepoint == 97 or codepoint == 65 then -- a/A
		roles:step_role(-1)
	elseif codepoint == 100 or codepoint == 68 then -- d/D
		roles:step_role(1)
	elseif codepoint == 113 or codepoint == 81 then -- q/Q rotate left
		self.center_dir = ((self.center_dir - 2) % 8) + 1
	elseif codepoint == 101 or codepoint == 69 then -- e/E rotate right
		self.center_dir = (self.center_dir % 8) + 1
	elseif codepoint == 114 or codepoint == 82 then -- r/R randomize
		roles:randomize_all()
	end
end

local function draw_top_seals(self, batch, ctx, ui_font, vw, lang_busy)
	local top_y <const> = (vw < 540) and 14 or 11
	local seal_h <const> = (vw < 540) and 20 or 18
	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Top-left: 续途 (strictly shown ONLY when local save exists!)
	if self.latest_save then
		local resume_txt <const> = lang.t("cc.resume")
		local rw <const> = math_max(42, ctx:measure_width(ui_font, 10, resume_txt) + 14)
		local r <const> = hit_add(self, "resume", "resume", 14, top_y, rw, seal_h)
		local hov <const> = pt_in(mx, my, r)
		pui.indigo_panel(batch, r.x, r.y, r.w, r.h, false, hov)
		pui.shadow_text(batch, ctx, ui_font, 10, resume_txt, r.x, r.y, r.w, r.h, hov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_CV)
	end

	-- Top-right: 随机 + Language pill (EN / 中文 / 日本語)
	local lang_txt <const> = lang_busy and "..." or lang.short_label()
	local lw <const> = math_max(32, ctx:measure_width(ui_font, 10, lang_txt) + 12)
	local lx <const> = vw - 14 - lw
	local lr <const> = hit_add(self, "lang", "lang", lx, top_y, lw, seal_h)
	local lhov <const> = pt_in(mx, my, lr)
	pui.indigo_panel(batch, lr.x, lr.y, lr.w, lr.h, false, lhov)
	pui.shadow_text(batch, ctx, ui_font, 10, lang_txt, lr.x, lr.y, lr.w, lr.h, lhov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)

	local rand_txt <const> = lang.t("cc.random")
	local rand_w <const> = math_max(46, ctx:measure_width(ui_font, 10, rand_txt) + 22)
	local rx <const> = lx - 4 - rand_w
	local rr <const> = hit_add(self, "random_all", "random_all", rx, top_y, rand_w, seal_h)
	local rhov <const> = pt_in(mx, my, rr)
	pui.indigo_panel(batch, rr.x, rr.y, rr.w, rr.h, false, rhov)
	pui.dice(batch, rr.x + 5, rr.y + (seal_h - 9) // 2, rhov)
	pui.shadow_text(batch, ctx, ui_font, 10, rand_txt, rr.x + 15, rr.y, rr.w - 17, rr.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
end

local function draw_sky_title(batch, ctx, ui_font, vw, title_y, role_code, compact_h, hide_desc)
	local role_name <const> = lang.t(ROLE_NAME_KEY[role_code] or "cc.role.Wiz")
	local title_sz <const> = hide_desc and 14 or (compact_h and 18 or 24)
	local tw <const> = ctx:measure_width(ui_font, title_sz, role_name)
	local cx <const> = vw // 2

	pui.outlined_text(batch, ctx, ui_font, title_sz, role_name, 0, title_y - (title_sz // 2) - 1, vw, title_sz + 4, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local half_t <const> = (tw // 2) + (hide_desc and 8 or 12)
	local line_len <const> = math_max(hide_desc and 10 or 18, math_min(64, cx - half_t - 16))
	if not hide_desc and line_len >= 16 then
		for s = -1, 1, 2 do
			local xi <const> = cx + s * half_t
			local xo <const> = cx + s * (half_t + line_len)
			local x0 <const> = (xi < xo) and xi or xo
			local lw <const> = (xi < xo) and (xo - xi) or (xi - xo)
			batch:add(quad(lw, 3, pui.INK), x0, title_y - 1)
			batch:add(quad(lw, 1, pui.GOLD), x0, title_y)
			batch:add(quad(5, 5, pui.INK), xi - 2, title_y - 2)
			batch:add(quad(3, 3, pui.GOLD_HI), xi - 1, title_y - 1)
		end
	end

	if not hide_desc then
		local desc <const> = lang.t(ROLE_DESC_KEY[role_code] or "cc.desc.Wiz")
		local desc_y <const> = title_y + (compact_h and 14 or 19)
		pui.outlined_text(batch, ctx, ui_font, 10, desc, 8, desc_y, vw - 16, 14, pui.TXT, pui.INK, ALIGN_CV)
	end
end

local function draw_cycle_box(self, batch, ctx, ui_font, x, y, w, h, label_txt, val_txt, count, active_pos, kind, label_gap)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local cx <const> = x + (w // 2)
	local cy <const> = y + (h // 2)
	local lg <const> = label_gap or 17
	pui.shadow_text(batch, ctx, ui_font, 10, label_txt, x - 6, y - lg, w + 12, 12, pui.SUB, pui.INK, ALIGN_CV)

	local box_hov <const> = (count > 1) and (mx and my and mx >= x and mx < x + w and my >= y and my < y + h)
	pui.trough(batch, x, y, w, h, false, box_hov)

	if count > 1 then
		local lr <const> = hit_add(self, kind, nil, x, y, w // 2, h, -1)
		local rr <const> = hit_add(self, kind, nil, x + (w // 2), y, w - (w // 2), h, 1)
		local lhov <const> = pt_in(mx, my, lr)
		local rhov <const> = pt_in(mx, my, rr)
		pui.tri(batch, x + 7, cy, "left", lhov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.tri(batch, x + w - 7, cy, "right", rhov and pui.TXT or pui.GOLD_HI, pui.INK)
	end
	pui.shadow_text(batch, ctx, ui_font, 12, val_txt, x + 12, y, w - 24, h, pui.TXT, pui.INK, ALIGN_CV)
	pui.choice_dots(batch, cx, y + h + 4, count, active_pos)
end

local function draw_name_box(self, batch, ctx, ui_font, x, y, w, h, label_txt, clock, label_gap)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local nr <const> = self._name_rect
	nr.x, nr.y, nr.w, nr.h = x, y, w, h

	local lg <const> = label_gap or 17
	pui.shadow_text(batch, ctx, ui_font, 10, label_txt, x, y - lg, w, 12, pui.SUB, pui.INK, ALIGN_CV)

	local dice_w <const> = 18
	local box_r <const> = hit_add(self, "name_box", "name_box", x, y, w - dice_w, h)
	local dice_r <const> = hit_add(self, "name_dice", "name_dice", x + w - dice_w, y, dice_w, h)
	local box_hov <const> = pt_in(mx, my, box_r)
	local dice_hov <const> = pt_in(mx, my, dice_r)

	pui.trough(batch, x, y, w, h, self.editing_name, box_hov)

	local display_name <const> = self.roles.name
	local text_w <const> = ctx:measure_width(ui_font, 12, display_name)
	-- Strictly centered name inside box (matches approved mockup!)
	pui.shadow_text(batch, ctx, ui_font, 12, display_name, x + 6, y, w - 12, h, pui.TXT, pui.INK, ALIGN_CV)

	-- Show subtle blinking caret ONLY while actively editing
	if self.editing_name and (math_floor(clock * 2.2) % 2 == 0) then
		local caret_x <const> = x + (w // 2) + (text_w // 2) + 2
		local max_cx <const> = x + w - dice_w - 2
		batch:add(quad(1, h - 10, pui.GOLD_HI), math_min(caret_x, max_cx), y + 5)
	end

	pui.dice(batch, x + w - 14, y + (h - 9) // 2, dice_hov)
end

local function draw_desktop_deck(self, batch, ctx, ui_font, vw, vh, clock)
	local roles <const> = self.roles
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local deck_w <const> = 588
	local deck_h <const> = 66
	local x0 <const> = (vw - deck_w) // 2
	local y0 <const> = vh - deck_h - (vh >= 420 and 12 or 8)

	pui.rosary(batch, vw // 2, y0 - 9, roles:role_count(), roles.role_idx, 10)
	pui.indigo_panel(batch, x0, y0, deck_w, deck_h, true, false)

	local by0 <const> = y0 + 26
	local bh <const> = 24

	-- Vertical dividers: Name | Race | Gender | Alignment | Actions
	pui.divider_v(batch, x0 + 138, y0 + 10, y0 + deck_h - 10)
	pui.divider_v(batch, x0 + 236, y0 + 10, y0 + deck_h - 10)
	pui.divider_v(batch, x0 + 308, y0 + 10, y0 + deck_h - 10)
	pui.divider_v(batch, x0 + 406, y0 + 10, y0 + deck_h - 10)

	-- 1. 名姓
	draw_name_box(self, batch, ctx, ui_font, x0 + 16, by0, 112, bh, lang.t("cc.name"), clock, 17)

	-- 2. 种族
	local race <const> = roles:current_race()
	draw_cycle_box(self, batch, ctx, ui_font, x0 + 148, by0, 78, bh,
		lang.t("cc.race"), lang.t(RACE_KEY[race.code] or "cc.race.Hum"),
		roles.valid_race_n, roles.race_pos, "race_step", 17)

	-- 3. 性别 (crisp hand-pixelled ♂ / ♀ seals)
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.gender"), x0 + 240, by0 - 17, 64, 12, pui.SUB, pui.INK, ALIGN_CV)
	local m_ok <const> = roles:is_gend_allowed(1)
	local f_ok <const> = roles:is_gend_allowed(2)
	local mr <const> = hit_add(self, "gend", "gend_m", x0 + 246, by0, 23, bh, 1)
	local fr <const> = hit_add(self, "gend", "gend_f", x0 + 275, by0, 23, bh, 2)
	pui.gender_seal(batch, mr.x, mr.y, mr.w, mr.h, false, roles.gend_idx == 1, m_ok, m_ok and pt_in(mx, my, mr))
	pui.gender_seal(batch, fr.x, fr.y, fr.w, fr.h, true, roles.gend_idx == 2, f_ok, f_ok and pt_in(mx, my, fr))

	-- 4. 阵营
	local align <const> = roles:current_align()
	draw_cycle_box(self, batch, ctx, ui_font, x0 + 318, by0, 78, bh,
		lang.t("cc.align"), lang.t(ALIGN_KEY[align.code] or "cc.align.Neu"),
		roles.valid_align_n, roles.align_pos, "align_step", 17)

	-- 5. Strictly equal-height Shape 1 hexagonal plaques: 入门 & 入世
	local act_x <const> = x0 + 420
	local btn_w <const> = 70
	local btn_h <const> = 26
	local btn_y <const> = by0 - 1
	local tr <const> = hit_add(self, "tutorial", "tutorial", act_x, btn_y, btn_w, btn_h)
	local sr <const> = hit_add(self, "start", "start", act_x + btn_w + 8, btn_y, btn_w, btn_h)
	pui.hex_plaque(batch, ctx, ui_font, 12, tr.x, tr.y, tr.w, tr.h, lang.t("cc.tutorial"), false, pt_in(mx, my, tr))
	pui.hex_plaque(batch, ctx, ui_font, 12, sr.x, sr.y, sr.w, sr.h, lang.t("cc.start"), true, pt_in(mx, my, sr))
	return y0 - 9, 10
end

local function draw_mobile_deck(self, batch, ctx, ui_font, vw, vh, clock)
	local roles <const> = self.roles
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local ultra_short <const> = (vh < 320)
	local deck_w <const> = math_min(350, vw - 16)
	local deck_h <const> = ultra_short and 140 or 188
	local x0 <const> = (vw - deck_w) // 2
	local bot_pad <const> = (vh >= 700) and 40 or ((vh >= 600) and 22 or 6)
	local y0 <const> = vh - deck_h - bot_pad
	local lg <const> = ultra_short and 15 or 17

	-- Carousel arrows flanking the rosary dots neatly above the card
	local ros_y <const> = y0 - (ultra_short and 14 or 20)
	local arrow_sz <const> = 22
	local al <const> = hit_add(self, "role_step", "role_l", x0 + 7, ros_y - 11, arrow_sz, arrow_sz, -1)
	local ar <const> = hit_add(self, "role_step", "role_r", x0 + deck_w - 7 - arrow_sz, ros_y - 11, arrow_sz, arrow_sz, 1)
	local alh <const> = pt_in(mx, my, al)
	local arh <const> = pt_in(mx, my, ar)
	pui.indigo_panel(batch, al.x, al.y, al.w, al.h, false, alh)
	pui.tri(batch, al.x + 11, al.y + 11, "left", alh and pui.TXT or pui.GOLD_HI, pui.INK)
	pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, arh)
	pui.tri(batch, ar.x + 11, ar.y + 11, "right", arh and pui.TXT or pui.GOLD_HI, pui.INK)
	local r_step <const> = (deck_w >= 330) and 11 or 9
	pui.rosary(batch, vw // 2, ros_y, roles:role_count(), roles.role_idx, r_step)

	pui.indigo_panel(batch, x0, y0, deck_w, deck_h, true, false)

	local inner_w <const> = deck_w - 32
	local col_w <const> = inner_w // 3
	local c1 <const> = x0 + 16 + col_w // 2
	local c2 <const> = x0 + 16 + col_w + col_w // 2
	local c3 <const> = x0 + 16 + col_w * 2 + col_w // 2
	local box_w <const> = math_min(88, col_w - 10)
	local bh <const> = ultra_short and 20 or 24

	-- Row 1: 名姓 aligned flush with Row 2 outer edges
	local nx0 <const> = c1 - box_w // 2
	local nx1 <const> = c3 + box_w // 2
	local r1_by0 <const> = y0 + (ultra_short and 20 or 27)
	draw_name_box(self, batch, ctx, ui_font, nx0, r1_by0, nx1 - nx0, bh, lang.t("cc.name"), clock, lg)

	local div1_y <const> = r1_by0 + bh + (ultra_short and 6 or 11)
	pui.divider_h(batch, x0 + 16, x0 + deck_w - 16, div1_y)

	-- Row 2: 种族 | 性别 | 阵营
	local r2_by0 <const> = div1_y + (ultra_short and 19 or 26)
	pui.divider_v(batch, x0 + 16 + col_w, div1_y + 8, r2_by0 + bh + 8)
	pui.divider_v(batch, x0 + 16 + col_w * 2, div1_y + 8, r2_by0 + bh + 8)

	local race <const> = roles:current_race()
	draw_cycle_box(self, batch, ctx, ui_font, c1 - box_w // 2, r2_by0, box_w, bh,
		lang.t("cc.race"), lang.t(RACE_KEY[race.code] or "cc.race.Hum"),
		roles.valid_race_n, roles.race_pos, "race_step", lg)

	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.gender"), c2 - col_w // 2, r2_by0 - lg, col_w, 12, pui.SUB, pui.INK, ALIGN_CV)
	local gw <const> = math_min(29, (col_w - 14) // 2)
	local m_ok <const> = roles:is_gend_allowed(1)
	local f_ok <const> = roles:is_gend_allowed(2)
	local mr <const> = hit_add(self, "gend", "gend_m", c2 - 3 - gw, r2_by0, gw, bh, 1)
	local fr <const> = hit_add(self, "gend", "gend_f", c2 + 3, r2_by0, gw, bh, 2)
	pui.gender_seal(batch, mr.x, mr.y, mr.w, mr.h, false, roles.gend_idx == 1, m_ok, m_ok and pt_in(mx, my, mr))
	pui.gender_seal(batch, fr.x, fr.y, fr.w, fr.h, true, roles.gend_idx == 2, f_ok, f_ok and pt_in(mx, my, fr))

	local align <const> = roles:current_align()
	draw_cycle_box(self, batch, ctx, ui_font, c3 - box_w // 2, r2_by0, box_w, bh,
		lang.t("cc.align"), lang.t(ALIGN_KEY[align.code] or "cc.align.Neu"),
		roles.valid_align_n, roles.align_pos, "align_step", lg)

	local div2_y <const> = r2_by0 + bh + (ultra_short and 10 or 16)
	pui.divider_h(batch, x0 + 16, x0 + deck_w - 16, div2_y)

	-- Row 3: Compact pointed hexagonal plaques (Shape 1, exact desktop height & refined proportions!)
	local bw <const> = 82
	local btn_h <const> = ultra_short and 22 or 26
	local mid_gap <const> = 18
	local bx_l <const> = (vw // 2) - (mid_gap // 2) - bw
	local bx_r <const> = (vw // 2) + (mid_gap // 2)
	local by_act <const> = div2_y + (ultra_short and 7 or 13)
	local tr <const> = hit_add(self, "tutorial", "tutorial", bx_l, by_act, bw, btn_h)
	local sr <const> = hit_add(self, "start", "start", bx_r, by_act, bw, btn_h)
	pui.hex_plaque(batch, ctx, ui_font, 12, tr.x, tr.y, tr.w, tr.h, lang.t("cc.tutorial"), false, pt_in(mx, my, tr))
	pui.hex_plaque(batch, ctx, ui_font, 12, sr.x, sr.y, sr.w, sr.h, lang.t("cc.start"), true, pt_in(mx, my, sr))
	return ros_y, r_step
end

function CreateScreen:draw(batch, ctx, dt, clock, lang_busy, ui_font)
	local roles <const> = self.roles
	local world <const> = self.world
	if not roles or not world.ready or world.unsupported then
		return
	end

	-- Advance gentle live 24h TOD while lingering on the screen
	self.stage_hour = (self.stage_hour + dt * STAGE_TOD_SPEED) % 24.0

	-- Smooth circular carousel interpolation toward selected role_idx
	local n <const> = roles:role_count()
	local diff <const> = ((roles.role_idx - self.scroll_pos + n * 0.5) % n) - n * 0.5
	if math_abs(diff) < 0.004 then
		self.scroll_pos = roles.role_idx
	else
		local k <const> = 1.0 - math_exp(-dt * 12.0)
		self.scroll_pos = ((self.scroll_pos + diff * k - 1.0) % n) + 1.0
	end

	local vw <const>, vh <const> = world.vw, world.vh
	local is_desktop <const> = (vw >= 600)
	local compact_h <const> = (vh < 380)
	local ultra_short <const> = (vh < 320)

	-- Pick ideal vertical origin of the carved stone dais per viewport orientation
	local origin_y
	if is_desktop then
		origin_y = (vh >= 420) and 326 or math_floor(vh * 0.69)
	elseif ultra_short then
		origin_y = math_floor(vh * 0.34)
	else
		origin_y = (vh >= 640) and math_floor(vh * 0.57) or math_floor(vh * 0.44)
	end

	local sp <const> = self._stage_params
	sp.role_code = roles:current_role().code
	sp.role_count = n
	sp.scroll_pos = self.scroll_pos
	sp.center_dir = self.center_dir
	sp.hour = self.stage_hour
	sp.origin_y = origin_y

	-- 1. Render real-time lit.glsl Blender mountain-gate stage + visible 2x heroes!
	local slot_n <const>, dais_u <const>, dais_v <const> = world:draw_stage(batch, sp, clock, self._hero_slots)

	-- 2. Draw locked Style C pixel UI strictly on the EXACT same integer pixel layer!
	hit_clear(self)
	batch:layer(world.scale, world.sx, world.sy)

	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Clickable hero hit zones + flanking names beneath boots
	for i = 1, slot_n do
		local hs <const> = self._hero_slots[i]
		if hs.is_center then
			-- Curved turn arrows around the carved circular stone dais
			local rx <const> = is_desktop and 68 or 54
			local ry <const> = is_desktop and 15 or 13
			local tl <const> = hit_add(self, "turn", "turn_l", dais_u - rx - 10, dais_v - 4, 34, 24, -1)
			local tr <const> = hit_add(self, "turn", "turn_r", dais_u + rx - 24, dais_v - 4, 34, 24, 1)
			pui.curved_turn_arrows(batch, dais_u, dais_v + 2, rx, ry, pt_in(mx, my, tl), pt_in(mx, my, tr))
		else
			hit_add(self, "role_pick", "hero", hs.u - 30, hs.v - 110, 60, 118, hs.role_idx)
			local fcode <const> = roles.roles[hs.role_idx].code
			local fname <const> = lang.t(ROLE_NAME_KEY[fcode] or "cc.role.Wiz")
			pui.outlined_text(batch, ctx, ui_font, 10, fname, hs.u - 46, hs.v + 4, 92, 14, pui.FLANK, pui.INK, ALIGN_CV)
		end
	end

	-- Desktop flanking carousel arrows cleanly outside the 3 visible heroes
	if is_desktop then
		local arrow_dx <const> = math_min(236, math_max(185, (vw // 2) - 56))
		local ay <const> = dais_v - 48
		local al <const> = hit_add(self, "role_step", "role_l", dais_u - arrow_dx - 11, ay, 22, 22, -1)
		local ar <const> = hit_add(self, "role_step", "role_r", dais_u + arrow_dx - 11, ay, 22, 22, 1)
		local alh <const> = pt_in(mx, my, al)
		local arh <const> = pt_in(mx, my, ar)
		pui.indigo_panel(batch, al.x, al.y, al.w, al.h, false, alh)
		pui.tri(batch, al.x + 11, al.y + 11, "left", alh and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, arh)
		pui.tri(batch, ar.x + 11, ar.y + 11, "right", arh and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	-- Floating Sky Title + Flavor line
	local title_y
	if is_desktop then
		title_y = compact_h and 36 or 48
	elseif ultra_short then
		title_y = 22
	else
		title_y = (vh >= 600) and 82 or 44
	end
	draw_sky_title(batch, ctx, ui_font, vw, title_y, roles:current_role().code, compact_h or (vh < 500), ultra_short)

	-- Top seals: left 续途 (when save exists) & right 随机 + 语言
	draw_top_seals(self, batch, ctx, ui_font, vw, lang_busy)

	-- Bottom Style C deck (Desktop horizontal single-bar vs Mobile compact 3-row)
	local ros_y, r_step
	if is_desktop then
		ros_y, r_step = draw_desktop_deck(self, batch, ctx, ui_font, vw, vh, clock)
	else
		ros_y, r_step = draw_mobile_deck(self, batch, ctx, ui_font, vw, vh, clock)
	end

	-- Make individual rosary beads clickable too (last added so they layer cleanly!)
	local ros_cx <const> = vw // 2
	local rx0 <const> = ros_cx - ((n - 1) * r_step) // 2
	for i = 1, n do
		hit_add(self, "role_pick", "bead", rx0 + (i - 1) * r_step - 4, ros_y - 5, 9, 11, i)
	end

	batch:layer()
end

local create_mod <const> = {}

function create_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 20), CreateScreen)
	self.world = opts.world
	self.on_launch = opts.on_launch
	self.on_resume = opts.on_resume
	self.on_toggle_lang = opts.on_toggle_lang
	self.roles = nil
	self.saves = nil
	self.latest_save = nil
	self.stage_hour = DUSK_START_HOUR
	self.scroll_pos = 13.0
	self.center_dir = 1
	self.editing_name = false
	self.hover_x = -1
	self.hover_y = -1
	self._dragging = false
	self._drag_x0 = nil
	self._drag_moved = false
	self._name_rect = { x = 0, y = 0, w = 0, h = 0 }
	self._stage_params = table_create(0, 6)
	self._hero_slots = table_create(16, 0)
	self._hits = table_create(48, 0)
	self._hit_n = 0
	return self
end

function CreateScreen:init_roles(roles_obj, saves)
	self.roles = roles_obj
	self.scroll_pos = roles_obj.role_idx
	self:sync_saves(saves)
end

return create_mod
