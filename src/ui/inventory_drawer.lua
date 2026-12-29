-- InventoryDrawer: complete 14-slot (2x7) worn equipment bar + Dual-Wield & Iron Ball/Chain
-- badges, balanced 2-row 18-class category filter + Codex button, 16x16 pixel item icons,
-- condition tags, pure Yoga-flow item rows + inline expanding iactions bar + stack count stepper
-- (1/2, All, -, +) directly under the selected row (zero absolute-position height guessing!),
-- inline cursed/blocked-armor warning, quickbar-full toast, and ZERO a..z on touch_ui.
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
local PROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do
	ROW_IDS[i] = "inv_row_" .. i
	PROW_IDS[i] = "inv_prow_" .. i
end
local ACT_IDS <const> = table_create(MAX_ACT_BTNS, 0)
for i = 1, MAX_ACT_BTNS do ACT_IDS[i] = "inv_act_" .. i end

local EMPTY_EXP <const> = {
	vis_idx = 0,
	item = nil,
	acts = {},
	act_n = 0,
	warn_msg = nil,
	has_stepper = false,
	pinned = false,
	pin_lbl = "",
	pin_w = 50,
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

function InventoryDrawer:_row_rect(i, ev)
	local r <const> = self._rects
	if ev.vis_idx > 0 and i > ev.vis_idx then
		return r[PROW_IDS[i]]
	end
	return r[ROW_IDS[i]]
end

function InventoryDrawer:on_scroll(delta)
	local p <const> = self._page()
	local nsc <const> = math_max(0, math_min(p.max_scroll, p.scroll + delta))
	S.begin_batch()
	if self._short_focus() and self._sel_oid() ~= nil then
		self._set_sel_oid(nil)
	end
	self._set_scroll(nsc)
	S.end_batch()
end

function InventoryDrawer:on_touch_drag(dy)
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 26)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
end

function InventoryDrawer:reset_drag()
	self._drag_acc = 0
end

function InventoryDrawer:_select_item(it, abs_idx)
	S.begin_batch()
	self._set_sel_oid(it.o_id)
	self._set_qty(it.quan or 1)
	S.end_batch()
	if abs_idx and not self._short_focus() then
		local p <const> = self._page()
		local new_sc = p.scroll
		if abs_idx <= new_sc then
			new_sc = math_max(0, abs_idx - 1)
		elseif abs_idx - new_sc > p.max_vis_idx then
			new_sc = math_min(p.max_scroll, abs_idx - p.max_vis_idx)
		end
		if new_sc ~= p.scroll then
			self._set_scroll(new_sc)
		end
	end
end

function InventoryDrawer:handle_click(x, y, session, quickbar, on_open_codex, on_toast)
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

	-- 14 worn slots click -> switch to All if needed and select equipped item in view
	local worn_map <const> = self._worn_map()
	for i = 1, 14 do
		if pt_in(x, y, r["ws_" .. i]) then
			local it <const> = worn_map[i]
			if it then
				local inv <const> = session.inv_sig() or {}
				local abs_idx = 1
				for k = 1, #inv do
					if inv[k].o_id == it.o_id then abs_idx = k; break end
				end
				S.begin_batch()
				self._set_cat("all")
				self._set_scroll(math_max(0, abs_idx - 1))
				S.end_batch()
				self:_select_item(it, abs_idx)
			end
			return true
		end
	end

	-- 12 category filter buttons (hidden in short-screen focus mode while expanded)
	if not (self._short_focus() and self._exp_vm().vis_idx > 0) then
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
	end

	-- Scroll buttons
	if pt_in(x, y, r.btn_up) then self:on_scroll(-math_max(1, self._page().count - 1)); return true end
	if pt_in(x, y, r.btn_down) then self:on_scroll(math_max(1, self._page().count - 1)); return true end

	-- Pure Yoga-flow item rows & inline expanded action bar clicks (strictly clipped to list_body)
	local body <const> = r.list_body
	if pt_in(x, y, body) then
		local ev <const> = self._exp_vm()
		if ev.vis_idx > 0 and ev.item and r.inv_exp_box and pt_in(x, y, r.inv_exp_box) then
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
				local vis_slots <const> = self._layout.compact() and 4 or 5
				if quickbar:is_pinned("item", it.o_id, vis_slots) then
					quickbar:unpin("item", it.o_id)
				else
					local slot_i <const> = quickbar:pin("item", it.o_id, vis_slots)
					if not slot_i and on_toast then
						on_toast(lang.t("qb.full"))
					end
				end
				return true
			end
			for i = 1, ev.act_n do
				if pt_in(x, y, r[ACT_IDS[i]]) then
					local ab <const> = ev.acts[i]
					-- Pass stepper quantity for BOTH Drop (16) and Split (28)!
					local cnt <const> = (it.quan and it.quan > 1 and (ab.id == 16 or ab.id == 28)) and self._qty() or 0
					self:close()
					session:do_inv_action(it.o_id, ab.id, cnt)
					return true
				end
			end
			return true
		end

		local p <const> = self._page()
		local sfocus <const> = self._short_focus() and ev.vis_idx > 0
		for i = 1, p.count do
			if (not sfocus) or i == ev.vis_idx then
				local rr <const> = self:_row_rect(i, ev)
				if rr and rr.w > 0 and pt_in(x, y, rr) then
					local it <const> = p.items[p.scroll + i]
					if it then
						if self._sel_oid() == it.o_id then
							self._set_sel_oid(nil)
						else
							self:_select_item(it, p.scroll + i)
						end
					end
					return true
				end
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
	local short <const> = self._short_focus()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, not short, false)

	-- Header: Title + Carry bar + Codex button + geometrically centered Close 'x'
	local vm <const> = self._vm()
	if r.title and r.title.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, compact and 12 or 14, vm.title, r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end
	if r.carry_bar and r.carry_bar.w > 0 then
		local cb <const> = r.carry_bar
		local col <const> = vm.carry_frac > 0.85 and pui.RED or (vm.carry_frac > 0.65 and pui.AMBER or pui.JADE)
		pui.bar(batch, cb.x, cb.y + 3, cb.w, cb.h - 6, vm.carry_frac, col, pui.TROUGH, pui.TRIM)
		pui.shadow_text(batch, ctx, ui_font, 9, vm.carry_txt, cb.x + 2, cb.y, cb.w - 4, cb.h, pui.TXT, pui.INK, ALIGN_CV)
	end
	pui.btn(batch, ctx, ui_font, 10, r.btn_codex, vm.codex_lbl, false, pt_in(hover_x, hover_y, r.btn_codex), false, false, "eye")
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	-- 14 Standard Worn Slots (2x7 grid) — 2-pass batched (quads+icons first, single-pass text second)
	local worn_map <const> = self._worn_map()
	local sel_oid <const> = self._sel_oid()
	for i = 1, 14 do
		local rw <const> = r["ws_" .. i]
		if rw and rw.w > 0 then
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
			end
		end
	end
	for i = 1, 14 do
		local rw <const> = r["ws_" .. i]
		if rw and rw.w > 0 then
			local ws <const> = WORN_SLOTS[i]
			local it <const> = worn_map[i]
			if it then
				if rw.w >= 46 then
					batch:add(ctx:make_text(ui_font, 9, pui.GOLD_HI, ALIGN_LV, lang.t(ws.key), rw.w - 22, rw.h), rw.x + 20, rw.y)
				end
			else
				batch:add(ctx:make_text(ui_font, 9, pui.DIM, ALIGN_CV, lang.t(ws.key), rw.w - 4, rw.h), rw.x + 2, rw.y)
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

	local ev <const> = self._exp_vm()
	local sfocus <const> = short and ev.vis_idx > 0

	-- 2-Row 12-Category Filter Grid (2-pass batched; temporarily collapsed during short-screen item expansion so actions have full height!)
	if not sfocus then
		local cur_cat <const> = self._cat()
		for i = 1, #CATS do
			local rc <const> = r["cat_" .. i]
			if rc and rc.w > 0 then
				local active <const> = (CATS[i].id == cur_cat)
				local hov <const> = pt_in(hover_x, hover_y, rc)
				pui.btn_chrome(batch, rc, false, hov, active, false)
			end
		end
		for i = 1, #CATS do
			local rc <const> = r["cat_" .. i]
			if rc and rc.w > 0 then
				local active <const> = (CATS[i].id == cur_cat)
				local hov <const> = pt_in(hover_x, hover_y, rc)
				batch:add(ctx:make_text(ui_font, short and 9 or 10, (active or hov) and pui.GOLD_HI or pui.TXT, ALIGN_CV, lang.t(CATS[i].key), rc.w - 4, rc.h), rc.x + 2, rc.y)
			end
		end
	end

	-- Scrollable Item List with Pure Yoga-Flow Inline Expanding Action Bar
	local body <const> = r.list_body
	local p <const> = self._page()
	local qty <const> = self._qty()

	batch:add(matclip.rect(body.w, body.h), body.x, body.y)
	if p.total == 0 then
		pui.shadow_text(batch, ctx, ui_font, 12, lang.t("inv.empty"), body.x, body.y + 12, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
	else
		-- Pass 1: all visible row backgrounds + icons + tag pill rects + expanded bar button chromes (0 quad/text interleaving!)
		local tag_buf <const> = self._tag_buf
		local tag_n = 0
		local row_rx <const> = self._row_rx
		for i = 1, p.count do
			if (not sfocus) or i == ev.vis_idx then
				local it <const> = p.items[p.scroll + i]
				local rr <const> = self:_row_rect(i, ev)
				if it and rr and rr.w > 0 and rr.y < body.y + body.h then
					local is_sel <const> = (it.o_id == sel_oid)
					local hov <const> = pt_in(hover_x, hover_y, rr)
					local bg <const> = is_sel and 0xff283868 or (hov and 0xff1e2a50 or (i % 2 == 0 and 0xff121932 or 0xff161e3c))
					batch:add(quad(rr.w, rr.h - 1, bg), rr.x, rr.y)
					if is_sel then
						draw_mod.border(batch, rr.x, rr.y, rr.w, rr.h - 1, pui.GOLD_HI)
					end
					local ix <const> = rr.x + 6 + ((not touch and it.letter and it.letter ~= "") and 14 or 0)
					local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
					icons.draw(batch, icons.oclass_key(it.oclass, c_flg), ix, rr.y, 18, rr.h, 1)

					local rx = rr.x + rr.w - 34
					local ty <const> = rr.y + ((rr.h - 15) // 2)
					local function push_tag(lbl, bgc, rimc, fgc)
						local tw <const> = math_max(18, ctx:ui_text_width(lbl, 9) + 6)
						rx = rx - tw - 2
						batch:add(quad(tw, 15, bgc), rx, ty)
						draw_mod.border(batch, rx, ty, tw, 15, rimc)
						tag_buf[tag_n + 1] = rx + 1
						tag_buf[tag_n + 2] = ty
						tag_buf[tag_n + 3] = tw - 2
						tag_buf[tag_n + 4] = lbl
						tag_buf[tag_n + 5] = fgc
						tag_n = tag_n + 5
					end
					local fl <const> = it.flags or 0
					if (fl & 8) ~= 0 then push_tag(lang.t("inv.tag.unpaid"), pui.AMBER_BG, pui.GOLD, pui.GOLD_HI) end
					if it.buc == -1 then push_tag(lang.t("inv.tag.cursed"), pui.RED_BG, pui.RED, 0xffffe6e8)
					elseif it.buc == 1 then push_tag(lang.t("inv.tag.blessed"), pui.JADE_BG, pui.JADE, 0xffd8fff0) end
					if (it.worn_mask or 0) ~= 0 then push_tag(lang.t("inv.tag.worn"), pui.CYAN_BG, pui.CYAN, pui.TXT) end
					if (fl & 4) ~= 0 then push_tag(lang.t("inv.tag.lit"), pui.AMBER_BG, pui.AMBER, pui.GOLD_HI) end
					if (fl & 2) ~= 0 then push_tag(lang.t("inv.tag.poison"), pui.JADE_BG, pui.JADE, pui.TXT) end
					if ((it.erode1 or 0) + (it.erode2 or 0)) > 0 then push_tag(lang.t("inv.tag.eroded"), pui.AMBER_BG, pui.AMBER, pui.TXT) end
					row_rx[i] = rx
				end
			end
		end
		local has_exp <const> = ev.vis_idx > 0 and ev.item and r.inv_exp_box and r.inv_exp_box.w > 0
		if has_exp then
			local eb <const> = r.inv_exp_box
			batch:add(quad(eb.w, eb.h, 0xff0d1328), eb.x, eb.y)
			draw_mod.border(batch, eb.x, eb.y, eb.w, eb.h, pui.GOLD_DK)
			if ev.has_stepper then
				pui.icon_btn(batch, r.inv_qm, "minus", true, pt_in(hover_x, hover_y, r.inv_qm))
				pui.icon_btn(batch, r.inv_qp, "plus", true, pt_in(hover_x, hover_y, r.inv_qp))
				pui.btn_chrome(batch, r.inv_qh, false, pt_in(hover_x, hover_y, r.inv_qh), false, false)
				pui.btn_chrome(batch, r.inv_qa, false, pt_in(hover_x, hover_y, r.inv_qa), false, false)
			end
			for ai = 1, ev.act_n do
				local ab <const> = ev.acts[ai]
				local ar <const> = r[ACT_IDS[ai]]
				if ar and ar.w > 0 then
					pui.btn_chrome(batch, ar, ab.primary and ai == 1, pt_in(hover_x, hover_y, ar), false, false)
				end
			end
			if r.inv_pin and r.inv_pin.w > 0 then
				pui.btn_chrome(batch, r.inv_pin, false, pt_in(hover_x, hover_y, r.inv_pin), ev.pinned, false)
			end
		end

		-- Pass 2: all visible row text, tag labels & expanded action labels in ONE contiguous text run!
		local row_fs <const> = short and 10 or (compact and 11 or 12)
		for i = 1, p.count do
			if (not sfocus) or i == ev.vis_idx then
				local it <const> = p.items[p.scroll + i]
				local rr <const> = self:_row_rect(i, ev)
				if it and rr and rr.w > 0 and rr.y < body.y + body.h then
					local xcur = rr.x + 6
					if not touch and it.letter and it.letter ~= "" then
						batch:add(ctx:make_text(ui_font, 10, pui.DIM, ALIGN_CV, it.letter, 12, rr.h), xcur, rr.y)
						xcur = xcur + 14
					end
					xcur = xcur + 22
					batch:add(ctx:make_text(ui_font, 10, pui.DIM, ALIGN_RV, string_format("%dw", it.weight or 0), 28, rr.h), rr.x + rr.w - 34, rr.y)
					local name_w <const> = math_max(36, (row_rx[i] or (rr.x + rr.w - 34)) - xcur - 4)
					local name_col <const> = it.buc == -1 and 0xffffb8bc or (it.buc == 1 and 0xffd8fff0 or pui.TXT)
					batch:add(ctx:make_text(ui_font, row_fs, name_col, ALIGN_LV, L.item(it.name), name_w, rr.h), xcur, rr.y)
				end
			end
		end
		for ti = 1, tag_n, 5 do
			batch:add(ctx:make_text(ui_font, 9, tag_buf[ti + 4], ALIGN_CV, tag_buf[ti + 3], tag_buf[ti + 2], 15), tag_buf[ti], tag_buf[ti + 1])
		end
		if has_exp then
			local bfs <const> = short and 9 or 10
			if ev.warn_msg and r.inv_cursed and r.inv_cursed.w > 0 then
				local rc <const> = r.inv_cursed
				batch:add(ctx:make_text(ui_font, bfs, pui.RED, ALIGN_LV, ev.warn_msg, rc.w, rc.h), rc.x, rc.y)
			end
			if ev.has_stepper then
				local qtxt <const> = string_format("%d / %d", qty, ev.item.quan or 1)
				batch:add(ctx:make_text(ui_font, short and 10 or 11, pui.GOLD_HI, ALIGN_CV, qtxt, r.inv_qtxt.w, r.inv_qtxt.h), r.inv_qtxt.x, r.inv_qtxt.y)
				batch:add(ctx:make_text(ui_font, bfs, pui.TXT, ALIGN_CV, lang.t("prompt.half"), r.inv_qh.w - 4, r.inv_qh.h), r.inv_qh.x + 2, r.inv_qh.y)
				batch:add(ctx:make_text(ui_font, bfs, pui.TXT, ALIGN_CV, lang.t("prompt.all"), r.inv_qa.w - 4, r.inv_qa.h), r.inv_qa.x + 2, r.inv_qa.y)
			end
			for ai = 1, ev.act_n do
				local ab <const> = ev.acts[ai]
				local ar <const> = r[ACT_IDS[ai]]
				if ar and ar.w > 0 then
					local col <const> = (ab.primary and ai == 1) and pui.PRI_TXT or pui.TXT
					batch:add(ctx:make_text(ui_font, bfs, col, ALIGN_CV, ab.label, ar.w - 4, ar.h), ar.x + 2, ar.y)
				end
			end
			if r.inv_pin and r.inv_pin.w > 0 then
				batch:add(ctx:make_text(ui_font, bfs, ev.pinned and pui.GOLD_HI or pui.TXT, ALIGN_CV, ev.pin_lbl, r.inv_pin.w - 4, r.inv_pin.h), r.inv_pin.x + 2, r.inv_pin.y)
			end
		end
	end
	batch:add(matclip.rect())

	if not sfocus then
		pui.scrollbar(batch, body.x + body.w - 6, body.y, 6, body.h, p.scroll, p.count, p.total)
	end

	-- Footer scroll buttons
	if p.max_scroll > 0 or sfocus then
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
	local self <const> = setmetatable(table_create(0, 17), InventoryDrawer)
	self._layout = layout
	self.open_sig = open_sig
	self._set_open = set_open
	self._drag_acc = 0
	self._tag_buf = table_create(120, 0)
	self._row_rx = table_create(MAX_ROWS, 0)

	local cat_sig <const>, set_cat <const> = S.signal("all")
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_oid_sig <const>, set_sel_oid <const> = S.signal(nil)
	local qty_sig <const>, set_qty <const> = S.signal(1)
	self._cat = cat_sig; self._set_cat = set_cat
	self._set_scroll = set_scroll
	self._sel_oid = sel_oid_sig; self._set_sel_oid = set_sel_oid
	self._qty = qty_sig; self._set_qty = set_qty

	local short_focus <const> = S.memo(function() return layout.vh_sig() < 340 end)
	self._short_focus = short_focus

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
		return math_min(540, layout.vh_sig() - (layout.compact() and 12 or 44))
	end)
	local ws_h_sig <const> = S.memo(function() return short_focus() and 17 or 24 end)
	local cat_h_sig <const> = S.memo(function() return short_focus() and 16 or 22 end)
	local hdr_h_sig <const> = S.memo(function() return short_focus() and 22 or 26 end)
	local ftr_h_sig <const> = S.memo(function() return short_focus() and 20 or 24 end)
	local gap_sig <const> = S.memo(function() return short_focus() and 2 or 5 end)
	local row_h_sig <const> = S.memo(function() return short_focus() and 22 or (layout.compact() and 30 or 32) end)
	local act_h_sig <const> = S.memo(function() return short_focus() and 20 or 24 end)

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

	-- Compute expanded item details & exact Yoga-matched height BEFORE page() so max_scroll
	-- always accommodates the expanded bar (qty stepper + wrapped actions + pin + warning) even on the last row!
	local sel_exp <const> = S.memo(function()
		if not open_sig() then return EMPTY_EXP end
		local sel_oid <const> = sel_oid_sig()
		if not sel_oid then return EMPTY_EXP end
		local items <const> = filtered()
		local sel_item = nil
		for i = 1, #items do
			if items[i].o_id == sel_oid then
				sel_item = items[i]
				break
			end
		end
		if not sel_item then return EMPTY_EXP end
		local _ <const> = lang.current()
		local _pins <const> = quickbar and quickbar.pins_sig() or nil
		local short <const> = short_focus()
		local compact <const> = layout.compact()
		local vis_slots <const> = compact and 4 or 5
		local fs <const> = short and 9 or 10
		local mask <const> = sel_item.actions_mask or 0
		local is_wep_class <const> = sel_item.oclass == 2
		local acts <const> = table_create(MAX_ACT_BTNS, 0)
		local act_n = 0
		-- Keep class-specific primary action first; demote non-weapon wield after natural actions.
		local deferred_wield = nil
		for ai = 1, #INV_ACTS do
			local a <const> = INV_ACTS[ai]
			if (mask & (1 << a.id)) ~= 0 and act_n < MAX_ACT_BTNS then
				if a.id == 1 and not is_wep_class then
					deferred_wield = a
				else
					local lbl <const> = lang.t(a.key)
					local bw <const> = math_max(short and 38 or 46, ctx:ui_text_width(lbl, fs) + (short and 10 or 14))
					act_n = act_n + 1
					acts[act_n] = { id = a.id, label = lbl, primary = a.primary, w = bw }
				end
			end
		end
		if deferred_wield and act_n < MAX_ACT_BTNS then
			local lbl <const> = lang.t(deferred_wield.key)
			local bw <const> = math_max(short and 38 or 46, ctx:ui_text_width(lbl, fs) + (short and 10 or 14))
			-- Insert non-weapon wield right before Name/Call/Whatis (after Drop/Split) so natural actions lead.
			local ins = act_n + 1
			for j = 1, act_n do
				local aid <const> = acts[j].id
				if aid == 22 or aid == 23 or aid == 27 then
					ins = j
					break
				end
			end
			for j = act_n, ins, -1 do acts[j + 1] = acts[j] end
			acts[ins] = { id = deferred_wield.id, label = lbl, primary = false, w = bw }
			act_n = act_n + 1
		end
		local pinned <const> = quickbar and (quickbar:is_pinned("item", sel_item.o_id, vis_slots) ~= nil) or false
		local pin_lbl <const> = lang.t(pinned and "inv.act.unpin" or "inv.act.pin")
		local pin_w <const> = math_max(short and 44 or 54, ctx:ui_text_width(pin_lbl, fs) + (short and 10 or 14))

		-- Inline warning: cursed worn item OR outer armor blocking removal (cloak -> suit/shirt, suit -> shirt)
		local wm <const> = sel_item.worn_mask or 0
		local wmap <const> = worn_map()
		local warn_msg = nil
		if sel_item.buc == -1 and wm ~= 0 then
			warn_msg = lang.t("inv.cursed_warn")
		elseif ((wm & (1 << 6)) ~= 0 or (wm & (1 << 7)) ~= 0) and wmap[6] ~= nil then
			warn_msg = lang.t("inv.blocked_cloak")
		elseif (wm & (1 << 7)) ~= 0 and wmap[4] ~= nil then
			warn_msg = lang.t("inv.blocked_armor")
		end

		local has_stepper <const> = (sel_item.quan or 1) > 1
		local exp_gap <const> = short and 3 or 4
		local act_h <const> = act_h_sig()
		local acts_inner_w <const> = math_max(80, modal_w() - (short and 16 or 20) - (short and 0 or 10) - (short and 10 or 16))
		local wrap_rows = 1
		local cur_w = 0
		for ai = 1, act_n do
			local bw <const> = acts[ai].w
			if cur_w == 0 then
				cur_w = bw
			elseif cur_w + exp_gap + bw <= acts_inner_w then
				cur_w = cur_w + exp_gap + bw
			else
				wrap_rows = wrap_rows + 1
				cur_w = bw
			end
		end
		if cur_w > 0 and cur_w + exp_gap + pin_w > acts_inner_w then
			wrap_rows = wrap_rows + 1
		end
		local exp_h = (short and 6 or 10) + 2
		local blocks = 1
		if warn_msg then
			exp_h = exp_h + (short and 14 or 16)
			blocks = blocks + 1
		end
		if has_stepper then
			exp_h = exp_h + (short and 20 or 22)
			blocks = blocks + 1
		end
		exp_h = exp_h + wrap_rows * act_h + math_max(0, wrap_rows - 1) * exp_gap + math_max(0, blocks - 1) * exp_gap + 4

		return {
			item = sel_item,
			acts = acts,
			act_n = act_n,
			warn_msg = warn_msg,
			has_stepper = has_stepper,
			pinned = pinned,
			pin_lbl = pin_lbl,
			pin_w = pin_w,
			exp_h = exp_h,
		}
	end)

	-- Exact Yoga chrome height computation (matches modal children 1:1 — zero magic 90px lie!)
	local page <const> = S.memo(function()
		local items <const> = filtered()
		local total <const> = #items
		local v <const> = vm()
		local short <const> = short_focus()
		local pad_y <const> = short and 8 or 16
		local g <const> = gap_sig()
		local row_h <const> = row_h_sig()
		local extra_h <const> = (v.twoweap or v.ball_chain) and (18 + g) or 0
		local chrome_h <const> = pad_y + hdr_h_sig() + ws_h_sig() * 2 + cat_h_sig() * 2 + ftr_h_sig() + g * 6 + extra_h
		local real_body <const> = math_max(row_h, modal_h() - chrome_h)
		local vis <const> = math_max(1, math_min(MAX_ROWS, math_floor(real_body / row_h)))
		local se <const> = sel_exp()
		local max_vis_idx = vis
		if se.item and not short then
			max_vis_idx = math_max(1, math_min(vis, math_floor((real_body - (se.exp_h or 0)) / row_h)))
		end
		local max_sc <const> = math_max(0, total - max_vis_idx)
		local sc <const> = math_max(0, math_min(max_sc, scroll_sig()))
		return {
			items = items,
			total = total,
			scroll = sc,
			count = math_min(vis, total - sc),
			max_scroll = max_sc,
			max_vis_idx = max_vis_idx,
		}
	end)
	self._page = page

	local exp_vm <const> = S.memo(function()
		local se <const> = sel_exp()
		if not se.item then return EMPTY_EXP end
		local p <const> = page()
		local vis_idx = 0
		local oid <const> = se.item.o_id
		for i = 1, p.count do
			local it <const> = p.items[p.scroll + i]
			if it and it.o_id == oid then
				vis_idx = i
				break
			end
		end
		if vis_idx == 0 then return EMPTY_EXP end
		return {
			vis_idx = vis_idx,
			item = se.item,
			acts = se.acts,
			act_n = se.act_n,
			warn_msg = se.warn_msg,
			has_stepper = se.has_stepper,
			pinned = se.pinned,
			pin_lbl = se.pin_lbl,
			pin_w = se.pin_w,
		}
	end)
	self._exp_vm = exp_vm

	local ws_row1, ws_row2 = table_create(7, 0), table_create(7, 0)
	for i = 1, 7 do
		ws_row1[i] = Box { id = "ws_" .. i, flex = 1, height = "100%" }
		ws_row2[i] = Box { id = "ws_" .. (i + 7), flex = 1, height = "100%" }
	end
	local cat_row1, cat_row2 = table_create(6, 0), table_create(6, 0)
	for i = 1, 6 do
		cat_row1[i] = Box { id = "cat_" .. i, flex = 1, height = "100%" }
		cat_row2[i] = Box { id = "cat_" .. (i + 6), flex = 1, height = "100%" }
	end

	local cat_disp <const> = S.memo(function()
		return (short_focus() and exp_vm().vis_idx > 0) and "none" or "flex"
	end)
	local ws1_p = { width = "100%", height = ws_h_sig, gap = 2 }
	local ws2_p = { width = "100%", height = ws_h_sig, gap = 2 }
	for i = 1, 7 do ws1_p[i] = ws_row1[i]; ws2_p[i] = ws_row2[i] end

	local c1_p = { width = "100%", height = cat_h_sig, gap = 2, display = cat_disp }
	local c2_p = { width = "100%", height = cat_h_sig, gap = 2, display = cat_disp }
	for i = 1, 6 do c1_p[i] = cat_row1[i]; c2_p[i] = cat_row2[i] end

	-- Pure Yoga-flow action buttons inside inline expanded bar (Yoga computes wrap height automatically!)
	local acts_wrap_props <const> = {
		width = "100%",
		wrap = "wrap",
		gap = S.memo(function() return short_focus() and 3 or 4 end),
	}
	for i = 1, MAX_ACT_BTNS do
		local idx <const> = i
		acts_wrap_props[i] = Box {
			id = ACT_IDS[i],
			width = S.memo(function()
				local ev <const> = exp_vm()
				return (idx <= ev.act_n and ev.acts[idx].w) or 0
			end),
			height = act_h_sig,
			display = S.memo(function() return idx <= exp_vm().act_n and "flex" or "none" end),
		}
	end
	acts_wrap_props[MAX_ACT_BTNS + 1] = Box {
		id = "inv_pin",
		width = S.memo(function() return exp_vm().pin_w end),
		height = act_h_sig,
	}

	-- Pure Yoga-flow list_body: pre_rows (1..vis_idx) -> inv_exp_box -> post_rows (vis_idx+1..count)
	local list_body_props <const> = {
		id = "list_body",
		width = "100%",
		flex = 1,
		padding = S.memo(function() return (short_focus() and exp_vm().vis_idx > 0) and "0 0 0 0" or "0 10 0 0" end),
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		list_body_props[#list_body_props + 1] = Box {
			id = ROW_IDS[i],
			width = "100%",
			height = row_h_sig,
			display = S.memo(function()
				local p <const> = page()
				if idx > p.count then return "none" end
				local ev <const> = exp_vm()
				if ev.vis_idx > 0 then
					if short_focus() then
						return idx == ev.vis_idx and "flex" or "none"
					end
					return idx <= ev.vis_idx and "flex" or "none"
				end
				return "flex"
			end),
		}
	end
	list_body_props[#list_body_props + 1] = Column {
		id = "inv_exp_box",
		width = "100%",
		padding = S.memo(function() return short_focus() and "3 5 3 5" or "5 8 5 8" end),
		gap = S.memo(function() return short_focus() and 3 or 4 end),
		margin = "0 0 2 0",
		display = S.memo(function() return exp_vm().vis_idx > 0 and "flex" or "none" end),
		Box {
			id = "inv_cursed",
			width = "100%",
			height = S.memo(function() return short_focus() and 14 or 16 end),
			display = S.memo(function() return exp_vm().warn_msg ~= nil and "flex" or "none" end),
		},
		Row {
			width = "100%",
			height = S.memo(function() return short_focus() and 20 or 22 end),
			gap = S.memo(function() return short_focus() and 3 or 4 end),
			alignItems = "center",
			display = S.memo(function() return exp_vm().has_stepper and "flex" or "none" end),
			Box { id = "inv_qm", width = S.memo(function() return short_focus() and 22 or 24 end), height = "100%" },
			Box { id = "inv_qtxt", width = S.memo(function() return short_focus() and 48 or 54 end), height = "100%" },
			Box { id = "inv_qp", width = S.memo(function() return short_focus() and 22 or 24 end), height = "100%" },
			Box { id = "inv_qh", width = S.memo(function() return short_focus() and 34 or 38 end), height = "100%" },
			Box { id = "inv_qa", width = S.memo(function() return short_focus() and 36 or 42 end), height = "100%" },
		},
		Row(acts_wrap_props),
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		list_body_props[#list_body_props + 1] = Box {
			id = PROW_IDS[i],
			width = "100%",
			height = row_h_sig,
			display = S.memo(function()
				if short_focus() then return "none" end
				local p <const> = page()
				local ev <const> = exp_vm()
				return (ev.vis_idx > 0 and idx > ev.vis_idx and idx <= p.count) and "flex" or "none"
			end),
		}
	end

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column {
			id = "modal",
			width = modal_w, height = modal_h,
			padding = S.memo(function() return short_focus() and "4 8 4 8" or "8 10 8 10" end),
			gap = gap_sig,
			-- Header
			Row {
				width = "100%", height = hdr_h_sig, gap = 6, alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box { id = "carry_bar", width = S.memo(function() return layout.compact() and 86 or 124 end), height = "100%" },
				Box { id = "btn_codex", width = S.memo(function() return layout.compact() and 60 or 78 end), height = "100%" },
				Box { id = "btn_close", width = 24, height = 24 },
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
			-- Pure Yoga-Flow Scrollable Item List + Inline Expanding Action Bar
			Column(list_body_props),
			-- Footer scroll bar
			Row {
				width = "100%", height = ftr_h_sig, gap = 4, alignItems = "center",
				display = S.memo(function() return (page().max_scroll > 0 or (short_focus() and exp_vm().vis_idx > 0)) and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = "100%" },
				Box { id = "btn_down", width = 26, height = "100%" },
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
