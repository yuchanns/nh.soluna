-- 80x25 NetHack 5.0 Terminal Mirror + Interactive HUD + Modals + In-Game Loading View.
-- Renders strictly with repository-bundled fonts (JetBrains Mono + Source Han Sans SC).
local mattext = require "soluna.material.text"
local matquad = require "soluna.material.quad"
local matclip = require "soluna.material.clip"
local font = require "soluna.font"
local palette = require "nh.palette"
local lang = require "core.language"

local math = math
local string = string
local table = table
local tostring = tostring
local ipairs = ipairs

global pairs

local terminal = {}

local UI = palette.UI

local function esc(s)
	if not s then
		return ""
	end
	return (tostring(s):gsub("%[", "[["))
end

local ASCII_GLYPHS = {}
for c = 33, 126 do
	ASCII_GLYPHS[c] = (c == 91) and "[[" or string.char(c)
end

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function pt_in(px, py, r)
	return r and px >= r.x and px < (r.x + r.w) and py >= r.y and py < (r.y + r.h)
end

function terminal.new(width, height)
	local fontcobj = font.cobj()
	local block_cache = {}
	local cache_mono_id = nil
	local cache_ui_id = nil

	local function get_block(font_id, size, color, align)
		local key = string.format("%d:%d:%x:%s", font_id, size, color, align or "LT")
		local fn = block_cache[key]
		if not fn then
			fn = mattext.block(fontcobj, font_id, size, color, align or "LT")
			block_cache[key] = fn
		end
		return fn
	end

	local function sync_fonts()
		local m = lang.mono_font_id()
		local u = lang.ui_font_id()
		if m ~= cache_mono_id or u ~= cache_ui_id then
			block_cache = {}
			cache_mono_id = m
			cache_ui_id = u
		end
		return m, u
	end

	local self = {
		w = width or 1280,
		h = height or 720,
		buttons = {},
		modal_rows = {},
		modal_actions = {},
		modal_box = nil,
		map_rect = { x = 0, y = 0, w = 0, h = 0, cell_w = 12, cell_h = 22, font_sz = 18 },
		hover_x = -1,
		hover_y = -1,
		hover_cell_x = nil,
		hover_cell_y = nil,
		visible_modal_rows = 18,
	}

	function self:resize(w, h)
		if w and w > 0 then self.w = w end
		if h and h > 0 then self.h = h end
	end

	function self:set_mouse(x, y)
		self.hover_x = x or -1
		self.hover_y = y or -1
		local mr = self.map_rect
		if mr.w > 0 and mr.h > 0 and x >= mr.x and x < (mr.x + mr.w) and y >= mr.y and y < (mr.y + mr.h) then
			local cx = math.floor((x - mr.x) / mr.cell_w)
			local cy = math.floor((y - mr.y) / mr.cell_h)
			if cx >= 0 and cx < 80 and cy >= 0 and cy < 21 then
				self.hover_cell_x = cx
				self.hover_cell_y = cy
				return
			end
		end
		self.hover_cell_x = nil
		self.hover_cell_y = nil
	end

	function self:hit_test(x, y, modal_active)
		-- Top HUD buttons always take priority when not covered by modal backdrop.
		if not modal_active then
			for _, btn in ipairs(self.buttons) do
				if pt_in(x, y, btn) then
					return { kind = "button", id = btn.id }
				end
			end
		end
		if modal_active then
			for _, act in ipairs(self.modal_actions) do
				if pt_in(x, y, act) then
					return { kind = "modal_action", id = act.id }
				end
			end
			for _, row in ipairs(self.modal_rows) do
				if pt_in(x, y, row) then
					return { kind = "modal_row", row = row }
				end
			end
			-- Allow clicking top-bar language toggle even when modal is open.
			for _, btn in ipairs(self.buttons) do
				if btn.id == "lang" and pt_in(x, y, btn) then
					return { kind = "button", id = btn.id }
				end
			end
			return nil
		end
		local mr = self.map_rect
		if mr.w > 0 and mr.h > 0 and x >= mr.x and x < (mr.x + mr.w) and y >= mr.y and y < (mr.y + mr.h) then
			local cx = math.floor((x - mr.x) / mr.cell_w)
			local cy = math.floor((y - mr.y) / mr.cell_h)
			if cx >= 0 and cx < 80 and cy >= 0 and cy < 21 then
				return { kind = "map", x = cx, y = cy }
			end
		end
		return nil
	end

	local function draw_border(batch, x, y, w, h, color)
		batch:add(matquad.quad(w, 1, color), x, y)
		batch:add(matquad.quad(w, 1, color), x, y + h - 1)
		batch:add(matquad.quad(1, h, color), x, y)
		batch:add(matquad.quad(1, h, color), x + w - 1, y)
	end

	local function draw_button(batch, rect, label, ui_font, font_sz, active_bg, active_fg)
		local hovered = pt_in(self.hover_x, self.hover_y, rect)
		local bg = active_bg or (hovered and UI.btn_hover or UI.btn_bg)
		local fg = active_fg or UI.btn_fg
		batch:add(matquad.quad(rect.w, rect.h, bg), rect.x, rect.y)
		draw_border(batch, rect.x, rect.y, rect.w, rect.h, hovered and UI.cursor_frame or UI.panel_border)
		local blk = get_block(ui_font, font_sz, fg, "CV")
		batch:add(blk(esc(label), rect.w, rect.h), rect.x, rect.y)
	end

	function self:draw_loading(batch, tracker, err_msg)
		local mono_font, ui_font = sync_fonts()
		local w, h = self.w, self.h
		self.buttons = {}
		self.modal_rows = {}
		self.modal_actions = {}

		batch:add(matquad.quad(w, h, UI.bg), 0, 0)

		local card_w = clamp(math.floor(w * 0.56), 420, 680)
		local card_h = 220
		local cx = math.floor((w - card_w) * 0.5)
		local cy = math.floor((h - card_h) * 0.5)

		batch:add(matquad.quad(card_w, card_h, UI.panel), cx, cy)
		draw_border(batch, cx, cy, card_w, card_h, UI.panel_border)

		local title_blk = get_block(mono_font, 30, UI.accent, "CV")
		batch:add(title_blk(esc(lang.t("loading.title")), card_w, 42), cx, cy + 20)

		local sub_blk = get_block(ui_font, 15, UI.text_dim, "CV")
		batch:add(sub_blk(esc(lang.t("loading.subtitle")), card_w, 24), cx, cy + 64)

		local stage = tracker and tracker:current() or nil
		local label = err_msg or (stage and stage.error) or (stage and stage.label) or lang.t("loading.boot")
		local detail = stage and stage.current or ""
		local frac = 0
		if stage then
			if stage.ready then
				frac = 1
			elseif stage.total and stage.total > 0 then
				frac = clamp(stage.done / stage.total, 0, 1)
			end
		end

		local is_err = (err_msg ~= nil) or (stage and stage.error ~= nil)
		local stage_blk = get_block(ui_font, 15, is_err and UI.err_fg or UI.text, "CV")
		batch:add(stage_blk(esc(label), card_w - 40, 26), cx + 20, cy + 106)

		-- Progress bar
		local bar_x = cx + 40
		local bar_y = cy + 142
		local bar_w = card_w - 80
		local bar_h = 12
		batch:add(matquad.quad(bar_w, bar_h, UI.bar_bg), bar_x, bar_y)
		local fill_w = math.floor(bar_w * frac)
		if fill_w > 0 then
			batch:add(matquad.quad(fill_w, bar_h, is_err and UI.err_fg or UI.bar_fill), bar_x, bar_y)
		end
		draw_border(batch, bar_x, bar_y, bar_w, bar_h, UI.panel_border)

		if detail ~= "" then
			local det_blk = get_block(mono_font, 13, UI.text_muted, "CV")
			batch:add(det_blk(esc(detail), card_w - 40, 22), cx + 20, cy + 166)
		elseif stage and stage.total and stage.total > 0 then
			local pct = math.floor(frac * 100 + 0.5)
			local pct_blk = get_block(mono_font, 13, UI.text_dim, "CV")
			batch:add(pct_blk(string.format("%d%%", pct), card_w - 40, 22), cx + 20, cy + 166)
		end
	end

	function self:draw(batch, state)
		local mono_font, ui_font = sync_fonts()
		local w, h = self.w, self.h
		local snap = state.snap
		local prompt = snap and snap.prompt or { kind = "none" }
		local pkind = prompt.kind or "none"

		self.buttons = {}
		self.modal_rows = {}
		self.modal_actions = {}
		self.modal_box = nil

		-- Full background
		batch:add(matquad.quad(w, h, UI.bg), 0, 0)

		-- Layout vertical bands
		local pad_x = 14
		local top_h = 40
		local msg_h = 68
		local bot_h = 84

		-- 1. Top HUD bar
		batch:add(matquad.quad(w, top_h, UI.panel), 0, 0)
		batch:add(matquad.quad(w, 1, UI.panel_border), 0, top_h - 1)

		local title_blk = get_block(mono_font, 17, UI.accent, "LV")
		batch:add(title_blk("nh.soluna", 140, top_h), pad_x, 0)

		-- Live / Paused / Prompt badge
		local badge_text, badge_bg, badge_fg
		if pkind == "exited" or (snap and snap.exited) then
			badge_text = lang.t("hud.exited")
			badge_bg = UI.btn_bg
			badge_fg = UI.text_dim
		elseif pkind ~= "poskey" and pkind ~= "none" then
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
		local bx = pad_x + 114
		local bw = 104
		batch:add(matquad.quad(bw, 24, badge_bg), bx, 8)
		draw_border(batch, bx, 8, bw, 24, badge_fg)
		local badge_blk = get_block(ui_font, 13, badge_fg, "CV")
		batch:add(badge_blk(esc(badge_text), bw, 24), bx, 8)

		-- Subtle CJK download indicator if Web is still streaming CJK font
		if lang.current() == "schinese" and not lang.font_ready("schinese") then
			local cjk_blk = get_block(mono_font, 12, UI.paused_fg, "LV")
			batch:add(cjk_blk(esc(lang.t("hud.cjk_loading")), 220, top_h), bx + bw + 12, 0)
		end

		-- Right-aligned clickable HUD buttons
		local cjk_font_id, cjk_ready = lang.ui_font_id("schinese")
		local lang_btn_font = ui_font
		local lang_btn_label = lang.t("hud.btn.lang")
		if lang.current() == "english" then
			if cjk_ready then
				lang_btn_font = cjk_font_id
			else
				lang_btn_label = "ZH [F2]"
			end
		end
		local btn_defs = {
			{ id = "lang", label = lang_btn_label, w = 104, font = lang_btn_font },
			{ id = "help", label = lang.t("hud.btn.help"), w = 96 },
			{ id = "save", label = lang.t("hud.btn.save"), w = 96 },
			{ id = "pause", label = state.paused and lang.t("hud.btn.resume") or lang.t("hud.btn.pause"), w = 132 },
		}
		local rx = w - pad_x
		for _, bd in ipairs(btn_defs) do
			rx = rx - bd.w
			local rect = { id = bd.id, x = rx, y = 7, w = bd.w, h = 26 }
			self.buttons[#self.buttons + 1] = rect
			draw_button(batch, rect, bd.label, bd.font or ui_font, 13)
			rx = rx - 8
		end

		-- 2. Message log + inline yn / line prompt panel
		local msg_y = top_h + 6
		local msg_w = w - pad_x * 2
		batch:add(matquad.quad(msg_w, msg_h, UI.panel), pad_x, msg_y)
		draw_border(batch, pad_x, msg_y, msg_w, msg_h, UI.panel_border)

		local msgs = (snap and snap.messages) or {}
		local mcount = #msgs
		local show_inline = (pkind == "yn" or pkind == "line")
		local max_msg_rows = show_inline and 2 or 3
		local msg_row_h = 20
		local msg_font_sz = 15
		local start_idx = math.max(1, mcount - max_msg_rows + 1)

		batch:add(matclip.rect(msg_w - 16, msg_h - 6), pad_x + 8, msg_y + 3)
		local row_y = msg_y + 4
		for i = start_idx, mcount do
			local is_latest = (i == mcount) and not show_inline
			local col = is_latest and UI.text or UI.text_dim
			local blk = get_block(mono_font, msg_font_sz, col, "LV")
			batch:add(blk(esc(msgs[i]), msg_w - 20, msg_row_h), pad_x + 10, row_y)
			row_y = row_y + msg_row_h
		end
		if show_inline then
			local line_text
			if pkind == "yn" then
				local q = prompt.query or ""
				local resp = prompt.resp or ""
				if resp ~= "" and not q:find("%[") then
					line_text = string.format("%s [%s]", q, resp)
				else
					line_text = q
				end
			else
				local q = prompt.query or ""
				local caret = (math.floor(state.clock * 2) % 2 == 0) and "_" or " "
				line_text = string.format("%s %s%s", q, state.line_buf or "", caret)
			end
			local prompt_y = msg_y + msg_h - msg_row_h - 4
			batch:add(matquad.quad(msg_w - 8, msg_row_h + 2, UI.row_selected), pad_x + 4, prompt_y - 1)
			local pblk = get_block(mono_font, msg_font_sz, UI.accent, "LV")
			batch:add(pblk(esc(line_text), msg_w - 20, msg_row_h), pad_x + 10, prompt_y)
		end
		batch:add(matclip.rect())

		-- 3. 80x21 NetHack Dungeon Terminal Grid
		local map_area_y = msg_y + msg_h + 8
		local map_area_h = math.max(120, h - map_area_y - bot_h - 10)
		local map_area_w = w - pad_x * 2

		-- Compute crisp monospace cell dimensions preserving terminal proportions (~0.56 aspect).
		local cell_h = math.floor((map_area_h - 12) / 21)
		local cell_w = math.floor((map_area_w - 12) / 80)
		local ideal_w = math.max(6, math.floor(cell_h * 0.56 + 0.5))
		if cell_w > ideal_w then
			cell_w = ideal_w
		else
			cell_h = math.max(10, math.floor(cell_w / 0.56 + 0.5))
		end
		local grid_w = cell_w * 80
		local grid_h = cell_h * 21
		local gx = math.floor((w - grid_w) * 0.5)
		local gy = map_area_y + math.floor((map_area_h - grid_h) * 0.5)
		local glyph_sz = clamp(math.floor(cell_h * 0.86), 10, 32)

		self.map_rect = {
			x = gx, y = gy, w = grid_w, h = grid_h,
			cell_w = cell_w, cell_h = cell_h, font_sz = glyph_sz,
		}

		batch:add(matquad.quad(grid_w + 12, grid_h + 12, UI.map_bg), gx - 6, gy - 6)
		draw_border(batch, gx - 6, gy - 6, grid_w + 12, grid_h + 12, UI.map_border)

		local modal_open = (pkind == "menu" or pkind == "text" or pkind == "extcmd" or pkind == "exited")

		if snap and snap.map then
			local curs_x = snap.curs_x or -1
			local curs_y = snap.curs_y or -1
			local map = snap.map
			for y = 1, 21 do
				local row = map[y]
				local py = gy + (y - 1) * cell_h
				if row then
					for x = 1, 80 do
						local packed = row[x] or 0
						local ch = packed & 0xff
						local col_idx = (packed >> 8) & 0xff
						local flags = (packed >> 16) & 0xffff
						local px = gx + (x - 1) * cell_w
						local is_curs = ((x - 1) == curs_x and (y - 1) == curs_y)
						local is_hover = (not modal_open) and (self.hover_cell_x == (x - 1) and self.hover_cell_y == (y - 1))

						if is_curs then
							batch:add(matquad.quad(cell_w, cell_h, UI.cursor_bg), px, py)
						elseif is_hover then
							batch:add(matquad.quad(cell_w, cell_h, UI.row_hover), px, py)
						elseif (flags & palette.MG_PET) ~= 0 then
							batch:add(matquad.quad(cell_w, cell_h, UI.pet_bg), px, py)
						elseif (flags & palette.MG_DETECT) ~= 0 then
							batch:add(matquad.quad(cell_w, cell_h, UI.detect_bg), px, py)
						end

						if ch > 32 and ch < 127 then
							local fg = palette.color_for(col_idx)
							local gblk = get_block(mono_font, glyph_sz, fg, "CV")
							batch:add(gblk(ASCII_GLYPHS[ch], cell_w, cell_h), px, py)
						end

						if is_curs then
							draw_border(batch, px, py, cell_w, cell_h, UI.cursor_frame)
						end
					end
				end
			end
		end

		-- 4. Bottom 2-line NetHack status + 2 Hz tick heartbeat bar + localized hint bar
		local bot_y = h - bot_h
		batch:add(matquad.quad(w, bot_h, UI.status_bg), 0, bot_y)
		batch:add(matquad.quad(w, 1, UI.panel_border), 0, bot_y)

		-- Real-time 2 Hz tick cadence bar
		local bar_y = bot_y + 2
		local bar_h = 3
		batch:add(matquad.quad(w, bar_h, UI.bar_bg), 0, bar_y)
		local tick_frac = clamp((state.idle_acc or 0) / (state.logic_step or 0.5), 0, 1)
		local bar_col = state.paused and UI.paused_fg or (pkind == "poskey" and UI.bar_live or UI.bar_fill)
		local fill_w = math.floor(w * tick_frac)
		if fill_w > 0 then
			batch:add(matquad.quad(fill_w, bar_h, bar_col), 0, bar_y)
		end

		local status = (snap and snap.status) or {}
		local stat_sz = clamp(math.floor(cell_w * 1.25), 13, 16)
		local st1_blk = get_block(mono_font, stat_sz, UI.text, "LV")
		local st2_blk = get_block(mono_font, stat_sz, UI.accent, "LV")
		batch:add(st1_blk(esc(status[1] or ""), grid_w + 40, 22), gx, bot_y + 10)
		batch:add(st2_blk(esc(status[2] or ""), grid_w + 40, 22), gx, bot_y + 32)

		-- Context-sensitive localized shortcut hint bar
		local hint_key = "hud.hint.live"
		if pkind == "exited" or (snap and snap.exited) then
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
		local hint_blk = get_block(ui_font, 13, UI.text_dim, "LV")
		batch:add(hint_blk(esc(lang.t(hint_key)), w - pad_x * 2, 20), pad_x, bot_y + 58)

		-- 5. Modal Overlay (NHW_MENU / NHW_TEXT / #extcmd / Exited)
		if modal_open then
			self:draw_modal(batch, state, mono_font, ui_font)
		end
	end

	function self:draw_modal(batch, state, mono_font, ui_font)
		local w, h = self.w, self.h
		local snap = state.snap
		local prompt = snap.prompt
		local pkind = prompt.kind

		-- Dim backdrop below top bar (keep top bar visible for language switching)
		batch:add(matquad.quad(w, h - 40, UI.modal_dim), 0, 40)

		local mw = clamp(math.floor(w * 0.72), 540, 920)
		local top_limit = 48
		local bot_limit = h - 92
		local avail_h = math.max(260, bot_limit - top_limit)
		local mh = clamp(math.floor(avail_h * 0.88), 260, avail_h)
		local mx = math.floor((w - mw) * 0.5)
		local my = top_limit + math.floor((avail_h - mh) * 0.5)
		self.modal_box = { x = mx, y = my, w = mw, h = mh }

		batch:add(matquad.quad(mw, mh, UI.modal_bg), mx, my)
		draw_border(batch, mx, my, mw, mh, UI.cursor_frame)

		local hdr_h = 40
		local ftr_h = 42
		batch:add(matquad.quad(mw - 2, hdr_h, UI.panel), mx + 1, my + 1)
		batch:add(matquad.quad(mw, 1, UI.panel_border), mx, my + hdr_h)

		-- Modal title
		local title = prompt.modal_prompt
		if not title or title == "" then
			if pkind == "extcmd" then
				title = lang.t("modal.ext_title")
			elseif pkind == "exited" then
				title = lang.t("exit.title")
			else
				title = lang.t("modal.default_title")
			end
		end
		local hdr_blk = get_block(ui_font, 16, UI.accent, "LV")
		batch:add(hdr_blk(esc(title), mw - 180, hdr_h), mx + 16, my)

		if pkind == "exited" then
			local msg = snap.exit_msg or ""
			if msg == "" then msg = lang.t("exit.title") end
			local body_blk = get_block(mono_font, 18, UI.text, "CV")
			batch:add(body_blk(esc(msg), mw - 40, 120), mx + 20, my + 90)
			local hint_blk = get_block(ui_font, 15, UI.text_dim, "CV")
			batch:add(hint_blk(esc(lang.t("exit.hint")), mw - 40, 40), mx + 20, my + 220)
			return
		end

		-- Extra search input row for #extcmd
		local body_y = my + hdr_h + 8
		if pkind == "extcmd" then
			local box_h = 30
			batch:add(matquad.quad(mw - 32, box_h, UI.map_bg), mx + 16, body_y)
			draw_border(batch, mx + 16, body_y, mw - 32, box_h, UI.cursor_frame)
			local caret = (math.floor(state.clock * 2) % 2 == 0) and "_" or " "
			local qblk = get_block(mono_font, 16, UI.text, "LV")
			batch:add(qblk(esc("# " .. (state.ext_query or "") .. caret), mw - 48, box_h), mx + 24, body_y)
			body_y = body_y + box_h + 8
		end

		local body_h = (my + mh - ftr_h - 6) - body_y
		local row_h = 24
		local visible = math.max(1, math.floor(body_h / row_h))
		self.visible_modal_rows = visible

		local total = 0
		if pkind == "menu" then
			total = #(prompt.items or {})
		elseif pkind == "text" then
			total = #(prompt.lines or {})
		elseif pkind == "extcmd" then
			total = #(state.ext_filtered or {})
		end

		local max_scroll = math.max(0, total - visible)
		local scroll = clamp(state.modal_scroll or 0, 0, max_scroll)
		state.modal_scroll = scroll

		-- Scroll position indicator in header
		if total > visible then
			local info = lang.t("modal.scroll_info", {
				top = scroll + 1,
				bottom = math.min(total, scroll + visible),
				total = total,
			})
			local iblk = get_block(mono_font, 13, UI.text_dim, "RV")
			batch:add(iblk(esc(info), 140, hdr_h), mx + mw - 156, my)
		end

		-- Clipped list content
		batch:add(matclip.rect(mw - 24, body_h), mx + 12, body_y)
		local item_blk_cache = {}
		local function row_text_blk(color)
			local fn = item_blk_cache[color]
			if not fn then
				fn = get_block(mono_font, 15, color, "LV")
				item_blk_cache[color] = fn
			end
			return fn
		end

		if pkind == "menu" then
			local items = prompt.items or {}
			local how = prompt.how or palette.PICK_NONE
			local selected = state.menu_selected or {}
			for i = 1, visible do
				local idx = scroll + i
				local item = items[idx]
				if not item then break end
				local ry = body_y + (i - 1) * row_h
				local rect = {
					x = mx + 14, y = ry, w = mw - 28, h = row_h - 2,
					item = item, index = item.index, selectable = item.selectable,
				}
				local is_sel = selected[item.index] == true
				local is_hov = item.selectable and pt_in(self.hover_x, self.hover_y, rect)
				if item.selectable then
					self.modal_rows[#self.modal_rows + 1] = rect
				end
				if is_sel then
					batch:add(matquad.quad(rect.w, rect.h, UI.row_selected), rect.x, rect.y)
				elseif is_hov then
					batch:add(matquad.quad(rect.w, rect.h, UI.row_hover), rect.x, rect.y)
				end

				local prefix = ""
				if how == palette.PICK_ANY and item.selectable then
					prefix = is_sel and "[x] " or "[ ] "
				end
				if item.ch and item.ch ~= "" then
					prefix = prefix .. item.ch .. " - "
				elseif item.selectable then
					prefix = prefix .. "    "
				end
				local col = item.selectable and palette.color_for(item.color) or UI.accent
				if not item.selectable and (item.text or "") == "" then
					col = UI.text_muted
				end
				batch:add(row_text_blk(col)(esc(prefix .. (item.text or "")), rect.w - 12, rect.h), rect.x + 6, rect.y)
			end
		elseif pkind == "text" then
			local lines = prompt.lines or {}
			for i = 1, visible do
				local idx = scroll + i
				local line = lines[idx]
				if not line then break end
				local ry = body_y + (i - 1) * row_h
				local col = (line.attr and line.attr > 0) and UI.accent or UI.text
				batch:add(row_text_blk(col)(esc(line.text or ""), mw - 36, row_h), mx + 18, ry)
			end
		elseif pkind == "extcmd" then
			local filtered = state.ext_filtered or {}
			if #filtered == 0 then
				local eblk = get_block(ui_font, 15, UI.text_dim, "CV")
				batch:add(eblk(esc(lang.t("modal.ext_empty")), mw - 36, 40), mx + 18, body_y + 12)
			else
				for i = 1, visible do
					local idx = scroll + i
					local cmd = filtered[idx]
					if not cmd then break end
					local ry = body_y + (i - 1) * row_h
					local rect = {
						x = mx + 14, y = ry, w = mw - 28, h = row_h - 2,
						ext_index = cmd.index, list_pos = idx,
					}
					self.modal_rows[#self.modal_rows + 1] = rect
					local is_cur = (idx == state.ext_selected)
					local is_hov = pt_in(self.hover_x, self.hover_y, rect)
					if is_cur then
						batch:add(matquad.quad(rect.w, rect.h, UI.row_selected), rect.x, rect.y)
					elseif is_hov then
						batch:add(matquad.quad(rect.w, rect.h, UI.row_hover), rect.x, rect.y)
					end
					local line = string.format("%-18s %s", cmd.name or "", cmd.desc or "")
					local col = is_cur and UI.accent or UI.text
					batch:add(row_text_blk(col)(esc(line), rect.w - 12, rect.h), rect.x + 6, rect.y)
				end
			end
		end
		batch:add(matclip.rect())

		-- Modal footer action bar
		local fy = my + mh - ftr_h
		batch:add(matquad.quad(mw - 2, ftr_h - 1, UI.panel), mx + 1, fy)
		batch:add(matquad.quad(mw, 1, UI.panel_border), mx, fy)

		local fx = mx + mw - 14
		if pkind == "menu" then
			local how = prompt.how or palette.PICK_NONE
			if how == palette.PICK_ANY then
				local cnt = 0
				for _, v in pairs(state.menu_selected or {}) do
					if v then cnt = cnt + 1 end
				end
				local cw = 210
				fx = fx - cw
				local crect = { id = "confirm", x = fx, y = fy + 8, w = cw, h = 26 }
				self.modal_actions[#self.modal_actions + 1] = crect
				draw_button(batch, crect, lang.t("modal.multi_confirm", { count = cnt }), ui_font, 13, UI.live_bg, UI.live_fg)
				fx = fx - 10
			end
			local bw = 120
			fx = fx - bw
			local label = (how == palette.PICK_NONE) and lang.t("modal.close") or lang.t("modal.cancel")
			local brect = { id = "cancel", x = fx, y = fy + 8, w = bw, h = 26 }
			self.modal_actions[#self.modal_actions + 1] = brect
			draw_button(batch, brect, label, ui_font, 13)
		elseif pkind == "text" then
			local bw = 130
			fx = fx - bw
			local brect = { id = "close", x = fx, y = fy + 8, w = bw, h = 26 }
			self.modal_actions[#self.modal_actions + 1] = brect
			draw_button(batch, brect, lang.t("modal.close"), ui_font, 13)
		elseif pkind == "extcmd" then
			local bw = 120
			fx = fx - bw
			local brect = { id = "cancel", x = fx, y = fy + 8, w = bw, h = 26 }
			self.modal_actions[#self.modal_actions + 1] = brect
			draw_button(batch, brect, lang.t("modal.cancel"), ui_font, 13)
		end
	end

	return self
end

return terminal
