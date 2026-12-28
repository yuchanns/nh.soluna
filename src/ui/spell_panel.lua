-- Non-blocking Style C Spellbook Panel (Z / Spell dock button).
-- Displays every memorized spell with letter, name, school, level, mana cost (SPELL_LEV_PW),
-- exact success rate (percent_success), non-spoiler retention range (spellretention),
-- 1-tap Cast (automatically enters targeting compass for directional spells), and Quickbar Pin.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local MAX_ROWS <const> = 12

local ROW_IDS <const> = table_create(MAX_ROWS, 0)
local CAST_IDS <const> = table_create(MAX_ROWS, 0)
local PIN_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "srow_" .. i
	CAST_IDS[i] = "scast_" .. i
	PIN_IDS[i] = "spin_" .. i
end

local SCHOOL_COLOR <const> = {
	[1] = pui.CRIMSON, -- attack
	[2] = pui.JADE,    -- healing
	[3] = pui.CYAN,    -- divination
	[4] = pui.VIOLET,  -- enchantment
	[5] = pui.GOLD_HI, -- clerical
	[6] = pui.AMBER,   -- escape
	[7] = pui.SUB,     -- matter
}

local SCHOOL_KEY <const> = {
	[1] = "spell.school.attack",
	[2] = "spell.school.healing",
	[3] = "spell.school.divination",
	[4] = "spell.school.enchantment",
	[5] = "spell.school.clerical",
	[6] = "spell.school.escape",
	[7] = "spell.school.matter",
}

local SpellPanel <const> = {}
SpellPanel.__index = SpellPanel

function SpellPanel:is_open()
	return self.open_sig()
end

function SpellPanel:open()
	if not self.open_sig() then
		S.begin_batch()
		self._set_open(true)
		self._set_scroll(0)
		S.end_batch()
	end
end

function SpellPanel:close()
	if self.open_sig() then
		self._set_open(false)
		return true
	end
	return false
end

function SpellPanel:toggle()
	if self.open_sig() then
		self:close()
	else
		self:open()
	end
end

function SpellPanel:reset()
	S.begin_batch()
	self._set_open(false)
	self._set_scroll(0)
	self._drag_acc = 0
	S.end_batch()
end

function SpellPanel:scroll_by(delta)
	local vm <const> = self._vm()
	if not vm.visible or vm.total <= vm.vis_rows then
		return
	end
	local max_sc <const> = math_max(0, vm.total - vm.vis_rows)
	local nxt <const> = math_max(0, math_min(max_sc, vm.scroll + delta))
	if nxt ~= vm.scroll then
		self._set_scroll(nxt)
	end
end

function SpellPanel:reset_touch_drag()
	self._drag_acc = 0
end

function SpellPanel:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm.visible or vm.total <= vm.vis_rows then
		return
	end
	self._drag_acc = (self._drag_acc or 0) + dy
	local step_px <const> = math_max(28, vm.row_h)
	local rows <const> = math_floor(self._drag_acc / step_px)
	if rows ~= 0 then
		self._drag_acc = self._drag_acc - rows * step_px
		self:scroll_by(-rows)
	end
end

function SpellPanel:is_over(x, y)
	if not self.open_sig() then
		return false
	end
	return pt_in(x, y, self._rects.panel)
end

function SpellPanel:hit_test(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not pt_in(x, y, r.panel) then
		return { kind = "close" }
	end
	if pt_in(x, y, r.btn_close) then
		return { kind = "close" }
	end
	if vm.total == 0 then
		if vm.has_book and pt_in(x, y, r.btn_open_inv) then
			return { kind = "open_inv_books" }
		end
		return { kind = "consume" }
	end
	if vm.has_scroll then
		if pt_in(x, y, r.btn_up) then return { kind = "scroll", delta = -math_max(1, vm.vis_rows - 1) } end
		if pt_in(x, y, r.btn_dn) then return { kind = "scroll", delta = math_max(1, vm.vis_rows - 1) } end
	end
	for i = 1, vm.row_count do
		local sp <const> = vm.rows[i]
		if pt_in(x, y, r[PIN_IDS[i]]) then
			return { kind = "pin_spell", spell = sp }
		end
		if pt_in(x, y, r[CAST_IDS[i]]) or pt_in(x, y, r[ROW_IDS[i]]) then
			return { kind = "cast_spell", letter = sp.letter }
		end
	end
	return { kind = "consume" }
end

function SpellPanel:handle_char(ch)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	for i = 1, vm.total do
		if vm.all[i].letter == ch then
			return { kind = "cast_spell", letter = ch }
		end
	end
	return nil
end

function SpellPanel:draw(batch, ctx, hover_x, hover_y, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rp <const> = r.panel
	if not rp or rp.w <= 0 or rp.h <= 0 then
		return
	end

	pui.fill_rect(batch, 0, 0, self._vw(), self._vh(), 0x70060812)
	pui.indigo_panel(batch, rp.x, rp.y, rp.w, rp.h, true, false)

	-- Header: title + MP bar + close
	local rt <const> = r.hdr_title
	if rt and rt.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.title_fs, vm.title_str, rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end
	local rmp <const> = r.hdr_mp
	if rmp and rmp.w > 24 then
		pui.bar(batch, ctx, rmp.x, rmp.y, rmp.w, rmp.h, vm.pw, math_max(1, vm.pwmax), pui.MP_TOP, pui.MP_BOT, vm.mp_str, ui_font, 10, nil)
	end
	pui.btn(batch, ctx, r.btn_close, "×", hover_x, hover_y, ui_font, 13, "subtle", true, nil)
	pui.divider_h(batch, rp.x + 8, rp.x + rp.w - 8, r.hdr.y + r.hdr.h + 2)

	local rlist <const> = r.list_box
	if rlist and rlist.w > 0 and rlist.h > 0 then
		pui.trough(batch, rlist.x, rlist.y, rlist.w, rlist.h, false, false)
		if vm.total == 0 then
			local cy <const> = rlist.y + ((rlist.h - (vm.has_book and 54 or 24)) // 2)
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("spell.empty"), rlist.x + 12, cy, rlist.w - 24, 24, pui.SUB, pui.INK, ALIGN_CV)
			if vm.has_book then
				pui.btn(batch, ctx, r.btn_open_inv, lang.t("spell.open_books"), hover_x, hover_y, ui_font, 12, "gold", true, nil)
			end
		else
			local can_cmd <const> = vm.can_cmd
			local two_line <const> = vm.two_line
			for i = 1, vm.row_count do
				local sp <const> = vm.rows[i]
				local rr <const> = r[ROW_IDS[i]]
				if rr and rr.w > 0 then
					local hov <const> = pt_in(hover_x, hover_y, rr)
					if hov then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0xd81f2c58)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, pui.GOLD)
					else
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, (i % 2 == 0) and 0x56162042 or 0x26101834)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, 0x40586898)
					end

					local afford <const> = (not sp.gone) and (vm.pw >= sp.cost)
					local sch_col <const> = SCHOOL_COLOR[sp.cat] or pui.SUB
					local sch_lbl <const> = lang.t(SCHOOL_KEY[sp.cat] or "spell.school.magic")
					local suc_col <const> = sp.gone and pui.CRIMSON or (sp.success >= 80 and pui.JADE or (sp.success >= 40 and pui.AMBER or pui.CRIMSON))
					local cost_col <const> = (vm.pw >= sp.cost) and pui.CYAN or pui.CRIMSON
					local ret_col <const> = sp.gone and pui.CRIMSON or pui.SUB

					local rc_btn <const> = r[CAST_IDS[i]]
					local rp_btn <const> = r[PIN_IDS[i]]
					local right_edge <const> = (rp_btn and rp_btn.x or (rr.x + rr.w)) - 6

					-- Letter badge
					local lx <const> = rr.x + 5
					local ly <const> = two_line and (rr.y + 6) or (rr.y + ((rr.h - 20) // 2))
					pui.fill_rect(batch, lx, ly, 20, 20, afford and 0xff28386e or 0xff161c34)
					pui.outline_rect(batch, lx, ly, 20, 20, afford and pui.GOLD or pui.TRIM)
					pui.shadow_text(batch, ctx, ui_font, 11, sp.letter, lx, ly, 20, 20, afford and pui.GOLD_HI or pui.MUTED, pui.INK, ALIGN_CV)

					local tx <const> = lx + 25
					local tw <const> = math_max(40, right_edge - tx)
					if two_line then
						-- Line 1: spell name
						batch:add(matclip.rect(tw, 20), tx, rr.y + 5)
						pui.shadow_text(batch, ctx, ui_font, vm.name_fs, sp.name, tx, rr.y + 5, 600, 20, sp.gone and pui.MUTED or pui.TXT, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
						-- Line 2: Lv · School · Cost · Success% · Retention
						local meta_y <const> = rr.y + 26
						local m1 <const> = string_format("Lv%d · %s", sp.level, sch_lbl)
						local m2 <const> = string_format("%dMP", sp.cost)
						local m3 <const> = string_format("%d%%", sp.success)
						local m4 <const> = sp.retention or ""
						local mx = tx
						local meta_lim <const> = right_edge
						local w1 <const> = ctx:ui_text_width(m1, 10) + 6
						pui.shadow_text(batch, ctx, ui_font, 10, m1, mx, meta_y, w1, 16, sch_col, pui.INK, ALIGN_LV)
						mx = mx + w1 + 2
						local w2 <const> = ctx:ui_text_width(m2, 10) + 6
						pui.shadow_text(batch, ctx, ui_font, 10, m2, mx, meta_y, w2, 16, cost_col, pui.INK, ALIGN_LV)
						mx = mx + w2 + 2
						local w3 <const> = ctx:ui_text_width(m3, 10) + 6
						pui.shadow_text(batch, ctx, ui_font, 10, m3, mx, meta_y, w3, 16, suc_col, pui.INK, ALIGN_LV)
						mx = mx + w3 + 2
						if mx < meta_lim - 4 then
							local rw <const> = meta_lim - mx
							batch:add(matclip.rect(rw, 16), mx, meta_y)
							pui.shadow_text(batch, ctx, ui_font, 10, m4, mx, meta_y, 120, 16, ret_col, pui.INK, ALIGN_LV)
							batch:add(matclip.rect())
						end
					else
						-- Wide single-card layout: Name + school sub on left, MP / Success / Retention columns on right
						local stats_w <const> = 148
						local name_w <const> = math_max(60, tw - stats_w - 6)
						batch:add(matclip.rect(name_w, 18), tx, rr.y + 3)
						pui.shadow_text(batch, ctx, ui_font, vm.name_fs, sp.name, tx, rr.y + 3, 600, 18, sp.gone and pui.MUTED or pui.TXT, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
						local sub <const> = string_format("Lv.%d · %s", sp.level, sch_lbl)
						pui.shadow_text(batch, ctx, ui_font, 10, sub, tx, rr.y + 20, name_w, 15, sch_col, pui.INK, ALIGN_LV)

						local sx <const> = tx + name_w + 4
						pui.shadow_text(batch, ctx, ui_font, 11, string_format("%d MP", sp.cost), sx, rr.y, 44, rr.h, cost_col, pui.INK, ALIGN_RV)
						pui.shadow_text(batch, ctx, ui_font, 11, string_format("%d%%", sp.success), sx + 48, rr.y, 38, rr.h, suc_col, pui.INK, ALIGN_RV)
						pui.shadow_text(batch, ctx, ui_font, 10, sp.retention or "", sx + 90, rr.y, 56, rr.h, ret_col, pui.INK, ALIGN_RV)
					end

					pui.btn(batch, ctx, rp_btn, sp.pinned and "★" or "☆", hover_x, hover_y, ui_font, 12, sp.pinned and "gold" or "subtle", true, nil)
					pui.btn(batch, ctx, rc_btn, lang.t("spell.cast"), hover_x, hover_y, ui_font, 11, afford and "primary" or "subtle", can_cmd, nil)
				end
			end
		end
	end

	-- Footer hint + scroll controls
	local rf <const> = r.ftr_hint
	if rf and rf.w > 20 then
		batch:add(matclip.rect(rf.w, rf.h), rf.x, rf.y)
		pui.shadow_text(batch, ctx, ui_font, 10, vm.footer_hint, rf.x, rf.y, 600, rf.h, pui.SUB, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end
	if vm.has_scroll then
		pui.btn(batch, ctx, r.btn_up, "▲", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll > 0, nil)
		pui.btn(batch, ctx, r.btn_dn, "▼", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll + vm.vis_rows < vm.total, nil)
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, modal_kind_sig, quickbar)
	local self <const> = setmetatable(table_create(0, 8), SpellPanel)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local open_sig <const>, set_open <const> = S.signal(false)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)

	local vm <const> = S.memo(function()
		local is_open <const> = open_sig() and (modal_kind_sig() == nil)
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local tiny <const> = cur_vh < 280 or cur_vw <= 340
		local panel_w <const> = tiny and math_max(260, cur_vw - 12) or math_min(556, cur_vw - 16)
		local panel_h <const> = math_max(196, math_min(tiny and 226 or 470, cur_vh - (ch and 16 or 32)))
		local two_line <const> = panel_w < 460

		if not is_open then
			return {
				visible = false,
				panel_w = panel_w, panel_h = panel_h, two_line = two_line,
				hdr_h = 28, row_h = 38, cast_w = 56, pin_w = 26,
				title_fs = 13, name_fs = 12,
				title_str = "", mp_str = "", footer_hint = "",
				pw = 0, pwmax = 0, total = 0, vis_rows = 4, scroll = 0, has_scroll = false,
				all = {}, row_count = 0, rows = {}, has_book = false, can_cmd = false,
			}
		end

		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local sp_data <const> = session.spells_sig()
		local raw_spells <const> = (sp_data and sp_data.spells) or {}
		local pw <const> = (hero and hero.pw) or (sp_data and sp_data.pw) or 0
		local pwmax <const> = (hero and hero.pwmax) or (sp_data and sp_data.pwmax) or 0
		local can_cmd <const> = prompt.ui_cmd_sig()
		local total <const> = #raw_spells

		local has_book = false
		if total == 0 then
			local inv <const> = session.inv_sig()
			local items <const> = inv and inv.items or nil
			if items then
				for i = 1, #items do
					if items[i].glyph == "+" then -- SPBOOK_CLASS
						has_book = true
						break
					end
				end
			end
		end

		local hdr_h <const> = tiny and 24 or (ch and 26 or 30)
		local ftr_h <const> = 24
		local row_h <const> = two_line and (tiny and 46 or 50) or (ch and 38 or 40)
		local avail_h <const> = math_max(row_h, panel_h - hdr_h - ftr_h - 32)
		local vis_rows <const> = math_max(2, math_min(MAX_ROWS, math_floor((avail_h - 6) / (row_h + 3))))
		local has_scroll <const> = total > vis_rows
		local max_sc <const> = math_max(0, total - vis_rows)
		local scroll <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local rc = math_min(vis_rows, total - scroll)
		if rc < 0 then rc = 0 end

		local rows <const> = table_create(rc, 0)
		for i = 1, rc do
			local sp <const> = raw_spells[scroll + i]
			local pinned <const> = quickbar and quickbar:is_spell_pinned(sp.letter) or false
			rows[i] = {
				letter = sp.letter,
				name = sp.name,
				level = sp.level,
				cost = sp.cost,
				success = sp.success,
				cat = sp.cat,
				school = sp.school,
				retention = sp.retention,
				gone = sp.gone,
				pinned = pinned,
			}
		end

		local cast_lbl <const> = lang.t("spell.cast")
		local cast_w <const> = math_max(48, ctx:ui_text_width(cast_lbl, 11) + 16)

		return {
			visible = true,
			panel_w = panel_w,
			panel_h = panel_h,
			two_line = two_line,
			hdr_h = hdr_h,
			row_h = row_h,
			cast_w = cast_w,
			pin_w = 26,
			title_fs = tiny and 12 or 14,
			name_fs = tiny and 11 or 12,
			title_str = string_format("%s (%d)", lang.t("spell.title"), total),
			mp_str = string_format("MP %d/%d", pw, pwmax),
			footer_hint = (touch or tiny) and lang.t("spell.hint_touch") or lang.t("spell.hint_desktop"),
			pw = pw,
			pwmax = pwmax,
			total = total,
			vis_rows = vis_rows,
			scroll = scroll,
			has_scroll = has_scroll,
			all = raw_spells,
			row_count = rc,
			rows = rows,
			has_book = has_book,
			can_cmd = can_cmd,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local list_nodes <const> = {
		id = "list_box",
		width = "100%",
		flex = 1,
		padding = 4,
		gap = 3,
		overflow = "hidden",
		alignItems = "center",
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		list_nodes[i] = Row {
			id = ROW_IDS[i],
			width = "100%",
			height = S.memo(function() return vm().row_h end),
			padding = "0 5 0 0",
			alignItems = "center",
			justify = "flex-end",
			gap = 4,
			display = S.memo(function() return idx <= vm().row_count and "flex" or "none" end),
			Box { id = PIN_IDS[i], width = S.memo(function() return vm().pin_w end), height = 24 },
			Box { id = CAST_IDS[i], width = S.memo(function() return vm().cast_w end), height = 24 },
		}
	end
	list_nodes[#list_nodes + 1] = Box {
		id = "btn_open_inv",
		width = 160,
		height = 28,
		margin = "52 0 0 0",
		display = S.memo(function()
			local v <const> = vm()
			return (v.total == 0 and v.has_book) and "flex" or "none"
		end),
	}

	local view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "center",
		justify = "center",
		Column {
			id = "panel",
			width = S.memo(function() return vm().panel_w end),
			height = S.memo(function() return vm().panel_h end),
			padding = 8,
			gap = 6,
			display = S.memo(function() return vm().visible and "flex" or "none" end),
			Row {
				id = "hdr",
				width = "100%",
				height = S.memo(function() return vm().hdr_h end),
				alignItems = "center",
				gap = 6,
				Box { id = "hdr_title", flex = 1, height = "100%" },
				Box { id = "hdr_mp", width = 94, height = 16 },
				Box { id = "btn_close", width = 26, height = 24 },
			},
			Column(list_nodes),
			Row {
				id = "ftr",
				width = "100%",
				height = 24,
				alignItems = "center",
				gap = 4,
				Box { id = "ftr_hint", flex = 1, height = "100%" },
				Box {
					id = "btn_up",
					width = 28,
					height = 22,
					display = S.memo(function() return vm().has_scroll and "flex" or "none" end),
				},
				Box {
					id = "btn_dn",
					width = 28,
					height = 22,
					display = S.memo(function() return vm().has_scroll and "flex" or "none" end),
				},
			},
		},
	}

	local tree <const> = V.mount(view, { ready = ready })
	self.open_sig = open_sig
	self._set_open = set_open
	self._set_scroll = set_scroll
	self._vw = vw
	self._vh = vh
	self._vm = vm
	self._rects = tree.rects
	self._drag_acc = 0
	return self
end

return mod
