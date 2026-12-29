-- Character Creation Screen (Stage 2):
-- Renders the live lit.glsl mountain-gate stage + naturally spaced 8-dir hero carousel
-- + indigo-gold pixel-art UI built as a pure Lua declarative reactive Yoga component tree
-- (ui.view + ui.signal) where draw and hit-testing share the exact same Yoga rects.
local math_abs <const> = math.abs
local math_exp <const> = math.exp
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pairs <const> = pairs
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create
local type <const> = type
local utf8_codepoint <const> = utf8.codepoint

local soluna_app <const> = require "soluna.app"
local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local roles_mod <const> = require "nh.roles"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"
local savelist_mod <const> = require "screens.savelist"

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
local MAX_BEADS <const> = 16
local BEAD_IDS <const> = table_create(MAX_BEADS, 0)
for i = 1, MAX_BEADS do
	BEAD_IDS[i] = "bead_" .. i
end

-- Pre-indexed localization keys for zero steady-frame string concatenations.
local ROLE_NAME_KEY <const> = roles_mod.ROLE_KEY
local ROLE_DESC_KEY <const> = {
	Arc = "cc.desc.Arc", Bar = "cc.desc.Bar", Cav = "cc.desc.Cav",
	Hea = "cc.desc.Hea", Kni = "cc.desc.Kni", Mon = "cc.desc.Mon",
	Pri = "cc.desc.Pri", Rog = "cc.desc.Rog", Ran = "cc.desc.Ran",
	Sam = "cc.desc.Sam", Tou = "cc.desc.Tou", Val = "cc.desc.Val",
	Wiz = "cc.desc.Wiz",
}
local RACE_KEY <const> = roles_mod.RACE_KEY
local ALIGN_KEY <const> = roles_mod.ALIGN_KEY

local EMPTY_TITLE <const> = { name = "", desc = "", text_w = 0, font_sz = 24, box_left = 8, box_w = 0 }
local TITLE_FONT_SIZES <const> = { 24, 20, 18, 16, 14, 12 }
local EMPTY_NOTICE <const> = { msg = "", msg_w = 0, msg_h = 16, bar_h = 24, btn_w = 46, btn_lbl = "" }
local EMPTY_DECK <const> = {
	role_idx = 1,
	name_label = "",
	race_label = "", race_val = "", valid_race_n = 0, race_pos = 1,
	gend_label = "", gend_idx = 1, m_ok = true, f_ok = true,
	align_label = "", align_val = "", valid_align_n = 0, align_pos = 1,
	left_action = "", start_action = "",
}

local CreateScreen <const> = {}
CreateScreen.__index = CreateScreen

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

function CreateScreen:sync_saves(list)
	local saves_list <const> = list or {}
	self.saves = saves_list
	self._set_has_save(#saves_list > 0)
	self.savelist:sync_saves(saves_list)
end

function CreateScreen:show_notice(reason)
	self._set_notice(reason or "invalid")
end

function CreateScreen:clear_notice()
	self._set_notice(nil)
end

function CreateScreen:on_focus_lost()
	self._dragging = false
	self._drag_x0 = nil
	self:set_editing(false)
	self.savelist:on_pointer_up(true)
end

function CreateScreen:deactivate()
	self._dragging = false
	self._drag_x0 = nil
	self:set_editing(false)
	self:clear_notice()
	self.savelist:close()
end

function CreateScreen:is_animating()
	if self._dragging then
		return true
	end
	local roles <const> = self.roles
	if not roles then
		return false
	end
	return self.scroll_pos ~= roles.role_idx or self.scroll_vel ~= 0.0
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

-- Hit-tests mounted Yoga rects (static UI), layout-derived stage controls, and animated hero slots
-- directly — zero per-frame hit-table clearing or copying.
function CreateScreen:_hit_test(lx, ly)
	if not lx or not ly or not self._rects then
		return nil, nil
	end
	local r <const> = self._rects
	local roles <const> = self.roles
	local is_desktop <const> = self._is_desktop()
	local has_save <const> = self._has_save()

	-- Top bar
	if has_save and pt_in(lx, ly, r.top_tutorial) then
		return "tutorial", nil
	end
	if pt_in(lx, ly, r.random_btn) then
		return "random_all", nil
	end
	if pt_in(lx, ly, r.lang_btn) then
		return "lang", nil
	end

	-- Notice bar
	if self._notice() ~= nil and pt_in(lx, ly, r.notice_ok) then
		return "notice_ok", nil
	end

	-- Mobile carousel arrows + Yoga rosary beads
	if not is_desktop then
		if pt_in(lx, ly, r.role_l) then
			return "role_step", -1
		end
		if pt_in(lx, ly, r.role_r) then
			return "role_step", 1
		end
	end
	if roles then
		local rn <const> = math_min(MAX_BEADS, roles:role_count())
		for i = 1, rn do
			if pt_in(lx, ly, r[BEAD_IDS[i]]) then
				return "role_pick", i
			end
		end
	end

	-- Bottom deck controls (shared Yoga rects + reactive deck view)
	local dv <const> = self._deck_view()
	if pt_in(lx, ly, r.name_input) then
		return "name_box", nil
	end
	if pt_in(lx, ly, r.name_dice) then
		return "name_dice", nil
	end
	if dv.valid_race_n > 1 then
		if pt_in(lx, ly, r.race_prev) then
			return "race_step", -1
		end
		if pt_in(lx, ly, r.race_next) then
			return "race_step", 1
		end
	end
	if pt_in(lx, ly, r.gend_m) then
		return "gend", 1
	end
	if pt_in(lx, ly, r.gend_f) then
		return "gend", 2
	end
	if dv.valid_align_n > 1 then
		if pt_in(lx, ly, r.align_prev) then
			return "align_step", -1
		end
		if pt_in(lx, ly, r.align_next) then
			return "align_step", 1
		end
	end
	if pt_in(lx, ly, r.action_left_btn) then
		return has_save and "resume" or "tutorial", nil
	end
	if pt_in(lx, ly, r.start_btn) then
		return "start", nil
	end

	-- Yoga-laid-out stage arrows (shared geometry between drawing and hit-testing)
	if is_desktop then
		if pt_in(lx, ly, r.desk_arrow_l) then
			return "role_step", -1
		end
		if pt_in(lx, ly, r.desk_arrow_r) then
			return "role_step", 1
		end
	end
	if self._stage_ctrl().show_turn then
		if pt_in(lx, ly, r.turn_l) then
			return "turn", -1
		end
		if pt_in(lx, ly, r.turn_r) then
			return "turn", 1
		end
	end

	-- Animated flanking hero slots on the stage
	local slot_n <const> = self._hero_slot_n
	if slot_n > 0 then
		local vw <const> = self.world.vw_sig()
		local use_2x <const> = self._stage_use_2x
		local hit_hw <const> = use_2x and 30 or 18
		local hit_h <const> = use_2x and 110 or 56
		for i = slot_n, 1, -1 do
			local hs <const> = self._hero_slots[i]
			if not hs.is_center then
				local hx0 <const> = math_max(0, hs.u - hit_hw)
				local hx1 <const> = math_min(vw, hs.u + hit_hw)
				if hx1 > hx0 and lx >= hx0 and lx < hx1 and ly >= (hs.v - hit_h) and ly < (hs.v + 8) then
					return "role_pick", hs.role_idx
				end
			end
		end
	end
	return nil, nil
end

function CreateScreen:on_mouse_move(mx, my)
	local lx <const>, ly <const> = self:_to_logical(mx, my)
	self.hover_x = lx
	self.hover_y = ly
	if self.savelist.is_open_sig() then
		self.savelist:on_mouse_move(lx, ly)
		return
	end
	if self._dragging and self._drag_x0 then
		local dx <const> = lx - self._drag_x0
		if math_abs(dx) >= SWIPE_THRESHOLD then
			self.roles:step_role(dx > 0 and -1 or 1)
			self._drag_x0 = lx
		end
	end
end

function CreateScreen:on_mouse_scroll(dy)
	if self.savelist.is_open_sig() then
		self.savelist:on_mouse_scroll(dy)
		return
	end
	if not self.roles or dy == 0 then
		return
	end
	self.roles:step_role(dy > 0 and -1 or 1)
end

function CreateScreen:_activate_hit(kind, arg)
	local roles <const> = self.roles
	if kind == "name_box" then
		self:set_editing(true)
		return true
	end
	self:set_editing(false)

	if kind == "role_step" then
		roles:step_role(arg)
	elseif kind == "role_pick" then
		roles:set_role(arg)
	elseif kind == "turn" then
		self.center_dir = ((self.center_dir - 1 + arg) % 8) + 1
	elseif kind == "name_dice" then
		roles:roll_name()
		self:clear_notice()
	elseif kind == "race_step" then
		roles:step_race(arg)
	elseif kind == "align_step" then
		roles:step_align(arg)
	elseif kind == "gend" then
		roles:set_gend(arg)
	elseif kind == "random_all" then
		roles:randomize_all()
		self:clear_notice()
	elseif kind == "lang" then
		if self.on_toggle_lang then
			self.on_toggle_lang()
		end
	elseif kind == "resume" then
		if #self.saves > 0 then
			self:clear_notice()
			self.savelist.hover_x = self.hover_x
			self.savelist.hover_y = self.hover_y
			self.savelist:open_modal()
		end
	elseif kind == "notice_ok" then
		local n <const> = self._notice()
		self:clear_notice()
		if n == "too_long" or n == "invalid" then
			self:set_editing(true)
		end
	elseif kind == "tutorial" then
		if self.on_launch then
			self.on_launch(roles:build_launch_config(true))
		end
	elseif kind == "start" then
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
	if self.savelist.is_open_sig() then
		self.savelist:on_pointer_down(lx, ly)
		return
	end
	local kind <const>, arg <const> = self:_hit_test(lx, ly)
	if kind then
		self._dragging = false
		self:_activate_hit(kind, arg)
		return
	end
	self:set_editing(false)
	self._dragging = true
	self._drag_x0 = lx
end

function CreateScreen:on_pointer_up(cancelled)
	self._dragging = false
	self._drag_x0 = nil
	if self.savelist.is_open_sig() then
		self.savelist:on_pointer_up(cancelled)
	end
end

function CreateScreen:on_key_down(keycode, was_down)
	if self.savelist.is_open_sig() then
		self.savelist:on_key_down(keycode, was_down)
		return
	end
	local roles <const> = self.roles
	if not roles then
		return
	end
	if self._editing_name() then
		if keycode == input_mod.K_BACKSPACE then
			roles:backspace_name()
			self._suppress_bs_char = true
			self:clear_notice()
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
	elseif keycode == input_mod.K_ESCAPE and self._notice() ~= nil then
		self:clear_notice()
	end
end

function CreateScreen:on_char(val)
	if self.savelist.is_open_sig() then
		return
	end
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
			self:clear_notice()
			return
		end
		self._suppress_bs_char = false
		if roles:append_name_cp(val) then
			self:clear_notice()
		end
		return
	end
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
		self:clear_notice()
	end
end

local function draw_top_seals(self, rects, batch, ctx, ui_font)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local tv <const> = self._top_view()

	if self._has_save() then
		local tr <const> = rects.top_tutorial
		local hov <const> = pt_in(mx, my, tr)
		pui.indigo_panel(batch, tr.x, tr.y, tr.w, tr.h, false, hov)
		pui.shadow_text(batch, ctx, ui_font, 10, tv.tutorial, tr.x, tr.y, tr.w, tr.h, hov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_CV)
	end

	local br <const> = rects.random_btn
	local rhov <const> = pt_in(mx, my, br)
	pui.indigo_panel(batch, br.x, br.y, br.w, br.h, false, rhov)
	pui.dice(batch, br.x + 5, br.y + (br.h - 9) // 2, rhov)
	pui.shadow_text(batch, ctx, ui_font, 10, tv.random, br.x + 15, br.y, br.w - 17, br.h, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local lr <const> = rects.lang_btn
	local lhov <const> = pt_in(mx, my, lr)
	pui.indigo_panel(batch, lr.x, lr.y, lr.w, lr.h, false, lhov)
	pui.shadow_text(batch, ctx, ui_font, 10, tv.lang_lbl, lr.x, lr.y, lr.w, lr.h, lhov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)
end

local function draw_sky_title(self, rects, batch, ctx, ui_font)
	local tr <const> = rects.role_title
	local hide_desc <const> = self._stage_hide_desc
	local ti <const> = self._role_title()
	local cx <const> = tr.x + (tr.w // 2)
	local cy <const> = tr.y + (tr.h // 2)

	pui.outlined_text(batch, ctx, ui_font, ti.font_sz, ti.name, tr.x, tr.y, tr.w, tr.h, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local half_t <const> = (ti.text_w // 2) + (hide_desc and 8 or 12)
	local avail_line <const> = (tr.w // 2) - half_t - 4
	if not hide_desc and avail_line >= 12 then
		local line_len <const> = math_min(64, avail_line)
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
		pui.outlined_text(batch, ctx, ui_font, 10, ti.desc, dr.x, dr.y, dr.w, dr.h, pui.TXT, pui.INK, ALIGN_CV)
	end
end

local function draw_cycle_field(self, batch, ctx, ui_font, lr, br, pr, nr, dr, label_txt, val_txt, count, active_pos)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	pui.shadow_text(batch, ctx, ui_font, 10, label_txt, lr.x, lr.y, lr.w, lr.h, pui.SUB, pui.INK, ALIGN_CV)

	local x <const>, y <const>, w <const>, h <const> = br.x, br.y, br.w, br.h
	local cy <const> = y + (h // 2)
	local box_hov <const> = (count > 1) and pt_in(mx, my, br)
	pui.trough(batch, x, y, w, h, false, box_hov)

	if count > 1 then
		local lhov <const> = pt_in(mx, my, pr)
		local rhov <const> = pt_in(mx, my, nr)
		pui.tri(batch, x + 7, cy, "left", lhov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.tri(batch, x + w - 7, cy, "right", rhov and pui.TXT or pui.GOLD_HI, pui.INK)
	end
	pui.shadow_text(batch, ctx, ui_font, 12, val_txt, x + 12, y, w - 24, h, pui.TXT, pui.INK, ALIGN_CV)
	pui.choice_dots(batch, dr.x + (dr.w // 2), dr.y, count, active_pos)
end

local function draw_name_field(self, rects, dv, batch, ctx, ui_font, clock)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local lr <const> = rects.name_label
	pui.shadow_text(batch, ctx, ui_font, 10, dv.name_label, lr.x, lr.y, lr.w, lr.h, pui.SUB, pui.INK, ALIGN_CV)

	local br <const> = rects.name_box
	local ir <const> = rects.name_input
	local dr <const> = rects.name_dice
	local box_hov <const> = pt_in(mx, my, ir)
	local dice_hov <const> = pt_in(mx, my, dr)
	local editing <const> = self._editing_name()
	local has_notice <const> = (self._notice() ~= nil)

	pui.trough(batch, br.x, br.y, br.w, br.h, editing or has_notice, box_hov)

	local display_name <const> = self.roles:display_name()
	local text_w <const> = self._name_w()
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

local function draw_notice_bar(self, rects, batch, ctx, ui_font)
	if self._notice() == nil then
		return
	end
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local bar <const> = rects.notice_bar
	local mr <const> = rects.notice_msg
	local ar <const> = rects.notice_ok
	local nv <const> = self._notice_view()

	pui.indigo_panel(batch, bar.x, bar.y, bar.w, bar.h, false, true)

	batch:add(matclip.rect(mr.w, mr.h), mr.x, mr.y)
	pui.shadow_text(batch, ctx, ui_font, 10, nv.msg, mr.x, mr.y, mr.w, mr.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	batch:add(matclip.rect())

	local ahov <const> = pt_in(mx, my, ar)
	pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, ahov)
	pui.shadow_text(batch, ctx, ui_font, 10, nv.btn_lbl, ar.x, ar.y, ar.w, ar.h, ahov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)
end

-- Unified deck renderer reading every widget rect and state from reactive memos.
local function draw_deck(self, rects, is_desktop, batch, ctx, ui_font, clock)
	local roles <const> = self.roles
	local dv <const> = self._deck_view()
	local mx <const>, my <const> = self.hover_x, self.hover_y

	draw_notice_bar(self, rects, batch, ctx, ui_font)

	if not is_desktop then
		local alr <const> = rects.role_l
		local arr <const> = rects.role_r
		local al_hov <const> = pt_in(mx, my, alr)
		local ar_hov <const> = pt_in(mx, my, arr)
		pui.indigo_panel(batch, alr.x, alr.y, alr.w, alr.h, false, al_hov)
		pui.tri(batch, alr.x + (alr.w // 2), alr.y + (alr.h // 2), "left", al_hov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, arr.x, arr.y, arr.w, arr.h, false, ar_hov)
		pui.tri(batch, arr.x + (arr.w // 2), arr.y + (arr.h // 2), "right", ar_hov and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	-- Rosary beads positioned directly by Yoga inside rosary_bar
	local rn <const> = math_min(MAX_BEADS, roles:role_count())
	local b1 <const> = rects[BEAD_IDS[1]]
	local bn <const> = rects[BEAD_IDS[rn]]
	if b1 and bn and b1.w > 0 then
		local r_step <const> = b1.w
		local ros_cx <const> = (b1.x + bn.x + bn.w) // 2
		local ros_cy <const> = b1.y + (b1.h // 2)
		pui.rosary(batch, ros_cx, ros_cy, rn, dv.role_idx, r_step)
	end

	local dk <const> = rects.deck
	pui.indigo_panel(batch, dk.x, dk.y, dk.w, dk.h, true, false)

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
	draw_name_field(self, rects, dv, batch, ctx, ui_font, clock)

	-- 2. Race
	draw_cycle_field(self, batch, ctx, ui_font,
		rects.race_label, rects.race_box, rects.race_prev, rects.race_next, rects.race_dots,
		dv.race_label, dv.race_val, dv.valid_race_n, dv.race_pos)

	-- 3. Gender (hand-pixelled ♂ / ♀ seals)
	local gl <const> = rects.gender_label
	pui.shadow_text(batch, ctx, ui_font, 10, dv.gend_label, gl.x, gl.y, gl.w, gl.h, pui.SUB, pui.INK, ALIGN_CV)
	local mrc <const> = rects.gend_m
	local frc <const> = rects.gend_f
	pui.gender_seal(batch, mrc.x, mrc.y, mrc.w, mrc.h, false, dv.gend_idx == 1, dv.m_ok, dv.m_ok and pt_in(mx, my, mrc))
	pui.gender_seal(batch, frc.x, frc.y, frc.w, frc.h, true, dv.gend_idx == 2, dv.f_ok, dv.f_ok and pt_in(mx, my, frc))

	-- 4. Alignment
	draw_cycle_field(self, batch, ctx, ui_font,
		rects.align_label, rects.align_box, rects.align_prev, rects.align_next, rects.align_dots,
		dv.align_label, dv.align_val, dv.valid_align_n, dv.align_pos)

	-- 5. Action plaques
	local lrc <const> = rects.action_left_btn
	local src <const> = rects.start_btn
	pui.hex_plaque(batch, ctx, ui_font, 12, lrc.x, lrc.y, lrc.w, lrc.h, dv.left_action, false, pt_in(mx, my, lrc))
	pui.hex_plaque(batch, ctx, ui_font, 12, src.x, src.y, src.w, src.h, dv.start_action, true, pt_in(mx, my, src))
end

function CreateScreen:draw(batch, ctx, dt, clock, ui_font)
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

	local vw <const> = world.vw_sig()
	local vh <const> = world.vh_sig()
	local is_desktop <const> = self._is_desktop()
	local rects <const> = self._rects
	local use_2x <const> = self._stage_use_2x
	local modal_open <const> = self.savelist.is_open_sig()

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
	local slot_n <const>, dais_u <const> = world:draw_stage(batch, sp, clock, self._hero_slots)
	self._hero_slot_n = slot_n

	-- 2. Draw pixel UI on the exact same integer pixel layer
	batch:layer(world.scale, world.sx, world.sy)

	local saved_hx <const>, saved_hy <const> = self.hover_x, self.hover_y
	if modal_open then
		self.hover_x, self.hover_y = -9999, -9999
	end
	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Dais turn arrows (drawn directly from cached Yoga rects)
	local sc <const> = self._stage_ctrl()
	if sc.show_turn then
		local tl <const> = rects.turn_l
		local tr <const> = rects.turn_r
		local cx <const> = (tl.x + tr.x + tr.w) // 2
		local cy <const> = tl.y + 6
		pui.curved_turn_arrows(batch, cx, cy, sc.turn_rx, sc.turn_ry, pt_in(mx, my, tl), pt_in(mx, my, tr))
	end

	-- Flanking hero names beneath boots (measured once per language/font in reactive memo)
	if self._stage_show_flank_name then
		local flabels <const> = self._flank_labels()
		if flabels then
			for i = 1, slot_n do
				local hs <const> = self._hero_slots[i]
				if not hs.is_center and hs.u >= 20 and hs.u <= (vw - 20) and math_abs(hs.u - dais_u) <= 180 then
					local fl <const> = flabels[hs.role_idx]
					if fl then
						local fw <const> = fl.w
						local tx <const> = math_max(1, math_min(vw - fw - 1, hs.u - (fw // 2)))
						pui.outlined_text(batch, ctx, ui_font, 10, fl.name, tx, hs.v + 4, fw, 14, pui.FLANK, pui.INK, ALIGN_CV)
					end
				end
			end
		end
	end

	-- Desktop stage-flanking carousel arrows (drawn directly from cached Yoga rects)
	if is_desktop then
		local al <const> = rects.desk_arrow_l
		local ar <const> = rects.desk_arrow_r
		local alh <const> = pt_in(mx, my, al)
		local arh <const> = pt_in(mx, my, ar)
		pui.indigo_panel(batch, al.x, al.y, al.w, al.h, false, alh)
		pui.tri(batch, al.x + 11, al.y + 11, "left", alh and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, ar.x, ar.y, ar.w, ar.h, false, arh)
		pui.tri(batch, ar.x + 11, ar.y + 11, "right", arh and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	draw_sky_title(self, rects, batch, ctx, ui_font)
	draw_top_seals(self, rects, batch, ctx, ui_font)
	draw_deck(self, rects, is_desktop, batch, ctx, ui_font, clock)

	if modal_open then
		self.hover_x, self.hover_y = saved_hx, saved_hy
		self.savelist:draw(batch, ctx, vw, vh, ui_font)
	end

	batch:layer()
end

local function NameField(m)
	return Column {
		alignItems = "center",
		width = m.name_w,
		minWidth = m.name_min_w,
		flex = m.name_flex,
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

local function AttrField(prefix, m, width_sig)
	return Column {
		alignItems = "center",
		width = width_sig,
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
		flex = "0 0 auto",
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
		left = 0,
		right = 0,
		alignItems = "flex-start",
		gap = m.title_gap,
		Box { id = "role_title", margin = m.title_margin, width = m.title_w, height = m.title_h },
		Box { id = "role_desc", margin = "0 0 0 8", width = m.desc_w, height = 14, display = m.desc_display },
	}
end

local function NoticeBar(m)
	return Row {
		id = "notice_bar",
		display = m.notice_display,
		alignItems = "center",
		width = m.notice_w,
		maxWidth = m.notice_max_w,
		height = m.notice_h,
		padding = m.notice_pad,
		gap = m.notice_gap,
		Box { id = "notice_msg", flex = 1, height = m.notice_msg_h },
		Box { id = "notice_ok", width = m.notice_btn_w, height = m.notice_btn_h },
	}
end

local function RosaryBar(m)
	local spec <const> = {
		id = "rosary_bar",
		flex = 1,
		height = m.car_bar_h,
		justify = "center",
		alignItems = "center",
	}
	for i = 1, MAX_BEADS do
		spec[i] = Box {
			id = BEAD_IDS[i],
			width = m.bead_step,
			height = 11,
			display = m.bead_disp[i],
		}
	end
	return Row(spec)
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
			RosaryBar(m),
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
				flex = "0 0 auto",
				gap = m.attrs_gap,
				AttrField("race", m, m.race_w),
				Box { id = "div2", width = 1, height = m.inner_div_h, margin = "2 0 0 0" },
				GenderField(m),
				Box { id = "div3", width = 1, height = m.inner_div_h, margin = "2 0 0 0" },
				AttrField("align", m, m.align_w),
			},
			Box { id = "div4", width = m.outer_div_w, height = m.outer_div_h, margin = m.outer_div_margin },
			ActionButtons(m),
		},
	}
end

local function setup_reactive_ui(self)
	local w0 <const> = self.world
	local ctx <const> = self._draw_ctx

	S.root(function()
		local vw <const> = w0.vw_sig
		local vh <const> = w0.vh_sig
		local scale <const> = w0.scale_sig
		local sx <const> = w0.sx_sig
		local sy <const> = w0.sy_sig
		local ui_font <const> = ctx.ui_font
		local has_save <const>, set_has_save <const> = S.signal(false)
		local notice <const>, set_notice <const> = S.signal(nil)
		local editing_name <const>, set_editing_name <const> = S.signal(false)
		local roles_sig <const>, set_roles <const> = S.signal(nil)

		local notice_active <const> = S.memo(function() return notice() ~= nil end)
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
				return notice_active() and h < 260
			end
			return notice_active() and h < 312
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
			return vw() > 0 and vh() > 0 and ui_font() > 0 and w0.ready_sig()
		end)

		local function measure_w(text, pad, min_w)
			local tw <const> = ctx:ui_text_width(text, 10)
			return tw > 0 and math_max(min_w, tw + pad) or min_w
		end

		local function max_text_w(key_map, size)
			local best = 0
			for _, key in pairs(key_map) do
				local tw <const> = ctx:ui_text_width(lang.t(key), size)
				if tw > best then
					best = tw
				end
			end
			return best
		end

		local flank_labels <const> = S.memo(function()
			local r <const> = roles_sig()
			if not r then
				return nil
			end
			local list <const> = r.roles
			local n <const> = #list
			local out <const> = table_create(n, 0)
			for i = 1, n do
				local code <const> = list[i].code
				local name <const> = lang.t(ROLE_NAME_KEY[code] or "cc.role.Wiz")
				out[i] = {
					name = name,
					w = math_max(40, ctx:ui_text_width(name, 10) + 6),
				}
			end
			return out
		end)

		local name_w <const> = S.memo(function()
			local r <const> = roles_sig()
			if not r then
				return 0
			end
			return ctx:ui_text_width(r:display_name(), 12)
		end)

		local top_view <const> = S.memo(function()
			return {
				tutorial = lang.t("cc.tutorial"),
				random = lang.t("cc.random"),
				lang_lbl = lang.short_label(),
			}
		end)

		local screen_pad_top <const> = S.memo(function()
			if is_desktop() then return 11 end
			if ultra() then return 4 end
			if compact_m() then return 8 end
			return (vh() >= 600) and 14 or 10
		end)
		local screen_pad_x <const> = S.memo(function()
			if is_desktop() then return (vw() < 620) and 6 or 14 end
			if ultra() then return 8 end
			if compact_m() then return 10 end
			return (vh() >= 600) and 14 or 10
		end)
		local top_h_sig <const> = S.memo(function()
			return (is_desktop() or compact_m()) and 18 or 20
		end)
		local top_tut_w_sig <const> = S.memo(function()
			if not has_save() then return 48 end
			return measure_w(top_view().tutorial, 14, 42)
		end)
		local random_w_sig <const> = S.memo(function()
			return measure_w(top_view().random, 22, 46)
		end)
		local lang_w_sig <const> = S.memo(function()
			return measure_w(top_view().lang_lbl, 12, 32)
		end)
		local title_top_sig <const> = S.memo(function()
			local h <const> = vh()
			if is_desktop() then return (h < 380) and 25 or 35 end
			if ultra() then return 4 end
			if h <= 340 then return 8 end
			if compact_m() then return 12 end
			return (h >= 600) and 68 or 34
		end)

		-- Reactive role title, fitted font size, safe horizontal span (clearing same-row top_bar buttons),
		-- and description derived from role selection + viewport + language/font.
		local role_title <const> = S.memo(function()
			local r <const> = roles_sig()
			if not r then
				return EMPTY_TITLE
			end
			local idx <const> = r.role_idx_sig()
			local role <const> = r.roles[idx]
			local code <const> = role and role.code or "Wiz"
			local rname <const> = lang.t(ROLE_NAME_KEY[code] or "cc.role.Wiz")
			local w <const> = vw()
			local overlaps_top <const> = title_top_sig() < (screen_pad_top() + top_h_sig() + 2)
			local pad_x <const> = screen_pad_x()
			local safe_l <const> = overlaps_top and (has_save() and (pad_x + top_tut_w_sig() + 6) or math_max(8, pad_x)) or 8
			local safe_r <const> = overlaps_top and (pad_x + random_w_sig() + 4 + lang_w_sig() + 6) or 8
			local avail_w <const> = math_max(60, w - safe_l - safe_r)
			local max_fs <const> = title_sz()
			local font_sz = max_fs
			local tw = ctx:ui_text_width(rname, font_sz)
			if tw > avail_w then
				for i = 1, #TITLE_FONT_SIZES do
					local fs <const> = TITLE_FONT_SIZES[i]
					if fs <= max_fs then
						font_sz = fs
						tw = ctx:ui_text_width(rname, fs)
						if tw <= avail_w then
							break
						end
					end
				end
			end
			local half_w <const> = w // 2
			local sym_half <const> = math_min(half_w - safe_l, (w - safe_r) - half_w)
			local box_left, box_w
			if sym_half > 0 and tw <= sym_half * 2 then
				box_left = half_w - sym_half
				box_w = sym_half * 2
			else
				box_left = safe_l
				box_w = avail_w
			end
			return {
				name = rname,
				desc = lang.t(ROLE_DESC_KEY[code] or "cc.desc.Wiz"),
				text_w = tw,
				font_sz = font_sz,
				box_left = box_left,
				box_w = box_w,
			}
		end)

		local deck_view <const> = S.memo(function()
			local r <const> = roles_sig()
			if not r then
				return EMPTY_DECK
			end
			local race <const> = r:current_race()
			local align <const> = r:current_align()
			return {
				role_idx = r.role_idx_sig(),
				name_label = lang.t("cc.name"),
				race_label = lang.t("cc.race"),
				race_val = lang.t(RACE_KEY[race.code] or "cc.race.Hum"),
				valid_race_n = r.valid_race_n_sig(),
				race_pos = r.race_pos_sig(),
				gend_label = lang.t("cc.gender"),
				gend_idx = r.gend_idx_sig(),
				m_ok = r:is_gend_allowed(1),
				f_ok = r:is_gend_allowed(2),
				align_label = lang.t("cc.align"),
				align_val = lang.t(ALIGN_KEY[align.code] or "cc.align.Neu"),
				valid_align_n = r.valid_align_n_sig(),
				align_pos = r.align_pos_sig(),
				left_action = lang.t(has_save() and "cc.resume" or "cc.tutorial"),
				start_action = lang.t("cc.start"),
			}
		end)

		-- Responsive bottom-deck column & plaque widths derived from measured localized text.
		-- Depends only on viewport, language/font, and has_save (never re-runs on role/attr cycling).
		local deck_metrics <const> = S.memo(function()
			local desktop <const> = is_desktop()
			local w <const> = vw()
			local left_action <const> = lang.t(has_save() and "cc.resume" or "cc.tutorial")
			local start_action <const> = lang.t("cc.start")
			local gbtn_w <const> = desktop and 23 or (compact_m() and 25 or 29)
			local act_tw <const> = math_max(
				ctx:ui_text_width(left_action, 12),
				ctx:ui_text_width(start_action, 12)
			)
			local btn_w = math_max(desktop and 70 or 82, act_tw + 26)

			if desktop then
				local race_w <const> = math_max(74, ctx:ui_text_width(lang.t("cc.race"), 10) + 8, max_text_w(RACE_KEY, 12) + 28)
				local align_w <const> = math_max(74, ctx:ui_text_width(lang.t("cc.align"), 10) + 8, max_text_w(ALIGN_KEY, 12) + 28)
				local gend_col_w <const> = math_max(gbtn_w * 2 + 12, ctx:ui_text_width(lang.t("cc.gender"), 10) + 8)
				local pad_x <const> = (w < 620) and 6 or 14
				local max_deck_w <const> = math_max(560, w - pad_x * 2)
				local attrs_w <const> = race_w + align_w + gend_col_w + 2 + 8 * 4
				local act_w <const> = btn_w * 2 + 8
				local name_min_w <const> = math_max(112, ctx:ui_text_width(lang.t("cc.name"), 10) + 8)
				local need_w <const> = 28 + 2 + 32 + name_min_w + attrs_w + act_w
				local deck_w <const> = math_min(max_deck_w, math_max(588, need_w))
				return {
					deck_w = deck_w,
					deck_max_w = max_deck_w,
					race_w = race_w,
					align_w = align_w,
					gend_col_w = gend_col_w,
					gend_btn_w = gbtn_w,
					btn_w = btn_w,
				}
			end

			local pad_x <const> = screen_pad_x()
			local inner_pad <const> = ultra() and 20 or (compact_m() and 24 or 32)
			local avail_w <const> = math_max(180, math_min(350, w - pad_x * 2) - inner_pad)
			btn_w = math_min(btn_w, math_max(60, (avail_w - 18) // 2))
			return {
				deck_w = "100%",
				deck_max_w = 350,
				race_w = "auto",
				align_w = "auto",
				gend_col_w = "auto",
				gend_btn_w = gbtn_w,
				btn_w = btn_w,
			}
		end)

		local notice_view <const> = S.memo(function()
			local n <const> = notice()
			if not n then
				return EMPTY_NOTICE
			end
			local msg
			if n == "too_long" then
				msg = lang.t("cc.name_too_long")
			elseif n == "save_missing" then
				msg = lang.t("cc.save_missing")
			elseif n == "history_meta_failed" then
				msg = lang.t("cc.save_history_meta_failed")
			else
				msg = lang.t("cc.name_invalid")
			end
			local btn_lbl <const> = lang.t("prompt.ok")
			local btn_w <const> = measure_w(btn_lbl, 12, 40)
			local desktop <const> = is_desktop()
			local pad_x <const> = desktop and 8 or 6
			local gap <const> = desktop and 6 or 4
			local bar_w <const> = desktop
				and deck_metrics().deck_w
				or math_min(350, math_max(180, vw() - screen_pad_x() * 2))
			local avail_w <const> = math_max(60, bar_w - pad_x * 2 - gap - btn_w)
			local min_mh <const> = ultra() and 14 or 16
			local ui_font <const> = ctx.ui_font()
			local mh <const> = (ui_font and ui_font > 0)
				and ctx:measure_height(ui_font, 10, msg, avail_w, 44)
				or min_mh
			local msg_h <const> = math_max(min_mh, math_min(44, mh + 2))
			return {
				msg = msg,
				msg_w = ctx:ui_text_width(msg, 10) + 6,
				msg_h = msg_h,
				bar_h = msg_h + (ultra() and 6 or 8),
				btn_w = btn_w,
				btn_lbl = btn_lbl,
			}
		end)

		local role_count <const> = S.memo(function()
			local r <const> = roles_sig()
			return r and math_min(MAX_BEADS, r:role_count()) or 0
		end)
		local bead_disp <const> = table_create(MAX_BEADS, 0)
		for i = 1, MAX_BEADS do
			bead_disp[i] = S.memo(function() return i <= role_count() and "flex" or "none" end)
		end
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
			top_h = top_h_sig,
			top_tut_display = S.memo(function() return has_save() and "flex" or "none" end),
			top_tut_w = top_tut_w_sig,
			random_w = random_w_sig,
			lang_w = lang_w_sig,
			title_top = title_top_sig,
			title_margin = S.memo(function() return string_format("0 0 0 %d", role_title().box_left) end),
			title_w = S.memo(function() return math_max(60, role_title().box_w) end),
			desc_w = S.memo(function() return math_max(60, vw() - 16) end),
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
			notice_display = S.memo(function() return notice_active() and "flex" or "none" end),
			notice_w = S.memo(function() return deck_metrics().deck_w end),
			notice_max_w = S.memo(function() return deck_metrics().deck_max_w end),
			notice_h = S.memo(function()
				if not notice() then return ultra() and 20 or 24 end
				return notice_view().bar_h
			end),
			notice_msg_h = S.memo(function()
				if not notice() then return ultra() and 14 or 16 end
				return notice_view().msg_h
			end),
			notice_btn_h = S.memo(function() return ultra() and 16 or 18 end),
			notice_pad = S.memo(function() return is_desktop() and "0 8" or "0 6" end),
			notice_gap = S.memo(function() return is_desktop() and 6 or 4 end),
			notice_btn_w = S.memo(function()
				if not notice() then return 46 end
				return notice_view().btn_w
			end),
			mobile_display = S.memo(function() return is_desktop() and "none" or "flex" end),
			car_h = car_h,
			car_w = S.memo(function() return is_desktop() and 160 or "100%" end),
			car_pad = S.memo(function() return is_desktop() and "0 0" or "0 7" end),
			car_bar_h = S.memo(function() return is_desktop() and 11 or car_h() end),
			bead_step = S.memo(function()
				if is_desktop() then return 10 end
				local w <const> = vw()
				return (w >= 260) and 10 or 9
			end),
			bead_disp = bead_disp,
			deck_dir = S.memo(function() return is_desktop() and "row" or "column" end),
			deck_w = S.memo(function() return deck_metrics().deck_w end),
			deck_max_w = S.memo(function() return deck_metrics().deck_max_w end),
			deck_h = S.memo(function() return is_desktop() and 66 or "auto" end),
			deck_pad = S.memo(function()
				if is_desktop() then return "8 14 7 14" end
				if ultra() then return notice_active() and "3 10 4 10" or "4 10 5 10" end
				return compact_m() and "7 12 8 12" or "10 16 14 16"
			end),
			deck_gap = S.memo(function()
				if is_desktop() then return 8 end
				if ultra() then return notice_active() and 2 or 3 end
				return compact_m() and 6 or 10
			end),
			name_w = S.memo(function() return is_desktop() and "auto" or "100%" end),
			name_min_w = S.memo(function() return is_desktop() and 84 or 0 end),
			name_flex = S.memo(function() return is_desktop() and "1 1 0%" or "0 0 auto" end),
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
			attrs_w = S.memo(function() return is_desktop() and "auto" or "100%" end),
			attrs_gap = S.memo(function() return is_desktop() and 8 or 6 end),
			race_w = S.memo(function() return deck_metrics().race_w end),
			align_w = S.memo(function() return deck_metrics().align_w end),
			attr_flex = S.memo(function() return is_desktop() and "0 0 auto" or "1 1 0%" end),
			gend_col_w = S.memo(function() return deck_metrics().gend_col_w end),
			gend_btn_w = S.memo(function() return deck_metrics().gend_btn_w end),
			inner_div_h = S.memo(function()
				if is_desktop() then return 46 end
				return ultra() and 34 or (compact_m() and 38 or 46)
			end),
			act_w = S.memo(function() return is_desktop() and "auto" or "100%" end),
			act_gap = S.memo(function() return is_desktop() and 8 or 18 end),
			act_pad = S.memo(function()
				if is_desktop() then return "0 0 0 0" end
				return compact_m() and "1 0 0 0" or "3 0 0 0"
			end),
			act_margin = S.memo(function() return is_desktop() and "16 0 0 0" or "0 0 0 0" end),
			btn_w = S.memo(function() return deck_metrics().btn_w end),
			btn_h = S.memo(function()
				if is_desktop() then return 26 end
				return ultra() and 20 or (compact_m() and 22 or 26)
			end),
		}

		local stage_ctrl_sig <const>, set_stage_ctrl <const> = S.signal({
			tl_x = 0, tl_y = 0, tr_x = 0, tr_y = 0,
			dl_x = 0, dl_y = 0, dr_x = 0, dr_y = 0,
			turn_rx = 68, turn_ry = 15, show_turn = false,
		})

		-- Derive stage scale, vertical origin, flank visibility, and absolute Yoga arrow coords
		-- strictly once per Yoga layout pass or stage/role anchor change (single source of truth).
		local function update_stage_metrics(rects, role_code)
			local w <const>, h <const> = vw(), vh()
			local desktop <const> = is_desktop()
			local hdesc <const> = hide_desc()
			local banner <const> = notice_active()

			local title_bot <const> = hdesc
				and (rects.role_title.y + rects.role_title.h)
				or (rects.role_desc.y + rects.role_desc.h)
			local top_bar_bot <const> = rects.top_bar.y + rects.top_bar.h
			local flank_ceil <const> = math_max(title_bot, top_bar_bot)
			local perm_bot <const> = (banner and rects.notice_bar.h > 0)
				and rects.notice_bar.y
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

			local dais_u <const>, dais_v <const> = self.world:stage_dais_anchor(role_code, oy)
			local turn_rx <const> = use_2x and (desktop and 68 or 54) or 34
			local turn_ry <const> = use_2x and (desktop and 15 or 13) or 8
			local show_turn <const> = ((dais_v + 2 + turn_ry) <= perm_bot)

			self._stage_use_2x = use_2x
			self._stage_origin_y = oy
			self._stage_hide_desc = hdesc
			self._stage_show_flanks = show_flanks
			self._stage_show_flank_name = show_flanks and (avail >= 88) and ((oy + 6) <= (perm_bot - 2))

			local tl_x <const> = dais_u - turn_rx - 10
			local tl_y <const> = dais_v - 4
			local tr_x <const> = dais_u + turn_rx - 24
			local tr_y <const> = dais_v - 4
			local arrow_dx <const> = math_min(236, math_max(185, (w // 2) - 56))
			local ay <const> = dais_v - (use_2x and 48 or 26)
			local dl_x <const> = dais_u - arrow_dx - 11
			local dr_x <const> = dais_u + arrow_dx - 11

			local prev <const> = stage_ctrl_sig()
			if prev.tl_x ~= tl_x or prev.tl_y ~= tl_y or prev.tr_x ~= tr_x or prev.tr_y ~= tr_y
				or prev.dl_x ~= dl_x or prev.dl_y ~= ay or prev.dr_x ~= dr_x or prev.dr_y ~= ay
				or prev.turn_rx ~= turn_rx or prev.turn_ry ~= turn_ry or prev.show_turn ~= show_turn then
				set_stage_ctrl({
					tl_x = tl_x, tl_y = tl_y, tr_x = tr_x, tr_y = tr_y,
					dl_x = dl_x, dl_y = ay, dr_x = dr_x, dr_y = ay,
					turn_rx = turn_rx, turn_ry = turn_ry, show_turn = show_turn,
				})
			end
		end

		local role_code_sig <const> = S.memo(function()
			local r <const> = roles_sig()
			if not r then
				return nil
			end
			local role <const> = r.roles[r.role_idx_sig()]
			return role and role.code or nil
		end)

		local desk_disp <const> = S.memo(function() return is_desktop() and "flex" or "none" end)
		local turn_disp <const> = S.memo(function() return stage_ctrl_sig().show_turn and "flex" or "none" end)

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
				NoticeBar(m),
				ResponsiveDeck(m),
			},
			Box {
				id = "desk_arrow_l",
				position = "absolute",
				left = S.memo(function() return stage_ctrl_sig().dl_x end),
				top = S.memo(function() return stage_ctrl_sig().dl_y end),
				width = 22,
				height = 22,
				display = desk_disp,
			},
			Box {
				id = "desk_arrow_r",
				position = "absolute",
				left = S.memo(function() return stage_ctrl_sig().dr_x end),
				top = S.memo(function() return stage_ctrl_sig().dr_y end),
				width = 22,
				height = 22,
				display = desk_disp,
			},
			Box {
				id = "turn_l",
				position = "absolute",
				left = S.memo(function() return stage_ctrl_sig().tl_x end),
				top = S.memo(function() return stage_ctrl_sig().tl_y end),
				width = 34,
				height = 24,
				display = turn_disp,
			},
			Box {
				id = "turn_r",
				position = "absolute",
				left = S.memo(function() return stage_ctrl_sig().tr_x end),
				top = S.memo(function() return stage_ctrl_sig().tr_y end),
				width = 34,
				height = 24,
				display = turn_disp,
			},
		}, {
			ready = ready,
		})
		local rects <const> = tree.rects
		local layout_ver <const> = tree.layout_ver

		S.effect(function()
			local lv <const> = layout_ver()
			local _ <const> = w0.ready_sig()
			local role_code <const> = role_code_sig()
			if lv > 0 then
				S.untrack(function()
					update_stage_metrics(rects, role_code)
				end)
			end
		end)

		self._rects = rects
		self._stage_ctrl = stage_ctrl_sig
		self._top_view = top_view
		self._deck_view = deck_view
		self._has_save = has_save
		self._set_has_save = set_has_save
		self._notice = notice
		self._set_notice = set_notice
		self._notice_view = notice_view
		self._editing_name = editing_name
		self._set_editing_name = set_editing_name
		self._is_desktop = is_desktop
		self._set_roles = set_roles
		self._name_w = name_w
		self._role_title = role_title
		self._flank_labels = flank_labels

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
end

local create_mod <const> = {}

function create_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 42), CreateScreen)
	self.world = opts.world
	self.is_debug = opts.is_debug == true
	self._draw_ctx = opts.draw_ctx
	self.on_launch = opts.on_launch
	self.on_toggle_lang = opts.on_toggle_lang
	self.roles = nil
	self.saves = {}
	self.savelist = savelist_mod.new({
		world = self.world,
		draw_ctx = self._draw_ctx,
		on_resume = opts.on_resume,
		on_delete = opts.on_delete_save,
	})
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
	self._stage_use_2x = true
	self._stage_origin_y = 244
	self._stage_hide_desc = false
	self._stage_show_flanks = true
	self._stage_show_flank_name = true
	self._rects = nil
	self._stage_params = table_create(0, 9)
	self._hero_slots = table_create(16, 0)
	self._hero_slot_n = 0
	setup_reactive_ui(self)
	return self
end

function CreateScreen:init_roles(roles_obj, initial_saves)
	if self.roles and self.roles ~= roles_obj then
		self.roles:dispose()
	end
	self.roles = roles_obj
	self._set_roles(roles_obj)
	self.scroll_pos = roles_obj.role_idx
	self.scroll_vel = 0.0
	self:clear_notice()
	self:sync_saves(initial_saves)
end

return create_mod
