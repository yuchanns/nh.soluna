-- InventoryDrawer: complete 14-slot (2x7) worn equipment bar + Dual-Wield & Iron Ball/Chain
-- badges, balanced 2-row 18-class category filter + Codex button, 16x16 pixel item icons,
-- condition tags, Yoga-mounted item rows + inline expanding iactions bar + stack count stepper
-- (1/2, All, -, +) directly under the selected row, inline cursed warning, and ZERO a..z on touch_ui.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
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
local quad <const> = matquad.quad

-- 14 standard worn slots (2x7 grid) matching nh_runtime.c obj_worn_bits_readonly()
local WORN_SLOTS <const> = {
	{ bit = 0,  key = "inv.slot.wep",    icon = "weapon" },
	{ bit = 1,  key = "inv.slot.swap",   icon = "swap" },
	{ bit = 2,  key = "inv.slot.quiv",   icon = "weapon" },
	{ bit = 6,  key = "inv.slot.suit",   icon = "armor" },
	{ bit = 7,  key = "inv.slot.shirt",  icon = "armor" },
	{ bit = 5,  key = "inv.slot.cloak",  icon = "armor" },
	{ bit = 4,  key = "inv.slot.helm",   icon = "armor" },
	{ bit = 8,  key = "inv.slot.gloves", icon = "armor" },
	{ bit = 9,  key = "inv.slot.boots",  icon = "armor" },
	{ bit = 3,  key = "inv.slot.shield", icon = "spell_shield" },
	{ bit = 11, key = "inv.slot.ringl",  icon = "ring" },
	{ bit = 12, key = "inv.slot.ringr",  icon = "ring" },
	{ bit = 10, key = "inv.slot.amul",   icon = "amulet" },
	{ bit = 13, key = "inv.slot.blind",  icon = "tool" },
}

-- Balanced 2-row 12-category filter covering ALL 18 NetHack object classes
local CATS <const> = {
	{ id = "all",  key = "inv.cat_all" },
	{ id = "wep",  key = "inv.cat_wep",  oc = { [2] = true } },
	{ id = "arm",  key = "inv.cat_arm",  oc = { [3] = true } },
	{ id = "acc",  key = "inv.cat_acc",  oc = { [4] = true, [5] = true } },
	{ id = "pot",  key = "inv.cat_pot",  oc = { [8] = true } },
	{ id = "scr",  key = "inv.cat_scr",  oc = { [9] = true } },
	{ id = "wnd",  key = "inv.cat_wnd",  oc = { [11] = true } },
	{ id = "bk",   key = "inv.cat_bk",   oc = { [10] = true } },
	{ id = "food", key = "inv.cat_food", oc = { [7] = true } },
	{ id = "tool", key = "inv.cat_tool", oc = { [6] = true } },
	{ id = "gem",  key = "inv.cat_gem",  oc = { [13] = true } },
	{ id = "misc", key = "inv.cat_misc", oc = { [1] = true, [12] = true, [14] = true, [15] = true, [16] = true, [17] = true } },
}

-- All 28/28 action definitions matching NHRT_IACT_* enum in clibs/nhbridge/nh_runtime.h
local INV_ACTS <const> = {
	{ id = 1,  key = "inv.act.wield",   primary = true },
	{ id = 2,  key = "inv.act.unwield", primary = false },
	{ id = 24, key = "inv.act.swap",    primary = false },
	{ id = 25, key = "inv.act.twoweap", primary = false },
	{ id = 3,  key = "inv.act.wear",    primary = true },
	{ id = 4,  key = "inv.act.takeoff", primary = false },
	{ id = 5,  key = "inv.act.puton",   primary = true },
	{ id = 6,  key = "inv.act.remove",  primary = false },
	{ id = 7,  key = "inv.act.quaff",   primary = true },
	{ id = 8,  key = "inv.act.read",    primary = true },
	{ id = 9,  key = "inv.act.eat",     primary = true },
	{ id = 10, key = "inv.act.zap",     primary = true },
	{ id = 11, key = "inv.act.apply",   primary = true },
	{ id = 19, key = "inv.act.invoke",  primary = true },
	{ id = 18, key = "inv.act.rub",     primary = false },
	{ id = 17, key = "inv.act.tip",     primary = false },
	{ id = 13, key = "inv.act.fire",    primary = true },
	{ id = 12, key = "inv.act.throw",   primary = false },
	{ id = 14, key = "inv.act.quiver",  primary = false },
	{ id = 15, key = "inv.act.dip",     primary = false },
	{ id = 20, key = "inv.act.engrave", primary = false },
	{ id = 21, key = "inv.act.pay",     primary = true },
	{ id = 26, key = "inv.act.offer",   primary = false },
	{ id = 16, key = "inv.act.drop",    primary = false },
	{ id = 28, key = "inv.act.split",   primary = false },
	{ id = 22, key = "inv.act.name",    primary = false },
	{ id = 23, key = "inv.act.call",    primary = false },
	{ id = 27, key = "inv.act.whatis",  primary = false },
}

local MAX_ROWS <const> = 12
local MAX_ACT_BTNS <const> = 16
local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do ROW_IDS[i] = "inv_row_" .. i end
local ACT_IDS <const> = table_create(MAX_ACT_BTNS, 0)
for i = 1, MAX_ACT_BTNS do ACT_IDS[i] = "inv_act_" .. i end

local EMPTY_EXP <const> = {
	vis_idx = 0,
	item = nil,
	acts = {},
	act_n = 0,
	cursed_worn = false,
	has_stepper = false,
	pinned = false,
	pin_lbl = "",
	pin_w = 54,
	exp_h = 0,
	exp_top = 0,
}

local InventoryDrawer <const> = {}
InventoryDrawer.__index = InventoryDrawer

function InventoryDrawer:open(cat_id)
	S.begin_batch()
	self._set_cat(cat_id or "all")
	self._set_scroll(0)
	self._set_sel_oid(nil)
	self._set_qty(1)
	self._set_open(true)
	S.end_batch()
end

function InventoryDrawer:close()
	self._set_open(false)
end

function InventoryDrawer:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function InventoryDrawer:on_touch_drag(dy)
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 26)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
end

function InventoryDrawer:reset_drag()
	self._drag_acc = 0
end

function InventoryDrawer:handle_click(x, y, session, quickbar, on_open_codex)
	local r <const> = self._rects
	if not pt_in(x, y, r.modal) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_close) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_codex) then
		self:close()
		if on_open_codex then on_open_codex() end
		return true
	end

	-- 14 worn slots click -> select equipped item
	local worn_map <const> = self._worn_map()
	for i = 1, 14 do
		if pt_in(x, y, r["ws_" .. i]) then
			local it <const> = worn_map[i]
			if it then
				S.begin_batch()
				self._set_cat("all")
				self._set_sel_oid(it.o_id)
				self._set_qty(it.quan or 1)
				S.end_batch()
			end
			return true
		end
	end

	-- 12 category filter buttons
	for i = 1, #CATS do
		if pt_in(x, y, r["cat_" .. i]) then
			S.begin_batch()
			self._set_cat(CATS[i].id)
			self._set_scroll(0)
			self._set_sel_oid(nil)
			S.end_batch()
			return true
		end
	end

	-- Scroll buttons
	if pt_in(x, y, r.btn_up) then self:on_scroll(-3); return true end
	if pt_in(x, y, r.btn_down) then self:on_scroll(3); return true end

	-- Inline expanded action bar clicks (strictly using Yoga rects clipped inside list_body)
	local body <const> = r.list_body
	if pt_in(x, y, body) then
		local ev <const> = self._exp_vm()
		if ev.vis_idx > 0 and ev.item and pt_in(x, y, r.inv_exp_box) then
			local it <const> = ev.item
			if ev.has_stepper then
				if pt_in(x, y, r.inv_qm) then
					self._set_qty(math_max(1, self._qty() - 1))
					return true
				end
				if pt_in(x, y, r.inv_qp) then
					self._set_qty(math_min(it.quan or 1, self._qty() + 1))
					return true
				end
				if pt_in(x, y, r.inv_qh) then
					self._set_qty(math_max(1, (it.quan or 1) // 2))
					return true
				end
				if pt_in(x, y, r.inv_qa) then
					self._set_qty(it.quan or 1)
					return true
				end
			end
			if pt_in(x, y, r.inv_pin) then
				if quickbar:is_pinned("item", it.o_id) then
					quickbar:unpin("item", it.o_id)
				else
					quickbar:pin("item", it.o_id, self._layout.compact() and 4 or 5)
				end
				return true
			end
			for i = 1, ev.act_n do
				if pt_in(x, y, r[ACT_IDS[i]]) then
					local ab <const> = ev.acts[i]
					local cnt <const> = (it.quan and it.quan > 1 and ab.id == 16) and self._qty() or 0
					self:close()
					session:do_inv_action(it.o_id, ab.id, cnt)
					return true
				end
			end
			return true
		end

		-- Item rows click -> toggle inline expand directly under clicked row!
		local p <const> = self._page()
		for i = 1, p.count do
			local rr <const> = r[ROW_IDS[i]]
			if rr and rr.w > 0 and pt_in(x, y, rr) then
				local it <const> = p.items[p.scroll + i]
				if it then
					if self._sel_oid() == it.o_id then
						self._set_sel_oid(nil)
					else
						S.begin_batch()
						self._set_sel_oid(it.o_id)
						self._set_qty(it.quan or 1)
						S.end_batch()
					end
				end
				return true
			end
		end
	end
	return true
end

function InventoryDrawer:draw(batch, ctx, hover_x, hover_y, ui_font, _quickbar)
	if not self.open_sig() then return end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 then return end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local touch <const> = self._layout.touch_ui()
	local compact <const> = self._layout.compact()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	-- Header: Title + Carry bar + Codex button + geometrically centered Close 'x'
	local vm <const> = self._vm()
	if r.title and r.title.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, vm.title, r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end
	if r.carry_bar and r.carry_bar.w > 0 then
		local cb <const> = r.carry_bar
		local col <const> = vm.carry_frac > 0.85 and pui.RED or (vm.carry_frac > 0.65 and pui.AMBER or pui.JADE)
		pui.bar(batch, cb.x, cb.y + 4, cb.w, cb.h - 8, vm.carry_frac, col, pui.TROUGH, pui.TRIM)
		pui.shadow_text(batch, ctx, ui_font, 9, vm.carry_txt, cb.x + 2, cb.y, cb.w - 4, cb.h, pui.TXT, pui.INK, ALIGN_CV)
	end
	pui.btn(batch, ctx, ui_font, 10, r.btn_codex, vm.codex_lbl, false, pt_in(hover_x, hover_y, r.btn_codex), false, false, "eye")
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	-- 14 Standard Worn Slots (2x7 grid) + Dual-Wield / Iron Ball & Chain badges
	local worn_map <const> = self._worn_map()
	local sel_oid <const> = self._sel_oid()
	for i = 1, 14 do
		local rw <const> = r["ws_" .. i]
		if rw and rw.w > 0 then
			local ws <const> = WORN_SLOTS[i]
			local it <const> = worn_map[i]
			local hov <const> = pt_in(hover_x, hover_y, rw)
			local is_sel <const> = it and it.o_id == sel_oid
			local bg <const> = is_sel and 0xff324486 or (it and 0xff1c2648 or pui.TROUGH)
			local rim <const> = is_sel and pui.GOLD_HI or (it and (it.buc == -1 and pui.RED or pui.GOLD_DK) or pui.TRIM)
			batch:add(quad(rw.w, rw.h, bg), rw.x, rw.y)
			draw_mod.border(batch, rw.x, rw.y, rw.w, rw.h, hov and pui.GOLD_HI or rim)
			if it then
				local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
				icons.draw(batch, icons.oclass_key(it.oclass, c_flg), rw.x + 2, rw.y, 16, rw.h, 1)
				if rw.w >= 46 then
					pui.shadow_text(batch, ctx, ui_font, 9, lang.t(ws.key), rw.x + 20, rw.y, rw.w - 22, rw.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				end
			else
				pui.shadow_text(batch, ctx, ui_font, 9, lang.t(ws.key), rw.x + 2, rw.y, rw.w - 4, rw.h, pui.DIM, pui.INK, ALIGN_CV)
			end
		end
	end

	if vm.twoweap or vm.ball_chain then
		local rb <const> = r.worn_extra
		if rb and rb.w > 0 then
			local bx = rb.x
			if vm.twoweap then
				pui.badge(batch, ctx, ui_font, 10, bx, rb.y, 56, rb.h, lang.t("inv.twoweap"), pui.CYAN_BG, pui.CYAN, pui.TXT)
				bx = bx + 60
			end
			if vm.ball_chain then
				pui.badge(batch, ctx, ui_font, 10, bx, rb.y, 78, rb.h, lang.t("inv.ball_chain"), pui.RED_BG, pui.RED, pui.TXT)
			end
		end
	end

	-- 2-Row 12-Category Filter Grid
	local cur_cat <const> = self._cat()
	for i = 1, #CATS do
		local rc <const> = r["cat_" .. i]
		if rc and rc.w > 0 then
			local active <const> = (CATS[i].id == cur_cat)
			pui.btn(batch, ctx, ui_font, 10, rc, lang.t(CATS[i].key), false, pt_in(hover_x, hover_y, rc), active)
		end
	end

	-- Scrollable Item List with Yoga-Mounted Inline Expanding Action Bar
	local body <const> = r.list_body
	local p <const> = self._page()
	local ev <const> = self._exp_vm()
	local qty <const> = self._qty()

	batch:add(matclip.rect(body.w, body.h), body.x, body.y)
	if p.total == 0 then
		pui.shadow_text(batch, ctx, ui_font, 12, lang.t("inv.empty"), body.x, body.y + 12, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
	else
		for i = 1, p.count do
			local it <const> = p.items[p.scroll + i]
			local rr <const> = r[ROW_IDS[i]]
			if not it or not rr or rr.w <= 0 or rr.y >= body.y + body.h then break end
			local is_sel <const> = (it.o_id == sel_oid)
			local hov <const> = pt_in(hover_x, hover_y, rr)
			local bg <const> = is_sel and 0xff283868 or (hov and 0xff1e2a50 or (i % 2 == 0 and 0xff121932 or 0xff161e3c))
			batch:add(quad(rr.w, rr.h - 1, bg), rr.x, rr.y)
			if is_sel then
				draw_mod.border(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.GOLD_HI)
			end

			local xcur = rr.x + 6
			-- Desktop-only subtle invlet (STRICTLY omitted on touch_ui!)
			if not touch and it.letter and it.letter ~= "" then
				pui.shadow_text(batch, ctx, ui_font, 10, it.letter, xcur, rr.y, 12, rr.h, pui.DIM, pui.INK, ALIGN_CV)
				xcur = xcur + 14
			end
			-- 16x16 item pixel icon
			local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
			icons.draw(batch, icons.oclass_key(it.oclass, c_flg), xcur, rr.y, 18, rr.h, 1)
			xcur = xcur + 22

			-- Right-side tags (cursed/blessed/worn/unpaid/lit/poison/eroded + weight)
			local rx = rr.x + rr.w - 6
			local wt_str <const> = string_format("%dw", it.weight or 0)
			local wt_w <const> = 28
			rx = rx - wt_w
			pui.shadow_text(batch, ctx, ui_font, 10, wt_str, rx, rr.y, wt_w, rr.h, pui.DIM, pui.INK, ALIGN_RV)

			local function draw_tag(lbl, bgc, rimc, fgc)
				local tw <const> = math_max(20, ctx:ui_text_width(lbl, 9) + 8)
				rx = rx - tw - 3
				pui.badge(batch, ctx, ui_font, 9, rx, rr.y + ((rr.h - 16) // 2), tw, 16, lbl, bgc, rimc, fgc)
			end
			local fl <const> = it.flags or 0
			if (fl & 8) ~= 0 then draw_tag(lang.t("inv.tag.unpaid"), pui.AMBER_BG, pui.GOLD, pui.GOLD_HI) end
			if it.buc == -1 then draw_tag(lang.t("inv.tag.cursed"), pui.RED_BG, pui.RED, 0xffffe6e8)
			elseif it.buc == 1 then draw_tag(lang.t("inv.tag.blessed"), pui.JADE_BG, pui.JADE, 0xffd8fff0) end
			if (it.worn_mask or 0) ~= 0 then draw_tag(lang.t("inv.tag.worn"), pui.CYAN_BG, pui.CYAN, pui.TXT) end
			if (fl & 4) ~= 0 then draw_tag(lang.t("inv.tag.lit"), pui.AMBER_BG, pui.AMBER, pui.GOLD_HI) end
			if (fl & 2) ~= 0 then draw_tag(lang.t("inv.tag.poison"), pui.JADE_BG, pui.JADE, pui.TXT) end
			if ((it.erode1 or 0) + (it.erode2 or 0)) > 0 then draw_tag(lang.t("inv.tag.eroded"), pui.AMBER_BG, pui.AMBER, pui.TXT) end

			-- Localized item name
			local name_w <const> = math_max(40, rx - xcur - 4)
			local name_col <const> = it.buc == -1 and 0xffffb8bc or (it.buc == 1 and 0xffd8fff0 or pui.TXT)
			batch:add(matclip.rect(name_w, rr.h), xcur, rr.y)
			pui.shadow_text(batch, ctx, ui_font, compact and 11 or 12, L.item(it.name), xcur, rr.y, name_w, rr.h, name_col, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		end

		-- Yoga-mounted inline expanding action bar directly beneath selected row
		if ev.vis_idx > 0 and ev.item and r.inv_exp_box and r.inv_exp_box.w > 0 then
			local eb <const> = r.inv_exp_box
			batch:add(quad(eb.w, eb.h, 0xff0d1328), eb.x, eb.y)
			draw_mod.border(batch, eb.x, eb.y, eb.w, eb.h, pui.GOLD_DK)

			if ev.cursed_worn and r.inv_cursed and r.inv_cursed.w > 0 then
				local rc <const> = r.inv_cursed
				pui.shadow_text(batch, ctx, ui_font, 10, lang.t("inv.cursed_warn"), rc.x, rc.y, rc.w, rc.h, pui.RED, pui.INK, ALIGN_LV)
			end
			if ev.has_stepper then
				pui.icon_btn(batch, r.inv_qm, "minus", true, pt_in(hover_x, hover_y, r.inv_qm))
				local qtxt <const> = string_format("%d / %d", qty, ev.item.quan or 1)
				pui.shadow_text(batch, ctx, ui_font, 11, qtxt, r.inv_qtxt.x, r.inv_qtxt.y, r.inv_qtxt.w, r.inv_qtxt.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
				pui.icon_btn(batch, r.inv_qp, "plus", true, pt_in(hover_x, hover_y, r.inv_qp))
				pui.btn(batch, ctx, ui_font, 10, r.inv_qh, lang.t("prompt.half"), false, pt_in(hover_x, hover_y, r.inv_qh))
				pui.btn(batch, ctx, ui_font, 10, r.inv_qa, lang.t("prompt.all"), false, pt_in(hover_x, hover_y, r.inv_qa))
			end
			for ai = 1, ev.act_n do
				local ab <const> = ev.acts[ai]
				local ar <const> = r[ACT_IDS[ai]]
				if ar and ar.w > 0 then
					pui.btn(batch, ctx, ui_font, 10, ar, ab.label, ab.primary and ai == 1, pt_in(hover_x, hover_y, ar))
				end
			end
			if r.inv_pin and r.inv_pin.w > 0 then
				pui.btn(batch, ctx, ui_font, 10, r.inv_pin, ev.pin_lbl, false, pt_in(hover_x, hover_y, r.inv_pin), ev.pinned)
			end
		end
	end
	batch:add(matclip.rect())

	-- Gold scrollbar
	pui.scrollbar(batch, body.x + body.w - 6, body.y, 6, body.h, p.scroll, p.count, p.total)

	-- Footer scroll buttons
	if p.total > p.count then
		pui.icon_btn(batch, r.btn_up, "tri_up", true, pt_in(hover_x, hover_y, r.btn_up))
		pui.icon_btn(batch, r.btn_down, "tri_down", true, pt_in(hover_x, hover_y, r.btn_down))
		if r.scroll_lbl and r.scroll_lbl.w > 0 then
			local info <const> = lang.t("modal.scroll_info_s", { top = p.scroll + 1, bottom = math_min(p.total, p.scroll + p.count), total = p.total })
			pui.shadow_text(batch, ctx, ui_font, 10, info, r.scroll_lbl.x, r.scroll_lbl.y, r.scroll_lbl.w, r.scroll_lbl.h, pui.SUB, pui.INK, ALIGN_LV)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, quickbar, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 14), InventoryDrawer)
	self._layout = layout
	self.open_sig = open_sig
	self._set_open = set_open
	self._drag_acc = 0

	local cat_sig <const>, set_cat <const> = S.signal("all")
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_oid_sig <const>, set_sel_oid <const> = S.signal(nil)
	local qty_sig <const>, set_qty <const> = S.signal(1)
	self._cat = cat_sig; self._set_cat = set_cat
	self._set_scroll = set_scroll
	self._sel_oid = sel_oid_sig; self._set_sel_oid = set_sel_oid
	self._qty = qty_sig; self._set_qty = set_qty

	local worn_map <const> = S.memo(function()
		local inv <const> = session.inv_sig()
		local map <const> = table_create(14, 0)
		if not inv then return map end
		for i = 1, #inv do
			local it <const> = inv[i]
			local wm <const> = it.worn_mask or 0
			if wm ~= 0 then
				for si = 1, 14 do
					if (wm & (1 << WORN_SLOTS[si].bit)) ~= 0 and not map[si] then
						map[si] = it
					end
				end
			end
		end
		return map
	end)
	self._worn_map = worn_map

	local filtered <const> = S.memo(function()
		local inv <const> = session.inv_sig()
		if not inv then return {} end
		local cid <const> = cat_sig()
		if cid == "all" then return inv end
		local oc_set = nil
		for i = 1, #CATS do
			if CATS[i].id == cid then oc_set = CATS[i].oc; break end
		end
		if not oc_set then return inv end
		local out <const> = {}
		local n = 0
		for i = 1, #inv do
			if oc_set[inv[i].oclass] then
				n = n + 1
				out[n] = inv[i]
			end
		end
		return out
	end)

	local modal_w <const> = S.memo(function()
		return math_min(layout.compact() and 378 or 640, layout.vw_sig() - (layout.compact() and 10 or 40))
	end)
	local modal_h <const> = S.memo(function()
		return math_min(layout.compact() and 540 or 540, layout.vh_sig() - (layout.compact() and 14 or 44))
	end)
	local row_h_sig <const> = S.memo(function() return layout.compact() and 30 or 32 end)

	local page <const> = S.memo(function()
		local items <const> = filtered()
		local total <const> = #items
		local row_h <const> = row_h_sig()
		local approx_body <const> = math_max(90, modal_h() - (layout.compact() and 180 or 196))
		local vis <const> = math_max(2, math_min(MAX_ROWS, math_floor(approx_body / row_h)))
		local max_sc <const> = math_max(0, total - vis)
		local sc <const> = math_max(0, math_min(max_sc, scroll_sig()))
		return { items = items, total = total, scroll = sc, count = math_min(vis, total - sc), max_scroll = max_sc }
	end)
	self._page = page

	local exp_vm <const> = S.memo(function()
		if not open_sig() then return EMPTY_EXP end
		local sel_oid <const> = sel_oid_sig()
		if not sel_oid then return EMPTY_EXP end
		local p <const> = page()
		local vis_idx = 0
		local sel_item = nil
		for i = 1, p.count do
			local it <const> = p.items[p.scroll + i]
			if it and it.o_id == sel_oid then
				vis_idx = i
				sel_item = it
				break
			end
		end
		if vis_idx == 0 or not sel_item then return EMPTY_EXP end
		local _ <const> = lang.current()
		local _pins <const> = quickbar and quickbar.pins_sig() or nil
		local mask <const> = sel_item.actions_mask or 0
		local acts <const> = table_create(MAX_ACT_BTNS, 0)
		local act_n = 0
		for ai = 1, #INV_ACTS do
			local a <const> = INV_ACTS[ai]
			if (mask & (1 << a.id)) ~= 0 and act_n < MAX_ACT_BTNS then
				local lbl <const> = lang.t(a.key)
				local bw <const> = math_max(46, ctx:ui_text_width(lbl, 10) + 14)
				act_n = act_n + 1
				acts[act_n] = { id = a.id, label = lbl, primary = a.primary, w = bw }
			end
		end
		local pinned <const> = quickbar and (quickbar:is_pinned("item", sel_item.o_id) ~= nil) or false
		local pin_lbl <const> = lang.t(pinned and "inv.act.unpin" or "inv.act.pin")
		local pin_w <const> = math_max(54, ctx:ui_text_width(pin_lbl, 10) + 14)
		local cursed_worn <const> = (sel_item.buc == -1) and ((sel_item.worn_mask or 0) ~= 0)
		local has_stepper <const> = (sel_item.quan or 1) > 1
		-- Match Yoga Row(wrap="wrap", gap=4) inside inv_exp_box (list_w = modal_w - 20 - 10, inner = list_w - 16)
		local inner_w <const> = math_max(80, modal_w() - 46)
		local sim_x = 0
		local act_rows = 1
		for ai = 1, act_n do
			local bw <const> = acts[ai].w
			if sim_x > 0 and sim_x + bw > inner_w then
				sim_x = 0
				act_rows = act_rows + 1
			end
			sim_x = sim_x + bw + 4
		end
		if sim_x > 0 and sim_x + pin_w > inner_w then
			act_rows = act_rows + 1
		end
		local exp_h <const> = 10 + act_rows * 24 + (act_rows - 1) * 4 + (cursed_worn and 20 or 0) + (has_stepper and 26 or 0)
		return {
			vis_idx = vis_idx,
			item = sel_item,
			acts = acts,
			act_n = act_n,
			cursed_worn = cursed_worn,
			has_stepper = has_stepper,
			pinned = pinned,
			pin_lbl = pin_lbl,
			pin_w = pin_w,
			exp_h = exp_h,
			exp_top = vis_idx * row_h_sig(),
		}
	end)
	self._exp_vm = exp_vm

	local vm <const> = S.memo(function()
		local _ <const> = lang.current()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world
		local h <const> = w and w.hero
		local cw <const> = h and h.carry_wt or 0
		local cm <const> = math_max(1, h and h.carry_max or 1000)
		local sf <const> = h and h.state_flags or 0
		return {
			title = lang.t("inv.title"),
			codex_lbl = lang.t("inv.discoveries"),
			carry_frac = math_min(1, cw / cm),
			carry_txt = string_format("%s %d/%d", lang.t("hud.carry"), cw, cm),
			twoweap = (sf & 1) ~= 0,
			ball_chain = (sf & 512) ~= 0,
		}
	end)
	self._vm = vm

	local ws_row1, ws_row2 = table_create(7, 0), table_create(7, 0)
	for i = 1, 7 do
		ws_row1[i] = Box { id = "ws_" .. i, flex = 1, height = 24 }
		ws_row2[i] = Box { id = "ws_" .. (i + 7), flex = 1, height = 24 }
	end
	local cat_row1, cat_row2 = table_create(6, 0), table_create(6, 0)
	for i = 1, 6 do
		cat_row1[i] = Box { id = "cat_" .. i, flex = 1, height = 22 }
		cat_row2[i] = Box { id = "cat_" .. (i + 6), flex = 1, height = 22 }
	end

	local ws1_p = { width = "100%", height = 24, gap = 3 }
	local ws2_p = { width = "100%", height = 24, gap = 3 }
	for i = 1, 7 do ws1_p[i] = ws_row1[i]; ws2_p[i] = ws_row2[i] end

	local c1_p = { width = "100%", height = 22, gap = 3 }
	local c2_p = { width = "100%", height = 22, gap = 3 }
	for i = 1, 6 do c1_p[i] = cat_row1[i]; c2_p[i] = cat_row2[i] end

	-- Yoga-mounted action buttons inside inline expanded bar
	local acts_wrap_props <const> = {
		width = "100%",
		wrap = "wrap",
		gap = 4,
	}
	for i = 1, MAX_ACT_BTNS do
		local idx <const> = i
		acts_wrap_props[i] = Box {
			id = ACT_IDS[i],
			width = S.memo(function()
				local ev <const> = exp_vm()
				return (idx <= ev.act_n and ev.acts[idx].w) or 0
			end),
			height = 24,
			display = S.memo(function() return idx <= exp_vm().act_n and "flex" or "none" end),
		}
	end
	acts_wrap_props[MAX_ACT_BTNS + 1] = Box {
		id = "inv_pin",
		width = S.memo(function() return exp_vm().pin_w end),
		height = 24,
	}

	local list_body_props <const> = {
		id = "list_body",
		width = "100%",
		flex = 1,
		padding = "0 10 0 0",
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		list_body_props[i] = Box {
			id = ROW_IDS[i],
			width = "100%",
			height = row_h_sig,
			margin = S.memo(function()
				local ev <const> = exp_vm()
				if ev.vis_idx == idx and ev.exp_h > 0 then
					return "0 0 " .. (ev.exp_h + 2) .. " 0"
				end
				return "0 0 0 0"
			end),
			display = S.memo(function() return idx <= page().count and "flex" or "none" end),
		}
	end
	list_body_props[MAX_ROWS + 1] = Column {
		id = "inv_exp_box",
		position = "absolute",
		left = 0,
		right = 10,
		top = S.memo(function() return exp_vm().exp_top end),
		padding = "5 8 5 8",
		gap = 4,
		display = S.memo(function() return exp_vm().vis_idx > 0 and "flex" or "none" end),
		Box {
			id = "inv_cursed",
			width = "100%",
			height = 16,
			display = S.memo(function() return exp_vm().cursed_worn and "flex" or "none" end),
		},
		Row {
			width = "100%",
			height = 22,
			gap = 4,
			alignItems = "center",
			display = S.memo(function() return exp_vm().has_stepper and "flex" or "none" end),
			Box { id = "inv_qm", width = 24, height = 22 },
			Box { id = "inv_qtxt", width = 54, height = 22 },
			Box { id = "inv_qp", width = 24, height = 22 },
			Box { id = "inv_qh", width = 38, height = 22 },
			Box { id = "inv_qa", width = 42, height = 22 },
		},
		Row(acts_wrap_props),
	}

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column {
			id = "modal",
			width = modal_w, height = modal_h,
			padding = "8 10 8 10", gap = 5,
			-- Header
			Row {
				width = "100%", height = 26, gap = 6, alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box { id = "carry_bar", width = S.memo(function() return layout.compact() and 90 or 124 end), height = "100%" },
				Box { id = "btn_codex", width = S.memo(function() return layout.compact() and 64 or 78 end), height = 24 },
				Box { id = "btn_close", width = 26, height = 26 },
			},
			-- 14 Worn Equipment Slots (2x7)
			Row(ws1_p),
			Row(ws2_p),
			Box {
				id = "worn_extra", width = "100%", height = 18,
				display = S.memo(function() return (vm().twoweap or vm().ball_chain) and "flex" or "none" end),
			},
			-- 12 Category Filters (2x6)
			Row(c1_p),
			Row(c2_p),
			-- Scrollable Item List (Yoga-mounted rows + inline expanding action bar)
			Column(list_body_props),
			-- Footer scroll bar
			Row {
				width = "100%", height = 24, gap = 4, alignItems = "center",
				display = S.memo(function() return page().total > page().count and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = 24 },
				Box { id = "btn_down", width = 26, height = 24 },
				Box { id = "scroll_lbl", flex = 1, height = "100%" },
			},
		},
	}

	local ready <const> = S.memo(function()
		return open_sig() and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
