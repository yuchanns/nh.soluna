-- NetHack menu dialog (PICK_NONE / PICK_ONE / PICK_ANY).
-- Declarative reactive Yoga tree (ui.view + ui.signal) driven directly by prompt.state_sig.
local math_max <const> = math.max
local math_min <const> = math.min
local pairs <const> = pairs
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local palette <const> = require "nh.palette"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Row <const> = V.Row

local PICK_NONE <const> = palette.PICK_NONE
local PICK_ONE <const> = palette.PICK_ONE
local PICK_ANY <const> = palette.PICK_ANY
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local pt_in <const> = draw_mod.pt_in

local COL_ROW_SEL <const> = 0xf028386e
local COL_ROW_HOV <const> = 0xd81f2c58
local COL_ROW_ALT <const> = 0x38162042

local MAX_ROWS <const> = 28
local SPEC <const> = {
	max_w = 720,
	max_h = 560,
	row_h = 26,
	compact_row_h = 22,
	extra_top = 0,
	body_pad = "8 14 8 14",
	body_pad_x = 28,
	body_pad_y = 16,
}

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
local PFX_IDS <const> = table_create(MAX_ROWS, 0)
local TXT_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "row_" .. i
	PFX_IDS[i] = "r" .. i .. "_pfx"
	TXT_IDS[i] = "r" .. i .. "_txt"
end

local EMPTY_PAGE <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, items = nil, total = 0 }
local EMPTY_SEL <const> = { map = {}, count = 0 }

local function item_height(ctx, mono_font, fs, min_row_h, item, dims)
	local has_pfx <const> = dims.pfx_w > 0 and item.selectable and (dims.checkbox or (item.ch and item.ch ~= ""))
	local text_w <const> = dims.list_w - (has_pfx and (dims.pfx_w + 14) or 14)
	local h <const> = ctx:measure_height(mono_font, fs, item.text or "", text_w, 120)
	return math_max(min_row_h, h + 4)
end

local MenuDialog <const> = {}
MenuDialog.__index = MenuDialog

function MenuDialog:_prefix(ch, selected)
	local tbl <const> = selected and self._pfx_sel or self._pfx_def
	local s = tbl[ch]
	if not s then
		s = selected and (ch .. " + ") or (ch .. " - ")
		tbl[ch] = s
	end
	return s
end

function MenuDialog:on_scroll(delta)
	local p <const> = self._page()
	local nxt <const> = math_max(0, math_min(p.max_scroll, p.scroll + delta))
	if nxt == p.scroll then
		return false
	end
	self._set_scroll(nxt)
	return true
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

function MenuDialog:_toggle_item(id)
	local cur <const> = self._sel()
	local old_map <const> = cur.map
	local next_map <const> = table_create(0, cur.count + 2)
	for k, v in pairs(old_map) do
		next_map[k] = v
	end
	local next_cnt
	if next_map[id] then
		next_map[id] = nil
		next_cnt = math_max(0, cur.count - 1)
	else
		next_map[id] = true
		next_cnt = cur.count + 1
	end
	self._set_sel({ map = next_map, count = next_cnt })
end

function MenuDialog:_choose(id, selectable, prompt, session)
	if not selectable then
		return
	end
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
				if sel[item.index] then
					chosen[#chosen + 1] = item.index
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
			if prompt.how == PICK_ONE then
				if p.scroll < p.max_scroll then
					self:on_scroll(step)
				else
					self:_confirm(prompt, session)
				end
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
	if is_repeat then
		return true
	end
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
	local sc_hit <const> = self._shared.hit_scroll(x, y, r, self._scroll_ui.has_scroll())
	if sc_hit then
		local step <const> = math_max(1, self._page().count - 1)
		self:on_scroll(sc_hit == "page_up" and -step or step)
		return true
	end
	local fb <const> = self._footer_btns()
	if fb.show_confirm and pt_in(x, y, r.confirm) then
		self:_confirm(prompt, session)
		return true
	end
	if pt_in(x, y, r.cancel) then
		session:send_menu(nil)
		return true
	end
	local p <const> = self._page()
	local items <const> = p.items
	if items then
		for i = 1, p.count do
			local rr <const> = r[ROW_IDS[i]]
			if pt_in(x, y, rr) then
				local item <const> = items[p.scroll + i]
				if item then
					self:_choose(item.index, item.selectable, prompt, session)
				end
				return true
			end
		end
	end
	return false
end

function MenuDialog:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local r <const> = self._rects
	if not r.modal or r.modal.w <= 0 then
		return
	end
	local m <const> = self._m
	local shared <const> = self._shared
	shared.draw_frame(batch, ctx, m.vw(), m.vh(), r, self._title(), m.title_fs(), ui_font)

	local p <const> = self._page()
	local items <const> = p.items
	local sel_map <const> = self._sel().map
	local r_body <const> = r.body
	local fs <const> = m.fs()
	local d <const> = self._dims()
	local has_sc <const> = self._scroll_ui.has_scroll()

	shared.draw_body_trough(batch, r_body, pui.TRIM, nil, has_sc and p or nil)

	batch:add(matclip.rect(math_max(0, r_body.w - 20), math_max(0, r_body.h - 8)), r_body.x + 10, r_body.y + 4)
	if items and p.count > 0 then
		for i = 1, p.count do
			local item <const> = items[p.scroll + i]
			if not item then break end
			local rr <const> = r[ROW_IDS[i]]
			local rp <const> = r[PFX_IDS[i]]
			local rt <const> = r[TXT_IDS[i]]
			local hovered <const> = item.selectable and pt_in(hover_x, hover_y, rr)
			local is_sel <const> = sel_map[item.index] == true

			if is_sel then
				pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, COL_ROW_SEL)
				pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.GOLD_HI)
			elseif hovered then
				pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, COL_ROW_HOV)
				pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.GOLD)
			elseif item.selectable and (i % 2) == 0 then
				pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h - 1, COL_ROW_ALT)
			elseif not item.selectable and item.text and item.text ~= "" then
				pui.fill_rect(batch, rr.x + 2, rr.y + rr.h - 2, rr.w - 4, 1, pui.GOLD_DK)
			end

			local fg = pui.TXT
			if not item.selectable then
				fg = pui.GOLD_HI
			elseif is_sel then
				fg = pui.GOLD_HI
			end

			if item.selectable and rp.w > 0 then
				if d.checkbox then
					local cx <const> = rp.x + 2
					local cy <const> = rp.y + ((rp.h - 12) // 2)
					pui.fill_rect(batch, cx, cy, 12, 12, is_sel and pui.CRIMSON_BG or pui.TROUGH)
					pui.outline_rect(batch, cx, cy, 12, 12, is_sel and pui.GOLD_HI or pui.TRIM)
					if is_sel then
						pui.fill_rect(batch, cx + 3, cy + 3, 6, 6, pui.GOLD_HI)
					end
				elseif d.pfx_w > 0 and item.ch and item.ch ~= "" then
					pui.shadow_text(batch, ctx, mono_font, fs, self:_prefix(item.ch, is_sel), rp.x, rp.y, rp.w + 2, rp.h, is_sel and pui.GOLD_HI or pui.GOLD, pui.INK, ALIGN_LT)
				end
			end
			pui.shadow_text(batch, ctx, mono_font, fs, item.text or "", rt.x, rt.y, rt.w, rt.h, fg, pui.INK, ALIGN_LT)
		end
	end
	batch:add(matclip.rect())

	local fb <const> = self._footer_btns()
	local bfs <const> = m.bfs()
	shared.draw_footer_chrome(batch, ctx, r, hover_x, hover_y, has_sc, self._scroll_ui.scroll_info(), mono_font, ui_font, p.scroll > 0, p.scroll < p.max_scroll)
	if fb.show_confirm then
		pui.btn(batch, ctx, r.confirm, fb.confirm_lbl, hover_x, hover_y, ui_font, bfs, "primary", true, nil)
		pui.btn(batch, ctx, r.cancel, fb.close_lbl, hover_x, hover_y, ui_font, bfs, "subtle", true, nil)
	else
		pui.btn(batch, ctx, r.cancel, fb.close_lbl, hover_x, hover_y, ui_font, bfs, fb.is_none and "primary" or "subtle", true, nil)
	end
end

local mod <const> = {}

function mod.new(layout, ctx, prompt, shared, is_active)
	local self <const> = setmetatable(table_create(0, 12), MenuDialog)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_sig <const>, set_sel <const> = S.signal(EMPTY_SEL)
	self._set_scroll = set_scroll
	self._sel = sel_sig
	self._set_sel = set_sel
	self._shared = shared
	self._pfx_sel = table_create(0, 64)
	self._pfx_def = table_create(0, 64)

	local m <const> = shared.make_frame_metrics(layout, SPEC)

	-- Reset scroll and seed pre-selected items whenever a new menu prompt arrives.
	local last_items = nil
	local last_win = -1
	local last_how = -1
	local last_query = nil
	S.effect(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "menu" then
			last_items = nil
			last_win = -1
			last_how = -1
			last_query = nil
			return
		end
		if ps.items == last_items and ps.win == last_win and ps.how == last_how and ps.query == last_query then
			return
		end
		last_items = ps.items
		last_win = ps.win
		last_how = ps.how
		last_query = ps.query
		local items <const> = ps.items
		local sel_map <const> = {}
		local cnt = 0
		if items then
			for i = 1, #items do
				local item <const> = items[i]
				if item.selected then
					sel_map[item.index] = true
					cnt = cnt + 1
				end
			end
		end
		S.begin_batch()
		set_scroll(0)
		set_sel({ map = sel_map, count = cnt })
		S.end_batch()
	end)

	local pfx_mode <const> = S.memo(function()
		local touch <const> = m.touch_ui()
		local ps <const> = prompt.state_sig()
		local how <const> = ps and ps.how or PICK_NONE
		if touch then
			if how == PICK_ANY then
				return { w = 22, checkbox = true }
			end
			return { w = 0, checkbox = false }
		end
		return { w = math_max(28, ctx:mono_text_width("w + ", m.fs()) + 6), checkbox = false }
	end)

	local pfx_col_w <const> = S.memo(function() return pfx_mode().w end)

	local dims <const> = S.memo(function()
		local pm <const> = pfx_mode()
		return {
			list_w = m.list_w(),
			pfx_w = pm.w,
			checkbox = pm.checkbox,
		}
	end)

	local page <const> = S.memo(function()
		if not is_active() then
			return EMPTY_PAGE
		end
		local ps <const> = prompt.state_sig()
		local raw_items <const> = ps and ps.items or nil
		local raw_total <const> = raw_items and #raw_items or 0
		if raw_total == 0 then
			return EMPTY_PAGE
		end
		-- On touch UI, replace NetHack's one-time keyboard farlook tip (dat/nhcore.lua:110,
		-- delivered via NHW_MENU PICK_NONE) with touch-oriented targeting guidance.
		local items = raw_items
		if m.touch_ui() and ps.how == PICK_NONE and raw_items[1]
			and raw_items[1].text == "Tip: Farlooking or selecting a map location" then
			items = { { index = 0, selectable = false, text = lang.t("hud.touch.farlook_tip") } }
		end
		local total <const> = #items
		local mono_font <const> = ctx.mono_font()
		if mono_font <= 0 then
			return EMPTY_PAGE
		end
		local row_hs <const> = table_create(MAX_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, m.body_h(), row_hs, items,
			item_height, ctx, mono_font, m.fs(), m.row_h(), dims())
		local cnt <const> = math_min(MAX_ROWS, cnt_raw)
		return {
			scroll = sc,
			count = cnt,
			max_scroll = max_sc,
			row_hs = row_hs,
			items = items,
			total = total,
		}
	end)

	local title <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		local q <const> = ps and ps.query or ""
		return q ~= "" and q or lang.t("modal.default_title")
	end)

	local has_scroll <const> = S.memo(function()
		local p <const> = page()
		return p.total > 0 and (p.scroll > 0 or p.count < p.total)
	end)

	local footer_btns <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		local how <const> = ps and ps.how or PICK_NONE
		local bfs <const> = m.bfs()
		local compact <const> = m.compact()
		local sc_reserve <const> = has_scroll() and (compact and 112 or 175) or 16
		local avail <const> = m.modal_w() - sc_reserve - 16
		local is_none <const> = how == PICK_NONE
		local show_confirm <const> = how == PICK_ANY

		local close_full <const> = lang.t(is_none and "modal.close" or "modal.cancel")
		local close_short <const> = lang.t(is_none and "modal.close_s" or "modal.cancel_s")
		local close_full_w <const> = math_max(68, ctx:ui_text_width(close_full, bfs) + 14)

		local cf_full, cf_full_w = nil, 0
		if show_confirm then
			local args <const> = { count = sel_sig().count }
			cf_full = lang.t("modal.multi_confirm", args)
			cf_full_w = math_max(90, ctx:ui_text_width(cf_full, bfs) + 14)
		end

		local full_need <const> = close_full_w + (show_confirm and (cf_full_w + 6) or 0)
		local use_short <const> = m.touch_ui() or (full_need > avail)

		local close_lbl <const> = use_short and close_short or close_full
		local close_w <const> = math_max(52, ctx:ui_text_width(close_lbl, bfs) + 14)
		local confirm_lbl, confirm_w = nil, 0
		if show_confirm then
			confirm_lbl = use_short and lang.t("modal.multi_confirm_s", { count = sel_sig().count }) or cf_full
			confirm_w = math_max(60, ctx:ui_text_width(confirm_lbl, bfs) + 14)
		end
		return {
			is_none = is_none,
			show_confirm = show_confirm,
			confirm_lbl = confirm_lbl,
			confirm_w = confirm_w,
			close_lbl = close_lbl,
			close_w = close_w,
			total_w = close_w + (show_confirm and (confirm_w + 4) or 0),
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
			padding = "3 6 0 8",
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
			Box {
				id = PFX_IDS[i],
				width = pfx_col_w,
				height = "100%",
				display = S.memo(function()
					local pm <const> = pfx_mode()
					if pm.w <= 0 then return "none" end
					local p <const> = page()
					if idx > p.count or not p.items then return "none" end
					local item <const> = p.items[p.scroll + idx]
					if not item or not item.selectable then return "none" end
					if pm.checkbox then return "flex" end
					return (item.ch and item.ch ~= "") and "flex" or "none"
				end),
			},
			Box { id = TXT_IDS[i], flex = 1, height = "100%" },
		}
	end

	local footer_right <const> = {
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
		return is_active() and m.vw() > 0 and m.vh() > 0 and ctx.ui_font() > 0 and ctx.mono_font() > 0
	end)
	local view <const> = shared.build_modal_view(m, body_children, footer_right, scroll_ui.scroll_disp, nil, SPEC.body_pad)
	local tree <const> = V.mount(view, { ready = ready })

	self._m = m
	self._dims = dims
	self._page = page
	self._title = title
	self._footer_btns = footer_btns
	self._scroll_ui = scroll_ui
	self._rects = tree.rects
	return self
end

return mod
