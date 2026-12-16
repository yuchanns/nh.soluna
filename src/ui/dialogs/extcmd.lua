-- Searchable '#' extended-command dialog (self-contained filter, scroll, input, and view).
local math_floor <const> = math.floor
local math_max <const> = math.max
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
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in
local draw_border <const> = draw_mod.border

local ExtCmdDialog <const> = {}
ExtCmdDialog.__index = ExtCmdDialog

function ExtCmdDialog:_clamp_scroll()
	local max_scroll <const> = math_max(0, #self.filtered - self.visible_rows)
	if self.scroll < 0 then
		self.scroll = 0
	elseif self.scroll > max_scroll then
		self.scroll = max_scroll
	end
end

function ExtCmdDialog:_refresh_filter()
	local all <const> = self._all
	local q <const> = string_lower(self.query)
	local out <const> = self.filtered
	local n = 0
	if all then
		for i = 1, #all do
			local cmd <const> = all[i]
			local name <const> = string_lower(cmd.name or "")
			local desc <const> = string_lower(cmd.desc or "")
			if q == "" or string_find(name, q, 1, true) or string_find(desc, q, 1, true) then
				n = n + 1
				out[n] = cmd
			end
		end
	end
	for i = n + 1, #out do
		out[i] = nil
	end
	if self.selected > n then
		self.selected = math_max(1, n)
	end
	self.scroll = 0
	self:_clamp_scroll()
end

function ExtCmdDialog:_find_index(session, target_name)
	local all <const> = self._all or session:ext_cmds()
	self._all = all
	if not all then return nil end
	for i = 1, #all do
		local cmd <const> = all[i]
		if cmd.name == target_name then
			return cmd.index
		end
	end
	return nil
end

function ExtCmdDialog:sync(_prompt, session, vis_rows, changed)
	self.visible_rows = math_max(1, vis_rows or 1)
	if changed then
		self._all = session:ext_cmds()
		if session.pending_ext_cmd then
			local target <const> = session.pending_ext_cmd
			session.pending_ext_cmd = nil
			local idx <const> = self:_find_index(session, target)
			if idx then
				session:send_ext_cmd(idx)
				return
			end
		end
		self.query = ""
		self.selected = 1
		self:_refresh_filter()
	else
		self:_clamp_scroll()
	end
end

function ExtCmdDialog:on_resize(vis_rows)
	self.visible_rows = math_max(1, vis_rows or 1)
	self:_clamp_scroll()
end

function ExtCmdDialog:on_scroll(delta)
	self.scroll = self.scroll + delta
	self:_clamp_scroll()
end

function ExtCmdDialog:on_action(id, _prompt, session)
	if id == "page_up" then
		self:on_scroll(-math_max(1, self.visible_rows - 1))
	elseif id == "page_down" then
		self:on_scroll(math_max(1, self.visible_rows - 1))
	elseif id == "cancel" or id == "close" then
		session:send_ext_cmd(-1)
	end
end

function ExtCmdDialog:on_row(row, _prompt, session)
	if row.id then
		session:send_ext_cmd(row.id)
	end
end

function ExtCmdDialog:on_key(keycode, _prompt, session)
	if keycode == input_mod.K_ESCAPE then
		session:send_ext_cmd(-1)
	elseif keycode == input_mod.K_BACKSPACE then
		if #self.query > 0 then
			self.query = string_sub(self.query, 1, -2)
			self:_refresh_filter()
		end
	elseif keycode == input_mod.K_UP then
		if self.selected > 1 then
			self.selected = self.selected - 1
			if self.selected <= self.scroll then
				self.scroll = self.selected - 1
			end
		end
	elseif keycode == input_mod.K_DOWN then
		if self.selected < #self.filtered then
			self.selected = self.selected + 1
			if self.selected > self.scroll + self.visible_rows then
				self.scroll = self.selected - self.visible_rows
			end
		end
	elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
		local sel <const> = self.filtered[self.selected]
		session:send_ext_cmd(sel and sel.index or -1)
	end
	return true, nil
end

function ExtCmdDialog:on_char(codepoint, ch)
	if codepoint >= 33 and codepoint <= 126 and #self.query < 40 then
		self.query = self.query .. ch
		self:_refresh_filter()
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

function ExtCmdDialog:draw(host, batch, ctx, layout, hover_x, hover_y, _prompt, _session, clock, mono_font, ui_font)
	local m <const> = layout:modal("extcmd")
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
	local vis_rows <const> = m.vis_rows
	batch:add(matclip.rect(input_w, m.body_h), input_x, m.body_y)
	if total == 0 then
		local e_blk <const> = ctx:block(ui_font, 13, UI.text_dim, ALIGN_CV)
		batch:add(e_blk(ctx:esc(lang.t("modal.ext_empty")), input_w, 36), input_x, m.body_y + 10)
	else
		local fs <const> = m.compact and 12 or 14
		local name_w <const> = m.compact and 110 or 160
		for i = 1, vis_rows do
			local idx <const> = scroll + i
			local cmd <const> = filtered[idx]
			if not cmd then break end
			local ry <const> = m.body_y + (i - 1) * m.row_h
			local rect <const> = host:push_row(input_x, ry, input_w, m.row_h, cmd.index, true)
			local hovered <const> = pt_in(hover_x, hover_y, rect)
			if idx == self.selected then
				batch:add(matquad.quad(input_w, m.row_h - 1, UI.row_selected), input_x, ry)
			elseif hovered then
				batch:add(matquad.quad(input_w, m.row_h - 1, UI.row_hover), input_x, ry)
			end
			local n_blk <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LV)
			local d_blk <const> = ctx:block(mono_font, fs - 1, UI.text_dim, ALIGN_LV)
			batch:add(n_blk(ctx:esc(cmd.name), name_w, m.row_h), input_x + 8, ry)
			batch:add(d_blk(ctx:esc(cmd.desc or ""), input_w - name_w - 16, m.row_h), input_x + name_w + 10, ry)
		end
	end
	batch:add(matclip.rect())

	local fy <const> = m.y + m.h - m.footer_h
	batch:add(matquad.quad(m.w - 2, 1, UI.panel_border), m.x + 1, fy)
	local btn_h <const> = m.compact and 24 or 28
	local btn_y <const> = fy + math_floor((m.footer_h - btn_h) * 0.5)
	host:draw_scroll_controls(batch, ctx, hover_x, hover_y, m, scroll, vis_rows, total, ui_font, btn_y, btn_h, fy)

	local c_rect <const> = host:push_action("cancel", m.x + m.w - 94, btn_y, 86, btn_h)
	ctx:button(batch, c_rect, lang.t("modal.cancel"), hover_x, hover_y, ui_font, m.compact and 11 or 12)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 10), ExtCmdDialog)
	self._all = nil
	self.query = ""
	self.filtered = {}
	self.selected = 1
	self.scroll = 0
	self.visible_rows = 12
	self._eq_q = nil
	self._eq_b = nil
	self._eq_str = ""
	return self
end

return mod
