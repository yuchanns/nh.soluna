-- Style C NetHack menu dialog (PICK_NONE / PICK_ONE / PICK_ANY) + Endgame Disclosure support.
-- Hides raw slot letters ('a -') on touch_ui in favor of crisp pixel checkboxes/icons,
-- localizes headers & items via nh.localize, and renders imperial-gold scrollbar & close 'x'.
local math_max <const> = math.max
local math_min <const> = math.min
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_format <const> = string.format
local string_match <const> = string.match
local table_create <const> = table.create
local tonumber <const> = tonumber

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local input_mod <const> = require "nh.input"
local palette <const> = require "nh.palette"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Row <const> = V.Row

local PICK_NONE <const> = palette.PICK_NONE
local PICK_ONE <const> = palette.PICK_ONE
local PICK_ANY <const> = palette.PICK_ANY
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in

local MAX_ROWS <const> = 28
local SPEC <const> = {
	max_w = 680,
	max_h = 540,
	row_h = 28,
	compact_row_h = 26,
	extra_top = 0,
	body_pad = "6 14 6 10",
	body_pad_x = 24,
	body_pad_y = 12,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
local PFX_IDS <const> = table_create(MAX_ROWS, 0)
local TXT_IDS <const> = table_create(MAX_ROWS, 0)
local STP_IDS <const> = table_create(MAX_ROWS, 0)
local DEC_IDS <const> = table_create(MAX_ROWS, 0)
local QTY_IDS <const> = table_create(MAX_ROWS, 0)
local INC_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "row_" .. i
	PFX_IDS[i] = "r" .. i .. "_pfx"
	TXT_IDS[i] = "r" .. i .. "_txt"
	STP_IDS[i] = "r" .. i .. "_stp"
	DEC_IDS[i] = "r" .. i .. "_dec"
	QTY_IDS[i] = "r" .. i .. "_qty"
	INC_IDS[i] = "r" .. i .. "_inc"
end

local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, rows = nil, total = 0 }
local EMPTY_SEL <const> = { map = {}, count = 0 }
local EMPTY_ROWS <const> = {}
local EMPTY_QTY <const> = {}

local function is_bill_menu(ps)
	return ps ~= nil and ps.how == PICK_ANY and ps.is_bill == true
end

local OPT_SUB_QUERY <const> = {
	["Autopickup what?"] = "pickup_types",
	["How to highlight menu headings:"] = "opt_color",
	["Select 'autounlock' actions:"] = "autounlock",
	["Change which disclosure options categories:"] = "disclose",
	["Set object symbols in menus to what?"] = "opt_sub",
	["Select menustyle:"] = "opt_sub",
	["Select number_pad mode:"] = "opt_sub",
	["Actions requiring extra confirmation:"] = "paranoid",
	["Select encumbrance level:"] = "opt_sub",
	["Select rogue level symbol set:"] = "symset",
	["Select symbol set:"] = "symset",
	["Select run/travel display mode:"] = "runmode",
	["Ordering of discoveries"] = "opt_sub",
	["Select loot sorting type:"] = "sortloot",
	["Sort order for vanquished monster counts (also genocided types)"] = "opt_sub",
	["Sort order for genocided monster types (also vanquished counts)"] = "opt_sub",
	["Select version information flags:"] = "opt_sub",
	["Select coordinate display when auto-describing a map position:"] = "opt_sub",
	["Select location filtering when going for next/previous map position:"] = "opt_sub",
	["Which commands autocomplete?"] = "autocomplete",
	["Do what?"] = "opt_sub",
	["Choose status conditions to toggle"] = "cond_toggle",
	["Status hilites:"] = "status_hilite",
	["Select a hilite field:"] = "status_hilite",
	["Choose status conditions"] = "cond_toggle",
	["Pick a color"] = "opt_color",
	["Select color:"] = "opt_color",
	["Select text color:"] = "opt_color",
	["Pick an attribute"] = "opt_attr",
	["Select pet highlight attribute"] = "opt_attr",
	["Select text attribute:"] = "opt_attr",
	["How to show the message"] = "opt_sub",
	["Bind what command?"] = "bind_cmd",
	["List of autopickup exceptions"] = "opt_rule_list",
	["Remove which autopickup exceptions"] = "opt_rule_list",
	["List of menu colors"] = "opt_rule_list",
	["Remove which menu colors"] = "opt_rule_list",
	["List of message types"] = "opt_rule_list",
	["Remove which message types"] = "opt_rule_list",
}

local function classify_menu_ctx(ps)
	if not ps then return nil end
	local q <const> = ps.query or ""
	if q == "Options" or q == "Set what options?" then
		return "options"
	end
	local sub <const> = OPT_SUB_QUERY[q]
	if sub then
		return sub
	end
	if string_find(q, "^Current skills:") or string_find(q, "^Pick a skill to advance:") then
		return "skills"
	end
	if string_find(q, "^Disclosure options for ") then
		return "opt_sub"
	end
	if string_find(q, "^Choose a color ") then
		return "opt_color"
	end
	if string_find(q, "^Choose attribute ") then
		return "opt_attr"
	end
	if string_find(q, "^Bind '.-' to what command%?$") then
		return "bind_cmd"
	end
	if string_find(q, "^Select .- field hilite behavior:$")
		or string_find(q, "^Select field .- value:$")
		or string_find(q, "^Current .- hilites:$") then
		return "status_hilite"
	end
	if string_find(q, "^Choose .- text value to match:$") then
		return "status_hilite_val"
	end
	if q == "" then
		local items <const> = ps.items
		local first <const> = items and items[1]
		if first and not first.selectable then
			local ft <const> = first.text or ""
			if ft == "Extended Commands List" then
				return "extlist"
			elseif ft == "Fighting Skills" then
				return "skills"
			end
		end
	end
	return nil
end

local function is_vanquished_menu(ps)
	if not ps then return false end
	local q <const> = ps.query or ""
	if string_find(q, "Vanquished", 1, true) or string_find(q, "vanquished", 1, true) then
		return true
	end
	local items <const> = ps.items
	if items and #items > 0 then
		local lim <const> = math_min(6, #items)
		for i = 1, lim do
			local t <const> = items[i] and items[i].text or ""
			if string_find(t, "Vanquished creatures", 1, true)
				or string_find(t, "creatures vanquished", 1, true)
				or string_find(t, "creature vanquished", 1, true) then
				return true
			end
		end
		local last <const> = items[#items] and items[#items].text or ""
		if string_find(last, "vanquished", 1, true) then
			return true
		end
	end
	return false
end

local function row_height(ctx, ui_font, fs, min_row_h, row, dims)
	local item <const> = row.item
	local has_pfx <const> = item.selectable
	local has_stp <const> = dims.is_any and has_pfx and (item.max_count or 0) > 1
	local text_w <const> = math_max(48, dims.list_w - (has_pfx and (dims.pfx_w + 14) or 14) - (has_stp and 88 or 0))
	local h <const> = ctx:measure_height(ui_font, fs, row.text, text_w, 120)
	return math_max(min_row_h, h + 6)
end

local MenuDialog <const> = {
	HINT_KEY = "hud.hint.modal_menu",
}
MenuDialog.__index = MenuDialog

function MenuDialog:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function MenuDialog:_first_selected(items)
	if not items then return nil end
	local sel <const> = self._sel().map
	for i = 1, #items do
		local item <const> = items[i]
		if item.selectable and sel[item.index] then
			return item.index
		end
	end
	return nil
end

function MenuDialog:_set_item_count(id, cnt)
	local cur <const> = self._sel()
	local old_map <const> = cur.map
	local next_map <const> = table_create(0, cur.count + 2)
	for k, v in pairs(old_map) do
		next_map[k] = v
	end
	local had <const> = next_map[id] ~= nil
	next_map[id] = cnt
	local next_cnt = cur.count
	if cnt ~= nil and not had then
		next_cnt = next_cnt + 1
	elseif cnt == nil and had then
		next_cnt = math_max(0, next_cnt - 1)
	end
	self._set_sel({ map = next_map, count = next_cnt })
end

function MenuDialog:_toggle_item(id)
	local cur <const> = self._sel().map[id]
	if cur ~= nil then
		self:_set_item_count(id, nil)
	else
		self:_set_item_count(id, -1)
	end
end

function MenuDialog:_step_item(item, mode)
	local max_c <const> = item.max_count or 0
	if max_c <= 1 then return end
	local cur <const> = self._sel().map[item.index]
	if mode == "dec" then
		if cur == nil then
			self:_set_item_count(item.index, math_max(1, max_c - 1))
		elseif cur == -1 or cur >= max_c then
			self:_set_item_count(item.index, math_max(1, max_c - 1))
		elseif cur > 1 then
			self:_set_item_count(item.index, cur - 1)
		else
			self:_set_item_count(item.index, nil)
		end
	elseif mode == "inc" then
		if cur == nil then
			self:_set_item_count(item.index, 1)
		elseif cur == -1 or cur + 1 >= max_c then
			self:_set_item_count(item.index, -1)
		else
			self:_set_item_count(item.index, cur + 1)
		end
	elseif mode == "half" then
		local h <const> = math_max(1, max_c // 2)
		self:_set_item_count(item.index, cur == h and -1 or h)
	end
end

function MenuDialog:_choose(id, selectable, prompt, session)
	if not selectable then return end
	local how <const> = prompt.how
	if how == PICK_ONE then
		session:send_menu({ id })
	elseif how == PICK_ANY then
		self:_toggle_item(id)
	elseif how == PICK_NONE then
		session:send_menu(nil)
	end
end

function MenuDialog:_confirm(prompt, session)
	local how <const> = prompt.how
	if how == PICK_ANY then
		local cur <const> = self._sel()
		local items <const> = prompt.items
		local chosen <const> = table_create(cur.count, 0)
		if items then
			local sel <const> = cur.map
			for i = 1, #items do
				local item <const> = items[i]
				local cnt <const> = sel[item.index]
				if cnt ~= nil then
					local max_c <const> = item.max_count or 0
					if cnt > 0 and max_c > 1 and cnt < max_c then
						chosen[#chosen + 1] = { index = item.index, count = cnt }
					else
						chosen[#chosen + 1] = item.index
					end
				end
			end
		end
		session:send_menu(chosen)
	elseif how == PICK_ONE then
		local sel <const> = self:_first_selected(prompt.items)
		if sel then
			session:send_menu({ sel })
		end
	elseif how == PICK_NONE then
		session:send_menu(nil)
	end
end

function MenuDialog:on_key(keycode, prompt, session, _on_quit, is_repeat)
	local p <const> = self._page()
	local step <const> = math_max(1, p.count - 1)
	if keycode == input_mod.K_UP then
		self:on_scroll(-1)
	elseif keycode == input_mod.K_DOWN then
		self:on_scroll(1)
	elseif keycode == input_mod.K_PAGE_UP then
		self:on_scroll(-step)
	elseif keycode == input_mod.K_PAGE_DOWN then
		self:on_scroll(step)
	elseif keycode == input_mod.K_SPACE then
		if not is_repeat then
			if prompt.how == PICK_ONE and p.scroll < p.max_scroll then
				self:on_scroll(step)
			else
				self:_confirm(prompt, session)
			end
		end
		return true, 32
	elseif not is_repeat then
		if keycode == input_mod.K_ESCAPE then
			session:send_menu(nil)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			self:_confirm(prompt, session)
		end
	end
	return true, nil
end

function MenuDialog:on_char(_codepoint, ch, prompt, session, _on_cycle_tod, is_repeat)
	if is_repeat then return true end
	if prompt.how == PICK_NONE then
		session:send_menu(nil)
		return true
	end
	local items <const> = prompt.items
	if items then
		for i = 1, #items do
			local item <const> = items[i]
			if item.selectable and item.ch == ch then
				self:_choose(item.index, true, prompt, session)
				return true
			end
		end
	end
	return true
end

function MenuDialog:handle_click(x, y, prompt, session)
	local r <const> = self._rects
	if pt_in(x, y, r.hdr_close) then
		session:send_menu(nil)
		return true
	end
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	local fb <const> = self._footer_btns()
	if fb.show_skip and pt_in(x, y, r.skip_btn) then
		-- Endgame skip to tombstone: fast-forward remaining disclosure windows cleanly
		session:skip_endgame_disclosure()
		return true
	end
	if fb.show_confirm and pt_in(x, y, r.confirm) then
		self:_confirm(prompt, session)
		return true
	end
	if pt_in(x, y, r.cancel) then
		session:send_menu(nil)
		return true
	end
	local p <const> = self._page()
	local rows <const> = p.rows
	local is_any <const> = prompt.how == PICK_ANY
	if rows then
		for i = 1, p.count do
			local rr <const> = r[ROW_IDS[i]]
			if pt_in(x, y, rr) then
				local row <const> = rows[p.scroll + i]
				local item <const> = row and row.item or nil
				if item then
					if is_any and item.selectable and (item.max_count or 0) > 1 then
						if pt_in(x, y, r[DEC_IDS[i]]) then
							self:_step_item(item, "dec")
							return true
						elseif pt_in(x, y, r[QTY_IDS[i]]) then
							self:_step_item(item, "half")
							return true
						elseif pt_in(x, y, r[INC_IDS[i]]) then
							self:_step_item(item, "inc")
							return true
						end
					end
					self:_choose(item.index, item.selectable, prompt, session)
				end
				return true
			end
		end
	end
	return pt_in(x, y, r.modal)
end

function MenuDialog:draw(batch, ctx, hover_x, hover_y, _mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then return end
	local m <const> = self._m
	local shared <const> = self._shared
	shared.draw_frame(batch, ctx, m.vw(), m.vh(), r, self._title(), m.title_fs(), ui_font, hover_x, hover_y)

	local p <const> = self._page()
	local rows <const> = p.rows
	local sel_map <const> = self._sel().map
	local qty_lbls <const> = self._qty_labels()
	local r_body <const> = r.body
	local fs <const> = m.fs()
	local touch <const> = m.touch_ui()
	local ps <const> = self._prompt.state_sig()
	local is_any <const> = ps and ps.how == PICK_ANY

	batch:add(matclip.rect(r_body.w - 8, r_body.h), r_body.x, r_body.y)
	if rows and p.count > 0 then
		for i = 1, p.count do
			local row <const> = rows[p.scroll + i]
			local item <const> = row and row.item or nil
			if not item then break end
			local rr <const> = r[ROW_IDS[i]]
			local rp <const> = r[PFX_IDS[i]]
			local rt <const> = r[TXT_IDS[i]]
			local hovered <const> = item.selectable and pt_in(hover_x, hover_y, rr)
			local sel_v <const> = sel_map[item.index]
			local is_sel <const> = sel_v ~= nil
			local max_c <const> = item.max_count or 0
			local is_partial <const> = is_sel and sel_v > 0 and max_c > 1 and sel_v < max_c

			if is_sel then
				batch:add(matquad.quad(rr.w, rr.h - 1, is_partial and 0xff2b365a or 0xff283b6e), rr.x, rr.y)
				draw_mod.border(batch, rr.x, rr.y, rr.w, rr.h - 1, is_partial and pui.AMBER or pui.GOLD)
			elseif hovered then
				batch:add(matquad.quad(rr.w, rr.h - 1, 0xff1e2a50), rr.x, rr.y)
			elseif not item.selectable and row.text ~= "" then
				batch:add(matquad.quad(rr.w, rr.h - 2, 0xb01b2448), rr.x, rr.y)
			end

			if item.selectable and rp.w > 0 then
				if is_any then
					-- Visual pixel checkbox (never raw 'a +' on mobile!)
					local cbx <const> = rp.x + 2
					local cby <const> = rp.y + ((rp.h - 16) // 2)
					batch:add(matquad.quad(16, 16, is_sel and (is_partial and pui.AMBER_BG or pui.JADE_BG) or pui.TROUGH), cbx, cby)
					draw_mod.border(batch, cbx, cby, 16, 16, is_sel and (is_partial and pui.AMBER or pui.JADE) or pui.TRIM)
					if is_sel then
						icons.draw_mask(batch, "check", cbx, cby, 16, 16, is_partial and pui.AMBER or pui.JADE, pui.INK, 1)
					end
				elseif not touch and item.ch and item.ch ~= "" then
					pui.shadow_text(batch, ctx, ui_font, fs - 1, item.ch, rp.x, rp.y, rp.w, rp.h, pui.GOLD, pui.INK, ALIGN_CV)
				else
					icons.draw_mask(batch, "dot", rp.x, rp.y, rp.w, rp.h, hovered and pui.GOLD_HI or pui.SUB, pui.INK, 1)
				end
			end

			local fg <const> = (not item.selectable) and pui.GOLD_HI or (is_sel and pui.GOLD_HI or pui.TXT)
			pui.shadow_text(batch, ctx, ui_font, fs, row.text, rt.x, rt.y + 3, rt.w, rt.h - 3, fg, pui.INK, ALIGN_LT)

			if is_any and item.selectable and max_c > 1 then
				local rd <const> = r[DEC_IDS[i]]
				local rq <const> = r[QTY_IDS[i]]
				local ri <const> = r[INC_IDS[i]]
				if rd and rd.w > 0 then
					pui.btn(batch, ctx, ui_font, 11, rd, "-", false, pt_in(hover_x, hover_y, rd))
				end
				if rq and rq.w > 0 then
					local qcol <const> = is_partial and pui.AMBER or (is_sel and pui.JADE or pui.DIM)
					pui.trough(batch, rq.x, rq.y, rq.w, rq.h, is_sel, false)
					pui.shadow_text(batch, ctx, ui_font, 10, qty_lbls[item.index] or "", rq.x, rq.y, rq.w, rq.h, qcol, pui.INK, ALIGN_CV)
				end
				if ri and ri.w > 0 then
					pui.btn(batch, ctx, ui_font, 11, ri, "+", false, pt_in(hover_x, hover_y, ri))
				end
			end
		end
	end
	batch:add(matclip.rect())

	local fb <const> = self._footer_btns()
	local bfs <const> = m.bfs()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, self._scroll_ui.has_scroll(), self._scroll_ui.scroll_info(), ui_font, p, false)
	if fb.show_skip and r.skip_btn and r.skip_btn.w > 0 then
		pui.btn(batch, ctx, ui_font, bfs, r.skip_btn, fb.skip_lbl, false, pt_in(hover_x, hover_y, r.skip_btn))
	end
	if fb.show_confirm then
		pui.btn(batch, ctx, ui_font, bfs, r.confirm, fb.confirm_lbl, true, pt_in(hover_x, hover_y, r.confirm))
	end
	pui.btn(batch, ctx, ui_font, bfs, r.cancel, fb.close_lbl, fb.close_primary, pt_in(hover_x, hover_y, r.cancel))
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, shared, is_active)
	local self <const> = setmetatable(table_create(0, 12), MenuDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_sig <const>, set_sel <const> = S.signal(EMPTY_SEL)
	self._prompt = prompt
	self._set_scroll = set_scroll
	self._sel = sel_sig
	self._set_sel = set_sel
	self._shared = shared

	local gold_sig <const> = S.memo(function()
		local s <const> = session.snap_sig()
		local h <const> = s and s.world and s.world.hero
		return h and h.gold or 0
	end)
	local endgame_sig <const> = S.memo(function()
		local s <const> = session.snap_sig()
		return s ~= nil and s.in_endgame == true
	end)

	local title <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		local q <const> = ps and ps.query or ""
		local _ <const> = lang.current()
		local base <const> = q ~= "" and L.prompt(q, layout.touch_ui()) or lang.t("modal.default_title")
		if is_bill_menu(ps) then
			local credit <const> = ps.shop_credit or 0
			if credit > 0 then
				return lang.t("modal.pay_title_credit", { title = base, gold = gold_sig(), credit = credit })
			end
			return lang.t("modal.pay_title_gold", { title = base, gold = gold_sig() })
		end
		return base
	end)

	local m <const> = shared.make_frame_metrics(layout, SPEC, ctx, title)

	local last_items, last_win, last_how, last_query = nil, -1, -1, nil
	S.effect(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "menu" then
			last_items, last_win, last_how, last_query = nil, -1, -1, nil
			return
		end
		if ps.items == last_items and ps.win == last_win and ps.how == last_how and ps.query == last_query then
			return
		end
		last_items, last_win, last_how, last_query = ps.items, ps.win, ps.how, ps.query
		local items <const> = ps.items
		local sel_map <const> = {}
		local cnt = 0
		if items then
			for i = 1, #items do
				if items[i].selected then
					sel_map[items[i].index] = -1
					cnt = cnt + 1
				end
			end
		end
		S.begin_batch()
		set_scroll(0)
		set_sel({ map = sel_map, count = cnt })
		S.end_batch()
	end)

	local pfx_col_w <const> = S.memo(function() return 24 end)
	local dims <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		return { list_w = m.list_w(), pfx_w = pfx_col_w(), is_any = ps ~= nil and ps.how == PICK_ANY }
	end)

	-- Memoized localized row texts (zero per-frame L.menu_row / dictionary scans in draw())
	local loc_rows <const> = S.memo(function()
		if not is_active() then return EMPTY_ROWS end
		local ps <const> = prompt.state_sig()
		local items <const> = ps and ps.items or nil
		local n <const> = items and #items or 0
		if n == 0 then return EMPTY_ROWS end
		local _ <const> = lang.current()
		local touch <const> = m.touch_ui()
		-- Handle PICK_NONE document/tip windows emitted via nh.text() (e.g. show_getpos_tip)
		if ps.how == PICK_NONE then
			local doc_lines <const> = L.menu_doc_lines(items, touch)
			if doc_lines then
				local dn <const> = #doc_lines
				local out <const> = table_create(dn, 0)
				for i = 1, dn do
					local txt <const> = doc_lines[i].text or ""
					out[i] = { item = { index = i, selectable = false, text = txt }, text = txt }
				end
				return out
			end
		end
		local vanq <const> = is_vanquished_menu(ps)
		local bill <const> = is_bill_menu(ps)
		local menu_ctx <const> = classify_menu_ctx(ps)
		local role_code <const> = session:role_code()
		local hero_name <const> = session:hero_display_name()
		local out <const> = table_create(n, 0)
		for i = 1, n do
			local it <const> = items[i]
			if bill and it.selectable and (it.bill_price or 0) > 0 then
				out[i] = { item = it, text = L.bill_row(it.text or "", it.bill_price) }
			else
				out[i] = { item = it, text = L.menu_row(it.text or "", not it.selectable, vanq, touch, false, role_code, hero_name, menu_ctx) }
			end
		end
		return out
	end)

	-- Memoized stepper quantity strings (zero per-frame string.format in draw(); keeps sel.map immutable)
	local qty_labels <const> = S.memo(function()
		if not is_active() then return EMPTY_QTY end
		local ps <const> = prompt.state_sig()
		if not ps or ps.how ~= PICK_ANY then return EMPTY_QTY end
		local items <const> = ps.items
		if not items or #items == 0 then return EMPTY_QTY end
		local sel_map <const> = sel_sig().map
		local out <const> = table_create(0, 8)
		for i = 1, #items do
			local it <const> = items[i]
			local max_c <const> = it.max_count or 0
			if it.selectable and max_c > 1 then
				local sel_v <const> = sel_map[it.index]
				local shown_c <const> = (sel_v == nil) and 0 or ((sel_v == -1 or sel_v >= max_c) and max_c or sel_v)
				out[it.index] = string_format("%d/%d", shown_c, max_c)
			end
		end
		return out
	end)

	local page <const> = S.memo(function()
		if not is_active() then return EMPTY_PAGE end
		local rows <const> = loc_rows()
		local total <const> = #rows
		if total == 0 then return EMPTY_PAGE end
		local ui_font <const> = ctx.ui_font()
		if ui_font <= 0 then return EMPTY_PAGE end
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, m.body_h(), row_hs, rows,
			row_height, ctx, ui_font, m.fs(), m.row_h(), dims())
		return {
			scroll = sc,
			count = math_min(MAX_ROWS, cnt_raw),
			max_scroll = max_sc,
			row_hs = row_hs,
			rows = rows,
			total = total,
		}
	end)

	local footer_btns <const> = S.memo(function()
		local _ <const> = lang.current()
		local ps <const> = prompt.state_sig()
		local endgame <const> = endgame_sig()
		local how <const> = ps and ps.how or PICK_NONE
		local bfs <const> = m.bfs()
		local is_none <const> = how == PICK_NONE
		local show_confirm <const> = how == PICK_ANY
		local show_skip <const> = endgame and is_none

		local close_lbl <const> = endgame and is_none and lang.t("end.next") or lang.t(is_none and "modal.close" or "modal.cancel")
		local close_w <const> = math_max(64, ctx:ui_text_width(close_lbl, bfs) + 18)
		local confirm_lbl, confirm_w = nil, 0
		if show_confirm then
			local sel <const> = sel_sig()
			if is_bill_menu(ps) then
				local total = 0
				local items <const> = ps and ps.items
				if items and sel.count > 0 then
					local sm <const> = sel.map
					for i = 1, #items do
						local it <const> = items[i]
						if it.selectable and sm[it.index] ~= nil then
							local c <const> = it.bill_price
							if c and c > 0 then total = total + c end
						end
					end
				end
				local gold <const> = gold_sig()
				local credit <const> = ps.shop_credit or 0
				local avail <const> = gold + credit
				if total > avail then
					confirm_lbl = lang.t("modal.pay_short", { total = total, count = sel.count })
				elseif credit > 0 and total > 0 then
					local cash_due <const> = math_max(0, total - credit)
					if cash_due == 0 then
						confirm_lbl = lang.t("modal.pay_credit", { total = total, count = sel.count })
					else
						confirm_lbl = lang.t("modal.pay_mixed", { total = total, cash = cash_due, count = sel.count })
					end
				else
					confirm_lbl = lang.t("modal.pay_confirm", { total = total, count = sel.count })
				end
			else
				confirm_lbl = lang.t("modal.multi_confirm", { count = sel.count })
			end
			confirm_w = math_max(76, ctx:ui_text_width(confirm_lbl, bfs) + 18)
		end
		local skip_lbl, skip_w = nil, 0
		if show_skip then
			skip_lbl = lang.t("end.skip_tomb")
			skip_w = math_max(84, ctx:ui_text_width(skip_lbl, bfs) + 16)
		end
		return {
			show_confirm = show_confirm,
			confirm_lbl = confirm_lbl,
			confirm_w = confirm_w,
			show_skip = show_skip,
			skip_lbl = skip_lbl,
			skip_w = skip_w,
			close_lbl = close_lbl,
			close_w = close_w,
			close_primary = endgame and is_none,
			total_w = close_w + (show_confirm and (confirm_w + 6) or 0) + (show_skip and (skip_w + 6) or 0),
		}
	end)

	local right_w <const> = S.memo(function() return footer_btns().total_w end)
	local scroll_ui <const> = shared.make_scroll_state(m, ctx, page, right_w)

	local body_children <const> = table_create(MAX_ROWS, 0)
	for i = 1, MAX_ROWS do
		local idx <const> = i
		body_children[i] = Row {
			id = ROW_IDS[i],
			width = "100%",
			height = S.memo(function()
				local p <const> = page()
				return idx <= p.count and (p.row_hs[idx] or m.row_h()) or 0
			end),
			padding = "2 6 0 6",
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
			Box {
				id = PFX_IDS[i],
				width = pfx_col_w,
				height = "100%",
				display = S.memo(function()
					local p <const> = page()
					if idx > p.count or not p.rows then return "none" end
					local row <const> = p.rows[p.scroll + idx]
					return (row and row.item and row.item.selectable) and "flex" or "none"
				end),
			},
			Box { id = TXT_IDS[i], flex = 1, height = "100%" },
			Row {
				id = STP_IDS[i],
				width = 86,
				height = "100%",
				gap = 2,
				alignItems = "center",
				justify = "flex-end",
				display = S.memo(function()
					local ps <const> = prompt.state_sig()
					if not ps or ps.how ~= PICK_ANY then return "none" end
					local p <const> = page()
					if idx > p.count or not p.rows then return "none" end
					local row <const> = p.rows[p.scroll + idx]
					local item <const> = row and row.item or nil
					return (item and item.selectable and (item.max_count or 0) > 1) and "flex" or "none"
				end),
				Box { id = DEC_IDS[i], width = 20, height = 20 },
				Box { id = QTY_IDS[i], width = 42, height = 20 },
				Box { id = INC_IDS[i], width = 20, height = 20 },
			},
		}
	end

	local footer_right <const> = {
		Box {
			id = "skip_btn",
			width = S.memo(function() return footer_btns().skip_w end),
			height = m.btn_h,
			display = S.memo(function() return footer_btns().show_skip and "flex" or "none" end),
		},
		Box {
			id = "cancel",
			width = S.memo(function() return footer_btns().close_w end),
			height = m.btn_h,
		},
		Box {
			id = "confirm",
			width = S.memo(function() return footer_btns().confirm_w end),
			height = m.btn_h,
			display = S.memo(function() return footer_btns().show_confirm and "flex" or "none" end),
		},
	}

	local ready <const> = S.memo(function()
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, nil, SPEC.body_pad)
	local tree <const> = V.mount(view, { ready = ready })

	self._m = m
	self._page = page
	self._qty_labels = qty_labels
	self._title = title
	self._footer_btns = footer_btns
	self._scroll_ui = scroll_ui
	self._rects = tree.rects
	return self
end

return mod
