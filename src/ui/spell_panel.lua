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
local step_touch_drag <const> = draw_mod.step_touch_drag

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
	[1] = pui.CRIMSON,
	[2] = pui.JADE,
	[3] = pui.CYAN,
	[4] = pui.VIOLET,
	[5] = pui.GOLD_HI,
	[6] = pui.AMBER,
	[7] = pui.SUB,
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
		return false
	end
	local max_sc <const> = math_max(0, vm.total - vm.vis_rows)
	local nxt <const> = math_max(0, math_min(max_sc, vm.scroll + delta))
	if nxt == vm.scroll then
		return false
	end
	self._set_scroll(nxt)
	return true
end

function SpellPanel:reset_touch_drag()
	self._drag_acc = 0
end

function SpellPanel:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm.visible or vm.total <= vm.vis_rows then
		return
	end
	local acc <const>, delta <const> = step_touch_drag(self._drag_acc, dy, math_max(28, vm.row_h))
	self._drag_acc = acc
	if delta ~= 0 and not self:scroll_by(delta) then
		self._drag_acc = 0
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
			return { kind = "open_inv_books", letter = vm.first_book_letter }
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
			if sp.pin_enabled then
				return { kind = "pin_spell", spell = sp }
			end
			return { kind = "consume" }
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
			local re <const> = r.empty_msg
			if re and re.w > 0 then
				pui.shadow_text(batch, ctx, ui_font, 12, lang.t("spell.empty"), re.x, re.y, re.w, re.h, pui.SUB, pui.INK, ALIGN_CV)
			end
			if vm.has_book then
				pui.btn(batch, ctx, r.btn_open_inv, lang.t("spell.open_books"), hover_x, hover_y, ui_font, 12, "gold", true, nil)
			end
		else
			local can_cmd <const> = vm.can_cmd
			local two_line <const> = vm.two_line
			local cast_lbl <const> = vm.cast_lbl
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

					local rc_btn <const> = r[CAST_IDS[i]]
					local rp_btn <const> = r[PIN_IDS[i]]
					local right_edge <const> = (rp_btn and rp_btn.x or (rr.x + rr.w)) - 6

					local lx <const> = rr.x + 5
					local ly <const> = two_line and (rr.y + 6) or (rr.y + ((rr.h - 20) // 2))
					pui.fill_rect(batch, lx, ly, 20, 20, sp.afford and 0xff28386e or 0xff161c34)
					pui.outline_rect(batch, lx, ly, 20, 20, sp.afford and pui.GOLD or pui.TRIM)
					pui.shadow_text(batch, ctx, ui_font, 11, sp.letter, lx, ly, 20, 20, sp.afford and pui.GOLD_HI or pui.MUTED, pui.INK, ALIGN_CV)

					local tx <const> = lx + 25
					local tw <const> = math_max(40, right_edge - tx)
					if two_line then
						batch:add(matclip.rect(tw, 20), tx, rr.y + 5)
						pui.shadow_text(batch, ctx, ui_font, vm.name_fs, sp.name, tx, rr.y + 5, 600, 20, sp.gone and pui.MUTED or pui.TXT, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
						local meta_y <const> = rr.y + 26
						local mx = tx
						pui.shadow_text(batch, ctx, ui_font, 10, sp.m1, mx, meta_y, sp.w1, 16, sp.sch_col, pui.INK, ALIGN_LV)
						mx = mx + sp.w1 + 2
						pui.shadow_text(batch, ctx, ui_font, 10, sp.m2, mx, meta_y, sp.w2, 16, sp.cost_col, pui.INK, ALIGN_LV)
						mx = mx + sp.w2 + 2
						pui.shadow_text(batch, ctx, ui_font, 10, sp.m3, mx, meta_y, sp.w3, 16, sp.suc_col, pui.INK, ALIGN_LV)
						mx = mx + sp.w3 + 2
						if mx < right_edge - 4 then
							local rw <const> = right_edge - mx
							batch:add(matclip.rect(rw, 16), mx, meta_y)
							pui.shadow_text(batch, ctx, ui_font, 10, sp.retention, mx, meta_y, 120, 16, sp.ret_col, pui.INK, ALIGN_LV)
							batch:add(matclip.rect())
						end
					else
						local stats_w <const> = 148
						local name_w <const> = math_max(60, tw - stats_w - 6)
						batch:add(matclip.rect(name_w, 18), tx, rr.y + 3)
						pui.shadow_text(batch, ctx, ui_font, vm.name_fs, sp.name, tx, rr.y + 3, 600, 18, sp.gone and pui.MUTED or pui.TXT, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
						pui.shadow_text(batch, ctx, ui_font, 10, sp.sub_str, tx, rr.y + 20, name_w, 15, sp.sch_col, pui.INK, ALIGN_LV)

						local sx <const> = tx + name_w + 4
						pui.shadow_text(batch, ctx, ui_font, 11, sp.cost_wide, sx, rr.y, 44, rr.h, sp.cost_col, pui.INK, ALIGN_RV)
						pui.shadow_text(batch, ctx, ui_font, 11, sp.m3, sx + 48, rr.y, 38, rr.h, sp.suc_col, pui.INK, ALIGN_RV)
						pui.shadow_text(batch, ctx, ui_font, 10, sp.retention, sx + 90, rr.y, 56, rr.h, sp.ret_col, pui.INK, ALIGN_RV)
					end

					pui.btn(batch, ctx, rp_btn, sp.pinned and "★" or "☆", hover_x, hover_y, ui_font, 12, sp.pinned and "gold" or "subtle", sp.pin_enabled, nil)
					pui.btn(batch, ctx, rc_btn, cast_lbl, hover_x, hover_y, ui_font, 11, sp.afford and "primary" or "subtle", can_cmd, nil)
				end
			end
		end
	end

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
	local self <const> = setmetatable(table_create(0, 10), SpellPanel)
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
				hdr_h = 28, row_h = 38, cast_w = 56, pin_w = 26, cast_lbl = "",
				title_fs = 13, name_fs = 12,
				title_str = "", mp_str = "", footer_hint = "",
				pw = 0, pwmax = 0, total = 0, vis_rows = 4, scroll = 0, has_scroll = false,
				all = {}, row_count = 0, rows = {}, has_book = false, first_book_letter = nil, can_cmd = false,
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
		local qb_full <const> = quickbar and quickbar:is_full() or false

		local first_book_letter = nil
		if total == 0 then
			local inv <const> = session.inv_sig()
			local items <const> = inv and inv.items or nil
			if items then
				for i = 1, #items do
					if items[i].glyph == "+" then
						first_book_letter = items[i].letter
						break
					end
				end
			end
		end
		local has_book <const> = first_book_letter ~= nil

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

		-- Pre-format visible row display strings & widths inside memo (zero string.format in draw)
		local rows <const> = table_create(rc, 0)
		for i = 1, rc do
			local sp <const> = raw_spells[scroll + i]
			local pinned <const> = quickbar and quickbar:is_spell_pinned(sp.id) or false
			local afford <const> = (not sp.gone) and (pw >= sp.cost)
			local sch_lbl <const> = lang.t(SCHOOL_KEY[sp.cat] or "spell.school.magic")
			local m1 <const> = string_format("Lv%d · %s", sp.level, sch_lbl)
			local m2 <const> = string_format("%dMP", sp.cost)
			local m3 <const> = string_format("%d%%", sp.success)
			rows[i] = {
				id = sp.id,
				letter = sp.letter,
				name = sp.name,
				gone = sp.gone,
				afford = afford,
				pinned = pinned,
				pin_enabled = pinned or not qb_full,
				sch_col = SCHOOL_COLOR[sp.cat] or pui.SUB,
				cost_col = (pw >= sp.cost) and pui.CYAN or pui.CRIMSON,
				suc_col = sp.gone and pui.CRIMSON or (sp.success >= 80 and pui.JADE or (sp.success >= 40 and pui.AMBER or pui.CRIMSON)),
				ret_col = sp.gone and pui.CRIMSON or pui.SUB,
				retention = sp.retention or "",
				m1 = m1,
				m2 = m2,
				m3 = m3,
				w1 = two_line and (ctx:ui_text_width(m1, 10) + 6) or 0,
				w2 = two_line and (ctx:ui_text_width(m2, 10) + 6) or 0,
				w3 = two_line and (ctx:ui_text_width(m3, 10) + 6) or 0,
				sub_str = two_line and "" or string_format("Lv.%d · %s", sp.level, sch_lbl),
				cost_wide = two_line and "" or string_format("%d MP", sp.cost),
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
			cast_lbl = cast_lbl,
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
			first_book_letter = first_book_letter,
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
	list_nodes[#list_nodes + 1] = Column {
		id = "empty_box",
		width = "100%",
		flex = 1,
		padding = "0 12",
		alignItems = "center",
		justify = "center",
		gap = 8,
		display = S.memo(function() return vm().total == 0 and "flex" or "none" end),
		Box {
			id = "empty_msg",
			width = "100%",
			height = 24,
		},
		Box {
			id = "btn_open_inv",
			width = 160,
			height = 28,
			display = S.memo(function() return vm().has_book and "flex" or "none" end),
		},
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
