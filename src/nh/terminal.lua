-- 80x25 NetHack 5.0 Temporary v1 Terminal View + Interactive HUD + Modals + Loading View.
-- Renders strictly with repository-bundled fonts (JetBrains Mono + Source Han Sans SC).
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local string_char <const> = string.char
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
local MG_PET <const> = palette.MG_PET
local MG_DETECT <const> = palette.MG_DETECT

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

local ASCII_GLYPHS <const> = table_create(126, 0)
for c = 33, 126 do
	ASCII_GLYPHS[c] = (c == 91) and "[[" or string_char(c)
end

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

local Terminal <const> = {}
Terminal.__index = Terminal

function Terminal:_esc(s)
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

function Terminal:_get_block(font_id, size, color, align_id)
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

function Terminal:_sync_fonts()
	local m <const> = lang.mono_font_id()
	local u <const> = lang.ui_font_id()
	if m ~= self._cache_mono_id or u ~= self._cache_ui_id then
		self._block_cache = table_create(0, 32)
		self._cache_mono_id = m
		self._cache_ui_id = u
	end
	return m, u
end

function Terminal:_push_button(id, x, y, w, h)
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

function Terminal:_push_modal_action(id, x, y, w, h)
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

function Terminal:_push_modal_row(x, y, w, h, index, ext_index, debug_index, selectable)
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

function Terminal:_add_top_btn(batch, rx, id, label, btn_w, font_id, active_bg, active_fg)
	local bx <const> = rx - btn_w
	local rect <const> = self:_push_button(id, bx, 7, btn_w, 26)
	self:_draw_button(batch, rect, label, font_id, 13, active_bg, active_fg)
	return bx - 8
end

function Terminal:_draw_button(batch, rect, label, ui_font, font_sz, active_bg, active_fg)
	local hovered <const> = pt_in(self.hover_x, self.hover_y, rect)
	local bg <const> = active_bg or (hovered and UI.btn_hover or UI.btn_bg)
	local fg <const> = active_fg or UI.btn_fg
	batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
	draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and UI.cursor_frame or UI.panel_border)
	local blk <const> = self:_get_block(ui_font, font_sz, fg, ALIGN_CV)
	batch:add(blk(self:_esc(label), rect.w, rect.h), rect.x, rect.y)
end

function Terminal:resize(w, h)
	if w and w > 0 then self.w = w end
	if h and h > 0 then self.h = h end
end

function Terminal:set_mouse(x, y)
	self.hover_x = x or -1
	self.hover_y = y or -1
	local mr <const> = self.map_rect
	if mr.w > 0 and mr.h > 0 and x >= mr.x and x < (mr.x + mr.w) and y >= mr.y and y < (mr.y + mr.h) then
		local cx <const> = math_floor((x - mr.x) / mr.cell_w)
		local cy <const> = math_floor((y - mr.y) / mr.cell_h)
		if cx >= 0 and cx < 80 and cy >= 0 and cy < 21 then
			self.hover_cell_x = cx
			self.hover_cell_y = cy
			return
		end
	end
	self.hover_cell_x = nil
	self.hover_cell_y = nil
end

function Terminal:hit_test(x, y, modal_active)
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
		local mr <const> = self.map_rect
		if mr.w > 0 and mr.h > 0 and x >= mr.x and x < (mr.x + mr.w) and y >= mr.y and y < (mr.y + mr.h) then
			local cx <const> = math_floor((x - mr.x) / mr.cell_w)
			local cy <const> = math_floor((y - mr.y) / mr.cell_h)
			if cx >= 0 and cx < 80 and cy >= 0 and cy < 21 then
				hit.kind = "map"
				hit.id = nil
				hit.row = nil
				hit.x = cx
				hit.y = cy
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

function Terminal:draw_loading(batch, tracker, err_msg)
	local <const> mono_font, ui_font = self:_sync_fonts()
	local <const> w, h = self.w, self.h
	self.button_count = 0
	self.modal_row_count = 0
	self.modal_action_count = 0

	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local card_w <const> = clamp(math_floor(w * 0.50), 380, 560)
	local card_h <const> = 180
	local cx <const> = math_floor((w - card_w) * 0.5)
	local cy <const> = math_floor((h - card_h) * 0.5)

	batch:add(matquad.quad(card_w, card_h, UI.panel), cx, cy)
	draw_border(batch, cx, cy, card_w, card_h, UI.panel_border)

	local title_blk <const> = self:_get_block(mono_font, 28, UI.accent, ALIGN_CV)
	batch:add(title_blk(self:_esc(lang.t("loading.title")), card_w, 42), cx, cy + 20)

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
	local stage_blk <const> = self:_get_block(ui_font, 15, is_err and UI.err_fg or UI.text, ALIGN_CV)
	batch:add(stage_blk(self:_esc(label), card_w - 40, 26), cx + 20, cy + 76)

	local bar_x <const> = cx + 40
	local bar_y <const> = cy + 112
	local bar_w <const> = card_w - 80
	local bar_h <const> = 12
	batch:add(matquad.quad(bar_w, bar_h, UI.bar_bg), bar_x, bar_y)
	local fill_w <const> = math_floor(bar_w * frac)
	if fill_w > 0 then
		batch:add(matquad.quad(fill_w, bar_h, is_err and UI.err_fg or UI.bar_fill), bar_x, bar_y)
	end
	draw_border(batch, bar_x, bar_y, bar_w, bar_h, UI.panel_border)

	if detail ~= "" then
		local det_blk <const> = self:_get_block(mono_font, 13, UI.text_muted, ALIGN_CV)
		batch:add(det_blk(self:_esc(detail), card_w - 40, 22), cx + 20, cy + 136)
	elseif stage and stage.total and stage.total > 0 then
		local pct <const> = math_floor(frac * 100 + 0.5)
		local pct_blk <const> = self:_get_block(mono_font, 13, UI.text_dim, ALIGN_CV)
		batch:add(pct_blk(string_format("%d%%", pct), card_w - 40, 22), cx + 20, cy + 136)
	end
end

function Terminal:draw(batch, state)
	local <const> mono_font, ui_font = self:_sync_fonts()
	local <const> w, h = self.w, self.h
	local snap <const> = state.snap
	local prompt <const> = snap and snap.prompt or nil
	local pkind <const> = (prompt and prompt.kind) or "none"
	local debug_open <const> = state.debug and state.debug_menu_open

	self.button_count = 0
	self.modal_row_count = 0
	self.modal_action_count = 0

	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local pad_x <const> = 14
	local top_h <const> = 40
	local msg_h <const> = 68
	local bot_h <const> = 84

	-- 1. Top HUD bar
	batch:add(matquad.quad(w, top_h, UI.panel), 0, 0)
	batch:add(matquad.quad(w, 1, UI.panel_border), 0, top_h - 1)

	local title_blk <const> = self:_get_block(mono_font, 17, UI.accent, ALIGN_LV)
	batch:add(title_blk("nh.soluna", 140, top_h), pad_x, 0)

	local badge_text, badge_bg, badge_fg
	if pkind == "exited" or (snap and snap.exited) then
		badge_text = lang.t("hud.exited")
		badge_bg = UI.btn_bg
		badge_fg = UI.text_dim
	elseif debug_open or (pkind ~= "poskey" and pkind ~= "none") then
		badge_text = lang.t("hud.modal")
		badge_bg = UI.row_selected
		badge_fg = UI.cursor_frame
	elseif state.paused then
		badge_text = lang.t("hud.paused")
		badge_bg = UI.paused_bg
		badge_fg = UI.paused_fg
	else
		badge_text = lang.t("hud.running")
		badge_bg = UI.live_bg
		badge_fg = UI.live_fg
	end
	local bx <const> = pad_x + 114
	local bw <const> = 104
	batch:add(matquad.quad(bw, 24, badge_bg), bx, 8)
	draw_border(batch, bx, 8, bw, 24, badge_fg)
	local badge_blk <const> = self:_get_block(ui_font, 13, badge_fg, ALIGN_CV)
	batch:add(badge_blk(self:_esc(badge_text), bw, 24), bx, 8)

	local next_x = bx + bw + 8
	if state.debug then
		local dw <const> = 68
		batch:add(matquad.quad(dw, 24, UI.debug_bg), next_x, 8)
		draw_border(batch, next_x, 8, dw, 24, UI.debug_fg)
		local dbg_blk <const> = self:_get_block(ui_font, 13, UI.debug_fg, ALIGN_CV)
		batch:add(dbg_blk(self:_esc(lang.t("hud.debug")), dw, 24), next_x, 8)
		next_x = next_x + dw + 8
	end

	-- ASCII-safe CJK download indicator while CJK font is still streaming on Web.
	if lang.current() == "schinese" and not lang.font_ready("schinese") then
		local cjk_blk <const> = self:_get_block(mono_font, 12, UI.paused_fg, ALIGN_LV)
		batch:add(cjk_blk("Loading CJK font...", 220, top_h), next_x + 4, 0)
	end

	-- Right-aligned clickable HUD buttons (zero per-frame table allocation)
	local <const> cjk_font_id, cjk_ready = lang.ui_font_id("schinese")
	local lang_btn_font = ui_font
	local lang_btn_label = lang.t("hud.btn.lang")
	if lang.current() == "english" then
		if cjk_ready then
			lang_btn_font = cjk_font_id
		else
			lang_btn_label = "ZH [F2]"
		end
	end

	local rx = w - pad_x
	rx = self:_add_top_btn(batch, rx, "lang", lang_btn_label, 104, lang_btn_font)
	if state.debug then
		rx = self:_add_top_btn(batch, rx, "debug", lang.t("hud.btn.debug"), 108, ui_font, debug_open and UI.debug_bg or nil, debug_open and UI.debug_fg or nil)
	end
	rx = self:_add_top_btn(batch, rx, "help", lang.t("hud.btn.help"), 96, ui_font)
	rx = self:_add_top_btn(batch, rx, "save", lang.t("hud.btn.save"), 96, ui_font)
	self:_add_top_btn(batch, rx, "pause", state.paused and lang.t("hud.btn.resume") or lang.t("hud.btn.pause"), 132, ui_font)

	-- 2. Rolling message log + inline yn / line prompt panel
	local msg_y <const> = top_h + 6
	local msg_w <const> = w - pad_x * 2
	batch:add(matquad.quad(msg_w, msg_h, UI.panel), pad_x, msg_y)
	draw_border(batch, pad_x, msg_y, msg_w, msg_h, UI.panel_border)

	local msgs <const> = snap and snap.messages or nil
	local mcount <const> = msgs and #msgs or 0
	local show_inline <const> = (pkind == "yn" or pkind == "line")
	local max_msg_rows <const> = show_inline and 2 or 3
	local msg_row_h <const> = 20
	local msg_font_sz <const> = 15
	local start_idx <const> = math_max(1, mcount - max_msg_rows + 1)

	batch:add(matclip.rect(msg_w - 16, msg_h - 6), pad_x + 8, msg_y + 3)
	local row_y = msg_y + 4
	for i = start_idx, mcount do
		local is_latest <const> = (i == mcount) and not show_inline
		local col <const> = is_latest and UI.text or UI.text_dim
		local blk <const> = self:_get_block(mono_font, msg_font_sz, col, ALIGN_LV)
		batch:add(blk(self:_esc(msgs[i]), msg_w - 20, msg_row_h), pad_x + 10, row_y)
		row_y = row_y + msg_row_h
	end
	if show_inline then
		local line_text
		if pkind == "yn" then
			local q <const> = prompt.query or ""
			local resp <const> = prompt.resp or ""
			if q ~= self._yn_q or resp ~= self._yn_resp then
				self._yn_q = q
				self._yn_resp = resp
				if resp ~= "" and not string_find(q, "[", 1, true) then
					self._yn_str = self:_esc(string_format("%s [%s]", q, resp))
				else
					self._yn_str = self:_esc(q)
				end
			end
			line_text = self._yn_str
		else
			local q <const> = prompt.query or ""
			local buf <const> = state.line_buf or ""
			local caret_on <const> = (math_floor(state.clock * 2) & 1) == 0
			if q ~= self._line_q or buf ~= self._line_buf or caret_on ~= self._line_caret then
				self._line_q = q
				self._line_buf = buf
				self._line_caret = caret_on
				self._line_str = self:_esc(string_format("%s %s%s", q, buf, caret_on and "_" or " "))
			end
			line_text = self._line_str
		end
		local prompt_y <const> = msg_y + msg_h - msg_row_h - 4
		batch:add(matquad.quad(msg_w - 8, msg_row_h + 2, UI.row_selected), pad_x + 4, prompt_y - 1)
		local pblk <const> = self:_get_block(mono_font, msg_font_sz, UI.accent, ALIGN_LV)
		batch:add(pblk(line_text, msg_w - 20, msg_row_h), pad_x + 10, prompt_y)
	end
	batch:add(matclip.rect())

	-- 3. 80x21 NetHack Dungeon Grid
	local map_area_y <const> = msg_y + msg_h + 8
	local map_area_h <const> = math_max(120, h - map_area_y - bot_h - 10)
	local map_area_w <const> = w - pad_x * 2

	local cell_h = math_floor((map_area_h - 12) / 21)
	local cell_w = math_floor((map_area_w - 12) / 80)
	local ideal_w <const> = math_max(6, math_floor(cell_h * 0.56 + 0.5))
	if cell_w > ideal_w then
		cell_w = ideal_w
	else
		cell_h = math_max(10, math_floor(cell_w / 0.56 + 0.5))
	end
	local grid_w <const> = cell_w * 80
	local grid_h <const> = cell_h * 21
	local gx <const> = math_floor((w - grid_w) * 0.5)
	local gy <const> = map_area_y + math_floor((map_area_h - grid_h) * 0.5)
	local glyph_sz <const> = clamp(math_floor(cell_h * 0.86), 10, 32)

	local mr <const> = self.map_rect
	mr.x = gx
	mr.y = gy
	mr.w = grid_w
	mr.h = grid_h
	mr.cell_w = cell_w
	mr.cell_h = cell_h
	mr.font_sz = glyph_sz

	batch:add(matquad.quad(grid_w + 12, grid_h + 12, UI.map_bg), gx - 6, gy - 6)
	draw_border(batch, gx - 6, gy - 6, grid_w + 12, grid_h + 12, UI.map_border)

	local modal_open <const> = debug_open or pkind == "menu" or pkind == "text" or pkind == "extcmd" or pkind == "exited"

	if snap and snap.map then
		local curs_x <const> = snap.curs_x or -1
		local curs_y <const> = snap.curs_y or -1
		local hover_cx <const> = modal_open and -1 or (self.hover_cell_x or -1)
		local hover_cy <const> = modal_open and -1 or (self.hover_cell_y or -1)
		local map <const> = snap.map
		local color_for <const> = palette.color_for
		for y = 1, 21 do
			local row <const> = map[y]
			if row then
				local py <const> = gy + (y - 1) * cell_h
				local gy0 <const> = y - 1
				for x = 1, 80 do
					local packed <const> = row[x] or 0
					local ch <const> = packed & 0xff
					local col_idx <const> = (packed >> 8) & 0xff
					local flags <const> = (packed >> 16) & 0xffff
					local gx0 <const> = x - 1
					local is_curs <const> = (gx0 == curs_x and gy0 == curs_y)
					local is_hover <const> = (gx0 == hover_cx and gy0 == hover_cy)

					if is_curs or is_hover or ch > 32 or (flags & (MG_PET | MG_DETECT)) ~= 0 then
						local px <const> = gx + gx0 * cell_w
						if is_curs then
							batch:add(matquad.quad(cell_w, cell_h, UI.cursor_bg), px, py)
						elseif is_hover then
							batch:add(matquad.quad(cell_w, cell_h, UI.row_hover), px, py)
						elseif (flags & MG_PET) ~= 0 then
							batch:add(matquad.quad(cell_w, cell_h, UI.pet_bg), px, py)
						elseif (flags & MG_DETECT) ~= 0 then
							batch:add(matquad.quad(cell_w, cell_h, UI.detect_bg), px, py)
						end

						if ch > 32 and ch < 127 then
							local gblk <const> = self:_get_block(mono_font, glyph_sz, color_for(col_idx), ALIGN_CV)
							batch:add(gblk(ASCII_GLYPHS[ch], cell_w, cell_h), px, py)
						end

						if is_curs then
							draw_border(batch, px, py, cell_w, cell_h, UI.cursor_frame)
						end
					end
				end
			end
		end
	end

	-- 4. Bottom 2-line NetHack status + 2 Hz tick bar + localized hint bar
	local bot_y <const> = h - bot_h
	batch:add(matquad.quad(w, bot_h, UI.status_bg), 0, bot_y)
	batch:add(matquad.quad(w, 1, UI.panel_border), 0, bot_y)

	local bar_y <const> = bot_y + 2
	local bar_h <const> = 3
	batch:add(matquad.quad(w, bar_h, UI.bar_bg), 0, bar_y)
	local tick_frac <const> = clamp((state.idle_acc or 0) / (state.logic_step or 0.5), 0, 1)
	local bar_col <const> = state.paused and UI.paused_fg or (pkind == "poskey" and UI.bar_live or UI.bar_fill)
	local fill_w <const> = math_floor(w * tick_frac)
	if fill_w > 0 then
		batch:add(matquad.quad(fill_w, bar_h, bar_col), 0, bar_y)
	end

	local status <const> = snap and snap.status or nil
	local stat_sz <const> = clamp(math_floor(cell_w * 1.25), 13, 16)
	if status then
		if status[1] and status[1] ~= "" then
			local st1_blk <const> = self:_get_block(mono_font, stat_sz, UI.text, ALIGN_LV)
			batch:add(st1_blk(self:_esc(status[1]), grid_w + 40, 22), gx, bot_y + 10)
		end
		if status[2] and status[2] ~= "" then
			local st2_blk <const> = self:_get_block(mono_font, stat_sz, UI.accent, ALIGN_LV)
			batch:add(st2_blk(self:_esc(status[2]), grid_w + 40, 22), gx, bot_y + 32)
		end
	end

	local hint_key = "hud.hint.live"
	if debug_open then
		hint_key = "hud.hint.modal_debug"
	elseif pkind == "exited" or (snap and snap.exited) then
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
	local hint_blk <const> = self:_get_block(ui_font, 13, UI.text_dim, ALIGN_LV)
	batch:add(hint_blk(self:_esc(lang.t(hint_key)), w - pad_x * 2, 20), pad_x, bot_y + 58)

	-- 5. Modal Overlay
	if modal_open then
		self:draw_modal(batch, state, mono_font, ui_font, debug_open)
	end
end

function Terminal:draw_modal(batch, state, mono_font, ui_font, debug_open)
	local <const> w, h = self.w, self.h
	local snap <const> = state.snap
	local prompt <const> = snap and snap.prompt or nil
	local pkind <const> = debug_open and "debug" or ((prompt and prompt.kind) or "none")

	batch:add(matquad.quad(w, h - 40, UI.modal_dim), 0, 40)

	local mw <const> = clamp(math_floor(w * 0.72), 540, 920)
	local top_limit <const> = 48
	local bot_limit <const> = h - 92
	local avail_h <const> = math_max(260, bot_limit - top_limit)
	local mh <const> = clamp(math_floor(avail_h * 0.88), 260, avail_h)
	local mx <const> = math_floor((w - mw) * 0.5)
	local my <const> = top_limit + math_floor((avail_h - mh) * 0.5)

	batch:add(matquad.quad(mw, mh, UI.modal_bg), mx, my)
	draw_border(batch, mx, my, mw, mh, debug_open and UI.debug_fg or UI.cursor_frame)

	local hdr_h <const> = 40
	local ftr_h <const> = 42
	batch:add(matquad.quad(mw - 2, hdr_h, UI.panel), mx + 1, my + 1)
	batch:add(matquad.quad(mw, 1, UI.panel_border), mx, my + hdr_h)

	local title = (not debug_open) and prompt and prompt.modal_prompt or nil
	if not title or title == "" then
		if pkind == "debug" then
			title = lang.t("modal.debug_title")
		elseif pkind == "extcmd" then
			title = lang.t("modal.ext_title")
		elseif pkind == "exited" then
			title = lang.t("exit.title")
		else
			title = lang.t("modal.default_title")
		end
	end
	local hdr_blk <const> = self:_get_block(ui_font, 16, debug_open and UI.debug_fg or UI.accent, ALIGN_LV)
	batch:add(hdr_blk(self:_esc(title), mw - 180, hdr_h), mx + 16, my)

	if pkind == "exited" then
		local msg = (snap and snap.exit_msg) or ""
		if msg == "" then msg = lang.t("exit.title") end
		local body_blk <const> = self:_get_block(ui_font, 18, UI.text, ALIGN_CV)
		batch:add(body_blk(self:_esc(msg), mw - 40, 120), mx + 20, my + 90)
		local hint_blk <const> = self:_get_block(ui_font, 15, UI.text_dim, ALIGN_CV)
		batch:add(hint_blk(self:_esc(lang.t("exit.hint")), mw - 40, 40), mx + 20, my + 220)
		return
	end

	local body_y = my + hdr_h + 8
	if pkind == "extcmd" then
		local box_h <const> = 30
		batch:add(matquad.quad(mw - 32, box_h, UI.map_bg), mx + 16, body_y)
		draw_border(batch, mx + 16, body_y, mw - 32, box_h, UI.cursor_frame)
		local q <const> = state.ext_query or ""
		local caret_on <const> = (math_floor(state.clock * 2) & 1) == 0
		if q ~= self._ext_q or caret_on ~= self._ext_caret then
			self._ext_q = q
			self._ext_caret = caret_on
			self._ext_str = self:_esc("# " .. q .. (caret_on and "_" or " "))
		end
		local qblk <const> = self:_get_block(mono_font, 16, UI.text, ALIGN_LV)
		batch:add(qblk(self._ext_str, mw - 48, box_h), mx + 24, body_y)
		body_y = body_y + box_h + 8
	end

	local body_h <const> = (my + mh - ftr_h - 6) - body_y
	local row_h <const> = pkind == "debug" and 32 or 24
	local visible <const> = math_max(1, math_floor(body_h / row_h))
	self.visible_modal_rows = visible

	local total = 0
	if pkind == "debug" then
		local acts <const> = state.debug_actions
		total = acts and #acts or 0
	elseif pkind == "menu" then
		local items <const> = prompt and prompt.items
		total = items and #items or 0
	elseif pkind == "text" then
		local lines <const> = prompt and prompt.lines
		total = lines and #lines or 0
	elseif pkind == "extcmd" then
		local flt <const> = state.ext_filtered
		total = flt and #flt or 0
	end

	local max_scroll <const> = math_max(0, total - visible)
	local scroll <const> = clamp(state.modal_scroll or 0, 0, max_scroll)
	state.modal_scroll = scroll

	if total > visible then
		local cur_lang <const> = lang.current()
		local top_i <const> = scroll + 1
		local bot_i <const> = math_min(total, scroll + visible)
		if cur_lang ~= self._scroll_lang or top_i ~= self._scroll_top or bot_i ~= self._scroll_bot or total ~= self._scroll_total then
			self._scroll_lang = cur_lang
			self._scroll_top = top_i
			self._scroll_bot = bot_i
			self._scroll_total = total
			local fmt_args <const> = self._fmt_args
			fmt_args.top = top_i
			fmt_args.bottom = bot_i
			fmt_args.total = total
			self._scroll_str = self:_esc(lang.t("modal.scroll_info", fmt_args))
		end
		local iblk <const> = self:_get_block(ui_font, 13, UI.text_dim, ALIGN_RV)
		batch:add(iblk(self._scroll_str, 160, hdr_h), mx + mw - 176, my)
	end

	batch:add(matclip.rect(mw - 24, body_h), mx + 12, body_y)
	local <const> hx, hy = self.hover_x, self.hover_y

	if pkind == "debug" then
		local actions <const> = state.debug_actions
		if actions then
			for i = 1, visible do
				local idx <const> = scroll + i
				local act <const> = actions[idx]
				if not act then break end
				local ry <const> = body_y + (i - 1) * row_h
				local rect <const> = self:_push_modal_row(mx + 14, ry, mw - 28, row_h - 4, nil, nil, idx, true)
				if pt_in(hx, hy, rect) then
					batch:add(matquad.quad(rect.w, rect.h, UI.row_hover), rect.x, rect.y)
				end
				local key_blk <const> = self:_get_block(mono_font, 15, UI.debug_fg, ALIGN_LV)
				batch:add(key_blk(act.key_label, 36, rect.h), rect.x + 8, rect.y)
				local lbl_blk <const> = self:_get_block(ui_font, 15, UI.text, ALIGN_LV)
				batch:add(lbl_blk(self:_esc(lang.t(act.label_key)), rect.w - 52, rect.h), rect.x + 44, rect.y)
			end
		end
	elseif pkind == "menu" then
		local items <const> = prompt and prompt.items
		local how <const> = prompt.how or PICK_NONE
		local selected <const> = state.menu_selected
		local color_for <const> = palette.color_for
		if items then
			for i = 1, visible do
				local idx <const> = scroll + i
				local item <const> = items[idx]
				if not item then break end
				local ry <const> = body_y + (i - 1) * row_h
				local rx0 <const> = mx + 14
				local rw <const> = mw - 28
				local rh <const> = row_h - 2
				local is_sel <const> = selected ~= nil and selected[item.index] == true
				local is_hov = false
				if item.selectable then
					local rect <const> = self:_push_modal_row(rx0, ry, rw, rh, item.index, nil, nil, true)
					is_hov = pt_in(hx, hy, rect)
				end
				if is_sel then
					batch:add(matquad.quad(rw, rh, UI.row_selected), rx0, ry)
				elseif is_hov then
					batch:add(matquad.quad(rw, rh, UI.row_hover), rx0, ry)
				end

				local text_x = rx0 + 6
				local text_w = rw - 12
				local col <const> = item.selectable and color_for(item.color) or ((item.text or "") == "" and UI.text_muted or UI.accent)
				local blk <const> = self:_get_block(mono_font, 15, col, ALIGN_LV)
				if how == PICK_ANY and item.selectable then
					batch:add(blk(is_sel and "[x]" or "[ ]", 36, rh), text_x, ry)
					text_x = text_x + 36
					text_w = text_w - 36
				end
				if item.ch and item.ch ~= "" then
					batch:add(blk(item.ch, 16, rh), text_x, ry)
					batch:add(blk("-", 16, rh), text_x + 14, ry)
					text_x = text_x + 32
					text_w = text_w - 32
				elseif item.selectable then
					text_x = text_x + 32
					text_w = text_w - 32
				end
				local txt <const> = item.text
				if txt and txt ~= "" then
					batch:add(blk(self:_esc(txt), text_w, rh), text_x, ry)
				end
			end
		end
	elseif pkind == "text" then
		local lines <const> = prompt and prompt.lines
		if lines then
			for i = 1, visible do
				local idx <const> = scroll + i
				local line <const> = lines[idx]
				if not line then break end
				local ry <const> = body_y + (i - 1) * row_h
				local col <const> = (line.attr and line.attr > 0) and UI.accent or UI.text
				local blk <const> = self:_get_block(mono_font, 15, col, ALIGN_LV)
				batch:add(blk(self:_esc(line.text or ""), mw - 36, row_h), mx + 18, ry)
			end
		end
	elseif pkind == "extcmd" then
		local filtered <const> = state.ext_filtered
		if not filtered or #filtered == 0 then
			local eblk <const> = self:_get_block(ui_font, 15, UI.text_dim, ALIGN_CV)
			batch:add(eblk(self:_esc(lang.t("modal.ext_empty")), mw - 36, 40), mx + 18, body_y + 12)
		else
			for i = 1, visible do
				local idx <const> = scroll + i
				local cmd <const> = filtered[idx]
				if not cmd then break end
				local ry <const> = body_y + (i - 1) * row_h
				local rect <const> = self:_push_modal_row(mx + 14, ry, mw - 28, row_h - 2, nil, cmd.index, nil, true)
				local is_cur <const> = (idx == state.ext_selected)
				if is_cur then
					batch:add(matquad.quad(rect.w, rect.h, UI.row_selected), rect.x, rect.y)
				elseif pt_in(hx, hy, rect) then
					batch:add(matquad.quad(rect.w, rect.h, UI.row_hover), rect.x, rect.y)
				end
				local col <const> = is_cur and UI.accent or UI.text
				local blk <const> = self:_get_block(mono_font, 15, col, ALIGN_LV)
				batch:add(blk(self:_esc(cmd.name or ""), 170, rect.h), rect.x + 6, rect.y)
				if cmd.desc and cmd.desc ~= "" then
					batch:add(blk(self:_esc(cmd.desc), rect.w - 184, rect.h), rect.x + 178, rect.y)
				end
			end
		end
	end
	batch:add(matclip.rect())

	-- Modal footer action bar
	local fy <const> = my + mh - ftr_h
	batch:add(matquad.quad(mw - 2, ftr_h - 1, UI.panel), mx + 1, fy)
	batch:add(matquad.quad(mw, 1, UI.panel_border), mx, fy)

	local fx = mx + mw - 14
	if pkind == "debug" then
		local bw <const> = 130
		fx = fx - bw
		local brect <const> = self:_push_modal_action("close", fx, fy + 8, bw, 26)
		self:_draw_button(batch, brect, lang.t("modal.close"), ui_font, 13)
	elseif pkind == "menu" then
		local how <const> = prompt.how or PICK_NONE
		if how == PICK_ANY then
			local cnt = 0
			local sel <const> = state.menu_selected
			if sel then
				for _, v in pairs(sel) do
					if v then cnt = cnt + 1 end
				end
			end
			local cw <const> = 210
			fx = fx - cw
			local crect <const> = self:_push_modal_action("confirm", fx, fy + 8, cw, 26)
			local cur_lang <const> = lang.current()
			if cur_lang ~= self._multi_lang or cnt ~= self._multi_cnt then
				self._multi_lang = cur_lang
				self._multi_cnt = cnt
				local fmt_args <const> = self._fmt_args
				fmt_args.count = cnt
				self._multi_str = lang.t("modal.multi_confirm", fmt_args)
			end
			self:_draw_button(batch, crect, self._multi_str, ui_font, 13, UI.live_bg, UI.live_fg)
			fx = fx - 10
		end
		local bw <const> = 120
		fx = fx - bw
		local label <const> = (how == PICK_NONE) and lang.t("modal.close") or lang.t("modal.cancel")
		local brect <const> = self:_push_modal_action("cancel", fx, fy + 8, bw, 26)
		self:_draw_button(batch, brect, label, ui_font, 13)
	elseif pkind == "text" then
		local bw <const> = 130
		fx = fx - bw
		local brect <const> = self:_push_modal_action("close", fx, fy + 8, bw, 26)
		self:_draw_button(batch, brect, lang.t("modal.close"), ui_font, 13)
	elseif pkind == "extcmd" then
		local bw <const> = 120
		fx = fx - bw
		local brect <const> = self:_push_modal_action("cancel", fx, fy + 8, bw, 26)
		self:_draw_button(batch, brect, lang.t("modal.cancel"), ui_font, 13)
	end
end

local terminal <const> = {}

function terminal.new(width, height)
	local self <const> = setmetatable(table_create(0, 34), Terminal)
	self._fontcobj = font.cobj()
	self._block_cache = table_create(0, 32)
	self._esc_cache = table_create(0, 64)
	self._esc_count = 0
	self._cache_mono_id = nil
	self._cache_ui_id = nil
	self._hit_result = table_create(0, 5)
	self._fmt_args = table_create(0, 4)
	self._yn_q = nil
	self._yn_resp = nil
	self._yn_str = ""
	self._line_q = nil
	self._line_buf = nil
	self._line_caret = nil
	self._line_str = ""
	self._ext_q = nil
	self._ext_caret = nil
	self._ext_str = ""
	self._scroll_lang = nil
	self._scroll_top = nil
	self._scroll_bot = nil
	self._scroll_total = nil
	self._scroll_str = ""
	self._multi_lang = nil
	self._multi_cnt = nil
	self._multi_str = ""
	self.w = width or 1280
	self.h = height or 720
	self.buttons = table_create(6, 0)
	self.button_count = 0
	self.modal_rows = table_create(32, 0)
	self.modal_row_count = 0
	self.modal_actions = table_create(4, 0)
	self.modal_action_count = 0
	self.map_rect = { x = 0, y = 0, w = 0, h = 0, cell_w = 12, cell_h = 22, font_sz = 18 }
	self.hover_x = -1
	self.hover_y = -1
	self.hover_cell_x = nil
	self.hover_cell_y = nil
	self.visible_modal_rows = 18
	return self
end

return terminal
