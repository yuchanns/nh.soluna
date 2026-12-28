-- Style C searchable '#' extended-command dialog with localized command descriptions
-- (nh.localize.extcmd_desc), geometrically centered close 'x', and imperial-gold scrollbar.
local math_max <const> = math.max
local math_min <const> = math.min
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_sub <const> = string.sub
local table_create <const> = table.create
local utf8_offset <const> = utf8.offset

local soluna_app <const> = require "soluna.app"
local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Row <const> = V.Row

local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in

local MAX_ROWS <const> = 24
local SPEC <const> = {
	max_w = 560,
	max_h = 460,
	row_h = 26,
	compact_row_h = 24,
	extra_top = 36,
	body_pad = "6 14 6 12",
	body_pad_x = 26,
	body_pad_y = 12,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
local NAME_IDS <const> = table_create(MAX_ROWS, 0)
local DESC_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "row_" .. i
	NAME_IDS[i] = "r" .. i .. "_name"
	DESC_IDS[i] = "r" .. i .. "_desc"
end

local EMPTY_LIST <const> = {}
local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, items = EMPTY_LIST, total = 0 }

local function row_height(ctx, ui_font, fs, min_row_h, cmd, dims)
	local dtxt <const> = (dims.descs and dims.descs[cmd.index]) or cmd.desc
	local dh <const> = ctx:measure_height(ui_font, fs - 1, dtxt, dims.desc_w, 96)
	local nh <const> = ctx:measure_height(ui_font, fs, cmd.name, dims.name_w, 64)
	return math_max(min_row_h, math_max(dh, nh) + 4)
end

local ExtCmdDialog <const> = {
	HINT_KEY = "hud.hint.modal_ext",
}
ExtCmdDialog.__index = ExtCmdDialog

function ExtCmdDialog:_ensure_indexed(session)
	local cached <const> = self._all_sig()
	if cached then return cached end
	local raw <const> = session:ext_cmds()
	if not raw then return nil end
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
	self._set_all(indexed)
	return indexed
end

local function apply_ime_rect(rect)
	if not soluna_app.set_ime_rect then
		return
	end
	if not rect then
		pcall(soluna_app.set_ime_rect, nil)
		return
	end
	pcall(soluna_app.set_ime_rect, {
		x = rect.x,
		y = rect.y,
		width = rect.w,
		height = rect.h,
		text_color = 0xfff8faff,
	})
end

function ExtCmdDialog:_sync_ime(rect)
	if not rect or rect.w <= 0 or rect.h <= 0 then
		if self._ime_on then
			self._ime_on = false
			self._ime_x = nil
			apply_ime_rect(nil)
		end
		return
	end
	if not self._ime_on or self._ime_x ~= rect.x or self._ime_y ~= rect.y or self._ime_w ~= rect.w or self._ime_h ~= rect.h then
		self._ime_on = true
		self._ime_x, self._ime_y, self._ime_w, self._ime_h = rect.x, rect.y, rect.w, rect.h
		apply_ime_rect(rect)
	end
end

function ExtCmdDialog:reset()
	self:_sync_ime(nil)
	self._set_all(nil)
end

function ExtCmdDialog:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function ExtCmdDialog:on_key(keycode, _prompt, session, _on_quit, is_repeat)
	local p <const> = self._page()
	local step <const> = math_max(1, p.count - 1)
	if keycode == input_mod.K_BACKSPACE then
		local q <const> = self._query()
		if #q > 0 then
			local cut <const> = utf8_offset(q, -1)
			S.begin_batch()
			self._set_query((cut and cut > 1) and string_sub(q, 1, cut - 1) or "")
			self._set_scroll(0)
			self._set_selected(1)
			S.end_batch()
		end
	elseif keycode == input_mod.K_UP then
		local cur_sel <const> = self._selected()
		if cur_sel > 1 then
			local next_sel <const> = cur_sel - 1
			S.begin_batch()
			self._set_selected(next_sel)
			if next_sel <= p.scroll then self._set_scroll(next_sel - 1) end
			S.end_batch()
		end
	elseif keycode == input_mod.K_DOWN then
		local cur_sel <const> = self._selected()
		if cur_sel < p.total then
			local next_sel <const> = cur_sel + 1
			S.begin_batch()
			self._set_selected(next_sel)
			if next_sel > p.scroll + p.count then self._set_scroll(p.scroll + 1) end
			S.end_batch()
		end
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step)
	elseif not is_repeat then
		if keycode == input_mod.K_ESCAPE then
			session:send_ext_cmd(-1)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local cur_sel <const> = self._selected()
			local sel <const> = cur_sel >= 1 and p.items[cur_sel] or nil
			if sel then session:send_ext_cmd(sel.index) end
		end
	end
	return true, nil
end

function ExtCmdDialog:on_char(codepoint, ch)
	local q <const> = self._query()
	if codepoint >= 33 and codepoint ~= 127 and ch and ch ~= "" and #q < 48 then
		S.begin_batch()
		self._set_query(q .. ch)
		self._set_scroll(0)
		self._set_selected(1)
		S.end_batch()
	end
	return true
end

function ExtCmdDialog:handle_click(x, y, _prompt, session)
	local r <const> = self._rects
	if pt_in(x, y, r.hdr_close) or pt_in(x, y, r.cancel) then
		session:send_ext_cmd(-1)
		return true
	end
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	local p <const> = self._page()
	for i = 1, p.count do
		local rr <const> = r[ROW_IDS[i]]
		if pt_in(x, y, rr) then
			local cmd <const> = p.items[p.scroll + i]
			if cmd then session:send_ext_cmd(cmd.index) end
			return true
		end
	end
	return pt_in(x, y, r.modal)
end

function ExtCmdDialog:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then return end
	local m <const> = self._m
	local copy <const> = self._copy()
	local shared <const> = self._shared
	shared.draw_frame(batch, ctx, m.vw(), m.vh(), r, copy.title, m.title_fs(), ui_font, hover_x, hover_y)

	local r_in <const> = r.input_box
	pui.trough(batch, r_in.x, r_in.y, r_in.w, r_in.h, true, false)
	pui.shadow_text(batch, ctx, ui_font, 13, self._query_text(), r_in.x + 8, r_in.y, r_in.w - 14, r_in.h, pui.GOLD_HI, pui.INK, ALIGN_LV)

	local p <const> = self._page()
	local r_body <const> = r.body
	local loc_descs <const> = self._loc_descs()
	batch:add(matclip.rect(r_body.w - 8, r_body.h), r_body.x, r_body.y)
	if p.total == 0 then
		local re <const> = r.empty_msg
		pui.shadow_text(batch, ctx, ui_font, 12, copy.empty, re.x, re.y, re.w, re.h, pui.DIM, pui.INK, ALIGN_CV)
	else
		local fs <const> = m.fs()
		local cur_sel <const> = self._selected()
		for i = 1, p.count do
			local idx <const> = p.scroll + i
			local cmd <const> = p.items[idx]
			if not cmd then break end
			local rr <const> = r[ROW_IDS[i]]
			local rn <const> = r[NAME_IDS[i]]
			local rd <const> = r[DESC_IDS[i]]
			if idx == cur_sel then
				batch:add(matquad.quad(rr.w, rr.h - 1, 0xff283b6e), rr.x, rr.y)
				draw_mod.border(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.GOLD)
			elseif pt_in(hover_x, hover_y, rr) then
				batch:add(matquad.quad(rr.w, rr.h - 1, 0xff1e2a50), rr.x, rr.y)
			end
			pui.shadow_text(batch, ctx, mono_font, fs, cmd.name, rn.x, rn.y + 2, rn.w, rn.h - 2, pui.GOLD_HI, pui.INK, ALIGN_LT)
			pui.shadow_text(batch, ctx, ui_font, fs - 1, loc_descs[cmd.index] or cmd.desc, rd.x, rd.y + 2, rd.w, rd.h - 2, pui.SUB, pui.INK, ALIGN_LT)
		end
	end
	batch:add(matclip.rect())

	local btn <const> = self._cancel_btn()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, self._scroll_ui.has_scroll(), self._scroll_ui.scroll_info(), ui_font, p, false)
	pui.btn(batch, ctx, ui_font, m.bfs(), r.cancel, btn.label, false, pt_in(hover_x, hover_y, r.cancel))
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, blink_sig, shared, is_active)
	local self <const> = setmetatable(table_create(0, 14), ExtCmdDialog)
	local all_sig <const>, set_all <const> = S.signal(nil)
	local query_sig <const>, set_query <const> = S.signal("")
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local selected_sig <const>, set_selected <const> = S.signal(1)
	self._all_sig = all_sig; self._set_all = set_all
	self._query = query_sig; self._set_query = set_query
	self._set_scroll = set_scroll; self._set_selected = set_selected
	self._shared = shared

	local m <const> = shared.make_frame_metrics(layout, SPEC)

	local was_ext = false
	S.effect(function()
		local ps <const> = prompt.state_sig()
		local is_ext <const> = ps ~= nil and ps.kind == "extcmd"
		if is_ext and not was_ext then
			was_ext = true
			self:_ensure_indexed(session)
			S.begin_batch()
			set_query("")
			set_scroll(0)
			set_selected(1)
			S.end_batch()
		elseif not is_ext then
			was_ext = false
		end
	end)

	local loc_descs <const> = S.memo(function()
		local all <const> = all_sig()
		if not all then return EMPTY_LIST end
		local _ <const> = lang.current()
		local map <const> = table_create(0, #all)
		for i = 1, #all do
			local cmd <const> = all[i]
			map[cmd.index] = L.extcmd_desc(cmd.name, cmd.desc)
		end
		return map
	end)

	local filtered <const> = S.memo(function()
		if not is_active() then return EMPTY_LIST end
		local all <const> = all_sig()
		if not all then return EMPTY_LIST end
		local descs <const> = loc_descs()
		local raw_q <const> = query_sig()
		local q <const> = string_lower(raw_q)
		if q == "" then return all end
		local out <const> = table_create(16, 0)
		local n = 0
		for i = 1, #all do
			local cmd <const> = all[i]
			local ld <const> = descs[cmd.index] or cmd.desc
			if string_find(cmd.name_l, q, 1, true)
				or string_find(cmd.desc_l, q, 1, true)
				or string_find(string_lower(ld), q, 1, true) then
				n = n + 1
				out[n] = cmd
			end
		end
		return out
	end)

	local name_col_w <const> = S.memo(function()
		local mw <const> = m.modal_w()
		return (mw < 380) and 88 or (m.compact() and 110 or 146)
	end)
	local dims <const> = S.memo(function()
		local nw <const> = name_col_w()
		return { name_w = nw, desc_w = math_max(48, m.list_w() - nw - 16), descs = loc_descs() }
	end)

	local page <const> = S.memo(function()
		if not is_active() then return EMPTY_PAGE end
		local items <const> = filtered()
		local total <const> = #items
		if total == 0 then return EMPTY_PAGE end
		local ui_font <const> = ctx.ui_font()
		if ui_font <= 0 then return EMPTY_PAGE end
		local _ <const> = lang.current()
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, m.body_h(), row_hs, items,
			row_height, ctx, ui_font, m.fs(), m.row_h(), dims())
		return {
			scroll = sc,
			count = math_min(MAX_ROWS, cnt_raw),
			max_scroll = max_sc,
			row_hs = row_hs,
			items = items,
			total = total,
		}
	end)

	local selected <const> = S.memo(function()
		local p <const> = page()
		if p.total == 0 then return 0 end
		local vis_lo <const> = p.scroll + 1
		local vis_hi <const> = math_min(p.total, p.scroll + math_max(1, p.count))
		return math_max(vis_lo, math_min(vis_hi, selected_sig()))
	end)

	local copy <const> = S.memo(function()
		return { title = lang.t("modal.ext_title"), empty = lang.t("modal.ext_empty") }
	end)
	local query_text <const> = S.memo(function()
		if not is_active() then return "" end
		return "# " .. query_sig() .. (blink_sig() and "_" or " ")
	end)

	local has_scroll <const> = S.memo(function()
		local p <const> = page()
		return p.total > 0 and (p.scroll > 0 or p.count < p.total)
	end)
	local cancel_btn <const> = shared.make_single_close_btn(m, ctx, "modal.cancel", "modal.cancel_s", has_scroll)
	local cancel_w <const> = S.memo(function() return cancel_btn().w end)
	local scroll_ui <const> = shared.make_scroll_state(m, ctx, page, cancel_w)

	local extra_top <const> = Box {
		id = "input_wrap", width = "100%", height = 36, padding = "8 12 0 12",
		Box { id = "input_box", width = "100%", height = 28 },
	}

	local body_children <const> = table_create(MAX_ROWS + 1, 0)
	body_children[1] = Box {
		id = "empty_msg", width = "100%", height = 36, margin = "10 0 0 0",
		display = S.memo(function() return page().total == 0 and "flex" or "none" end),
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		body_children[i + 1] = Row {
			id = ROW_IDS[i], width = "100%",
			height = S.memo(function()
				local p <const> = page()
				return idx <= p.count and (p.row_hs[idx] or m.row_h()) or 0
			end),
			padding = "2 6 0 6", gap = 6,
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
			Box { id = NAME_IDS[i], width = name_col_w, height = "100%" },
			Box { id = DESC_IDS[i], flex = 1, height = "100%" },
		}
	end

	local footer_right <const> = { Box { id = "cancel", width = cancel_w, height = m.btn_h } }
	local ready <const> = S.memo(function()
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0 and ctx.mono_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, extra_top, SPEC.body_pad)
	local tree <const> = V.mount(view, { ready = ready })

	-- Reactive IME candidate rect sync matching screens/create.lua (never called inside draw())
	S.on_cleanup(function()
		self:_sync_ime(nil)
	end)
	S.effect(function()
		if not is_active() then
			self:_sync_ime(nil)
			return
		end
		if tree.layout_ver() > 0 then
			self:_sync_ime(tree.rects.input_box)
		end
	end)

	self._m = m; self._page = page; self._selected = selected; self._copy = copy
	self._query_text = query_text; self._cancel_btn = cancel_btn; self._scroll_ui = scroll_ui
	self._loc_descs = loc_descs
	self._rects = tree.rects
	return self
end

return mod
