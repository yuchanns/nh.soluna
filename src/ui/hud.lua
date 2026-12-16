-- Responsive floating HUD, modals, loading view, and unsupported-viewport screen
-- for the real-time graphical NetHack 5.0 world frontend.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_format <const> = string.format
local string_gsub <const> = string.gsub
local table_create <const> = table.create
local tostring <const> = tostring

local mattext <const> = require "soluna.material.text"
local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local font <const> = require "soluna.font"
local palette <const> = require "nh.palette"
local lang <const> = require "core.language"

global <const> none

local UI <const> = palette.UI
local PICK_NONE <const> = palette.PICK_NONE
local PICK_ANY <const> = palette.PICK_ANY

-- Floating translucent dark-ink HUD surfaces over the lit pixel world.
local HUD_BAR_BG <const> = 0xcc0d131d
local HUD_PANEL_BG <const> = 0xc80f1622
local HUD_PROMPT_BG <const> = 0xe617263a
local HUD_BORDER <const> = 0xc8394860
local HUD_BTN_BG <const> = 0xd8182230
local HUD_BTN_HOVER <const> = 0xe827364c
local HP_BAR_BG <const> = 0xff1e2736
local HP_BAR_OK <const> = 0xff4cc47a
local HP_BAR_MID <const> = 0xffe5b852
local HP_BAR_LOW <const> = 0xffe05a5a

local ALIGN_LT <const> = 0
local ALIGN_LV <const> = 1
local ALIGN_CV <const> = 2
local ALIGN_RV <const> = 3

local ALIGN_STR <const> = {
	[ALIGN_LT] = "LT",
	[ALIGN_LV] = "LV",
	[ALIGN_CV] = "CV",
	[ALIGN_RV] = "RV",
}

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function pt_in(px, py, r)
	return r and px >= r.x and px < (r.x + r.w) and py >= r.y and py < (r.y + r.h)
end

local function draw_border(batch, x, y, w, h, color)
	batch:add(matquad.quad(w, 1, color), x, y)
	batch:add(matquad.quad(w, 1, color), x, y + h - 1)
	batch:add(matquad.quad(1, h, color), x, y)
	batch:add(matquad.quad(1, h, color), x + w - 1, y)
end

local Hud <const> = {}
Hud.__index = Hud

function Hud:_esc(s)
	if not s or s == "" then
		return ""
	end
	if not string_find(s, "[", 1, true) then
		return s
	end
	local cache <const> = self._esc_cache
	local hit <const> = cache[s]
	if hit then
		return hit
	end
	if self._esc_count >= 256 then
		self._esc_cache = table_create(0, 64)
		self._esc_count = 0
	end
	local escaped <const> = (string_gsub(s, "%[", "[["))
	self._esc_cache[s] = escaped
	self._esc_count = self._esc_count + 1
	return escaped
end

function Hud:_get_block(font_id, size, color, align_id)
	local bucket_key <const> = (font_id * 64 + size) * 4 + align_id
	local cache <const> = self._block_cache
	local bucket = cache[bucket_key]
	if not bucket then
		bucket = table_create(0, 16)
		cache[bucket_key] = bucket
	end
	local fn = bucket[color]
	if not fn then
		fn = mattext.block(self._fontcobj, font_id, size, color, ALIGN_STR[align_id])
		bucket[color] = fn
	end
	return fn
end

function Hud:_sync_fonts()
	local m <const> = lang.mono_font_id()
	local u <const> = lang.ui_font_id()
	if m ~= self._cache_mono_id or u ~= self._cache_ui_id then
		self._block_cache = table_create(0, 32)
		self._cache_mono_id = m
		self._cache_ui_id = u
	end
	return m, u
end

function Hud:_push_button(id, x, y, w, h)
	local idx <const> = self.button_count + 1
	self.button_count = idx
	local pool <const> = self.buttons
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 5)
		pool[idx] = rect
	end
	rect.id = id
	rect.x = x
	rect.y = y
	rect.w = w
	rect.h = h
	return rect
end

function Hud:_push_modal_action(id, x, y, w, h)
	local idx <const> = self.modal_action_count + 1
	self.modal_action_count = idx
	local pool <const> = self.modal_actions
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 5)
		pool[idx] = rect
	end
	rect.id = id
	rect.x = x
	rect.y = y
	rect.w = w
	rect.h = h
	return rect
end

function Hud:_push_modal_row(x, y, w, h, index, ext_index, debug_index, selectable)
	local idx <const> = self.modal_row_count + 1
	self.modal_row_count = idx
	local pool <const> = self.modal_rows
	local rect = pool[idx]
	if not rect then
		rect = table_create(0, 8)
		pool[idx] = rect
	end
	rect.x = x
	rect.y = y
	rect.w = w
	rect.h = h
	rect.index = index
	rect.ext_index = ext_index
	rect.debug_index = debug_index
	rect.selectable = selectable
	return rect
end

function Hud:_draw_button(batch, rect, label, ui_font, font_sz, active_bg, active_fg)
	local hovered <const> = pt_in(self.hover_x, self.hover_y, rect)
	local bg <const> = active_bg or (hovered and HUD_BTN_HOVER or HUD_BTN_BG)
	local fg <const> = active_fg or UI.btn_fg
	batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
	draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and UI.cursor_frame or HUD_BORDER)
	local blk <const> = self:_get_block(ui_font, font_sz, fg, ALIGN_CV)
	batch:add(blk(self:_esc(label), rect.w, rect.h), rect.x, rect.y)
end

function Hud:_add_top_btn(batch, rx, top_y, btn_h, id, label, btn_w, font_id, font_sz, gap)
	local bx <const> = rx - btn_w
	local rect <const> = self:_push_button(id, bx, top_y, btn_w, btn_h)
	self:_draw_button(batch, rect, label, font_id, font_sz)
	return bx - gap
end

function Hud:resize(w, h)
	if w and w > 0 then self.w = w end
	if h and h > 0 then self.h = h end
end

function Hud:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
end

function Hud:hit_test(x, y, modal_active)
	local hit <const> = self._hit_result
	if not modal_active then
		local btns <const> = self.buttons
		for i = 1, self.button_count do
			local btn <const> = btns[i]
			if pt_in(x, y, btn) then
				hit.kind = "button"
				hit.id = btn.id
				hit.row = nil
				return hit
			end
		end
		return nil
	end

	local acts <const> = self.modal_actions
	for i = 1, self.modal_action_count do
		local act <const> = acts[i]
		if pt_in(x, y, act) then
			hit.kind = "modal_action"
			hit.id = act.id
			hit.row = nil
			return hit
		end
	end
	local rows <const> = self.modal_rows
	for i = 1, self.modal_row_count do
		local row <const> = rows[i]
		if pt_in(x, y, row) then
			hit.kind = "modal_row"
			hit.id = nil
			hit.row = row
			return hit
		end
	end
	-- Allow clicking top-bar language or debug buttons even while a modal is open.
	local btns <const> = self.buttons
	for i = 1, self.button_count do
		local btn <const> = btns[i]
		if (btn.id == "lang" or btn.id == "debug") and pt_in(x, y, btn) then
			hit.kind = "button"
			hit.id = btn.id
			hit.row = nil
			return hit
		end
	end
	return nil
end

function Hud:draw_unsupported(batch)
	local <const> _, ui_font = self:_sync_fonts()
	local <const> w, h = self.w, self.h
	self.button_count = 0
	self.modal_row_count = 0
	self.modal_action_count = 0

	batch:add(matquad.quad(w, h, UI.bg), 0, 0)
	local pad <const> = 12
	local cw <const> = math_max(60, w - pad * 2)
	local ch <const> = math_max(60, math_min(130, h - pad * 2))
	local cx <const> = math_floor((w - cw) * 0.5)
	local cy <const> = math_floor((h - ch) * 0.5)

	batch:add(matquad.quad(cw, ch, UI.panel), cx, cy)
	draw_border(batch, cx, cy, cw, ch, UI.err_fg)

	local t_sz <const> = (cw < 200 or ch < 100) and 13 or 16
	local b_sz <const> = (cw < 200 or ch < 100) and 11 or 13
	local t_blk <const> = self:_get_block(ui_font, t_sz, UI.accent, ALIGN_CV)
	local b_blk <const> = self:_get_block(ui_font, b_sz, UI.text_dim, ALIGN_CV)
	batch:add(matclip.rect(cw - 12, ch - 8), cx + 6, cy + 4)
	batch:add(t_blk(self:_esc(lang.t("screen.unsupported_title")), cw - 16, math_floor(ch * 0.45)), cx + 8, cy + 6)
	batch:add(b_blk(self:_esc(lang.t("screen.unsupported_body")), cw - 16, math_floor(ch * 0.45)), cx + 8, cy + math_floor(ch * 0.48))
	batch:add(matclip.rect())
end

function Hud:draw_loading(batch, tracker, err_msg)
	local <const> mono_font, ui_font = self:_sync_fonts()
	local <const> w, h = self.w, self.h
	self.button_count = 0
	self.modal_row_count = 0
	self.modal_action_count = 0

	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local compact <const> = (w < 460 or h < 300)
	local card_w <const> = clamp(math_floor(w * (compact and 0.88 or 0.50)), math_min(280, w - 16), 540)
	local card_h <const> = compact and 168 or 194
	local cx <const> = math_floor((w - card_w) * 0.5)
	local cy <const> = math_floor((h - card_h) * 0.5)

	batch:add(matquad.quad(card_w, card_h, UI.panel), cx, cy)
	draw_border(batch, cx, cy, card_w, card_h, UI.panel_border)

	local title_sz <const> = compact and 22 or 28
	local title_blk <const> = self:_get_block(mono_font, title_sz, UI.accent, ALIGN_CV)
	batch:add(title_blk(self:_esc(lang.t("loading.title")), card_w, compact and 34 or 42), cx, cy + (compact and 14 or 18))

	local stage <const> = tracker and tracker:current() or nil
	local label <const> = err_msg or (stage and stage.error) or (stage and stage.label) or lang.t("loading.boot")
	local detail <const> = stage and stage.current or ""
	local frac = 0
	if stage then
		if stage.ready then
			frac = 1
		elseif stage.total and stage.total > 0 then
			frac = clamp(stage.done / stage.total, 0, 1)
		end
	end

	local is_err <const> = (err_msg ~= nil) or (stage and stage.error ~= nil)
	local msg_h <const> = compact and 44 or 48
	local msg_y <const> = cy + (compact and 54 or 66)
	local stage_blk <const> = self:_get_block(ui_font, compact and 13 or 14, is_err and UI.err_fg or UI.text, ALIGN_CV)
	batch:add(matclip.rect(card_w - 32, msg_h), cx + 16, msg_y)
	batch:add(stage_blk(self:_esc(label), card_w - 32, msg_h), cx + 16, msg_y)
	batch:add(matclip.rect())

	local bar_x <const> = cx + 28
	local bar_y <const> = cy + card_h - (compact and 50 or 58)
	local bar_w <const> = card_w - 56
	local bar_h <const> = 10
	batch:add(matquad.quad(bar_w, bar_h, UI.bar_bg), bar_x, bar_y)
	draw_border(batch, bar_x, bar_y, bar_w, bar_h, UI.panel_border)
	local fill_w <const> = math_floor((bar_w - 2) * frac)
	if fill_w > 0 then
		batch:add(matquad.quad(fill_w, bar_h - 2, is_err and UI.err_fg or UI.bar_fill), bar_x + 1, bar_y + 1)
	end

	if detail ~= "" then
		local det_blk <const> = self:_get_block(mono_font, 12, UI.text_muted, ALIGN_CV)
		batch:add(det_blk(self:_esc(detail), card_w - 32, 22), cx + 16, bar_y + 16)
	end
end

function Hud:_draw_top_bar(batch, state, mono_font, ui_font, pkind, compact_w)
	local w <const> = self.w
	local top_h <const> = compact_w and 32 or 36
	batch:add(matquad.quad(w, top_h, HUD_BAR_BG), 0, 0)
	batch:add(matquad.quad(w, 1, HUD_BORDER), 0, top_h - 1)

	local pad <const> = compact_w and 8 or 12
	local badge_x = pad
	if not compact_w then
		local title_blk <const> = self:_get_block(mono_font, 16, UI.accent, ALIGN_LV)
		batch:add(title_blk("nh.soluna", 104, top_h), pad, 0)
		badge_x = pad + 104
	end

	local status_key, badge_bg, badge_fg
	if pkind == "exited" then
		status_key, badge_bg, badge_fg = "hud.exited", UI.panel, UI.text_dim
	elseif state.debug_menu_open or pkind ~= "poskey" then
		status_key, badge_bg, badge_fg = "hud.modal", UI.row_selected, UI.cursor_frame
	elseif state.paused then
		status_key, badge_bg, badge_fg = "hud.paused", UI.paused_bg, UI.paused_fg
	else
		status_key, badge_bg, badge_fg = "hud.running", UI.live_bg, UI.live_fg
	end

	local badge_w <const> = compact_w and 62 or 84
	local badge_h <const> = compact_w and 20 or 22
	local badge_y <const> = math_floor((top_h - badge_h) * 0.5)
	batch:add(matquad.quad(badge_w, badge_h, badge_bg), badge_x, badge_y)
	draw_border(batch, badge_x, badge_y, badge_w, badge_h, badge_fg)
	local b_blk <const> = self:_get_block(ui_font, compact_w and 11 or 12, badge_fg, ALIGN_CV)
	batch:add(b_blk(self:_esc(lang.t(status_key)), badge_w, badge_h), badge_x, badge_y)

	if state.debug then
		local dx <const> = badge_x + badge_w + 6
		local dw <const> = compact_w and 42 or 58
		batch:add(matquad.quad(dw, badge_h, UI.debug_bg), dx, badge_y)
		draw_border(batch, dx, badge_y, dw, badge_h, UI.debug_fg)
		local d_blk <const> = self:_get_block(ui_font, compact_w and 11 or 12, UI.debug_fg, ALIGN_CV)
		batch:add(d_blk(self:_esc(lang.t("hud.debug")), dw, badge_h), dx, badge_y)
	end

	-- Right-aligned action buttons, scaled cleanly to fit narrow portrait screens (>= 320px).
	local btn_h <const> = compact_w and 22 or 24
	local btn_y <const> = math_floor((top_h - btn_h) * 0.5)
	local btn_fs <const> = compact_w and 11 or 12
	local gap <const> = compact_w and 4 or 6
	local rx = w - pad

	if compact_w then
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "lang", lang.t("hud.btn.lang_s"), 34, ui_font, btn_fs, gap)
		if state.debug then
			rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "debug", lang.t("hud.btn.debug_s"), 32, ui_font, btn_fs, gap)
		end
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "help", lang.t("hud.btn.help_s"), 24, ui_font, btn_fs, gap)
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "save", lang.t("hud.btn.save_s"), 36, ui_font, btn_fs, gap)
		local p_key <const> = state.paused and "hud.btn.resume_s" or "hud.btn.pause_s"
		self:_add_top_btn(batch, rx, btn_y, btn_h, "pause", lang.t(p_key), 42, ui_font, btn_fs, gap)
	else
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "lang", lang.t("hud.btn.lang"), 82, ui_font, btn_fs, gap)
		if state.debug then
			rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "debug", lang.t("hud.btn.debug"), 88, ui_font, btn_fs, gap)
		end
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "help", lang.t("hud.btn.help"), 76, ui_font, btn_fs, gap)
		rx = self:_add_top_btn(batch, rx, btn_y, btn_h, "save", lang.t("hud.btn.save"), 78, ui_font, btn_fs, gap)
		local p_key <const> = state.paused and "hud.btn.resume" or "hud.btn.pause"
		self:_add_top_btn(batch, rx, btn_y, btn_h, "pause", lang.t(p_key), 108, ui_font, btn_fs, gap)
	end

	return top_h
end

function Hud:_draw_messages(batch, state, snap, mono_font, top_y, compact_w, compact_h)
	local p <const> = snap.prompt
	local pkind <const> = (p and p.kind) or "none"
	local is_inline <const> = (pkind == "yn" or pkind == "line")
	local msgs <const> = snap.messages
	local mcount <const> = msgs and #msgs or 0
	if not is_inline and mcount == 0 then
		return
	end

	local max_lines <const> = compact_h and 1 or (compact_w and 2 or 3)
	local show_msgs = is_inline and math_min(mcount, math_max(0, max_lines - 1)) or math_min(mcount, max_lines)
	local total_lines <const> = show_msgs + (is_inline and 1 or 0)
	if total_lines <= 0 then
		return
	end

	local margin <const> = compact_w and 6 or 12
	local line_h <const> = compact_w and 17 or 20
	local box_w <const> = self.w - margin * 2
	local box_h <const> = total_lines * line_h + 10
	local box_y <const> = top_y + 6

	batch:add(matquad.quad(box_w, box_h, HUD_PANEL_BG), margin, box_y)
	draw_border(batch, margin, box_y, box_w, box_h, HUD_BORDER)

	local fs <const> = compact_w and 12 or 14
	local start_idx <const> = math_max(1, mcount - show_msgs + 1)
	local y = box_y + 5

	batch:add(matclip.rect(box_w - 16, box_h - 8), margin + 8, box_y + 4)
	for i = start_idx, mcount do
		local line <const> = msgs[i]
		local is_last <const> = (i == mcount) and not is_inline
		local blk <const> = self:_get_block(mono_font, fs, is_last and UI.text or UI.text_dim, ALIGN_LV)
		batch:add(blk(self:_esc(line), box_w - 16, line_h), margin + 8, y)
		y = y + line_h
	end

	if is_inline then
		batch:add(matquad.quad(box_w - 8, line_h, HUD_PROMPT_BG), margin + 4, y)
		local q <const> = (p and p.query) or ""
		local text
		if pkind == "line" then
			local blink <const> = (math_floor(state.clock * 2) % 2 == 0) and "_" or " "
			text = q .. " " .. (state.line_buf or "") .. blink
		else
			text = q
		end
		local blk <const> = self:_get_block(mono_font, fs, UI.accent, ALIGN_LV)
		batch:add(blk(self:_esc(text), box_w - 16, line_h), margin + 8, y)
	end
	batch:add(matclip.rect())
end

function Hud:_format_status_cache(snap, compact_w)
	local gen <const> = snap.generation or -1
	if self._st_gen == gen and self._st_compact == compact_w then
		return
	end
	self._st_gen = gen
	self._st_compact = compact_w

	local status <const> = snap.status
	local world <const> = snap.world
	local hero <const> = world and world.hero or nil
	self._st_line1 = (status and status[1]) or ""
	self._st_line2 = (status and status[2]) or ""

	if hero and (hero.hpmax or 0) > 0 then
		local hp <const> = hero.hp or 0
		local hpmax <const> = hero.hpmax or 1
		local pw <const> = hero.pw or 0
		local pwmax <const> = hero.pwmax or 0
		local ac <const> = hero.ac or 10
		local dlvl <const> = (world and world.dlevel) or 1
		local gold <const> = hero.gold or 0
		local turns <const> = hero.moves or 0
		self._st_hp_frac = clamp(hp / math_max(1, hpmax), 0, 1)
		if compact_w then
			self._st_compact_l1 = string_format("HP %d/%d  Pw %d/%d  AC %d", hp, hpmax, pw, pwmax, ac)
			self._st_compact_l2 = string_format("Dlvl:%d  $:%d  T:%d", dlvl, gold, turns)
		else
			self._st_compact_l1 = nil
			self._st_compact_l2 = nil
		end
	else
		self._st_hp_frac = nil
		self._st_compact_l1 = nil
		self._st_compact_l2 = nil
	end
end

function Hud:_draw_bottom_hud(batch, state, snap, mono_font, ui_font, pkind, compact_w, compact_h)
	self:_format_status_cache(snap, compact_w)
	local w <const>, h <const> = self.w, self.h
	local show_hint <const> = not compact_h and not compact_w
	local bot_h <const> = compact_h and 38 or (compact_w and 52 or 66)
	local bot_y <const> = h - bot_h

	batch:add(matquad.quad(w, bot_h, HUD_BAR_BG), 0, bot_y)
	batch:add(matquad.quad(w, 1, HUD_BORDER), 0, bot_y)

	local pad <const> = compact_w and 8 or 12
	local hp_frac <const> = self._st_hp_frac
	if hp_frac then
		local bar_col <const> = hp_frac > 0.5 and HP_BAR_OK or (hp_frac > 0.25 and HP_BAR_MID or HP_BAR_LOW)
		local bw <const> = compact_w and (w - pad * 2) or math_min(260, math_floor(w * 0.24))
		local bx <const> = compact_w and pad or (w - pad - bw)
		local by <const> = compact_w and (bot_y + 5) or (bot_y + 10)
		local bh <const> = compact_w and 5 or 7
		batch:add(matquad.quad(bw, bh, HP_BAR_BG), bx, by)
		local fw <const> = math_floor(bw * hp_frac)
		if fw > 0 then
			batch:add(matquad.quad(fw, bh, bar_col), bx, by)
		end
	end

	batch:add(matclip.rect(w - pad * 2, bot_h - 4), pad, bot_y + 2)
	if compact_w then
		local l1 <const> = self._st_compact_l1 or self._st_line1
		local l2 <const> = self._st_compact_l2 or self._st_line2
		local b1 <const> = self:_get_block(mono_font, 12, UI.text, ALIGN_LV)
		local b2 <const> = self:_get_block(mono_font, 12, UI.accent, ALIGN_LV)
		batch:add(b1(self:_esc(l1), w - pad * 2, 18), pad, bot_y + 13)
		batch:add(b2(self:_esc(l2), w - pad * 2, 18), pad, bot_y + 31)
	elseif compact_h then
		local b1 <const> = self:_get_block(mono_font, 12, UI.text, ALIGN_LV)
		local b2 <const> = self:_get_block(mono_font, 12, UI.accent, ALIGN_LV)
		batch:add(b1(self:_esc(self._st_line1), w - pad * 2 - 270, 17), pad, bot_y + 3)
		batch:add(b2(self:_esc(self._st_line2), w - pad * 2, 17), pad, bot_y + 20)
	else
		local b1 <const> = self:_get_block(mono_font, 14, UI.text, ALIGN_LV)
		local b2 <const> = self:_get_block(mono_font, 14, UI.accent, ALIGN_LV)
		batch:add(b1(self:_esc(self._st_line1), w - pad * 2 - 270, 20), pad, bot_y + 4)
		batch:add(b2(self:_esc(self._st_line2), w - pad * 2, 20), pad, bot_y + 24)
	end

	if show_hint then
		local hint_key = "hud.hint.live"
		if state.debug_menu_open then
			hint_key = "hud.hint.modal_debug"
		elseif pkind == "exited" then
			hint_key = "hud.hint.exited"
		elseif pkind == "menu" then
			hint_key = "hud.hint.modal_menu"
		elseif pkind == "text" then
			hint_key = "hud.hint.modal_text"
		elseif pkind == "extcmd" then
			hint_key = "hud.hint.modal_ext"
		elseif pkind == "yn" then
			hint_key = "hud.hint.yn"
		elseif pkind == "line" then
			hint_key = "hud.hint.line"
		elseif state.paused then
			hint_key = "hud.hint.paused"
		end
		local hint_blk <const> = self:_get_block(ui_font, 12, UI.text_muted, ALIGN_LV)
		batch:add(hint_blk(self:_esc(lang.t(hint_key)), w - pad * 2, 18), pad, bot_y + 45)
	end
	batch:add(matclip.rect())
end

function Hud:_draw_modal_frame(batch, title, ui_font, mw, mh)
	local <const> w, h = self.w, self.h
	batch:add(matquad.quad(w, h, UI.modal_dim), 0, 0)
	local mx <const> = math_floor((w - mw) * 0.5)
	local my <const> = math_floor((h - mh) * 0.5)
	batch:add(matquad.quad(mw, mh, UI.modal_bg), mx, my)
	draw_border(batch, mx, my, mw, mh, UI.accent)

	local header_h <const> = mh < 260 and 30 or 38
	batch:add(matquad.quad(mw - 2, header_h, UI.panel), mx + 1, my + 1)
	batch:add(matquad.quad(mw - 2, 1, UI.panel_border), mx + 1, my + header_h)

	local t_blk <const> = self:_get_block(ui_font, mh < 260 and 14 or 16, UI.accent, ALIGN_LV)
	batch:add(matclip.rect(mw - 24, header_h), mx + 12, my)
	batch:add(t_blk(self:_esc(title), mw - 24, header_h), mx + 12, my)
	batch:add(matclip.rect())
	return mx, my, header_h
end

function Hud:_draw_menu_modal(batch, state, prompt, mono_font, ui_font)
	local items <const> = prompt.items or {}
	local how <const> = prompt.how or PICK_NONE
	local total <const> = #items

	local compact <const> = (self.w < 540 or self.h < 380)
	local mw <const> = clamp(math_floor(self.w * (compact and 0.94 or 0.72)), math_min(296, self.w - 16), 820)
	local mh <const> = clamp(math_floor(self.h * (compact and 0.88 or 0.76)), math_min(216, self.h - 16), 600)
	local title <const> = (prompt.query and prompt.query ~= "") and prompt.query or lang.t("modal.default_title")
	local <const> mx, my, header_h = self:_draw_modal_frame(batch, title, ui_font, mw, mh)

	local footer_h <const> = compact and 38 or 46
	local body_y <const> = my + header_h + 6
	local body_h <const> = mh - header_h - footer_h - 12
	local row_h <const> = compact and 22 or 25
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))
	self.visible_modal_rows = vis_rows

	local max_scroll <const> = math_max(0, total - vis_rows)
	local scroll <const> = clamp(state.modal_scroll or 0, 0, max_scroll)
	state.modal_scroll = scroll

	local sel_map <const> = state.menu_selected
	local list_x <const> = mx + 10
	local list_w <const> = mw - 20
	local fs <const> = compact and 12 or 14

	batch:add(matclip.rect(list_w, body_h), list_x, body_y)
	for i = 1, vis_rows do
		local idx <const> = scroll + i
		local item <const> = items[idx]
		if not item then break end
		local ry <const> = body_y + (i - 1) * row_h
		local rect <const> = self:_push_modal_row(list_x, ry, list_w, row_h, item.index, nil, nil, item.selectable)
		local hovered <const> = item.selectable and pt_in(self.hover_x, self.hover_y, rect)
		local is_sel <const> = sel_map and sel_map[item.index] == true

		if is_sel then
			batch:add(matquad.quad(list_w, row_h - 1, UI.row_selected), list_x, ry)
		elseif hovered then
			batch:add(matquad.quad(list_w, row_h - 1, UI.row_hover), list_x, ry)
		end

		local fg = UI.text
		if item.is_header then
			fg = UI.accent
		elseif not item.selectable then
			fg = UI.text_dim
		elseif is_sel then
			fg = UI.cursor_frame
		end

		local text_x = list_x + 8
		if item.selectable and item.ch and item.ch ~= "" then
			local prefix <const> = is_sel and (item.ch .. " + ") or (item.ch .. " - ")
			local k_blk <const> = self:_get_block(mono_font, fs, UI.accent, ALIGN_LV)
			batch:add(k_blk(prefix, 38, row_h), text_x, ry)
			text_x = text_x + 36
		end

		local r_blk <const> = self:_get_block(mono_font, fs, fg, ALIGN_LV)
		batch:add(r_blk(self:_esc(item.text or ""), list_w - (text_x - list_x) - 6, row_h), text_x, ry)
	end
	batch:add(matclip.rect())

	local fy <const> = my + mh - footer_h
	batch:add(matquad.quad(mw - 2, 1, UI.panel_border), mx + 1, fy)

	if total > vis_rows then
		local info <const> = lang.t("modal.scroll_info", {
			top = scroll + 1,
			bottom = math_min(total, scroll + vis_rows),
			total = total,
		})
		local s_blk <const> = self:_get_block(ui_font, 11, UI.text_dim, ALIGN_LV)
		batch:add(s_blk(self:_esc(info), 140, footer_h), mx + 12, fy)
	end

	local btn_h <const> = compact and 26 or 28
	local btn_y <const> = fy + math_floor((footer_h - btn_h) * 0.5)
	local rx = mx + mw - 10
	if how == PICK_ANY then
		local sel_count = 0
		if sel_map then
			for _, v in pairs(sel_map) do
				if v then sel_count = sel_count + 1 end
			end
		end
		local cw <const> = compact and 126 or 190
		local c_rect <const> = self:_push_modal_action("confirm", rx - cw, btn_y, cw, btn_h)
		self:_draw_button(batch, c_rect, lang.t("modal.multi_confirm", { count = sel_count }), ui_font, compact and 11 or 12, UI.live_bg, UI.live_fg)
		rx = rx - cw - 8
	end
	local close_w <const> = compact and 88 or 112
	local close_key <const> = (how == PICK_NONE) and "modal.close" or "modal.cancel"
	local x_rect <const> = self:_push_modal_action("cancel", rx - close_w, btn_y, close_w, btn_h)
	self:_draw_button(batch, x_rect, lang.t(close_key), ui_font, compact and 11 or 12)
end

function Hud:_draw_text_modal(batch, state, prompt, mono_font, ui_font)
	local lines <const> = prompt.lines or {}
	local total <const> = #lines
	local compact <const> = (self.w < 540 or self.h < 380)
	local mw <const> = clamp(math_floor(self.w * (compact and 0.94 or 0.78)), math_min(296, self.w - 16), 900)
	local mh <const> = clamp(math_floor(self.h * (compact and 0.88 or 0.78)), math_min(216, self.h - 16), 620)
	local <const> mx, my, header_h = self:_draw_modal_frame(batch, lang.t("modal.default_title"), ui_font, mw, mh)

	local footer_h <const> = compact and 38 or 46
	local body_y <const> = my + header_h + 6
	local body_h <const> = mh - header_h - footer_h - 12
	local row_h <const> = compact and 18 or 21
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))
	self.visible_modal_rows = vis_rows

	local max_scroll <const> = math_max(0, total - vis_rows)
	local scroll <const> = clamp(state.modal_scroll or 0, 0, max_scroll)
	state.modal_scroll = scroll

	local tx <const> = mx + 12
	local tw <const> = mw - 24
	local blk <const> = self:_get_block(mono_font, compact and 12 or 14, UI.text, ALIGN_LV)
	batch:add(matclip.rect(tw, body_h), tx, body_y)
	for i = 1, vis_rows do
		local entry <const> = lines[scroll + i]
		if not entry then break end
		batch:add(blk(self:_esc(entry.text or ""), tw, row_h), tx, body_y + (i - 1) * row_h)
	end
	batch:add(matclip.rect())

	local fy <const> = my + mh - footer_h
	batch:add(matquad.quad(mw - 2, 1, UI.panel_border), mx + 1, fy)
	if total > vis_rows then
		local info <const> = lang.t("modal.scroll_info", {
			top = scroll + 1,
			bottom = math_min(total, scroll + vis_rows),
			total = total,
		})
		local s_blk <const> = self:_get_block(ui_font, 11, UI.text_dim, ALIGN_LV)
		batch:add(s_blk(self:_esc(info), 140, footer_h), mx + 12, fy)
	end

	local btn_h <const> = compact and 26 or 28
	local btn_y <const> = fy + math_floor((footer_h - btn_h) * 0.5)
	local close_w <const> = compact and 94 or 120
	local c_rect <const> = self:_push_modal_action("close", mx + mw - close_w - 10, btn_y, close_w, btn_h)
	self:_draw_button(batch, c_rect, lang.t("modal.close"), ui_font, compact and 11 or 12)
end

function Hud:_draw_extcmd_modal(batch, state, mono_font, ui_font)
	local filtered <const> = state.ext_filtered or {}
	local total <const> = #filtered
	local compact <const> = (self.w < 540 or self.h < 380)
	local mw <const> = clamp(math_floor(self.w * (compact and 0.94 or 0.62)), math_min(296, self.w - 16), 720)
	local mh <const> = clamp(math_floor(self.h * (compact and 0.88 or 0.72)), math_min(216, self.h - 16), 540)
	local <const> mx, my, header_h = self:_draw_modal_frame(batch, lang.t("modal.ext_title"), ui_font, mw, mh)

	local input_y <const> = my + header_h + 8
	local input_h <const> = 28
	local input_x <const> = mx + 12
	local input_w <const> = mw - 24
	batch:add(matquad.quad(input_w, input_h, UI.map_bg), input_x, input_y)
	draw_border(batch, input_x, input_y, input_w, input_h, UI.cursor_frame)
	local blink <const> = (math_floor(state.clock * 2) % 2 == 0) and "_" or " "
	local in_blk <const> = self:_get_block(mono_font, 14, UI.accent, ALIGN_LV)
	batch:add(in_blk("# " .. self:_esc(state.ext_query or "") .. blink, input_w - 14, input_h), input_x + 8, input_y)

	local footer_h <const> = compact and 38 or 44
	local body_y <const> = input_y + input_h + 8
	local body_h <const> = mh - (body_y - my) - footer_h - 6
	local row_h <const> = compact and 22 or 25
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))
	self.visible_modal_rows = vis_rows

	local max_scroll <const> = math_max(0, total - vis_rows)
	local scroll <const> = clamp(state.modal_scroll or 0, 0, max_scroll)
	state.modal_scroll = scroll

	batch:add(matclip.rect(input_w, body_h), input_x, body_y)
	if total == 0 then
		local e_blk <const> = self:_get_block(ui_font, 13, UI.text_dim, ALIGN_CV)
		batch:add(e_blk(self:_esc(lang.t("modal.ext_empty")), input_w, 36), input_x, body_y + 10)
	else
		local fs <const> = compact and 12 or 14
		local name_w <const> = compact and 110 or 160
		for i = 1, vis_rows do
			local idx <const> = scroll + i
			local cmd <const> = filtered[idx]
			if not cmd then break end
			local ry <const> = body_y + (i - 1) * row_h
			local rect <const> = self:_push_modal_row(input_x, ry, input_w, row_h, nil, cmd.index, nil, true)
			local hovered <const> = pt_in(self.hover_x, self.hover_y, rect)
			local is_cur <const> = (idx == state.ext_selected)
			if is_cur then
				batch:add(matquad.quad(input_w, row_h - 1, UI.row_selected), input_x, ry)
			elseif hovered then
				batch:add(matquad.quad(input_w, row_h - 1, UI.row_hover), input_x, ry)
			end
			local n_blk <const> = self:_get_block(mono_font, fs, UI.accent, ALIGN_LV)
			local d_blk <const> = self:_get_block(mono_font, fs - 1, UI.text_dim, ALIGN_LV)
			batch:add(n_blk(self:_esc(cmd.name), name_w, row_h), input_x + 8, ry)
			batch:add(d_blk(self:_esc(cmd.desc or ""), input_w - name_w - 16, row_h), input_x + name_w + 10, ry)
		end
	end
	batch:add(matclip.rect())

	local fy <const> = my + mh - footer_h
	batch:add(matquad.quad(mw - 2, 1, UI.panel_border), mx + 1, fy)
	local btn_h <const> = compact and 26 or 28
	local btn_y <const> = fy + math_floor((footer_h - btn_h) * 0.5)
	local c_rect <const> = self:_push_modal_action("cancel", mx + mw - 104, btn_y, 94, btn_h)
	self:_draw_button(batch, c_rect, lang.t("modal.cancel"), ui_font, compact and 11 or 12)
end

function Hud:_draw_debug_modal(batch, state, mono_font, ui_font)
	local actions <const> = state.debug_actions or {}
	local total <const> = #actions
	local compact <const> = (self.w < 540 or self.h < 380)
	local mw <const> = clamp(math_floor(self.w * (compact and 0.94 or 0.56)), math_min(296, self.w - 16), 620)
	local mh <const> = clamp(math_floor(self.h * (compact and 0.88 or 0.66)), math_min(216, self.h - 16), 460)
	local <const> mx, my, header_h = self:_draw_modal_frame(batch, lang.t("modal.debug_title"), ui_font, mw, mh)

	local footer_h <const> = compact and 38 or 46
	local body_y <const> = my + header_h + 6
	local body_h <const> = mh - header_h - footer_h - 12
	local row_h <const> = compact and 24 or 28
	local vis_rows <const> = math_max(1, math_floor(body_h / row_h))
	self.visible_modal_rows = vis_rows

	local max_scroll <const> = math_max(0, total - vis_rows)
	local scroll <const> = clamp(state.modal_scroll or 0, 0, max_scroll)
	state.modal_scroll = scroll

	local list_x <const> = mx + 12
	local list_w <const> = mw - 24
	local fs <const> = compact and 12 or 14

	batch:add(matclip.rect(list_w, body_h), list_x, body_y)
	for i = 1, vis_rows do
		local idx <const> = scroll + i
		local act <const> = actions[idx]
		if not act then break end
		local ry <const> = body_y + (i - 1) * row_h
		local rect <const> = self:_push_modal_row(list_x, ry, list_w, row_h, nil, nil, idx, true)
		if pt_in(self.hover_x, self.hover_y, rect) then
			batch:add(matquad.quad(list_w, row_h - 1, UI.row_hover), list_x, ry)
		end
		local k_blk <const> = self:_get_block(mono_font, fs, UI.debug_fg, ALIGN_LV)
		local l_blk <const> = self:_get_block(ui_font, fs, UI.text, ALIGN_LV)
		batch:add(k_blk(act.key_label, 38, row_h), list_x + 8, ry)
		batch:add(l_blk(self:_esc(lang.t(act.label_key)), list_w - 50, row_h), list_x + 44, ry)
	end
	batch:add(matclip.rect())

	local fy <const> = my + mh - footer_h
	batch:add(matquad.quad(mw - 2, 1, UI.panel_border), mx + 1, fy)
	local btn_h <const> = compact and 26 or 28
	local btn_y <const> = fy + math_floor((footer_h - btn_h) * 0.5)
	local c_rect <const> = self:_push_modal_action("cancel", mx + mw - 104, btn_y, 94, btn_h)
	self:_draw_button(batch, c_rect, lang.t("modal.cancel"), ui_font, compact and 11 or 12)
end

function Hud:_draw_exit_modal(batch, ui_font)
	local mw <const> = clamp(math_floor(self.w * 0.72), math_min(280, self.w - 16), 440)
	local mh <const> = 148
	local <const> mx, my, header_h = self:_draw_modal_frame(batch, lang.t("exit.title"), ui_font, mw, mh)
	local h_blk <const> = self:_get_block(ui_font, 14, UI.text, ALIGN_CV)
	batch:add(h_blk(self:_esc(lang.t("exit.hint")), mw - 24, mh - header_h - 16), mx + 12, my + header_h + 8)
end

function Hud:draw(batch, state, world_drawn)
	local snap <const> = state.snap
	if not snap then
		return
	end
	if not world_drawn then
		batch:add(matquad.quad(self.w, self.h, UI.bg), 0, 0)
	end
	local <const> mono_font, ui_font = self:_sync_fonts()
	self.button_count = 0
	self.modal_row_count = 0
	self.modal_action_count = 0

	local p <const> = snap.prompt
	local pkind <const> = (p and p.kind) or "none"
	local compact_w <const> = (self.w < 640)
	local compact_h <const> = (self.h < 460)

	local top_h <const> = self:_draw_top_bar(batch, state, mono_font, ui_font, pkind, compact_w)
	self:_draw_messages(batch, state, snap, mono_font, top_h, compact_w, compact_h)
	self:_draw_bottom_hud(batch, state, snap, mono_font, ui_font, pkind, compact_w, compact_h)

	if state.debug_menu_open then
		self:_draw_debug_modal(batch, state, mono_font, ui_font)
	elseif pkind == "menu" then
		self:_draw_menu_modal(batch, state, p, mono_font, ui_font)
	elseif pkind == "text" then
		self:_draw_text_modal(batch, state, p, mono_font, ui_font)
	elseif pkind == "extcmd" then
		self:_draw_extcmd_modal(batch, state, mono_font, ui_font)
	elseif pkind == "exited" then
		self:_draw_exit_modal(batch, ui_font)
	end
end

local hud_mod <const> = {}

function hud_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 20), Hud)
	self.w = w or 1280
	self.h = h or 720
	self.hover_x = -1
	self.hover_y = -1
	self.buttons = table_create(8, 0)
	self.button_count = 0
	self.modal_rows = table_create(40, 0)
	self.modal_row_count = 0
	self.modal_actions = table_create(4, 0)
	self.modal_action_count = 0
	self.visible_modal_rows = 12
	self._fontcobj = font.cobj()
	self._cache_mono_id = nil
	self._cache_ui_id = nil
	self._block_cache = table_create(0, 32)
	self._esc_cache = table_create(0, 64)
	self._esc_count = 0
	self._hit_result = table_create(0, 4)
	self._st_gen = -2
	self._st_compact = nil
	self._st_line1 = ""
	self._st_line2 = ""
	self._st_hp_frac = nil
	self._st_compact_l1 = nil
	self._st_compact_l2 = nil
	return self
end

return hud_mod
