-- Character Creation Screen (Stage 2):
-- Renders the live lit.glsl Blender mountain-gate stage + naturally spaced 8-dir hero carousel
-- + locked Style C (Indigo-Gold Pixel Art) UI laid out via Soluna Yoga (asset/layout/create_*.dl)
-- and driven by fine-grained reactive signals (ui.signal) with zero manual dirty flags.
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
local soluna_layout <const> = require "soluna.layout"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"

global <const> none

local quad <const> = matquad.quad
local ALIGN_CV <const> = draw_mod.ALIGN_CV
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

local function elem_rect(elem)
	local x <const>, y <const>, w <const>, h <const> = elem:get()
	return math_floor(x + 0.5), math_floor(y + 0.5), math_floor(w + 0.5), math_floor(h + 0.5)
end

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

function CreateScreen:sync_saves(saves)
	self.saves = saves
	self.latest_save = (saves and saves[1]) or nil
	self._set_has_save(self.latest_save ~= nil)
end

function CreateScreen:on_lang_changed()
	if self.roles then
		self.roles:sync_default_name_on_lang()
	end
	self._set_lang_id(lang.current())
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
	if self._editing_name() then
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
	if self._editing_name() then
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

local function draw_top_seals(self, dom, batch, ctx, ui_font, lang_busy)
	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Top-left: 续途 (strictly shown ONLY when local save exists!)
	if self.latest_save then
		local rx <const>, ry <const>, rw <const>, rh <const> = elem_rect(dom.resume)
		local r <const> = hit_add(self, "resume", "resume", rx, ry, rw, rh)
		local hov <const> = pt_in(mx, my, r)
		pui.indigo_panel(batch, rx, ry, rw, rh, false, hov)
		pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.resume"), rx, ry, rw, rh, hov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_CV)
	end

	-- Top-right: 随机 + Language pill (EN / 中文 / 日本語)
	local bx <const>, by <const>, bw <const>, bh <const> = elem_rect(dom.random_btn)
	local rr <const> = hit_add(self, "random_all", "random_all", bx, by, bw, bh)
	local rhov <const> = pt_in(mx, my, rr)
	pui.indigo_panel(batch, bx, by, bw, bh, false, rhov)
	pui.dice(batch, bx + 5, by + (bh - 9) // 2, rhov)
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.random"), bx + 15, by, bw - 17, bh, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local lang_txt <const> = lang_busy and "..." or lang.short_label()
	local lx <const>, ly <const>, lw <const>, lh <const> = elem_rect(dom.lang_btn)
	local lr <const> = hit_add(self, "lang", "lang", lx, ly, lw, lh)
	local lhov <const> = pt_in(mx, my, lr)
	pui.indigo_panel(batch, lx, ly, lw, lh, false, lhov)
	pui.shadow_text(batch, ctx, ui_font, 10, lang_txt, lx, ly, lw, lh, lhov and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)
end

local function draw_sky_title(dom, batch, ctx, ui_font, role_code, compact_h, hide_desc)
	local tx <const>, ty <const>, tw_box <const>, th <const> = elem_rect(dom.role_title)
	local role_name <const> = lang.t(ROLE_NAME_KEY[role_code] or "cc.role.Wiz")
	local title_sz <const> = hide_desc and 14 or (compact_h and 18 or 24)
	local text_w <const> = ctx:measure_width(ui_font, title_sz, role_name)
	local cx <const> = tx + (tw_box // 2)
	local cy <const> = ty + (th // 2)

	pui.outlined_text(batch, ctx, ui_font, title_sz, role_name, tx, ty, tw_box, th, pui.GOLD_HI, pui.INK, ALIGN_CV)

	local half_t <const> = (text_w // 2) + (hide_desc and 8 or 12)
	local line_len <const> = math_max(hide_desc and 10 or 18, math_min(64, (tw_box // 2) - half_t - 8))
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
		local dx <const>, dy <const>, dw <const>, dh <const> = elem_rect(dom.role_desc)
		local desc <const> = lang.t(ROLE_DESC_KEY[role_code] or "cc.desc.Wiz")
		pui.outlined_text(batch, ctx, ui_font, 10, desc, dx, dy, dw, dh, pui.TXT, pui.INK, ALIGN_CV)
	end
end

local function draw_cycle_field(self, batch, ctx, ui_font, label_el, box_el, prev_el, next_el, dots_el, label_txt, val_txt, count, active_pos, kind)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local lx <const>, ly <const>, lw <const>, lh <const> = elem_rect(label_el)
	pui.shadow_text(batch, ctx, ui_font, 10, label_txt, lx, ly, lw, lh, pui.SUB, pui.INK, ALIGN_CV)

	local x <const>, y <const>, w <const>, h <const> = elem_rect(box_el)
	local cy <const> = y + (h // 2)
	local box_hov <const> = (count > 1) and (mx and my and mx >= x and mx < x + w and my >= y and my < y + h)
	pui.trough(batch, x, y, w, h, false, box_hov)

	if count > 1 then
		local px <const>, py <const>, pw <const>, ph <const> = elem_rect(prev_el)
		local nx <const>, ny <const>, nw <const>, nh <const> = elem_rect(next_el)
		local lr <const> = hit_add(self, kind, nil, px, py, pw, ph, -1)
		local rr <const> = hit_add(self, kind, nil, nx, ny, nw, nh, 1)
		local lhov <const> = pt_in(mx, my, lr)
		local rhov <const> = pt_in(mx, my, rr)
		pui.tri(batch, x + 7, cy, "left", lhov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.tri(batch, x + w - 7, cy, "right", rhov and pui.TXT or pui.GOLD_HI, pui.INK)
	end
	pui.shadow_text(batch, ctx, ui_font, 12, val_txt, x + 12, y, w - 24, h, pui.TXT, pui.INK, ALIGN_CV)

	local dx <const>, dy <const>, dw <const> = elem_rect(dots_el)
	pui.choice_dots(batch, dx + (dw // 2), dy, count, active_pos)
end

local function draw_name_field(self, dom, batch, ctx, ui_font, clock)
	local mx <const>, my <const> = self.hover_x, self.hover_y
	local lx <const>, ly <const>, lw <const>, lh <const> = elem_rect(dom.name_label)
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.name"), lx, ly, lw, lh, pui.SUB, pui.INK, ALIGN_CV)

	local x <const>, y <const>, w <const>, h <const> = elem_rect(dom.name_box)
	local ix <const>, iy <const>, iw <const>, ih <const> = elem_rect(dom.name_input)
	local dx <const>, dy <const>, dw <const>, dh <const> = elem_rect(dom.name_dice)
	local box_r <const> = hit_add(self, "name_box", "name_box", ix, iy, iw, ih)
	local dice_r <const> = hit_add(self, "name_dice", "name_dice", dx, dy, dw, dh)
	local box_hov <const> = pt_in(mx, my, box_r)
	local dice_hov <const> = pt_in(mx, my, dice_r)
	local editing <const> = self._editing_name()

	pui.trough(batch, x, y, w, h, editing, box_hov)

	local display_name <const> = self.roles.name
	local text_w <const> = ctx:measure_width(ui_font, 12, display_name)
	-- Strictly centered name inside box (matches approved mockup!)
	pui.shadow_text(batch, ctx, ui_font, 12, display_name, x + 6, y, w - 12, h, pui.TXT, pui.INK, ALIGN_CV)

	-- Show subtle blinking caret ONLY while actively editing
	if editing and (math_floor(clock * 2.2) % 2 == 0) then
		local caret_x <const> = x + (w // 2) + (text_w // 2) + 2
		local max_cx <const> = dx - 2
		batch:add(quad(1, h - 10, pui.GOLD_HI), math_min(caret_x, max_cx), y + 5)
	end

	pui.dice(batch, dx + (dw - 9) // 2, dy + (dh - 9) // 2, dice_hov)
end

-- Unified deck renderer reading every widget rect directly from the active Yoga DOM.
local function draw_deck(self, dom, is_desktop, batch, ctx, ui_font, clock)
	local roles <const> = self.roles
	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- Mobile carousel arrows flanking rosary dots inside carousel_bar
	if not is_desktop then
		local alx <const>, aly <const>, alw <const>, alh <const> = elem_rect(dom.role_l)
		local arx <const>, ary <const>, arw <const>, arh <const> = elem_rect(dom.role_r)
		local al <const> = hit_add(self, "role_step", "role_l", alx, aly, alw, alh, -1)
		local ar <const> = hit_add(self, "role_step", "role_r", arx, ary, arw, arh, 1)
		local al_hov <const> = pt_in(mx, my, al)
		local ar_hov <const> = pt_in(mx, my, ar)
		pui.indigo_panel(batch, alx, aly, alw, alh, false, al_hov)
		pui.tri(batch, alx + (alw // 2), aly + (alh // 2), "left", al_hov and pui.TXT or pui.GOLD_HI, pui.INK)
		pui.indigo_panel(batch, arx, ary, arw, arh, false, ar_hov)
		pui.tri(batch, arx + (arw // 2), ary + (arh // 2), "right", ar_hov and pui.TXT or pui.GOLD_HI, pui.INK)
	end

	-- Rosary beads centered in Yoga's rosary_bar
	local rx <const>, ry <const>, rw <const>, rh <const> = elem_rect(dom.rosary_bar)
	local ros_cx <const> = rx + (rw // 2)
	local ros_cy <const> = ry + (rh // 2)
	local r_step <const> = (rw >= 200) and 11 or ((rw >= 150) and 10 or 9)
	pui.rosary(batch, ros_cx, ros_cy, roles:role_count(), roles.role_idx, r_step)

	-- Style C Indigo-Gold outer panel
	local dk_x <const>, dk_y <const>, dk_w <const>, dk_h <const> = elem_rect(dom.deck)
	pui.indigo_panel(batch, dk_x, dk_y, dk_w, dk_h, true, false)

	-- Decorative dividers positioned by Yoga
	if is_desktop then
		local x1 <const>, y1 <const>, _, h1 <const> = elem_rect(dom.div1)
		local x2 <const>, y2 <const>, _, h2 <const> = elem_rect(dom.div2)
		local x3 <const>, y3 <const>, _, h3 <const> = elem_rect(dom.div3)
		local x4 <const>, y4 <const>, _, h4 <const> = elem_rect(dom.div4)
		pui.divider_v(batch, x1, y1, y1 + h1)
		pui.divider_v(batch, x2, y2, y2 + h2)
		pui.divider_v(batch, x3, y3, y3 + h3)
		pui.divider_v(batch, x4, y4, y4 + h4)
	else
		local hx1 <const>, hy1 <const>, hw1 <const> = elem_rect(dom.hdiv1)
		local hx2 <const>, hy2 <const>, hw2 <const> = elem_rect(dom.hdiv2)
		local vx1 <const>, vy1 <const>, _, vh1 <const> = elem_rect(dom.vdiv1)
		local vx2 <const>, vy2 <const>, _, vh2 <const> = elem_rect(dom.vdiv2)
		pui.divider_h(batch, hx1, hx1 + hw1, hy1)
		pui.divider_h(batch, hx2, hx2 + hw2, hy2)
		pui.divider_v(batch, vx1, vy1, vy1 + vh1)
		pui.divider_v(batch, vx2, vy2, vy2 + vh2)
	end

	-- 1. 名姓
	draw_name_field(self, dom, batch, ctx, ui_font, clock)

	-- 2. 种族
	local race <const> = roles:current_race()
	draw_cycle_field(self, batch, ctx, ui_font,
		dom.race_label, dom.race_box, dom.race_prev, dom.race_next, dom.race_dots,
		lang.t("cc.race"), lang.t(RACE_KEY[race.code] or "cc.race.Hum"),
		roles.valid_race_n, roles.race_pos, "race_step")

	-- 3. 性别 (crisp hand-pixelled ♂ / ♀ seals)
	local glx <const>, gly <const>, glw <const>, glh <const> = elem_rect(dom.gender_label)
	pui.shadow_text(batch, ctx, ui_font, 10, lang.t("cc.gender"), glx, gly, glw, glh, pui.SUB, pui.INK, ALIGN_CV)
	local m_ok <const> = roles:is_gend_allowed(1)
	local f_ok <const> = roles:is_gend_allowed(2)
	local mrx <const>, mry <const>, mrw <const>, mrh <const> = elem_rect(dom.gend_m)
	local frx <const>, fry <const>, frw <const>, frh <const> = elem_rect(dom.gend_f)
	local mr <const> = hit_add(self, "gend", "gend_m", mrx, mry, mrw, mrh, 1)
	local fr <const> = hit_add(self, "gend", "gend_f", frx, fry, frw, frh, 2)
	pui.gender_seal(batch, mrx, mry, mrw, mrh, false, roles.gend_idx == 1, m_ok, m_ok and pt_in(mx, my, mr))
	pui.gender_seal(batch, frx, fry, frw, frh, true, roles.gend_idx == 2, f_ok, f_ok and pt_in(mx, my, fr))

	-- 4. 阵营
	local align <const> = roles:current_align()
	draw_cycle_field(self, batch, ctx, ui_font,
		dom.align_label, dom.align_box, dom.align_prev, dom.align_next, dom.align_dots,
		lang.t("cc.align"), lang.t(ALIGN_KEY[align.code] or "cc.align.Neu"),
		roles.valid_align_n, roles.align_pos, "align_step")

	-- 5. Equal-height Shape 1 pointed hexagonal plaques: 入门 & 入世
	local tx <const>, ty <const>, tw <const>, th <const> = elem_rect(dom.tutorial_btn)
	local sx <const>, sy <const>, sw <const>, sh <const> = elem_rect(dom.start_btn)
	local tr <const> = hit_add(self, "tutorial", "tutorial", tx, ty, tw, th)
	local sr <const> = hit_add(self, "start", "start", sx, sy, sw, sh)
	pui.hex_plaque(batch, ctx, ui_font, 12, tx, ty, tw, th, lang.t("cc.tutorial"), false, pt_in(mx, my, tr))
	pui.hex_plaque(batch, ctx, ui_font, 12, sx, sy, sw, sh, lang.t("cc.start"), true, pt_in(mx, my, sr))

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

	-- Smooth circular carousel interpolation toward selected role_idx
	local n <const> = roles:role_count()
	local diff <const> = ((roles.role_idx - self.scroll_pos + n * 0.5) % n) - n * 0.5
	if math_abs(diff) < 0.004 then
		self.scroll_pos = roles.role_idx
	else
		local k <const> = 1.0 - math_exp(-dt * 12.0)
		self.scroll_pos = ((self.scroll_pos + diff * k - 1.0) % n) + 1.0
	end

	-- Push current viewport/font/busy inputs into signals; unchanged steady frames are no-ops.
	if not self._draw_ctx then
		self._draw_ctx = ctx
	end
	S.begin_batch()
	self._set_vw(world.vw)
	self._set_vh(world.vh)
	self._set_scale(world.scale or 1)
	self._set_sx(world.sx or 0)
	self._set_sy(world.sy or 0)
	self._set_lang_busy(lang_busy == true)
	self._set_ui_font(ui_font)
	S.end_batch()

	local vw <const> = self._vw()
	local is_desktop <const> = self._is_desktop()
	local dom <const> = self._active_dom()

	local sp <const> = self._stage_params
	sp.role_code = roles:current_role().code
	sp.role_count = n
	sp.scroll_pos = self.scroll_pos
	sp.center_dir = self.center_dir
	sp.hour = self.stage_hour
	sp.origin_y = self._origin_y()

	-- 1. Render real-time lit.glsl Blender mountain-gate stage + visible 2x heroes!
	local slot_n <const>, dais_u <const>, dais_v <const> = world:draw_stage(batch, sp, clock, self._hero_slots)

	-- 2. Draw locked Style C pixel UI strictly on the EXACT same integer pixel layer!
	hit_clear(self)
	batch:layer(world.scale, world.sx, world.sy)

	local mx <const>, my <const> = self.hover_x, self.hover_y

	-- World-anchored hero hit zones + flanking names beneath boots + dais turn arrows
	for i = 1, slot_n do
		local hs <const> = self._hero_slots[i]
		if hs.is_center then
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

	-- Desktop stage-flanking carousel arrows outside the 3 visible heroes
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

	-- Yoga-laid-out Floating Sky Title + Flavor line
	draw_sky_title(dom, batch, ctx, ui_font, roles:current_role().code, self._title_compact(), self._ultra_short())

	-- Yoga-laid-out Top seals: left 续途 (when save exists) & right 随机 + 语言
	draw_top_seals(self, dom, batch, ctx, ui_font, lang_busy)

	-- Yoga-laid-out Bottom Style C deck (Desktop horizontal single-bar vs Mobile 3-row)
	local ros_cx <const>, ros_cy <const>, r_step <const> = draw_deck(self, dom, is_desktop, batch, ctx, ui_font, clock)

	-- Make individual rosary beads clickable too (last added so they layer cleanly!)
	local rx0 <const> = ros_cx - ((n - 1) * r_step) // 2
	for i = 1, n do
		hit_add(self, "role_pick", "bead", rx0 + (i - 1) * r_step - 4, ros_cy - 5, 9, 11, i)
	end

	batch:layer()
end

local function setup_reactive_ui(self)
	local dom_desktop <const> = self._dom_desktop
	local dom_mobile <const> = self._dom_mobile
	local name_rect <const> = self._name_rect
	local w0 <const> = self.world

	local _, dispose <const> = S.root(function()
		local vw <const>, set_vw <const> = S.signal(w0 and w0.vw or 0)
		local vh <const>, set_vh <const> = S.signal(w0 and w0.vh or 0)
		local scale <const>, set_scale <const> = S.signal(w0 and w0.scale or 1)
		local sx <const>, set_sx <const> = S.signal(w0 and w0.sx or 0)
		local sy <const>, set_sy <const> = S.signal(w0 and w0.sy or 0)
		local has_save <const>, set_has_save <const> = S.signal(false)
		local lang_id <const>, set_lang_id <const> = S.signal(lang.current())
		local lang_busy <const>, set_lang_busy <const> = S.signal(false)
		local ui_font <const>, set_ui_font <const> = S.signal(0)
		local editing_name <const>, set_editing_name <const> = S.signal(false)
		local layout_ver <const>, set_layout_ver <const> = S.signal(0)

		local is_desktop <const> = S.memo(function()
			return vw() >= 600
		end)
		local compact_h <const> = S.memo(function()
			return vh() < 380
		end)
		local ultra_short <const> = S.memo(function()
			return vh() < 320
		end)
		local title_compact <const> = S.memo(function()
			return compact_h() or (vh() < 500)
		end)
		local active_dom <const> = S.memo(function()
			return is_desktop() and dom_desktop or dom_mobile
		end)
		local origin_y <const> = S.memo(function()
			local h <const> = vh()
			if is_desktop() then
				return (h >= 420) and 326 or math_floor(h * 0.69)
			elseif ultra_short() then
				return math_floor(h * 0.34)
			else
				return (h >= 640) and math_floor(h * 0.57) or math_floor(h * 0.44)
			end
		end)

		self._vw = vw
		self._set_vw = set_vw
		self._set_vh = set_vh
		self._set_scale = set_scale
		self._set_sx = set_sx
		self._set_sy = set_sy
		self._set_has_save = set_has_save
		self._set_lang_id = set_lang_id
		self._set_lang_busy = set_lang_busy
		self._set_ui_font = set_ui_font
		self._editing_name = editing_name
		self._set_editing_name = set_editing_name
		self._is_desktop = is_desktop
		self._ultra_short = ultra_short
		self._title_compact = title_compact
		self._active_dom = active_dom
		self._origin_y = origin_y

		-- Reactive Yoga Flexbox layout effect: runs strictly when tracked inputs change.
		S.effect(function()
			local w <const>, h <const> = vw(), vh()
			local font_id <const> = ui_font()
			local ctx <const> = self._draw_ctx
			if not ctx or w <= 0 or h <= 0 or font_id == 0 then
				return
			end
			local _ <const> = lang_id()
			local busy <const> = lang_busy()
			local save_ok <const> = has_save()
			local desktop <const> = is_desktop()
			local dom <const> = active_dom()

			dom.screen.width = w
			dom.screen.height = h

			dom.resume.display = save_ok and "flex" or "none"
			if save_ok then
				dom.resume.width = math_max(42, ctx:measure_width(font_id, 10, lang.t("cc.resume")) + 14)
			end
			dom.random_btn.width = math_max(46, ctx:measure_width(font_id, 10, lang.t("cc.random")) + 22)
			local lang_txt <const> = busy and "..." or lang.short_label()
			dom.lang_btn.width = math_max(32, ctx:measure_width(font_id, 10, lang_txt) + 12)

			if desktop then
				local ch <const> = compact_h()
				local narrow_d <const> = (w < 620)
				if narrow_d then
					dom.screen.padding = (h >= 420) and "11 6 12 6" or "11 6 8 6"
				else
					dom.screen.padding = (h >= 420) and "11 14 12 14" or "11 14 8 14"
				end
				dom.title_wrap.top = ch and 25 or 35
				dom.title_wrap.gap = ch and 2 or 4
				dom.role_title.height = ch and 22 or 28
				dom.role_desc.display = "flex"
			else
				local us <const> = ultra_short()
				local short_m <const> = (h < 500)
				if us then
					dom.screen.padding = "8 8 6 8"
				elseif h >= 700 then
					dom.screen.padding = "14 14 40 14"
				elseif h >= 600 then
					dom.screen.padding = "14 14 22 14"
				else
					dom.screen.padding = "10 10 8 10"
				end
				local top_h <const> = us and 18 or 20
				dom.top_bar.height = top_h
				dom.resume.height = top_h
				dom.random_btn.height = top_h
				dom.lang_btn.height = top_h

				dom.title_wrap.top = us and 9 or ((h >= 600) and 68 or 34)
				dom.title_wrap.gap = short_m and 2 or 4
				dom.role_title.height = us and 16 or (short_m and 22 or 28)
				dom.role_desc.display = us and "none" or "flex"

				dom.bottom_section.gap = us and 3 or 8
				dom.deck.padding = us and "7 12 8 12" or "10 16 14 16"
				dom.deck.gap = us and 6 or 10

				local lgap <const> = us and 3 or 5
				dom.row_name.gap = lgap
				dom.race_col.gap = lgap
				dom.gender_col.gap = lgap
				dom.align_col.gap = lgap

				local bh <const> = us and 20 or 24
				dom.name_box.height = bh
				dom.name_input.height = bh
				dom.name_dice.height = bh
				dom.race_box.height = bh
				dom.race_prev.height = bh
				dom.race_next.height = bh
				dom.gender_pair.height = bh
				dom.gend_m.height = bh
				dom.gend_f.height = bh
				dom.align_box.height = bh
				dom.align_prev.height = bh
				dom.align_next.height = bh

				local gw <const> = us and 25 or 29
				dom.gend_m.width = gw
				dom.gend_f.width = gw

				local vdh <const> = us and 38 or 46
				dom.vdiv1.height = vdh
				dom.vdiv2.height = vdh

				dom.row_actions.padding = us and "1 0 0 0" or "3 0 0 0"
				local btn_h <const> = us and 22 or 26
				dom.tutorial_btn.height = btn_h
				dom.start_btn.height = btn_h
			end

			soluna_layout.calc(dom)

			local nx <const>, ny <const>, nw <const>, nh <const> = elem_rect(dom.name_box)
			name_rect.x, name_rect.y, name_rect.w, name_rect.h = nx, ny, nw, nh
			set_layout_ver(S.untrack(layout_ver) + 1)
		end)

		-- Reactive IME candidate rect effect: dynamically tracks layout/scale ONLY while editing.
		S.on_cleanup(function()
			apply_ime_rect(nil)
		end)
		S.effect(function()
			if not editing_name() then
				apply_ime_rect(nil)
				return
			end
			if layout_ver() > 0 then
				apply_ime_rect(name_rect, scale(), sx(), sy())
			end
		end)
	end)

	self._dispose = dispose
end

local create_mod <const> = {}

function create_mod.new(opts)
	local self <const> = setmetatable(table_create(0, 32), CreateScreen)
	self.world = opts.world
	self._draw_ctx = opts.draw_ctx
	self.on_launch = opts.on_launch
	self.on_resume = opts.on_resume
	self.on_toggle_lang = opts.on_toggle_lang
	self.roles = nil
	self.saves = nil
	self.latest_save = nil
	self.stage_hour = DUSK_START_HOUR
	self.scroll_pos = 13.0
	self.center_dir = 1
	self.hover_x = -1
	self.hover_y = -1
	self._dragging = false
	self._drag_x0 = nil
	self._drag_moved = false
	self._name_rect = { x = 0, y = 0, w = 0, h = 0 }
	self._dom_desktop = soluna_layout.load("asset/layout/create_desktop.dl")
	self._dom_mobile = soluna_layout.load("asset/layout/create_mobile.dl")
	self._stage_params = table_create(0, 6)
	self._hero_slots = table_create(16, 0)
	self._hits = table_create(48, 0)
	self._hit_n = 0
	setup_reactive_ui(self)
	return self
end

function CreateScreen:init_roles(roles_obj, saves)
	self.roles = roles_obj
	self.scroll_pos = roles_obj.role_idx
	self:sync_saves(saves)
end

return create_mod
