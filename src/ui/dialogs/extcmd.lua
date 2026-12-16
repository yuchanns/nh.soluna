-- Searchable '#' extended-command dialog.
-- Caches lowercased command names/descriptions once on load, measures wrapped description
-- heights cleanly on narrow viewports, and keeps selection strictly within the visible page
-- across scroll, wheel, resize, and filter so Enter never executes an off-screen command.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in
local draw_border <const> = draw_mod.border

local SPEC <const> = {
	max_w = 560,
	max_h = 460,
	row_h = 26,
	compact_row_h = 22,
	extra_top = 36,
	hint_key = "hud.hint.modal_ext",
}

local ExtCmdDialog <const> = {}
ExtCmdDialog.__index = ExtCmdDialog
ExtCmdDialog.SPEC = SPEC

function ExtCmdDialog:_ensure_indexed(session)
	if self._all then
		return self._all
	end
	local raw <const> = session:ext_cmds()
	if not raw then
		return nil
	end
	local n <const> = #raw
	local indexed <const> = table_create(n, 0)
	for i = 1, n do
		local c <const> = raw[i]
		local name <const> = c.name or ""
		local desc <const> = c.desc or ""
		indexed[i] = {
			index = c.index,
			name = name,
			desc = desc,
			name_l = string_lower(name),
			desc_l = string_lower(desc),
		}
	end
	self._all = indexed
	return indexed
end

function ExtCmdDialog:_name_col_w(m)
	return (m.w < 380) and 88 or (m.compact and 110 or 160)
end

function ExtCmdDialog:_row_height(ctx, mono_font, fs, m, cmd)
	local input_w <const> = m.w - 24
	local name_w <const> = self:_name_col_w(m)
	local desc_w <const> = math_max(48, input_w - name_w - 16)
	local dh <const> = ctx:measure_height(mono_font, fs - 1, cmd.desc, desc_w, 96)
	local nh <const> = ctx:measure_height(mono_font, fs, cmd.name, name_w, 64)
	return math_max(m.row_h, math_max(dh, nh) + 4)
end

function ExtCmdDialog:_measure_page(m, ctx)
	local filtered <const> = self.filtered
	local total <const> = #filtered
	if total == 0 then
		self._page_count = 0
		self._max_scroll = 0
		self.scroll = 0
		self.selected = 0
		return 0, 0
	end
	local mono_font <const> = lang.mono_font_id()
	local fs <const> = m.compact and 12 or 14
	local body_h <const> = m.body_h

	local tail_h = 0
	local tail_start = total
	for i = total, 1, -1 do
		local rh <const> = self:_row_height(ctx, mono_font, fs, m, filtered[i])
		if tail_h > 0 and tail_h + rh > body_h then
			break
		end
		tail_h = tail_h + rh
		tail_start = i
	end
	local max_scroll <const> = math_max(0, tail_start - 1)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end

	local row_hs <const> = self._row_hs
	local used = 0
	local count = 0
	for i = self.scroll + 1, total do
		local rh <const> = self:_row_height(ctx, mono_font, fs, m, filtered[i])
		if count > 0 and used + rh > body_h then
			break
		end
		count = count + 1
		row_hs[count] = rh
		used = used + rh
	end
	self._page_count = count
	self._max_scroll = max_scroll

	-- Keep selection strictly inside visible page [scroll + 1, scroll + count] so Enter never submits off-screen.
	local vis_lo <const> = self.scroll + 1
	local vis_hi <const> = math_min(total, self.scroll + math_max(1, count))
	if self.selected < vis_lo then
		self.selected = vis_lo
	elseif self.selected > vis_hi then
		self.selected = vis_hi
	end
	return count, max_scroll
end

function ExtCmdDialog:_refresh_filter(m, ctx)
	local all <const> = self._all
	local q <const> = string_lower(self.query)
	local out <const> = self.filtered
	local n = 0
	if all then
		if q == "" then
			n = #all
			for i = 1, n do
				out[i] = all[i]
			end
		else
			for i = 1, #all do
				local cmd <const> = all[i]
				if string_find(cmd.name_l, q, 1, true) or string_find(cmd.desc_l, q, 1, true) then
					n = n + 1
					out[n] = cmd
				end
			end
		end
	end
	for i = n + 1, #out do
		out[i] = nil
	end
	self.scroll = 0
	self.selected = n > 0 and 1 or 0
	self:_measure_page(m, ctx)
end

function ExtCmdDialog:sync(_prompt, session, m, ctx, changed)
	self:_ensure_indexed(session)
	if changed then
		self.query = ""
		self:_refresh_filter(m, ctx)
	else
		self:_measure_page(m, ctx)
	end
end

function ExtCmdDialog:on_resize(m, ctx)
	self:_measure_page(m, ctx)
end

function ExtCmdDialog:on_scroll(delta, m, ctx)
	self.scroll = self.scroll + delta
	self:_measure_page(m, ctx)
end

function ExtCmdDialog:on_action(id, m, ctx, _prompt, session)
	local step <const> = math_max(1, self._page_count - 1)
	if id == "page_up" then
		self:on_scroll(-step, m, ctx)
	elseif id == "page_down" then
		self:on_scroll(step, m, ctx)
	elseif id == "cancel" or id == "close" then
		session:send_ext_cmd(-1)
	end
end

function ExtCmdDialog:on_row(row, _prompt, session)
	if row.id then
		session:send_ext_cmd(row.id)
	end
end

function ExtCmdDialog:on_key(keycode, m, ctx, _prompt, session)
	local total <const> = #self.filtered
	local step <const> = math_max(1, self._page_count - 1)
	if keycode == input_mod.K_ESCAPE then
		session:send_ext_cmd(-1)
	elseif keycode == input_mod.K_BACKSPACE then
		if #self.query > 0 then
			self.query = string_sub(self.query, 1, -2)
			self:_refresh_filter(m, ctx)
		end
	elseif keycode == input_mod.K_UP then
		if self.selected > 1 then
			self.selected = self.selected - 1
			if self.selected <= self.scroll then
				self.scroll = self.selected - 1
			end
			self:_measure_page(m, ctx)
		end
	elseif keycode == input_mod.K_DOWN then
		if self.selected < total then
			self.selected = self.selected + 1
			if self.selected > self.scroll + self._page_count then
				self.scroll = self.scroll + 1
			end
			self:_measure_page(m, ctx)
		end
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step, m, ctx)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step, m, ctx)
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		local sel <const> = self.selected >= 1 and self.filtered[self.selected] or nil
		if sel then
			session:send_ext_cmd(sel.index)
		end
	end
	return true, nil
end

function ExtCmdDialog:on_char(codepoint, ch, m, ctx)
	if codepoint >= 33 and codepoint <= 126 and #self.query < 40 then
		self.query = self.query .. ch
		self:_refresh_filter(m, ctx)
	end
	return true
end

function ExtCmdDialog:_query_text(ctx, query, blink)
	if self._eq_q ~= query or self._eq_b ~= blink then
		self._eq_q = query
		self._eq_b = blink
		self._eq_str = "# " .. ctx:esc(query) .. (blink and "_" or " ")
	end
	return self._eq_str
end

function ExtCmdDialog:draw(host, batch, ctx, layout, m, hover_x, hover_y, _prompt, _session, clock, mono_font, ui_font)
	local filtered <const> = self.filtered
	local total <const> = #filtered
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("modal.ext_title"), ui_font)

	local input_y <const> = m.y + m.header_h + 8
	local input_h <const> = 28
	local input_x <const> = m.x + 12
	local input_w <const> = m.w - 24
	batch:add(matquad.quad(input_w, input_h, UI.map_bg), input_x, input_y)
	draw_border(batch, input_x, input_y, input_w, input_h, UI.cursor_frame)
	local blink <const> = (math_floor(clock * 2) % 2 == 0)
	local in_blk <const> = ctx:block(mono_font, 14, UI.accent, ALIGN_LV)
	batch:add(in_blk(self:_query_text(ctx, self.query, blink), input_w - 14, input_h), input_x + 8, input_y)

	local scroll <const> = self.scroll
	local vis_count <const> = self._page_count
	local row_hs <const> = self._row_hs
	batch:add(matclip.rect(input_w, m.body_h), input_x, m.body_y)
	if total == 0 then
		local e_blk <const> = ctx:block(ui_font, 13, UI.text_dim, ALIGN_CV)
		batch:add(e_blk(ctx:esc(lang.t("modal.ext_empty")), input_w, 36), input_x, m.body_y + 10)
	else
		local fs <const> = m.compact and 12 or 14
		local name_w <const> = self:_name_col_w(m)
		local desc_w <const> = math_max(48, input_w - name_w - 16)
		local n_blk <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LT)
		local d_blk <const> = ctx:block(mono_font, fs - 1, UI.text_dim, ALIGN_LT)
		local ry = m.body_y
		for i = 1, vis_count do
			local idx <const> = scroll + i
			local cmd <const> = filtered[idx]
			if not cmd then break end
			local rh <const> = row_hs[i] or m.row_h
			local rect <const> = host:push_row(input_x, ry, input_w, rh, cmd.index, true)
			local hovered <const> = pt_in(hover_x, hover_y, rect)
			if idx == self.selected then
				batch:add(matquad.quad(input_w, rh - 1, UI.row_selected), input_x, ry)
			elseif hovered then
				batch:add(matquad.quad(input_w, rh - 1, UI.row_hover), input_x, ry)
			end
			batch:add(n_blk(ctx:esc(cmd.name), name_w, rh), input_x + 6, ry + 2)
			batch:add(d_blk(ctx:esc(cmd.desc), desc_w, rh), input_x + name_w + 10, ry + 2)
			ry = ry + rh
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	local bfs <const> = m.compact and 11 or 12

	local cancel_full <const> = lang.t("modal.cancel")
	local cancel_short <const> = lang.t("modal.cancel_s")
	local full_w <const> = host:button_width(ctx, ui_font, bfs, cancel_full, 72)
	local use_short <const> = (full_w > m.w - (m.compact and 130 or 190))
	local cancel_lbl <const> = use_short and cancel_short or cancel_full
	local cancel_w <const> = host:button_width(ctx, ui_font, bfs, cancel_lbl, 56)
	local right_limit_x <const> = m.x + m.w - cancel_w - 8
	local c_rect <const> = host:push_action("cancel", right_limit_x, btn_y, cancel_w, btn_h)
	ctx:button(batch, c_rect, cancel_lbl, hover_x, hover_y, ui_font, bfs)

	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_count, total, ui_font, btn_y, btn_h, fy, right_limit_x)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 12), ExtCmdDialog)
	self._all = nil
	self.query = ""
	self.filtered = {}
	self.selected = 0
	self.scroll = 0
	self._page_count = 0
	self._max_scroll = 0
	self._row_hs = table_create(32, 0)
	self._eq_q = nil
	self._eq_b = nil
	self._eq_str = ""
	return self
end

return mod
