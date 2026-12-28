-- Non-blocking right slide-out Style C Inventory & Equipment Drawer.
-- Categorized filters, structured spoiler-safe BUC/enchantment/equipped badges,
-- full NetHack iactions.c single-tap action bar, stack count stepper, and Quickbar pin toggle.
-- Strictly declarative Yoga layout (ui.signal + ui.view), zero keyboard hints on touch_ui.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create
local tostring <const> = tostring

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

local MAX_TABS <const> = 9
local MAX_ROWS <const> = 16
local MAX_ACTS <const> = 16

local TAB_IDS <const> = table_create(MAX_TABS, 0)
for i = 1, MAX_TABS do TAB_IDS[i] = "itab_" .. i end
local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do ROW_IDS[i] = "irow_" .. i end
local ACT_IDS <const> = table_create(MAX_ACTS, 0)
for i = 1, MAX_ACTS do ACT_IDS[i] = "iact_" .. i end

-- Category descriptors matching nhrt_inv_cat (0=All, -1=Equipped, 1..7=classes)
local CAT_DEFS <const> = {
	{ id = 0,  key = "inv.cat.all" },
	{ id = -1, key = "inv.cat.equipped" },
	{ id = 1,  key = "inv.cat.weapon" },
	{ id = 2,  key = "inv.cat.armor" },
	{ id = 3,  key = "inv.cat.potion" },
	{ id = 4,  key = "inv.cat.scroll" },
	{ id = 5,  key = "inv.cat.wand" },
	{ id = 6,  key = "inv.cat.food" },
	{ id = 7,  key = "inv.cat.tool" },
}

-- Bit indices matching enum nhrt_item_act (1..29) in priority display order
local ACT_ORDER <const> = {
	{ bit = 9,  act = "fire",      key = "inv.act.fire",      hk = "f", style = "primary" },
	{ bit = 15, act = "quaff",     key = "inv.act.quaff",     hk = "q", style = "primary" },
	{ bit = 7,  act = "eat",       key = "inv.act.eat",       hk = "e", style = "primary" },
	{ bit = 17, act = "read",      key = "inv.act.read",      hk = "r", style = "primary" },
	{ bit = 28, act = "zap",       key = "inv.act.zap",       hk = "z", style = "primary" },
	{ bit = 23, act = "invoke",    key = "inv.act.invoke",    hk = "V", style = "gold" },
	{ bit = 24, act = "wield",     key = "inv.act.wield",     hk = "w", style = "gold" },
	{ bit = 25, act = "wear",      key = "inv.act.wear",      hk = "W", style = "gold" },
	{ bit = 14, act = "puton",     key = "inv.act.puton",     hk = "P", style = "gold" },
	{ bit = 20, act = "takeoff",   key = "inv.act.takeoff",   hk = "T", style = "indigo" },
	{ bit = 18, act = "remove",    key = "inv.act.remove",    hk = "R", style = "indigo" },
	{ bit = 1,  act = "unwield",   key = "inv.act.unwield",   hk = "-", style = "indigo" },
	{ bit = 26, act = "swapwep",   key = "inv.act.swapwep",   hk = "x", style = "indigo" },
	{ bit = 27, act = "twowep",    key = "inv.act.twowep",    hk = "X", style = "indigo" },
	{ bit = 2,  act = "apply",     key = "inv.act.apply",     hk = "a", style = "indigo" },
	{ bit = 16, act = "quiver",    key = "inv.act.quiver",    hk = "Q", style = "indigo" },
	{ bit = 13, act = "buy",       key = "inv.act.buy",       hk = "p", style = "gold" },
	{ bit = 12, act = "offer",     key = "inv.act.offer",     hk = "O", style = "gold" },
	{ bit = 21, act = "throw",     key = "inv.act.throw",     hk = "t", style = "indigo" },
	{ bit = 3,  act = "dip",       key = "inv.act.dip",       hk = "a", style = "subtle" },
	{ bit = 19, act = "rub",       key = "inv.act.rub",       hk = "R", style = "subtle" },
	{ bit = 22, act = "tip",       key = "inv.act.tip",       hk = "T", style = "subtle" },
	{ bit = 8,  act = "engrave",   key = "inv.act.engrave",   hk = "E", style = "subtle" },
	{ bit = 6,  act = "drop",      key = "inv.act.drop",      hk = "d", style = "amber" },
	{ bit = 11, act = "split",     key = "inv.act.split",     hk = "I", style = "subtle" },
	{ bit = 10, act = "adjust",    key = "inv.act.adjust",    hk = "i", style = "subtle" },
	{ bit = 4,  act = "name_item", key = "inv.act.name_item", hk = "c", style = "subtle" },
	{ bit = 5,  act = "name_type", key = "inv.act.name_type", hk = "C", style = "subtle" },
	{ bit = 29, act = "whatis",    key = "inv.act.whatis",    hk = "/", style = "subtle" },
}

local EQUIP_MASK <const> = 0x00ff -- WEP | SWAP | QUIVER | ARMOR | LEFT | RIGHT | AMUL | EYES
local COUNTABLE_MASK <const> = (1 << 6) | (1 << 11) | (1 << 21) -- drop | split | throw

local CAT_GLYPH_COLOR <const> = {
	[1] = 0xffd4e4ff, -- weapon
	[2] = 0xffa8c8f4, -- armor/jewelry
	[3] = 0xff6ce2ff, -- potion
	[4] = 0xffffe8a4, -- scroll/book
	[5] = 0xffdca0ff, -- wand
	[6] = 0xff7cf2ac, -- food
	[7] = 0xfff4be72, -- tool/other
}

local function item_matches_cat(it, cat_id)
	if cat_id == 0 then
		return true
	elseif cat_id == -1 then
		return ((it.worn or 0) & EQUIP_MASK) ~= 0
	end
	return it.cat == cat_id
end

local function format_worn_tag(worn)
	if (worn & 0x0100) ~= 0 then return lang.t("inv.tag.twowep"), pui.GOLD_HI end
	if (worn & 0x0001) ~= 0 then return lang.t("inv.tag.wep"), pui.GOLD_HI end
	if (worn & 0x0002) ~= 0 then return lang.t("inv.tag.swap"), pui.GOLD end
	if (worn & 0x0004) ~= 0 then return lang.t("inv.tag.quiver"), pui.CYAN end
	if (worn & 0x0008) ~= 0 then return lang.t("inv.tag.worn"), pui.GOLD_HI end
	if (worn & 0x0010) ~= 0 then return lang.t("inv.tag.ring_l"), pui.GOLD end
	if (worn & 0x0020) ~= 0 then return lang.t("inv.tag.ring_r"), pui.GOLD end
	if (worn & 0x0040) ~= 0 then return lang.t("inv.tag.amul"), pui.GOLD end
	if (worn & 0x0080) ~= 0 then return lang.t("inv.tag.eyes"), pui.GOLD end
	if (worn & 0x0400) ~= 0 then return lang.t("inv.tag.lit"), pui.AMBER end
	if (worn & 0x0200) ~= 0 then return lang.t("inv.tag.unpaid"), pui.CRIMSON end
	return nil, nil
end

local function format_ench_tag(it)
	if not it.ench_known then
		return nil, nil
	end
	if it.is_charges then
		local s <const> = string_format("(%d:%d)", it.recharged or 0, it.ench or 0)
		return s, (it.ench or 0) > 0 and pui.CYAN or pui.MUTED
	end
	local e <const> = it.ench or 0
	local s <const> = e >= 0 and ("+" .. e) or tostring(e)
	return s, e > 0 and pui.JADE or (e < 0 and pui.CRIMSON or pui.SUB)
end

local function format_buc_tag(buc)
	if buc == 1 then return lang.t("inv.buc.b"), pui.JADE end
	if buc == 2 then return lang.t("inv.buc.u"), pui.SUB end
	if buc == 3 then return lang.t("inv.buc.c"), pui.CRIMSON end
	return nil, nil
end

local function display_item_title(it)
	local base <const> = it.name or ""
	if (it.quan or 1) > 1 then
		return string_format("%d × %s", it.quan, base)
	end
	return base
end

local InventoryDrawer <const> = {}
InventoryDrawer.__index = InventoryDrawer

function InventoryDrawer:is_open()
	return self.open_sig()
end

function InventoryDrawer:open(cat_id)
	S.begin_batch()
	if cat_id ~= nil then
		self._set_cat(cat_id)
	end
	self._set_scroll(0)
	self._set_count_val(0)
	self._set_open(true)
	S.end_batch()
end

function InventoryDrawer:close()
	if self.open_sig() then
		self._set_open(false)
		return true
	end
	return false
end

function InventoryDrawer:toggle()
	if self.open_sig() then
		self:close()
	else
		self:open()
	end
end

function InventoryDrawer:reset()
	S.begin_batch()
	self._set_open(false)
	self._set_cat(0)
	self._set_scroll(0)
	self._set_sel_letter(nil)
	self._set_count_val(0)
	self._drag_acc = 0
	S.end_batch()
end

function InventoryDrawer:scroll_by(delta)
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

function InventoryDrawer:reset_touch_drag()
	self._drag_acc = 0
end

function InventoryDrawer:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm.visible or vm.total <= vm.vis_rows then
		return
	end
	self._drag_acc = (self._drag_acc or 0) + dy
	local step_px <const> = math_max(20, vm.row_h)
	local rows <const> = math_floor(self._drag_acc / step_px)
	if rows ~= 0 then
		self._drag_acc = self._drag_acc - rows * step_px
		self:scroll_by(-rows)
	end
end

function InventoryDrawer:select_step(delta)
	local vm <const> = self._vm()
	if not vm.visible or vm.total == 0 then
		return
	end
	local cur_i = vm.sel_idx or 1
	local nxt_i <const> = math_max(1, math_min(vm.total, cur_i + delta))
	local it <const> = vm.filtered[nxt_i]
	if it then
		S.begin_batch()
		self._set_sel_letter(it.letter)
		self._set_count_val(0)
		if nxt_i <= vm.scroll then
			self._set_scroll(nxt_i - 1)
		elseif nxt_i > vm.scroll + vm.vis_rows then
			self._set_scroll(nxt_i - vm.vis_rows)
		end
		S.end_batch()
	end
end

function InventoryDrawer:is_over(x, y)
	if not self.open_sig() then
		return false
	end
	return pt_in(x, y, self._rects.drawer)
end

-- Pure hit-test returning structured action descriptor (nil if outside drawer -> dismiss).
function InventoryDrawer:hit_test(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not pt_in(x, y, r.drawer) then
		return { kind = "close" }
	end
	if pt_in(x, y, r.btn_close) then
		return { kind = "close" }
	end
	for i = 1, vm.tab_count do
		if pt_in(x, y, r[TAB_IDS[i]]) then
			return { kind = "cat", cat_id = vm.tabs[i].id }
		end
	end
	if vm.has_scroll then
		if pt_in(x, y, r.btn_up) then return { kind = "scroll", delta = -math_max(1, vm.vis_rows - 1) } end
		if pt_in(x, y, r.btn_dn) then return { kind = "scroll", delta = math_max(1, vm.vis_rows - 1) } end
	end
	for i = 1, vm.row_count do
		if pt_in(x, y, r[ROW_IDS[i]]) then
			return { kind = "select", letter = vm.rows[i].letter }
		end
	end
	local sel <const> = vm.selected
	if sel then
		if sel.qb_ok and pt_in(x, y, r.btn_pin) then
			return { kind = "pin_item", item = sel }
		end
		if vm.show_stepper then
			if pt_in(x, y, r.btn_cnt_1) then return { kind = "count", val = 1 } end
			if pt_in(x, y, r.btn_cnt_dec) then return { kind = "count_delta", delta = -1 } end
			if pt_in(x, y, r.btn_cnt_inc) then return { kind = "count_delta", delta = 1 } end
			if pt_in(x, y, r.btn_cnt_all) then return { kind = "count", val = 0 } end
		end
		for i = 1, vm.act_count do
			if pt_in(x, y, r[ACT_IDS[i]]) then
				local a <const> = vm.acts[i]
				local cnt = 0
				if vm.show_stepper and (a.act == "drop" or a.act == "throw" or a.act == "split") then
					cnt = vm.count_val
				end
				return { kind = "inv_act", act = a.act, letter = sel.letter, count = cnt }
			end
		end
	end
	return { kind = "consume" }
end

function InventoryDrawer:apply_local_hit(hit)
	if not hit then return false end
	if hit.kind == "close" then
		self:close()
		return true
	elseif hit.kind == "cat" then
		S.begin_batch()
		self._set_cat(hit.cat_id)
		self._set_scroll(0)
		self._set_count_val(0)
		S.end_batch()
		return true
	elseif hit.kind == "scroll" then
		self:scroll_by(hit.delta)
		return true
	elseif hit.kind == "select" then
		S.begin_batch()
		self._set_sel_letter(hit.letter)
		self._set_count_val(0)
		S.end_batch()
		return true
	elseif hit.kind == "count" then
		self._set_count_val(hit.val)
		return true
	elseif hit.kind == "count_delta" then
		local vm <const> = self._vm()
		local sel <const> = vm.selected
		if sel and sel.quan > 1 then
			local cur <const> = (vm.count_val > 0 and vm.count_val < sel.quan) and vm.count_val or sel.quan
			local nxt <const> = math_max(1, math_min(sel.quan, cur + hit.delta))
			self._set_count_val(nxt >= sel.quan and 0 or nxt)
		end
		return true
	elseif hit.kind == "consume" then
		return true
	end
	return false
end

function InventoryDrawer:handle_char(ch)
	local vm <const> = self._vm()
	if not vm.visible then return nil end
	-- Typing an inventory slot letter selects that item cleanly
	for i = 1, vm.total do
		if vm.filtered[i].letter == ch then
			S.begin_batch()
			self._set_sel_letter(ch)
			self._set_count_val(0)
			if i <= vm.scroll then
				self._set_scroll(i - 1)
			elseif i > vm.scroll + vm.vis_rows then
				self._set_scroll(i - vm.vis_rows)
			end
			S.end_batch()
			return { kind = "consume" }
		end
	end
	return nil
end

function InventoryDrawer:draw(batch, ctx, hover_x, hover_y, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rd <const> = r.drawer
	if not rd or rd.w <= 0 or rd.h <= 0 then
		return
	end

	pui.indigo_panel(batch, rd.x, rd.y, rd.w, rd.h, true, false)

	-- Header: title + carry weight bar + close button
	local rt <const> = r.hdr_title
	if rt and rt.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.title_fs, vm.title_str, rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end
	local rwt <const> = r.hdr_wt
	if rwt and rwt.w > 24 then
		local enc <const> = vm.encumbrance
		local ft <const> = enc >= 3 and pui.CRIMSON or (enc >= 1 and 0xffc88a28 or 0xff267c4c)
		local fb <const> = enc >= 3 and pui.HP_BOT or (enc >= 1 and 0xff8c5a14 or 0xff165232)
		pui.bar(batch, ctx, rwt.x, rwt.y, rwt.w, rwt.h, vm.weight, math_max(1, vm.cap), ft, fb, vm.wt_str, ui_font, 10, enc >= 3 and pui.CRIMSON_RIM or nil)
	end
	pui.btn(batch, ctx, r.btn_close, "×", hover_x, hover_y, ui_font, 13, "subtle", true, nil)

	pui.divider_h(batch, rd.x + 8, rd.x + rd.w - 8, r.hdr.y + r.hdr.h + 2)

	-- Category tabs
	for i = 1, vm.tab_count do
		local tb <const> = vm.tabs[i]
		local rtab <const> = r[TAB_IDS[i]]
		if rtab and rtab.w > 0 then
			pui.btn(batch, ctx, rtab, tb.label, hover_x, hover_y, ui_font, vm.tab_fs, tb.active and "gold" or "subtle", true, nil)
		end
	end

	-- Item list trough
	local rlist <const> = r.list_box
	if rlist and rlist.w > 0 and rlist.h > 0 then
		pui.trough(batch, rlist.x, rlist.y, rlist.w, rlist.h, false, false)
		if vm.row_count == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("inv.empty"), rlist.x + 8, rlist.y, rlist.w - 16, rlist.h, pui.MUTED, pui.INK, ALIGN_CV)
		else
			local fs <const> = vm.row_fs
			for i = 1, vm.row_count do
				local it <const> = vm.rows[i]
				local rr <const> = r[ROW_IDS[i]]
				if rr and rr.w > 0 then
					local is_sel <const> = (vm.selected ~= nil and vm.selected.letter == it.letter)
					local hov <const> = pt_in(hover_x, hover_y, rr)
					if is_sel then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0xf028386e)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, pui.GOLD_HI)
					elseif hov then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0xd81f2c58)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, pui.TRIM)
					elseif (i % 2) == 0 then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0x48162042)
					end

					local eq <const> = ((it.worn or 0) & EQUIP_MASK) ~= 0
					local lx <const> = rr.x + 4
					local ly <const> = rr.y + ((rr.h - 18) // 2)
					pui.fill_rect(batch, lx, ly, 18, 18, eq and 0xff2f3f7a or 0xff141c38)
					pui.outline_rect(batch, lx, ly, 18, 18, eq and pui.GOLD_HI or (is_sel and pui.GOLD or pui.TRIM))
					pui.shadow_text(batch, ctx, ui_font, 11, it.letter, lx, ly, 18, 18, eq and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)

					local gx <const> = lx + 21
					local gcol <const> = CAT_GLYPH_COLOR[it.cat] or pui.SUB
					pui.shadow_text(batch, ctx, ui_font, 12, it.glyph or "*", gx, rr.y, 12, rr.h, gcol, pui.INK, ALIGN_CV)

					-- Right-aligned status tags (worn / ench / BUC)
					local rx = rr.x + rr.w - 4
					local pill_h <const> = math_min(18, rr.h - 4)
					local pill_y <const> = rr.y + ((rr.h - pill_h) // 2)
					local wtag <const>, wcol <const> = format_worn_tag(it.worn or 0)
					if wtag then
						local tw <const> = ctx:ui_text_width(wtag, 10) + 8
						rx = rx - tw
						pui.fill_rect(batch, rx, pill_y, tw, pill_h, 0xd818264c)
						pui.outline_rect(batch, rx, pill_y, tw, pill_h, wcol)
						pui.shadow_text(batch, ctx, ui_font, 10, wtag, rx, pill_y, tw, pill_h, wcol, pui.INK, ALIGN_CV)
						rx = rx - 3
					end
					local etag <const>, ecol <const> = format_ench_tag(it)
					if etag then
						local tw <const> = ctx:ui_text_width(etag, 10) + 4
						rx = rx - tw
						pui.shadow_text(batch, ctx, ui_font, 10, etag, rx, rr.y, tw, rr.h, ecol, pui.INK, ALIGN_RV)
						rx = rx - 3
					end
					local btag <const>, bcol <const> = format_buc_tag(it.buc or 0)
					if btag then
						local tw <const> = ctx:ui_text_width(btag, 10) + 6
						rx = rx - tw
						pui.fill_rect(batch, rx, pill_y, tw, pill_h, 0xc8101628)
						pui.outline_rect(batch, rx, pill_y, tw, pill_h, bcol)
						pui.shadow_text(batch, ctx, ui_font, 10, btag, rx, pill_y, tw, pill_h, bcol, pui.INK, ALIGN_CV)
						rx = rx - 3
					end

					local nx <const> = gx + 14
					local nw <const> = math_max(24, rx - nx)
					local ncol <const> = (it.buc == 3) and pui.CRIMSON or (is_sel and pui.GOLD_HI or pui.TXT)
					batch:add(matclip.rect(nw, rr.h), nx, rr.y)
					pui.shadow_text(batch, ctx, ui_font, fs, display_item_title(it), nx, rr.y, 600, rr.h, ncol, pui.INK, ALIGN_LV)
					batch:add(matclip.rect())
				end
			end
		end
	end

	-- Optional scroll bar row
	if vm.has_scroll then
		pui.btn(batch, ctx, r.btn_up, "▲", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll > 0, nil)
		pui.btn(batch, ctx, r.btn_dn, "▼", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll + vm.vis_rows < vm.total, nil)
		local rsi <const> = r.scroll_info
		if rsi and rsi.w > 20 then
			pui.shadow_text(batch, ctx, ui_font, 10, vm.scroll_str, rsi.x, rsi.y, rsi.w, rsi.h, pui.SUB, pui.INK, ALIGN_RV)
		end
	end

	-- Selected item detail + count stepper + action buttons
	local rdeck <const> = r.deck
	local sel <const> = vm.selected
	if sel and rdeck and rdeck.w > 0 and rdeck.h > 0 then
		pui.fill_rect(batch, rdeck.x, rdeck.y, rdeck.w, rdeck.h, 0xe8101630)
		pui.outline_rect(batch, rdeck.x, rdeck.y, rdeck.w, rdeck.h, pui.GOLD_DK)

		local rdn <const> = r.sel_name
		if rdn and rdn.w > 10 then
			batch:add(matclip.rect(rdn.w, rdn.h), rdn.x, rdn.y)
			pui.shadow_text(batch, ctx, ui_font, vm.row_fs, vm.sel_title, rdn.x, rdn.y, 600, rdn.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		end
		if sel.qb_ok then
			pui.btn(batch, ctx, r.btn_pin, vm.sel_pinned and lang.t("inv.pinned") or lang.t("inv.pin"), hover_x, hover_y, ui_font, 11, vm.sel_pinned and "gold" or "subtle", true, nil)
		end

		if vm.show_stepper then
			local rsl <const> = r.cnt_lbl
			if rsl and rsl.w > 0 then
				pui.shadow_text(batch, ctx, ui_font, 11, lang.t("inv.count"), rsl.x, rsl.y, rsl.w, rsl.h, pui.SUB, pui.INK, ALIGN_LV)
			end
			pui.btn(batch, ctx, r.btn_cnt_1, "1", hover_x, hover_y, ui_font, 11, vm.count_val == 1 and "gold" or "subtle", true, nil)
			pui.btn(batch, ctx, r.btn_cnt_dec, "-", hover_x, hover_y, ui_font, 12, "indigo", true, nil)
			local rcv <const> = r.cnt_val
			if rcv and rcv.w > 0 then
				pui.trough(batch, rcv.x, rcv.y, rcv.w, rcv.h, true, false)
				pui.shadow_text(batch, ctx, ui_font, 11, vm.count_str, rcv.x, rcv.y, rcv.w, rcv.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
			end
			pui.btn(batch, ctx, r.btn_cnt_inc, "+", hover_x, hover_y, ui_font, 12, "indigo", true, nil)
			pui.btn(batch, ctx, r.btn_cnt_all, lang.t("prompt.all"), hover_x, hover_y, ui_font, 11, vm.count_val == 0 and "gold" or "subtle", true, nil)
		end

		local can_cmd <const> = vm.can_cmd
		for i = 1, vm.act_count do
			local a <const> = vm.acts[i]
			pui.btn(batch, ctx, r[ACT_IDS[i]], a.label, hover_x, hover_y, ui_font, vm.act_fs, a.style, can_cmd, a.hk)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, modal_kind_sig, quickbar, open_sig, set_open, bottom_top_y_sig)
	local self <const> = setmetatable(table_create(0, 12), InventoryDrawer)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local mobile_portrait <const> = layout.mobile_portrait
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	if not open_sig then
		open_sig, set_open = S.signal(false)
	end
	local cat_sig <const>, set_cat <const> = S.signal(0)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_letter_sig <const>, set_sel_letter <const> = S.signal(nil)
	local count_val_sig <const>, set_count_val <const> = S.signal(0)

	local vm <const> = S.memo(function()
		local is_open <const> = open_sig() and (modal_kind_sig() == nil)
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local mp <const> = mobile_portrait()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local tiny <const> = cur_vh < 280 or cur_vw <= 340
		local bot_y <const> = (not mp and cur_vh >= 560 and bottom_top_y_sig) and bottom_top_y_sig() or nil

		local drawer_w <const> = tiny and math_max(260, cur_vw - 12)
			or (mp and math_min(374, cur_vw - 16)
			or (ch and math_min(430, cur_vw - 20)
			or math_min(436, math_max(368, math_floor(cur_vw * 0.34)))))
		local drawer_h <const> = bot_y
			and math_max(320, bot_y - 16)
			or math_max(200, cur_vh - (tiny and 10 or (ch and 14 or 20)))
		local outer_pad <const> = tiny and "5 6 5 0"
			or (bot_y and "10 10 0 0"
			or (ch and "7 10 7 0"
			or (mp and "10 8 10 0" or "10 10 10 0")))
		local inner_w <const> = drawer_w - (tiny and 12 or 16)

		if not is_open then
			return {
				visible = false,
				drawer_w = drawer_w, drawer_h = drawer_h, outer_pad = outer_pad,
				hdr_h = 28, tab_h = 22, row_h = 28, act_h = 26,
				tab_count = 0, tabs = {}, row_count = 0, rows = {}, filtered = {},
				total = 0, vis_rows = 4, scroll = 0, has_scroll = false,
				selected = nil, sel_idx = nil, sel_pinned = false,
				show_stepper = false, count_val = 0, count_str = "",
				act_count = 0, acts = {}, can_cmd = false,
				title_fs = 13, tab_fs = 11, row_fs = 12, act_fs = 11,
				weight = 0, cap = 1000, encumbrance = 0, wt_str = "", title_str = "", scroll_str = "", sel_title = "",
			}
		end

		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local inv <const> = session.inv_sig()
		local items <const> = (inv and inv.items) or {}
		local item_n <const> = #items
		local weight <const> = (inv and inv.weight) or (hero and hero.inv_weight) or 0
		local cap <const> = (inv and inv.cap) or (hero and hero.inv_cap) or 1000
		local encumbrance <const> = (hero and hero.encumbrance) or 0
		local can_cmd <const> = prompt.ui_cmd_sig()
		local cur_cat = cat_sig()

		-- Count per category to show only relevant tabs (All + Equipped + non-empty)
		local counts <const> = table_create(0, 10)
		counts[0] = item_n
		local eq_n = 0
		for i = 1, item_n do
			local it <const> = items[i]
			if ((it.worn or 0) & EQUIP_MASK) ~= 0 then
				eq_n = eq_n + 1
			end
			local c <const> = it.cat or 7
			counts[c] = (counts[c] or 0) + 1
		end
		counts[-1] = eq_n

		if cur_cat ~= 0 and (counts[cur_cat] or 0) == 0 then
			cur_cat = 0
		end

		local tab_fs <const> = tiny and 10 or 11
		local tab_h <const> = tiny and 18 or (mp and 26 or 22)
		local tabs <const> = table_create(MAX_TABS, 0)
		local tn = 0
		for i = 1, #CAT_DEFS do
			local d <const> = CAT_DEFS[i]
			local cn <const> = counts[d.id] or 0
			if d.id == 0 or cn > 0 then
				tn = tn + 1
				local lbl <const> = string_format("%s(%d)", lang.t(d.key), cn)
				local tw <const> = math_max(42, ctx:ui_text_width(lbl, tab_fs) + 12)
				tabs[tn] = { id = d.id, label = lbl, w = tw, active = (d.id == cur_cat) }
			end
		end

		local filtered <const> = table_create(item_n, 0)
		local fn = 0
		for i = 1, item_n do
			local it <const> = items[i]
			if item_matches_cat(it, cur_cat) then
				fn = fn + 1
				filtered[fn] = it
			end
		end

		-- Resolve selected item
		local want_let <const> = sel_letter_sig()
		local sel, sel_idx = nil, nil
		if want_let then
			for i = 1, fn do
				if filtered[i].letter == want_let then
					sel = filtered[i]
					sel_idx = i
					break
				end
			end
		end
		if not sel and fn > 0 then
			sel = filtered[1]
			sel_idx = 1
		end

		-- Build action buttons for selected item (strictly from NetHack iactions.c mask)
		local act_fs <const> = tiny and 10 or (mp and 12 or 11)
		local act_h <const> = tiny and 20 or (mp and 30 or 26)
		local acts <const> = table_create(MAX_ACTS, 0)
		local an = 0
		local show_stepper = false
		local count_val = 0
		local count_str = ""
		local sel_pinned = false
		local sel_title = ""
		if sel then
			sel_title = string_format("[%s] %s (%d)", sel.letter, display_item_title(sel), sel.weight or 0)
			if quickbar and sel.qb_ok then
				sel_pinned = quickbar:is_item_pinned(sel)
			end
			local mask <const> = sel.actions_mask or 0
			if (sel.quan or 1) > 1 and (mask & COUNTABLE_MASK) ~= 0 then
				show_stepper = true
				local cv <const> = count_val_sig()
				if cv > 0 and cv < sel.quan then
					count_val = cv
					count_str = string_format("%d / %d", cv, sel.quan)
				else
					count_val = 0
					count_str = string_format("%s (%d)", lang.t("prompt.all"), sel.quan)
				end
			end
			for i = 1, #ACT_ORDER do
				local def <const> = ACT_ORDER[i]
				if (mask & (1 << def.bit)) ~= 0 and an < MAX_ACTS then
					-- Wands: 'apply' means Break Wand! Label clearly as danger so player never misclicks.
					local lbl_key = def.key
					local style = def.style
					if def.act == "apply" and sel.cat == 5 then
						lbl_key = "inv.act.break_wand"
						style = "danger"
					end
					local lbl <const> = lang.t(lbl_key)
					local hk <const> = (not touch and not tiny) and def.hk or nil
					local bw <const> = math_max(tiny and 44 or (mp and 60 or 54), ctx:ui_text_width(lbl, act_fs) + (hk and 22 or 14))
					an = an + 1
					acts[an] = { act = def.act, label = lbl, hk = hk, style = style, w = math_min(inner_w - 16, bw) }
				end
			end
		end

		-- Estimate wrapped height of tabs & action buttons so Yoga gives exact list space
		local function wrap_rows(list, n, avail_w, gap)
			if n == 0 then return 0 end
			local rcnt, cur_x = 1, 0
			for i = 1, n do
				local bw <const> = list[i].w
				if cur_x > 0 and cur_x + gap + bw > avail_w then
					rcnt = rcnt + 1
					cur_x = bw
				else
					cur_x = (cur_x == 0) and bw or (cur_x + gap + bw)
				end
			end
			return rcnt
		end

		local hdr_h <const> = tiny and 22 or (ch and 26 or 30)
		local row_h <const> = tiny and 20 or (ch and 25 or (mp and 34 or 28))
		local tab_rows <const> = wrap_rows(tabs, tn, inner_w, 4)
		local tabs_h <const> = tab_rows * tab_h + math_max(0, tab_rows - 1) * 4
		local act_rows = sel and wrap_rows(acts, an, inner_w - 12, 4) or 0
		local deck_h = 0
		if sel then
			deck_h = 12 + 22 + (show_stepper and 28 or 0) + act_rows * act_h + math_max(0, act_rows - 1) * 4 + (act_rows > 0 and 6 or 0)
		end
		-- Ensure list gets at least 2 rows even on ultra-short 320x240
		local min_rows <const> = tiny and 2 or 3
		local max_deck_h <const> = math_max(68, drawer_h - hdr_h - tabs_h - 34 - row_h * min_rows - 26)
		if deck_h > max_deck_h and sel then
			-- Trim trailing low-priority actions only on ultra-short screens so rows stay visible
			while an > 4 and deck_h > max_deck_h do
				an = an - 1
				act_rows = wrap_rows(acts, an, inner_w - 12, 4)
				deck_h = 12 + 22 + (show_stepper and 28 or 0) + act_rows * act_h + math_max(0, act_rows - 1) * 4 + 6
			end
		end

		local avail_list_h <const> = math_max(row_h * 2, drawer_h - hdr_h - tabs_h - deck_h - 38)
		local vis_rows = math_max(2, math_min(MAX_ROWS, math_floor((avail_list_h - 8) / row_h)))
		local has_scroll <const> = fn > vis_rows
		if has_scroll then
			vis_rows = math_max(2, math_min(MAX_ROWS, math_floor((avail_list_h - 34) / row_h)))
		end
		local max_sc <const> = math_max(0, fn - vis_rows)
		local scroll <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local rc = math_min(vis_rows, fn - scroll)
		if rc < 0 then rc = 0 end
		local rows <const> = table_create(rc, 0)
		for i = 1, rc do
			rows[i] = filtered[scroll + i]
		end

		return {
			visible = true,
			drawer_w = drawer_w,
			drawer_h = drawer_h,
			outer_pad = outer_pad,
			hdr_h = hdr_h,
			tab_h = tab_h,
			row_h = row_h,
			act_h = act_h,
			title_fs = tiny and 12 or 13,
			tab_fs = tab_fs,
			row_fs = tiny and 11 or 12,
			act_fs = act_fs,
			title_str = string_format("%s (%d)", lang.t("inv.title"), item_n),
			wt_str = string_format("%d/%d", weight, cap),
			weight = weight,
			cap = cap,
			encumbrance = encumbrance,
			tab_count = tn,
			tabs = tabs,
			filtered = filtered,
			total = fn,
			vis_rows = vis_rows,
			scroll = scroll,
			has_scroll = has_scroll,
			scroll_str = has_scroll and string_format("%d-%d / %d", scroll + 1, scroll + rc, fn) or "",
			row_count = rc,
			rows = rows,
			selected = sel,
			sel_idx = sel_idx,
			sel_title = sel_title,
			sel_pinned = sel_pinned,
			show_stepper = show_stepper,
			count_val = count_val,
			count_str = count_str,
			act_count = an,
			acts = acts,
			can_cmd = can_cmd,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local tab_nodes <const> = {
		id = "tabs",
		width = "100%",
		wrap = "wrap",
		gap = 4,
	}
	for i = 1, MAX_TABS do
		local idx <const> = i
		tab_nodes[i] = Box {
			id = TAB_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return idx <= v.tab_count and v.tabs[idx].w or 0
			end),
			height = S.memo(function() return vm().tab_h end),
			display = S.memo(function() return idx <= vm().tab_count and "flex" or "none" end),
		}
	end

	local row_nodes <const> = {
		id = "list_box",
		width = "100%",
		flex = 1,
		padding = 3,
		overflow = "hidden",
	}
	for i = 1, MAX_ROWS do
		local idx <const> = i
		row_nodes[i] = Box {
			id = ROW_IDS[i],
			width = "100%",
			height = S.memo(function() return vm().row_h end),
			display = S.memo(function() return idx <= vm().row_count and "flex" or "none" end),
		}
	end

	local act_nodes <const> = {
		id = "acts_wrap",
		width = "100%",
		wrap = "wrap",
		gap = 4,
	}
	for i = 1, MAX_ACTS do
		local idx <const> = i
		act_nodes[i] = Box {
			id = ACT_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return idx <= v.act_count and v.acts[idx].w or 0
			end),
			height = S.memo(function() return vm().act_h end),
			display = S.memo(function() return idx <= vm().act_count and "flex" or "none" end),
		}
	end

	local view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "flex-end",
		justify = S.memo(function() return (not mobile_portrait() and vh() >= 560) and "flex-start" or "center" end),
		padding = S.memo(function() return vm().outer_pad end),
		Column {
			id = "drawer",
			width = S.memo(function() return vm().drawer_w end),
			height = S.memo(function() return vm().drawer_h end),
			padding = 8,
			gap = 5,
			display = S.memo(function() return vm().visible and "flex" or "none" end),
			Row {
				id = "hdr",
				width = "100%",
				height = S.memo(function() return vm().hdr_h end),
				alignItems = "center",
				gap = 6,
				Box { id = "hdr_title", flex = 1, height = "100%" },
				Box { id = "hdr_wt", width = 76, height = 16 },
				Box { id = "btn_close", width = 26, height = 24 },
			},
			Row(tab_nodes),
			Column(row_nodes),
			Row {
				id = "scroll_row",
				width = "100%",
				height = 24,
				alignItems = "center",
				gap = 4,
				display = S.memo(function() return vm().has_scroll and "flex" or "none" end),
				Box { id = "btn_up", width = 28, height = 22 },
				Box { id = "btn_dn", width = 28, height = 22 },
				Box { id = "scroll_info", flex = 1, height = "100%" },
			},
			Column {
				id = "deck",
				width = "100%",
				padding = 6,
				gap = 5,
				display = S.memo(function() return vm().selected ~= nil and "flex" or "none" end),
				Row {
					id = "sel_hdr",
					width = "100%",
					height = 22,
					alignItems = "center",
					gap = 6,
					Box { id = "sel_name", flex = 1, height = "100%" },
					Box {
						id = "btn_pin",
						width = 64,
						height = 22,
						display = S.memo(function()
							local s <const> = vm().selected
							return (s and s.qb_ok) and "flex" or "none"
						end),
					},
				},
				Row {
					id = "stepper",
					width = "100%",
					height = 24,
					alignItems = "center",
					gap = 4,
					display = S.memo(function() return vm().show_stepper and "flex" or "none" end),
					Box { id = "cnt_lbl", width = 44, height = "100%" },
					Box { id = "btn_cnt_1", width = 26, height = 22 },
					Box { id = "btn_cnt_dec", width = 26, height = 22 },
					Box { id = "cnt_val", flex = 1, height = 22 },
					Box { id = "btn_cnt_inc", width = 26, height = 22 },
					Box { id = "btn_cnt_all", width = 46, height = 22 },
				},
				Row(act_nodes),
			},
		},
	}

	local tree <const> = V.mount(view, { ready = ready })
	self.open_sig = open_sig
	self._set_open = set_open
	self._set_cat = set_cat
	self._set_scroll = set_scroll
	self._set_sel_letter = set_sel_letter
	self._set_count_val = set_count_val
	self._vm = vm
	self._rects = tree.rects
	self._drag_acc = 0
	return self
end

return mod
