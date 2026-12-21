-- Character Creation Screen (Stage 2):
-- Renders the live lit.glsl mountain-gate stage + naturally spaced 8-dir hero carousel
-- + indigo-gold pixel-art UI built as a pure Lua declarative reactive Yoga component tree
-- (ui.view + ui.signal) with cached integer rectangles.
local math_abs <const> = math.abs
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local type <const> = type
local utf8_codepoint <const> = utf8.codepoint

local soluna_app <const> = require "soluna.app"
local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local DUSK_START_HOUR <const> = 18.5
local STAGE_TOD_SPEED <const> = 0.08 -- calm live 24h cycle (~5 min full day while lingering)
local SWIPE_THRESHOLD <const> = 28
local CHAR_BACKSPACE <const> = 8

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

local function hit_add(self, kind, x, y, w, h, arg)
	local n <const> = self._hit_n + 1
	self._hit_n = n
	local r = self._hits[n]
	if not r then
		r = table_create(0, 6)
		self._hits[n] = r
	end
	r.kind = kind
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

local function apply_ime_rect(rect, scale, sx, sy)
	if not soluna_app.set_ime_rect then
		return
	end
	if not rect then
		pcall(soluna_app.set_ime_rect, nil)
		return
	end
	pcall(soluna_app.set_ime_rect, {
		x = sx + rect.x * scale,
		y = sy + rect.y * scale,
		width = rect.w * scale,
		height = rect.h * scale,
		text_color = 0xfff8faff,
	})
end

function CreateScreen:set_editing(active)
	self._set_editing_name(active == true)
end

function CreateScreen:sync_latest_save(latest_save)
	self.latest_save = latest_save or nil
	self._set_has_save(self.latest_save ~= nil)
end

function CreateScreen:show_conflict(save_entry, pending_tutorial, changed)
	S.begin_batch()
	self._conflict_tutorial = pending_tutorial == true
	self._set_notice(nil)
	self._set_notice_player(nil)
	self._set_conflict_changed(changed == true)
	self._set_conflict_save(save_entry or nil)
	S.end_batch()
end

function CreateScreen:show_notice(reason, player_name)
	S.begin_batch()
	self._conflict_tutorial = false
	self._set_conflict_changed(false)
	self._set_conflict_save(nil)
	self._set_notice_player(player_name or nil)
	self._set_notice(reason or "invalid")
	S.end_batch()
end

function CreateScreen:clear_conflict()
	S.begin_batch()
	self._conflict_tutorial = false
	self._set_conflict_changed(false)
	self._set_conflict_save(nil)
	self._set_notice_player(nil)
	self._set_notice(nil)
	S.end_batch()
end

function CreateScreen:on_lang_changed(ui_font, lang_busy)
	S.begin_batch()
	if self.roles and not self._conflict_save() then
		self.roles:sync_default_name_on_lang()
	end
	self._set_lang_id(lang.current())
	self._set_font_ver(lang.font_version())
	if lang_busy ~= nil then
		self._set_lang_busy(lang_busy == true)
	end
	if ui_font and ui_font ~= 0 then
		self._set_ui_font(ui_font)
	end
	S.end_batch()
end

function CreateScreen:on_resize()
	local w <const> = self.world
	S.begin_batch()
	self._set_vw(w.vw or 0)
	self._set_vh(w.vh or 0)
	self._set_scale(w.scale or 1)
	self._set_sx(w.sx or 0)
	self._set_sy(w.sy or 0)
	S.end_batch()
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

function CreateScreen:dispose()
	self:deactivate()
	if self._dispose then
		self._dispose()
		self._dispose = nil
	end
end

function CreateScreen:cycle_tod()
	local world <const> = self.world
	local count <const> = world:tod_preset_count()
	if count <= 0 then
		return
	end
	if not self._tod_preset_idx then
		self._tod_preset_idx = world:tod_nearest_preset(self.stage_hour)
	end
	self._tod_preset_idx = (self._tod_preset_idx % count) + 1
	self.stage_hour = world:tod_preset_hour(self._tod_preset_idx)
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
		self:clear_conflict()
	elseif h.kind == "race_step" then
		roles:step_race(h.arg)
	elseif h.kind == "align_step" then
		roles:step_align(h.arg)
	elseif h.kind == "gend" then
		roles:set_gend(h.arg)
	elseif h.kind == "random_all" then
		roles:randomize_all()
		self:clear_conflict()
	elseif h.kind == "lang" then
		if self.on_toggle_lang then
			self.on_toggle_lang()
		end
	elseif h.kind == "resume" then
		if self.latest_save and self.on_resume then
			self.on_resume(self.latest_save)
		end
	elseif h.kind == "conflict_resume" then
		local cs <const> = self._conflict_save()
		if cs and self.on_resume then
			self.on_resume(cs)
		end
	elseif h.kind == "conflict_alt" then
		local cs <const> = self._conflict_save()
		local n <const> = self._notice()
		if cs and self.is_debug then
			if self.on_launch then
				self.on_launch(roles:build_launch_config(self._conflict_tutorial, cs))
			end
		elseif n == "save_missing" or n == "duplicate" or n == "no_compress" then
			self:clear_conflict()
		else
			self:clear_conflict()
			self:set_editing(true)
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
	self._dragging = true
	self._drag_x0 = lx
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
	if self._editing_name() then
		if keycode == input_mod.K_BACKSPACE then
			roles:backspace_name()
			self._suppress_bs_char = true
			self:clear_conflict()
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
	elseif keycode == input_mod.K_ESCAPE and self._banner_active() then
		self:clear_conflict()
	end
end

function CreateScreen:on_char(val)
	local roles <const> = self.roles
	if not roles then
		return
	end
	if self._editing_name() then
		local first_cp = nil
		if type(val) == "number" then
			first_cp = val
		elseif type(val) == "string" and val ~= "" then
			first_cp = utf8_codepoint(val, 1, 1)
		end
		if first_cp == CHAR_BACKSPACE then
			if self._suppress_bs_char then
				self._suppress_bs_char = false
				return
			end
			roles:backspace_name()
			self:clear_conflict()
			return
		end
		self._suppress_bs_char = false
		if roles:append_name_cp(val) then
			self:clear_conflict()
		end
		return
	end
	-- Convenient keyboard shortcuts when not editing name
	local cp <const> = (type(val) == "number") and val or ((type(val) == "string" and val ~= "") and utf8_codepoint(val, 1, 1) or nil)
	if cp == 97 or cp == 65 then -- a/A
		roles:step_role(-1)
	elseif cp == 100 or cp == 68 then -- d/D
		roles:step_role(1)
	elseif cp == 113 or cp == 81 then -- q/Q rotate left
		self.center_dir = ((self.center_dir - 2) % 8) + 1
	elseif cp == 101 or cp == 69 then -- e/E rotate right
		self.center_dir = (self.center_dir % 8) + 1
	elseif cp == 114 or cp == 82 then -- r/R randomize
		roles:randomize_all()
		self:clear_conflict()
	end
end

local function draw_top_seals(self, rects, batch, ctx, ui_font, lang_busy)
	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Top-left: Guide (moved here from bottom deck when a local save exists)
	if self.latest_save then
		local tr <const> = rects.top_tutorial
		local r <const> = hit_add(self, "tutorial", tr.x, tr.y, tr.w, tr.h)
		local hov <const> = pt_in(mx, my, r)
		pui.indigo_panel(batch, tr.x, tr.y, tr.w, tr.h, false, hov)
		pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.tutorial"), tr.x, tr.y, tr.w, tr.h, hov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_CV)
	end

	-- Top-right: Randomize + Language switch pill
	local br <const> = rects.random_btn
	local rhit <const> = hit_add(self, "random_all", br.x, br.y, br.w, br.h)
	local rhov <const> = pt_in(mx, my, rhit)
	pui.indigo_panel(batch, br.x, br.y, br.w, br.h, false, rhov)
	pui.dice(batch, br.x + 5, br.y + (br.h - 9) // 2, rhov)
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.random"), br.x + 15, br.y, br.w - 17, br.h, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local lang_txt <const> = lang_busy and "..." or lang.short_label()
	local lr <const> = rects.lang_btn
	local lhit <const> = hit_add(self, "lang", lr.x, lr.y, lr.w, lr.h)
	local lhov <const> = pt_in(mx, my, lhit)
	pui.indigo_panel(batch, lr.x, lr.y, lr.w, lr.h, false, lhov)
	pui.shadow_text(batch, ctx, ui_font, 10, lang_txt, lr.x, lr.y, lr.w, lr.h, lhov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)
end

local function draw_sky_title(self, rects, batch, ctx, ui_font, role_code)
	local tr <const> = rects.role_title
	local hide_desc <const> = self._stage_hide_desc
	local title_sz <const> = self._stage_title_sz
	local role_name <const> = lang.t(ROLE_NAME_KEY[role_code] or "cc.role.Wiz")
	local fver <const> = self._font_ver()
	if role_name ~= self._title_w_str or title_sz ~= self._title_w_sz or ui_font ~= self._title_w_font or fver ~= self._title_w_ver then
		self._title_w_str = role_name
		self._title_w_sz = title_sz
		self._title_w_font = ui_font
		self._title_w_ver = fver
		self._title_w = ctx:measure_width(ui_font, title_sz, role_name)
	end
	local text_w <const> = self._title_w
	local cx <const> = tr.x + (tr.w // 2)
	local cy <const> = tr.y + (tr.h // 2)

	pui.outlined_text(batch, ctx, ui_font, title_sz, role_name, tr.x, tr.y, tr.w, tr.h, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local half_t <const> = (text_w // 2) + (hide_desc and 8 or 12)
	local line_len <const> = math_max(hide_desc and 10 or 18, math_min(64, (tr.w // 2) - half_t - 8))
	if not hide_desc and line_len >= 16 then
		for s = -1, 1, 2 do
			local xi <const> = cx + s * half_t
			local xo <const> = cx + s * (half_t + line_len)
			local x0 <const> = (xi < xo) and xi or xo
			local lw <const> = (xi < xo) and (xo - xi) or (xi - xo)
			batch:add(quad(lw, 3, pui.INK), x0, cy - 1)
			batch:add(quad(lw, 1, pui.GOLD), x0, cy)
			batch:add(quad(5, 5, pui.INK), xi - 2, cy - 2)
			batch:add(quad(3, 3, pui.GOLD_HI), xi - 1, cy - 1)
		end
	end

	if not hide_desc then
		local dr <const> = rects.role_desc
		local desc <const> = lang.t(ROLE_DESC_KEY[role_code] or "cc.desc.Wiz")
		pui.outlined_text(batch, ctx, ui_font, 10, desc, dr.x, dr.y, dr.w, dr.h, pui.TXT, pui.INK, ALIGN_CV)
	end
end

local function draw_cycle_field(self, batch, ctx, ui_font, lr, br, pr, nr, dr, label_txt, val_txt, count, active_pos, kind)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	pui.shadow_text(batch, ctx, ui_font, 10, label_txt, lr.x, lr.y, lr.w, lr.h, pui.SUB, pui.INK, ALIGN_CV)

	local x <const>, y <const>, w <const>, h <const> = br.x, br.y, br.w, br.h
	local cy <const> = y + (h // 2)
	local box_hov <const> = (count > 1) and (mx and my and mx >= x and mx < x + w and my >= y and my < y + h)
	pui.trough(batch, x, y, w, h, false, box_hov)

	if count > 1 then
		local lhit <const> = hit_add(self, kind, pr.x, pr.y, pr.w, pr.h, -1)
		local rhit <const> = hit_add(self, kind, nr.x, nr.y, nr.w, nr.h, 1)
		local lhov <const> = pt_in(mx, my, lhit)
		local rhov <const> = pt_in(mx, my, rhit)
		pui.tri(batch, x + 7, cy, "left", lhov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.tri(batch, x + w - 7, cy, "right", rhov and pui.TXT or pui.GOLD_HI, pui.INK)
	end
	pui.shadow_text(batch, ctx, ui_font, 12, val_txt, x + 12, y, w - 24, h, pui.TXT, pui.INK, ALIGN_CV)
	pui.choice_dots(batch, dr.x + (dr.w // 2), dr.y, count, active_pos)
end

local function draw_name_field(self, rects, batch, ctx, ui_font, clock)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local lr <const> = rects.name_label
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.name"), lr.x, lr.y, lr.w, lr.h, pui.SUB, pui.INK, ALIGN_CV)

	local br <const> = rects.name_box
	local ir <const> = rects.name_input
	local dr <const> = rects.name_dice
	local box_r <const> = hit_add(self, "name_box", ir.x, ir.y, ir.w, ir.h)
	local dice_r <const> = hit_add(self, "name_dice", dr.x, dr.y, dr.w, dr.h)
	local box_hov <const> = pt_in(mx, my, box_r)
	local dice_hov <const> = pt_in(mx, my, dice_r)
	local editing <const> = self._editing_name()
	local has_banner <const> = self._banner_active()

	pui.trough(batch, br.x, br.y, br.w, br.h, editing or has_banner, box_hov)

	local display_name <const> = self.roles.name
	local fver <const> = self._font_ver()
	if display_name ~= self._name_w_str or ui_font ~= self._name_w_font or fver ~= self._name_w_ver then
		self._name_w_str = display_name
		self._name_w_font = ui_font
		self._name_w_ver = fver
		self._name_w = ctx:measure_width(ui_font, 12, display_name)
	end
	local text_w <const> = self._name_w
	local clip_x <const> = ir.x + 4
	local clip_w <const> = math_max(8, ir.w - 6)
	local caret_pad <const> = editing and 3 or 0
	local center_right <const> = br.x + (br.w // 2) + (text_w // 2)

	batch:add(matclip.rect(clip_w, br.h), clip_x, br.y)
	local caret_x
	if text_w <= clip_w - caret_pad and center_right <= clip_x + clip_w - caret_pad then
		pui.shadow_text(batch, ctx, ui_font, 12, display_name, br.x + 6, br.y, br.w - 12, br.h, pui.TXT, pui.INK, ALIGN_CV)
		caret_x = center_right + 2
	else
		-- Keep the editing tail strictly visible inside the input clip when a long name exceeds box width.
		local draw_w <const> = math_max(clip_w, text_w + 8)
		local draw_x <const> = clip_x + clip_w - text_w - caret_pad
		pui.shadow_text(batch, ctx, ui_font, 12, display_name, draw_x, br.y, draw_w, br.h, pui.TXT, pui.INK, ALIGN_LV)
		caret_x = clip_x + clip_w - 2
	end
	if editing and (math_floor(clock * 2.2) % 2 == 0) then
		batch:add(quad(1, br.h - 10, pui.GOLD_HI), math_min(caret_x, clip_x + clip_w - 1), br.y + 5)
	end
	batch:add(matclip.rect())

	pui.dice(batch, dr.x + (dr.w - 9) // 2, dr.y + (dr.h - 9) // 2, dice_hov)
end

local function draw_conflict_bar(self, rects, batch, ctx, ui_font)
	if not self._banner_active() then
		return
	end
	local has_conflict <const> = (self._conflict_save() ~= nil)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local bar <const> = rects.conflict_bar
	local mr <const> = rects.conflict_msg
	local ar <const> = rects.conflict_alt

	pui.indigo_panel(batch, bar.x, bar.y, bar.w, bar.h, false, true)

	local msg <const> = self._conflict_msg
	local msg_w <const> = math_max(mr.w, self._conflict_msg_w)
	batch:add(matclip.rect(mr.w, mr.h), mr.x, mr.y)
	pui.shadow_text(batch, ctx, ui_font, 10, msg, mr.x, mr.y, msg_w, mr.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	batch:add(matclip.rect())

	if has_conflict then
		local rr <const> = rects.conflict_resume
		local rhit <const> = hit_add(self, "conflict_resume", rr.x, rr.y, rr.w, rr.h)
		local rhov <const> = pt_in(mx, my, rhit)
		pui.indigo_panel(batch, rr.x, rr.y, rr.w, rr.h, false, rhov)
		pui.shadow_text(batch, ctx, ui_font, 10, self._conflict_res_lbl, rr.x, rr.y, rr.w, rr.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
	end

	local ahit <const> = hit_add(self, "conflict_alt", ar.x, ar.y, ar.w, ar.h)
	local ahov <const> = pt_in(mx, my, ahit)
	pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, ahov)
	pui.shadow_text(batch, ctx, ui_font, 10, self._conflict_alt_lbl, ar.x, ar.y, ar.w, ar.h, ahov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)
end

-- Unified deck renderer reading every widget rect from the single responsive Yoga tree.
local function draw_deck(self, rects, is_desktop, batch, ctx, ui_font, clock)
	local roles <const> = self.roles
	local mx <const>, my <const> = self.hover_x, self.hover_y

	draw_conflict_bar(self, rects, batch, ctx, ui_font)

	-- Mobile carousel arrows flanking rosary dots
	if not is_desktop then
		local alr <const> = rects.role_l
		local arr <const> = rects.role_r
		local al <const> = hit_add(self, "role_step", alr.x, alr.y, alr.w, alr.h, -1)
		local ar <const> = hit_add(self, "role_step", arr.x, arr.y, arr.w, arr.h, 1)
		local al_hov <const> = pt_in(mx, my, al)
		local ar_hov <const> = pt_in(mx, my, ar)
		pui.indigo_panel(batch, alr.x, alr.y, alr.w, alr.h, false, al_hov)
		pui.tri(batch, alr.x + (alr.w // 2), alr.y + (alr.h // 2), "left", al_hov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, arr.x, arr.y, arr.w, arr.h, false, ar_hov)
		pui.tri(batch, arr.x + (arr.w // 2), arr.y + (arr.h // 2), "right", ar_hov and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	-- Rosary beads centered in rosary_bar
	local rbr <const> = rects.rosary_bar
	local ros_cx <const> = rbr.x + (rbr.w // 2)
	local ros_cy <const> = rbr.y + (rbr.h // 2)
	local r_step <const> = (rbr.w >= 200) and 11 or ((rbr.w >= 150) and 10 or 9)
	pui.rosary(batch, ros_cx, ros_cy, roles:role_count(), roles.role_idx, r_step)

	-- Indigo-gold outer deck panel
	local dk <const> = rects.deck
	pui.indigo_panel(batch, dk.x, dk.y, dk.w, dk.h, true, false)

	-- Decorative dividers positioned by Yoga (div1/div4 flip vertical <-> horizontal)
	local d1 <const>, d2 <const>, d3 <const>, d4 <const> = rects.div1, rects.div2, rects.div3, rects.div4
	if is_desktop then
		pui.divider_v(batch, d1.x, d1.y, d1.y + d1.h)
		pui.divider_v(batch, d4.x, d4.y, d4.y + d4.h)
	else
		pui.divider_h(batch, d1.x, d1.x + d1.w, d1.y)
		pui.divider_h(batch, d4.x, d4.x + d4.w, d4.y)
	end
	pui.divider_v(batch, d2.x, d2.y, d2.y + d2.h)
	pui.divider_v(batch, d3.x, d3.y, d3.y + d3.h)

	-- 1. Name
	draw_name_field(self, rects, batch, ctx, ui_font, clock)

	-- 2. Race
	local race <const> = roles:current_race()
	draw_cycle_field(self, batch, ctx, ui_font,
		rects.race_label, rects.race_box, rects.race_prev, rects.race_next, rects.race_dots,
		lang.t("cc.race"), lang.t(RACE_KEY[race.code] or "cc.race.Hum"),
		roles.valid_race_n, roles.race_pos, "race_step")

	-- 3. Gender (hand-pixelled ♂ / ♀ seals)
	local gl <const> = rects.gender_label
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.gender"), gl.x, gl.y, gl.w, gl.h, pui.SUB, pui.INK, ALIGN_CV)
	local m_ok <const> = roles:is_gend_allowed(1)
	local f_ok <const> = roles:is_gend_allowed(2)
	local mrc <const> = rects.gend_m
	local frc <const> = rects.gend_f
	local mr <const> = hit_add(self, "gend", mrc.x, mrc.y, mrc.w, mrc.h, 1)
	local fr <const> = hit_add(self, "gend", frc.x, frc.y, frc.w, frc.h, 2)
	pui.gender_seal(batch, mrc.x, mrc.y, mrc.w, mrc.h, false, roles.gend_idx == 1, m_ok, m_ok and pt_in(mx, my, mr))
	pui.gender_seal(batch, frc.x, frc.y, frc.w, frc.h, true, roles.gend_idx == 2, f_ok, f_ok and pt_in(mx, my, fr))

	-- 4. Alignment
	local align <const> = roles:current_align()
	draw_cycle_field(self, batch, ctx, ui_font,
		rects.align_label, rects.align_box, rects.align_prev, rects.align_next, rects.align_dots,
		lang.t("cc.align"), lang.t(ALIGN_KEY[align.code] or "cc.align.Neu"),
		roles.valid_align_n, roles.align_pos, "align_step")

	-- 5. Equal-height hexagonal action plaques: Resume (when save exists) or Guide + Begin
	local has_save <const> = self.latest_save ~= nil
	local lrc <const> = rects.action_left_btn
	local src <const> = rects.start_btn
	local lr <const> = hit_add(self, has_save and "resume" or "tutorial", lrc.x, lrc.y, lrc.w, lrc.h)
	local sr <const> = hit_add(self, "start", src.x, src.y, src.w, src.h)
	pui.hex_plaque(batch, ctx, ui_font, 12, lrc.x, lrc.y, lrc.w, lrc.h, lang.t(has_save and "cc.resume" or "cc.tutorial"), false, pt_in(mx, my, lr))
	pui.hex_plaque(batch, ctx, ui_font, 12, src.x, src.y, src.w, src.h, lang.t("cc.start"), true, pt_in(mx, my, sr))

	return ros_cx, ros_cy, r_step
end

function CreateScreen:draw(batch, ctx, dt, clock, lang_busy, ui_font)
	local roles <const> = self.roles
	local world <const> = self.world
	if not roles or not world.ready or world.unsupported then
		return
	end

	-- Advance gentle live 24h TOD while lingering on the screen
	self.stage_hour = (self.stage_hour + dt * STAGE_TOD_SPEED) % 24.0

	-- Critically-damped spring for smooth straight-line horizontal carousel glide.
	local n <const> = roles:role_count()
	local diff <const> = ((roles.role_idx - self.scroll_pos + n * 0.5) % n) - n * 0.5
	local vel <const> = self.scroll_vel
	if math_abs(diff) < 0.003 and math_abs(vel) < 0.02 then
		self.scroll_pos = roles.role_idx
		self.scroll_vel = 0.0
	else
		local adt <const> = math_min(dt, 1.0 / 30.0)
		local omega <const> = 13.5
		local exp_f <const> = math_exp(-omega * adt)
		local x0 <const> = -diff
		local c2 <const> = vel + omega * x0
		local x1 <const> = (x0 + c2 * adt) * exp_f
		local v1 <const> = (vel - omega * c2 * adt) * exp_f
		self.scroll_pos = ((roles.role_idx + x1 - 1.0) % n) + 1.0
		self.scroll_vel = v1
	end

	-- Push async font/loading inputs into signals; viewport dims sync via constructor & on_resize().
	if not self._draw_ctx then
		self._draw_ctx = ctx
	end
	S.begin_batch()
	self._set_lang_busy(lang_busy == true)
	self._set_ui_font(ui_font)
	self._set_font_ver(lang.font_version())
	S.end_batch()

	local vw <const> = self._vw()
	local is_desktop <const> = self._is_desktop()
	local rects <const> = self._rects
	local use_2x <const> = self._stage_use_2x

	local sp <const> = self._stage_params
	sp.role_code = roles:current_role().code
	sp.role_count = n
	sp.scroll_pos = self.scroll_pos
	sp.center_dir = self.center_dir
	sp.hour = self.stage_hour
	sp.origin_y = self._stage_origin_y
	sp.use_2x = use_2x
	sp.show_flanks = self._stage_show_flanks

	-- 1. Render real-time lit mountain-gate stage + visible heroes
	local slot_n <const>, dais_u <const>, dais_v <const> = world:draw_stage(batch, sp, clock, self._hero_slots)

	-- 2. Draw pixel UI on the exact same integer pixel layer
	hit_clear(self)
	batch:layer(world.scale, world.sx, world.sy)

	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- World-anchored hero hit zones + flanking names beneath boots + steady dais turn arrows
	local show_flank_name <const> = self._stage_show_flank_name
	local hit_hw <const> = use_2x and 30 or 18
	local hit_h <const> = use_2x and 110 or 56
	if self._stage_show_turn_arrows then
		local rx <const> = use_2x and (is_desktop and 68 or 54) or 34
		local ry <const> = use_2x and (is_desktop and 15 or 13) or 8
		local tl <const> = hit_add(self, "turn", dais_u - rx - 10, dais_v - 4, 34, 24, -1)
		local tr <const> = hit_add(self, "turn", dais_u + rx - 24, dais_v - 4, 34, 24, 1)
		pui.curved_turn_arrows(batch, dais_u, dais_v + 2, rx, ry, pt_in(mx, my, tl), pt_in(mx, my, tr))
	end
	for i = 1, slot_n do
		local hs <const> = self._hero_slots[i]
		if not hs.is_center then
			local hx0 <const> = math_max(0, hs.u - hit_hw)
			local hx1 <const> = math_min(vw, hs.u + hit_hw)
			if hx1 > hx0 then
				hit_add(self, "role_pick", hx0, hs.v - hit_h, hx1 - hx0, hit_h + 8, hs.role_idx)
			end
			if show_flank_name and hs.u >= 20 and hs.u <= (vw - 20) and math_abs(hs.u - dais_u) <= 180 then
				local fcode <const> = roles.roles[hs.role_idx].code
				local fname <const> = lang.t(ROLE_NAME_KEY[fcode] or "cc.role.Wiz")
				local tx <const> = math_max(1, math_min(vw - 93, hs.u - 46))
				pui.outlined_text(batch, ctx, ui_font, 10, fname, tx, hs.v + 4, 92, 14, pui.FLANK, pui.INK, ALIGN_CV)
			end
		end
	end

	-- Desktop stage-flanking carousel arrows outside the visible heroes
	if is_desktop then
		local arrow_dx <const> = math_min(236, math_max(185, (vw // 2) - 56))
		local ay <const> = dais_v - (use_2x and 48 or 26)
		local al <const> = hit_add(self, "role_step", dais_u - arrow_dx - 11, ay, 22, 22, -1)
		local ar <const> = hit_add(self, "role_step", dais_u + arrow_dx - 11, ay, 22, 22, 1)
		local alh <const> = pt_in(mx, my, al)
		local arh <const> = pt_in(mx, my, ar)
		pui.indigo_panel(batch, al.x, al.y, al.w, al.h, false, alh)
		pui.tri(batch, al.x + 11, al.y + 11, "left", alh and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, arh)
		pui.tri(batch, ar.x + 11, ar.y + 11, "right", arh and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	-- Floating sky title + flavor line
	draw_sky_title(self, rects, batch, ctx, ui_font, roles:current_role().code)

	-- Top seals: left Guide (when save exists) & right Randomize + Language
	draw_top_seals(self, rects, batch, ctx, ui_font, lang_busy)

	-- Unified responsive bottom deck + save conflict / notice banner when active
	local ros_cx <const>, ros_cy <const>, r_step <const> = draw_deck(self, rects, is_desktop, batch, ctx, ui_font, clock)

	-- Individual clickable rosary beads
	local rx0 <const> = ros_cx - ((n - 1) * r_step) // 2
	for i = 1, n do
		hit_add(self, "role_pick", rx0 + (i - 1) * r_step - 4, ros_cy - 5, 9, 11, i)
	end

	batch:layer()
end

-- Single responsive pure-Lua declarative Yoga component tree shared across Desktop & Mobile.
-- Only nodes actually read by draw/hit/metrics/IME carry an `id`; all edge-valued dynamic
-- props preserve identical word counts across breakpoints so luayoga.c resets every edge cleanly.
local function NameField(m)
	return Column {
		alignItems = "center",
		width = m.name_w,
		gap = m.label_gap,
		Box { id = "name_label", width = "100%", height = 12 },
		Row {
			id = "name_box",
			width = "100%",
			height = m.box_h,
			Box { id = "name_input", flex = 1, height = m.box_h },
			Box { id = "name_dice", width = 18, height = m.box_h },
		},
	}
end

local function AttrField(prefix, m)
	return Column {
		alignItems = "center",
		width = m.attr_w,
		flex = m.attr_flex,
		gap = m.label_gap,
		Box { id = prefix .. "_label", width = "100%", height = 12 },
		Row {
			id = prefix .. "_box",
			width = "100%",
			height = m.box_h,
			Box { id = prefix .. "_prev", flex = 1, height = m.box_h },
			Box { id = prefix .. "_next", flex = 1, height = m.box_h },
		},
		Box { id = prefix .. "_dots", width = "100%", height = 3 },
	}
end

local function GenderField(m)
	return Column {
		alignItems = "center",
		width = m.gend_col_w,
		flex = m.attr_flex,
		gap = m.label_gap,
		Box { id = "gender_label", width = "100%", height = 12 },
		Row {
			justify = "center",
			width = "100%",
			gap = 6,
			height = m.box_h,
			Box { id = "gend_m", width = m.gend_btn_w, height = m.box_h },
			Box { id = "gend_f", width = m.gend_btn_w, height = m.box_h },
		},
	}
end

local function ActionButtons(m)
	return Row {
		flex = m.act_flex,
		width = m.act_w,
		justify = "center",
		alignItems = "center",
		gap = m.act_gap,
		padding = m.act_pad,
		margin = m.act_margin,
		Box { id = "action_left_btn", width = m.btn_w, height = m.btn_h },
		Box { id = "start_btn", width = m.btn_w, height = m.btn_h },
	}
end

local function TopBar(m)
	return Row {
		id = "top_bar",
		alignItems = "center",
		height = m.top_h,
		Box {
			id = "top_tutorial",
			display = m.top_tut_display,
			width = m.top_tut_w,
			height = m.top_h,
		},
		Box { flex = 1 },
		Row {
			alignItems = "center",
			gap = 4,
			Box { id = "random_btn", width = m.random_w, height = m.top_h },
			Box { id = "lang_btn", width = m.lang_w, height = m.top_h },
		},
	}
end

local function TitleWrap(m)
	return Column {
		position = "absolute",
		top = m.title_top,
		left = 8,
		right = 8,
		alignItems = "center",
		gap = m.title_gap,
		Box { id = "role_title", width = "100%", height = m.title_h },
		Box { id = "role_desc", width = "100%", height = 14, display = m.desc_display },
	}
end

local function ConflictBar(m)
	return Row {
		id = "conflict_bar",
		display = m.conflict_display,
		alignItems = "center",
		width = m.conflict_w,
		maxWidth = m.conflict_max_w,
		height = m.conflict_h,
		padding = m.conflict_pad,
		gap = m.conflict_gap,
		Box { id = "conflict_msg", flex = 1, height = m.conflict_msg_h },
		Box { id = "conflict_resume", display = m.conflict_res_display, width = m.conflict_res_w, height = m.conflict_btn_h },
		Box { id = "conflict_alt", width = m.conflict_alt_w, height = m.conflict_btn_h },
	}
end

local function ResponsiveDeck(m)
	return Column {
		width = "100%",
		alignItems = "center",
		gap = m.bottom_gap,
		Row {
			alignItems = "center",
			width = m.car_w,
			maxWidth = 350,
			padding = m.car_pad,
			height = m.car_bar_h,
			Box { id = "role_l", display = m.mobile_display, width = m.car_h, height = m.car_h },
			Box { id = "rosary_bar", flex = 1, height = m.car_bar_h },
			Box { id = "role_r", display = m.mobile_display, width = m.car_h, height = m.car_h },
		},
		Box {
			id = "deck",
			direction = m.deck_dir,
			alignItems = "flex-start",
			width = m.deck_w,
			maxWidth = m.deck_max_w,
			height = m.deck_h,
			padding = m.deck_pad,
			gap = m.deck_gap,
			NameField(m),
			Box { id = "div1", width = m.outer_div_w, height = m.outer_div_h, margin = m.outer_div_margin },
			Row {
				alignItems = "flex-start",
				width = m.attrs_w,
				gap = m.attrs_gap,
				AttrField("race", m),
				Box { id = "div2", width = 1, height = m.inner_div_h, margin = "2 0 0 0" },
				GenderField(m),
				Box { id = "div3", width = 1, height = m.inner_div_h, margin = "2 0 0 0" },
				AttrField("align", m),
			},
			Box { id = "div4", width = m.outer_div_w, height = m.outer_div_h, margin = m.outer_div_margin },
			ActionButtons(m),
		},
	}
end

local function setup_reactive_ui(self)
	local w0 <const> = self.world

	local _, dispose <const> = S.root(function()
		local vw <const>, set_vw <const> = S.signal(w0 and w0.vw or 0)
		local vh <const>, set_vh <const> = S.signal(w0 and w0.vh or 0)
		local scale <const>, set_scale <const> = S.signal(w0 and w0.scale or 1)
		local sx <const>, set_sx <const> = S.signal(w0 and w0.sx or 0)
		local sy <const>, set_sy <const> = S.signal(w0 and w0.sy or 0)
		local has_save <const>, set_has_save <const> = S.signal(false)
		local conflict_save <const>, set_conflict_save <const> = S.signal(nil)
		local conflict_changed <const>, set_conflict_changed <const> = S.signal(false)
		local notice <const>, set_notice <const> = S.signal(nil)
		local notice_player <const>, set_notice_player <const> = S.signal(nil)
		local lang_id <const>, set_lang_id <const> = S.signal(lang.current())
		local lang_busy <const>, set_lang_busy <const> = S.signal(false)
		local ui_font <const>, set_ui_font <const> = S.signal(0)
		local font_ver <const>, set_font_ver <const> = S.signal(lang.font_version())
		local editing_name <const>, set_editing_name <const> = S.signal(false)

		local banner_active <const> = S.memo(function()
			return conflict_save() ~= nil or notice() ~= nil
		end)
		local is_desktop <const> = S.memo(function() return vw() >= 600 end)
		local ultra <const> = S.memo(function() return (not is_desktop()) and vh() < 300 end)
		local compact_m <const> = S.memo(function() return (not is_desktop()) and vh() <= 388 end)
		local short_m <const> = S.memo(function() return (not is_desktop()) and vh() < 500 end)
		local hide_desc <const> = S.memo(function()
			if ultra() then
				return true
			end
			local h <const> = vh()
			if is_desktop() then
				return banner_active() and h < 260
			end
			return banner_active() and h < 312
		end)
		local title_sz <const> = S.memo(function()
			local h <const> = vh()
			if is_desktop() then
				return (h < 380) and 18 or 24
			end
			if ultra() then return 14 end
			if h <= 340 then return 16 end
			if compact_m() then return 18 end
			return short_m() and 18 or 24
		end)
		local ready <const> = S.memo(function()
			return self._draw_ctx ~= nil and vw() > 0 and vh() > 0 and ui_font() > 0
		end)

		local function measure_w(text, pad, min_w)
			local _ <const> = font_ver()
			local font_id <const> = ui_font()
			local ctx <const> = self._draw_ctx
			if not ctx or font_id == 0 then
				return min_w
			end
			return math_max(min_w, ctx:measure_width(font_id, 10, text) + pad)
		end

		local function banner_alt_key(cs, n)
			if cs and self.is_debug then
				return "cc.conflict_overwrite"
			end
			if n == "save_missing" or n == "duplicate" or n == "no_compress" then
				return "prompt.ok"
			end
			return "cc.conflict_rename"
		end

		-- Cache conflict / notice banner strings and measured width once per change.
		S.effect(function()
			local _ <const> = lang_id()
			local _fv <const> = font_ver()
			local font_id <const> = ui_font()
			local cs <const> = conflict_save()
			local chg <const> = conflict_changed()
			local n <const> = notice()
			local np <const> = notice_player()
			local ctx <const> = self._draw_ctx
			if (cs or n) and ctx and font_id > 0 then
				local res_lbl <const> = cs and lang.t("cc.conflict_resume") or ""
				local alt_lbl <const> = lang.t(banner_alt_key(cs, n))
				local msg
				if cs then
					if self.is_debug then
						msg = lang.t(chg and "cc.save_changed_debug" or "cc.save_conflict_debug")
					else
						self._conflict_fmt_args.name = cs.player
						msg = lang.t(chg and "cc.save_changed" or "cc.save_conflict", self._conflict_fmt_args)
					end
				elseif n == "too_long" then
					msg = lang.t("cc.name_too_long")
				elseif n == "save_missing" then
					msg = lang.t("cc.save_missing")
				elseif n == "duplicate" then
					self._conflict_fmt_args.name = np or ""
					msg = lang.t("cc.save_duplicate", self._conflict_fmt_args)
				elseif n == "no_compress" then
					self._conflict_fmt_args.name = np or ""
					msg = lang.t("cc.save_no_compress", self._conflict_fmt_args)
				else
					msg = lang.t("cc.name_invalid")
				end
				self._conflict_msg = msg
				self._conflict_msg_w = ctx:measure_width(font_id, 10, msg) + 6
				self._conflict_res_lbl = res_lbl
				self._conflict_alt_lbl = alt_lbl
			else
				self._conflict_msg = ""
				self._conflict_msg_w = 0
			end
		end)

		local car_h <const> = S.memo(function() return ultra() and 18 or 22 end)
		local m <const> = {
			screen_pad = S.memo(function()
				local w <const>, h <const> = vw(), vh()
				if is_desktop() then
					if w < 620 then
						return (h >= 420) and "11 6 12 6" or "11 6 8 6"
					end
					return (h >= 420) and "11 14 12 14" or "11 14 8 14"
				end
				if ultra() then return "4 8 3 8" end
				if compact_m() then return "8 10 6 10" end
				if h >= 700 then return "14 14 40 14" end
				if h >= 600 then return "14 14 22 14" end
				return "10 10 8 10"
			end),
			top_h = S.memo(function()
				return (is_desktop() or compact_m()) and 18 or 20
			end),
			top_tut_display = S.memo(function() return has_save() and "flex" or "none" end),
			top_tut_w = S.memo(function()
				if not has_save() then return 48 end
				local _ <const> = lang_id()
				return measure_w(lang.t("cc.tutorial"), 14, 42)
			end),
			random_w = S.memo(function()
				local _ <const> = lang_id()
				return measure_w(lang.t("cc.random"), 22, 46)
			end),
			lang_w = S.memo(function()
				local _ <const> = lang_id()
				local txt <const> = lang_busy() and "..." or lang.short_label()
				return measure_w(txt, 12, 32)
			end),
			title_top = S.memo(function()
				local h <const> = vh()
				if is_desktop() then return (h < 380) and 25 or 35 end
				if ultra() then return 4 end
				if h <= 340 then return 8 end
				if compact_m() then return 12 end
				return (h >= 600) and 68 or 34
			end),
			title_gap = S.memo(function()
				if is_desktop() then return (vh() < 380) and 2 or 4 end
				return short_m() and 2 or 4
			end),
			title_h = S.memo(function()
				local h <const> = vh()
				if is_desktop() then return (h < 380) and 22 or 28 end
				if ultra() then return 16 end
				if h <= 340 then return 18 end
				if compact_m() then return 20 end
				return short_m() and 22 or 28
			end),
			desc_display = S.memo(function() return hide_desc() and "none" or "flex" end),
			bottom_gap = S.memo(function()
				if is_desktop() then return 4 end
				return ultra() and 2 or (compact_m() and 3 or 8)
			end),
			conflict_display = S.memo(function() return banner_active() and "flex" or "none" end),
			conflict_res_display = S.memo(function() return conflict_save() ~= nil and "flex" or "none" end),
			conflict_w = S.memo(function() return is_desktop() and 588 or "100%" end),
			conflict_max_w = S.memo(function() return is_desktop() and 588 or 350 end),
			conflict_h = S.memo(function() return ultra() and 20 or 24 end),
			conflict_msg_h = S.memo(function() return ultra() and 14 or 16 end),
			conflict_btn_h = S.memo(function() return ultra() and 16 or 18 end),
			conflict_pad = S.memo(function() return is_desktop() and "0 8" or "0 6" end),
			conflict_gap = S.memo(function() return is_desktop() and 6 or 4 end),
			conflict_res_w = S.memo(function()
				if not conflict_save() then return 46 end
				local _ <const> = lang_id()
				return measure_w(lang.t("cc.conflict_resume"), 12, 40)
			end),
			conflict_alt_w = S.memo(function()
				if not banner_active() then return 46 end
				local _ <const> = lang_id()
				return measure_w(lang.t(banner_alt_key(conflict_save(), notice())), 12, 40)
			end),
			-- Unified responsive deck metrics (Desktop single-row <-> Mobile 3-row, zero node rebuilds)
			mobile_display = S.memo(function() return is_desktop() and "none" or "flex" end),
			car_h = car_h,
			car_w = S.memo(function() return is_desktop() and 160 or "100%" end),
			car_pad = S.memo(function() return is_desktop() and "0 0" or "0 7" end),
			car_bar_h = S.memo(function() return is_desktop() and 10 or car_h() end),
			deck_dir = S.memo(function() return is_desktop() and "row" or "column" end),
			deck_w = S.memo(function() return is_desktop() and 588 or "100%" end),
			deck_max_w = S.memo(function() return is_desktop() and 588 or 350 end),
			deck_h = S.memo(function() return is_desktop() and 66 or "auto" end),
			deck_pad = S.memo(function()
				if is_desktop() then return "8 14 7 14" end
				if ultra() then return banner_active() and "3 10 4 10" or "4 10 5 10" end
				return compact_m() and "7 12 8 12" or "10 16 14 16"
			end),
			deck_gap = S.memo(function()
				if is_desktop() then return 8 end
				if ultra() then return banner_active() and 2 or 3 end
				return compact_m() and 6 or 10
			end),
			name_w = S.memo(function() return is_desktop() and 112 or "100%" end),
			label_gap = S.memo(function()
				if is_desktop() then return 5 end
				return ultra() and 2 or (compact_m() and 3 or 5)
			end),
			box_h = S.memo(function()
				if is_desktop() then return 24 end
				return ultra() and 18 or (compact_m() and 20 or 24)
			end),
			outer_div_w = S.memo(function() return is_desktop() and 1 or "100%" end),
			outer_div_h = S.memo(function() return is_desktop() and 46 or 1 end),
			outer_div_margin = S.memo(function() return is_desktop() and "2 0 0 0" or "0 0 0 0" end),
			attrs_w = S.memo(function() return is_desktop() and 248 or "100%" end),
			attrs_gap = S.memo(function() return is_desktop() and 8 or 6 end),
			attr_w = S.memo(function() return is_desktop() and 78 or "auto" end),
			attr_flex = S.memo(function() return is_desktop() and "0 0 auto" or "1 1 0%" end),
			gend_col_w = S.memo(function() return is_desktop() and 58 or "auto" end),
			gend_btn_w = S.memo(function()
				if is_desktop() then return 23 end
				return compact_m() and 25 or 29
			end),
			inner_div_h = S.memo(function()
				if is_desktop() then return 46 end
				return ultra() and 34 or (compact_m() and 38 or 46)
			end),
			act_flex = S.memo(function() return is_desktop() and "1 1 0%" or "0 0 auto" end),
			act_w = S.memo(function() return is_desktop() and "auto" or "100%" end),
			act_gap = S.memo(function() return is_desktop() and 8 or 18 end),
			act_pad = S.memo(function()
				if is_desktop() then return "0 0 0 0" end
				return compact_m() and "1 0 0 0" or "3 0 0 0"
			end),
			act_margin = S.memo(function() return is_desktop() and "16 0 0 0" or "0 0 0 0" end),
			btn_w = S.memo(function() return is_desktop() and 70 or 82 end),
			btn_h = S.memo(function()
				if is_desktop() then return 26 end
				return ultra() and 20 or (compact_m() and 22 or 26)
			end),
		}

		-- Derive stage scale, vertical origin, and flank visibility strictly from actual Yoga bounds
		-- (accounting for visible conflict_bar, top_bar clearance, flanking +12 px rise, center +5 px drop).
		local function update_stage_metrics(rects)
			local h <const> = vh()
			local desktop <const> = is_desktop()
			local hdesc <const> = hide_desc()
			local banner <const> = banner_active()

			local title_bot <const> = hdesc
				and (rects.role_title.y + rects.role_title.h)
				or (rects.role_desc.y + rects.role_desc.h)
			local top_bar_bot <const> = rects.top_bar.y + rects.top_bar.h
			local flank_ceil <const> = math_max(title_bot, top_bar_bot)
			local perm_bot <const> = (banner and rects.conflict_bar.h > 0)
				and rects.conflict_bar.y
				or (desktop and rects.rosary_bar.y or rects.role_l.y)
			local avail <const> = perm_bot - title_bot
			local flank_avail <const> = perm_bot - flank_ceil
			local use_2x <const> = (flank_avail >= 148)
			local hero_h <const> = use_2x and 106 or 53
			local flank_rise <const> = 12
			local center_drop <const> = 5
			local dais_pad <const> = use_2x and 14 or ((avail >= 80) and 6 or 4)
			local max_oy <const> = perm_bot - center_drop - dais_pad
			local min_oy_center <const> = title_bot + hero_h - center_drop + 2
			local min_oy_flank <const> = flank_ceil + hero_h + flank_rise + 2
			local show_flanks <const> = (min_oy_flank <= max_oy)
			local min_oy <const> = show_flanks and min_oy_flank or min_oy_center
			local oy
			if (not desktop) and h >= 640 then
				oy = math_min(max_oy - 14, math_floor(h * 0.57))
			else
				local slack <const> = math_max(0, max_oy - min_oy)
				oy = max_oy - math_min(14, slack // 5)
			end
			if min_oy <= max_oy then
				oy = math_max(min_oy, math_min(max_oy, oy))
			else
				oy = max_oy
			end

			self._stage_use_2x = use_2x
			self._stage_origin_y = oy
			self._stage_hide_desc = hdesc
			self._stage_title_sz = title_sz()
			self._stage_show_flanks = show_flanks
			self._stage_show_flank_name = show_flanks and (avail >= 88) and ((oy + 6) <= (perm_bot - 2))
			local turn_ry <const> = use_2x and (desktop and 15 or 13) or 8
			self._stage_show_turn_arrows = ((oy + center_drop + 2 + turn_ry) <= perm_bot)
		end

		local tree <const> = V.mount(Column {
			width = vw,
			height = vh,
			justify = "space-between",
			padding = m.screen_pad,
			TopBar(m),
			TitleWrap(m),
			Column {
				width = "100%",
				alignItems = "center",
				gap = m.bottom_gap,
				ConflictBar(m),
				ResponsiveDeck(m),
			},
		}, {
			ready = ready,
			on_layout = update_stage_metrics,
		})
		local rects <const> = tree.rects
		local layout_ver <const> = tree.layout_ver

		self._rects = rects
		self._vw = vw
		self._set_vw = set_vw
		self._set_vh = set_vh
		self._set_scale = set_scale
		self._set_sx = set_sx
		self._set_sy = set_sy
		self._set_has_save = set_has_save
		self._conflict_save = conflict_save
		self._set_conflict_save = set_conflict_save
		self._set_conflict_changed = set_conflict_changed
		self._notice = notice
		self._set_notice = set_notice
		self._set_notice_player = set_notice_player
		self._banner_active = banner_active
		self._set_lang_id = set_lang_id
		self._set_lang_busy = set_lang_busy
		self._set_ui_font = set_ui_font
		self._font_ver = font_ver
		self._set_font_ver = set_font_ver
		self._editing_name = editing_name
		self._set_editing_name = set_editing_name
		self._is_desktop = is_desktop

		-- Reactive IME candidate rect effect: tracks layout/scale strictly while editing.
		S.on_cleanup(function()
			apply_ime_rect(nil)
		end)
		S.effect(function()
			if not editing_name() then
				apply_ime_rect(nil)
				return
			end
			if layout_ver() > 0 then
				apply_ime_rect(rects.name_box, scale(), sx(), sy())
			end
		end)
	end)

	self._dispose = dispose
end

local create_mod <const> = {}

function create_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 44), CreateScreen)
	self.world = opts.world
	self.is_debug = opts.is_debug == true
	self._draw_ctx = opts.draw_ctx
	self.on_launch = opts.on_launch
	self.on_resume = opts.on_resume
	self.on_toggle_lang = opts.on_toggle_lang
	self.roles = nil
	self.latest_save = nil
	self.stage_hour = DUSK_START_HOUR
	self._tod_preset_idx = nil
	self.scroll_pos = 13.0
	self.scroll_vel = 0.0
	self.center_dir = 1
	self.hover_x = -1
	self.hover_y = -1
	self._dragging = false
	self._drag_x0 = nil
	self._suppress_bs_char = false
	self._conflict_tutorial = false
	self._conflict_fmt_args = table_create(0, 1)
	self._conflict_msg = ""
	self._conflict_msg_w = 0
	self._conflict_res_lbl = ""
	self._conflict_alt_lbl = ""
	self._stage_use_2x = true
	self._stage_origin_y = 244
	self._stage_hide_desc = false
	self._stage_title_sz = 24
	self._stage_show_flanks = true
	self._stage_show_flank_name = true
	self._stage_show_turn_arrows = true
	self._rects = nil
	self._stage_params = table_create(0, 9)
	self._hero_slots = table_create(16, 0)
	self._hits = table_create(48, 0)
	self._hit_n = 0
	setup_reactive_ui(self)
	return self
end

function CreateScreen:init_roles(roles_obj, latest_save)
	self.roles = roles_obj
	self.scroll_pos = roles_obj.role_idx
	self.scroll_vel = 0.0
	self:clear_conflict()
	self:sync_latest_save(latest_save)
end

return create_mod
