-- Non-blocking right slide-out Style C Inventory & Equipment Drawer.
-- Categorized filters, structured spoiler-safe BUC/enchantment/equipped badges,
-- upstream-faithful encumbrance/weight disclosure, full NetHack iactions.c single-tap
-- action bar with narrow-viewport pagination, stack count stepper, and Quickbar pin toggle.
-- Strictly declarative Yoga layout (ui.signal + ui.view), zero conflicting hotkey hints.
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
local step_touch_drag <const> = draw_mod.step_touch_drag

local MAX_TABS <const> = 9
local MAX_ROWS <const> = 16
local MAX_ACTS <const> = 16

local TAB_IDS <const> = table_create(MAX_TABS, 0)
for i = 1, MAX_TABS do TAB_IDS[i] = "itab_" .. i end
local ROW_IDS <const> = table_create(MAX_ROWS, 0)
for i = 1, MAX_ROWS do ROW_IDS[i] = "irow_" .. i end
local ACT_IDS <const> = table_create(MAX_ACTS, 0)
for i = 1, MAX_ACTS do ACT_IDS[i] = "iact_" .. i end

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

local ENC_KEYS <const> = {
	[0] = "inv.enc.0",
	[1] = "inv.enc.1",
	[2] = "inv.enc.2",
	[3] = "inv.enc.3",
	[4] = "inv.enc.4",
	[5] = "inv.enc.5",
}

-- Bit indices matching enum nhrt_item_act (1..29) in priority display order.
-- Action buttons omit keyboard corner hints because letter keys inside the drawer
-- select inventory slots by letter and 'i' / Esc dismiss the drawer.
local ACT_ORDER <const> = {
	{ bit = 9,  act = "fire",      key = "inv.act.fire",      style = "primary" },
	{ bit = 15, act = "quaff",     key = "inv.act.quaff",     style = "primary" },
	{ bit = 7,  act = "eat",       key = "inv.act.eat",       style = "primary" },
	{ bit = 17, act = "read",      key = "inv.act.read",      style = "primary" },
	{ bit = 28, act = "zap",       key = "inv.act.zap",       style = "primary" },
	{ bit = 23, act = "invoke",    key = "inv.act.invoke",    style = "gold" },
	{ bit = 24, act = "wield",     key = "inv.act.wield",     style = "gold" },
	{ bit = 25, act = "wear",      key = "inv.act.wear",      style = "gold" },
	{ bit = 14, act = "puton",     key = "inv.act.puton",     style = "gold" },
	{ bit = 20, act = "takeoff",   key = "inv.act.takeoff",   style = "indigo" },
	{ bit = 18, act = "remove",    key = "inv.act.remove",    style = "indigo" },
	{ bit = 1,  act = "unwield",   key = "inv.act.unwield",   style = "indigo" },
	{ bit = 26, act = "swapwep",   key = "inv.act.swapwep",   style = "indigo" },
	{ bit = 27, act = "twowep",    key = "inv.act.twowep",    style = "indigo" },
	{ bit = 2,  act = "apply",     key = "inv.act.apply",     style = "indigo" },
	{ bit = 16, act = "quiver",    key = "inv.act.quiver",    style = "indigo" },
	{ bit = 13, act = "buy",       key = "inv.act.buy",       style = "gold" },
	{ bit = 12, act = "offer",     key = "inv.act.offer",     style = "gold" },
	{ bit = 21, act = "throw",     key = "inv.act.throw",     style = "indigo" },
	{ bit = 3,  act = "dip",       key = "inv.act.dip",       style = "subtle" },
	{ bit = 19, act = "rub",       key = "inv.act.rub",       style = "subtle" },
	{ bit = 22, act = "tip",       key = "inv.act.tip",       style = "subtle" },
	{ bit = 8,  act = "engrave",   key = "inv.act.engrave",   style = "subtle" },
	{ bit = 6,  act = "drop",      key = "inv.act.drop",      style = "amber" },
	{ bit = 11, act = "split",     key = "inv.act.split",     style = "subtle" },
	{ bit = 10, act = "adjust",    key = "inv.act.adjust",    style = "subtle" },
	{ bit = 4,  act = "name_item", key = "inv.act.name_item", style = "subtle" },
	{ bit = 5,  act = "name_type", key = "inv.act.name_type", style = "subtle" },
	{ bit = 29, act = "whatis",    key = "inv.act.whatis",    style = "subtle" },
}

local EQUIP_MASK <const> = 0x00ff
local COUNTABLE_MASK <const> = (1 << 6) | (1 << 11) | (1 << 21) -- drop | split | throw

local CAT_GLYPH_COLOR <const> = {
	[1] = 0xffd4e4ff,
	[2] = 0xffa8c8f4,
	[3] = 0xff6ce2ff,
	[4] = 0xffffe8a4,
	[5] = 0xffdca0ff,
	[6] = 0xff7cf2ac,
	[7] = 0xfff4be72,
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

-- Partition all actions into pages of at most `max_rows` wrapped rows, reserving room for
-- inline pager buttons (◀ / ▶). Caller guarantees an > 0 and full_act_rows > max_rows.
local function paginate_actions(all_acts, an, avail_w, gap, max_rows)
	local pbtn_w <const> = 24
	local pages <const> = {}
	local idx = 1
	while idx <= an do
		local page_idx <const> = #pages + 1
		local has_prev <const> = page_idx > 1
		local list <const> = {}
		local row, cur_x = 1, 0
		if has_prev then
			list[1] = { kind = "act_page", delta = -1, label = "◀", style = "subtle", w = pbtn_w }
			cur_x = pbtn_w
		end
		local added_any = false
		while idx <= an do
			local a <const> = all_acts[idx]
			local need_next <const> = (idx < an)
			local reserve_next <const> = need_next and (gap + pbtn_w) or 0
			local next_x = (cur_x == 0) and a.w or (cur_x + gap + a.w)
			if next_x + reserve_next <= avail_w then
				list[#list + 1] = a
				cur_x = next_x
				idx = idx + 1
				added_any = true
			elseif row < max_rows then
				row = row + 1
				list[#list + 1] = a
				cur_x = a.w
				idx = idx + 1
				added_any = true
			elseif not added_any then
				list[#list + 1] = a
				idx = idx + 1
				added_any = true
				break
			else
				break
			end
		end
		if idx <= an then
			list[#list + 1] = { kind = "act_page", delta = 1, label = "▶", style = "subtle", w = pbtn_w }
		end
		pages[page_idx] = list
	end
	return pages, #pages, nil, #pages
end

local function ensure_sel_visible(self)
	local vm2 <const> = self._vm()
	local idx <const> = vm2.sel_idx
	if not idx or not vm2.visible or vm2.vis_rows <= 0 then
		return
	end
	if idx <= vm2.scroll then
		self._set_scroll(idx - 1)
	elseif idx > vm2.scroll + vm2.vis_rows then
		self._set_scroll(idx - vm2.vis_rows)
	end
end

local InventoryDrawer <const> = {}
InventoryDrawer.__index = InventoryDrawer

function InventoryDrawer:is_open()
	return self.open_sig()
end

function InventoryDrawer:open(cat_id, sel_letter)
	S.begin_batch()
	if cat_id ~= nil then
		self._set_cat(cat_id)
	end
	if sel_letter ~= nil then
		self._set_sel_letter(sel_letter)
	end
	self._set_scroll(0)
	self._set_count_val(0)
	self._set_act_page(0)
	self._set_open(true)
	S.end_batch()
	ensure_sel_visible(self)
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
	self._set_act_page(0)
	self._drag_acc = 0
	S.end_batch()
end

function InventoryDrawer:scroll_by(delta)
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

function InventoryDrawer:reset_touch_drag()
	self._drag_acc = 0
end

function InventoryDrawer:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm.visible or vm.total <= vm.vis_rows then
		return
	end
	local acc <const>, delta <const> = step_touch_drag(self._drag_acc, dy, math_max(20, vm.row_h))
	self._drag_acc = acc
	if delta ~= 0 and not self:scroll_by(delta) then
		self._drag_acc = 0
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
		self._set_act_page(0)
		S.end_batch()
		ensure_sel_visible(self)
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
	local rlist <const> = r.list_box
	if rlist and pt_in(x, y, rlist) then
		local list_bot <const> = rlist.y + rlist.h - 2
		for i = 1, vm.row_count do
			local rr <const> = r[ROW_IDS[i]]
			if rr and rr.y + rr.h <= list_bot and pt_in(x, y, rr) then
				return { kind = "select", letter = vm.rows[i].letter }
			end
		end
	end
	local sel <const> = vm.selected
	if sel then
		if (sel.qb_ok or vm.sel_pinned) and pt_in(x, y, r.btn_pin) then
			if vm.sel_pin_enabled then
				return { kind = "pin_item", item = sel }
			end
			return { kind = "consume" }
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
				if a.kind == "act_page" then
					return { kind = "act_page", delta = a.delta }
				end
				local cnt = 0
				if vm.show_stepper and (a.act == "drop" or a.act == "throw" or a.act == "split") then
					cnt = vm.count_val
				end
				-- Split requires 1 <= count < quan; when stepper is on "All" (0), default to half-stack
				-- so pure touch immediately reaches the destination-letter picker without a keyboard count prompt.
				if a.act == "split" and cnt <= 0 and (sel.quan or 1) >= 2 then
					cnt = math_max(1, sel.quan // 2)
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
		self._set_act_page(0)
		S.end_batch()
		return true
	elseif hit.kind == "scroll" then
		self:scroll_by(hit.delta)
		return true
	elseif hit.kind == "select" then
		S.begin_batch()
		self._set_sel_letter(hit.letter)
		self._set_count_val(0)
		self._set_act_page(0)
		S.end_batch()
		ensure_sel_visible(self)
		return true
	elseif hit.kind == "act_page" then
		local vm <const> = self._vm()
		if vm.act_pages > 1 then
			local nxt <const> = math_max(0, math_min(vm.act_pages - 1, vm.act_page + hit.delta))
			self._set_act_page(nxt)
		end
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
	for i = 1, vm.total do
		if vm.filtered[i].letter == ch then
			S.begin_batch()
			self._set_sel_letter(ch)
			self._set_count_val(0)
			self._set_act_page(0)
			S.end_batch()
			ensure_sel_visible(self)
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

	-- Header: title + encumbrance badge (or exact bar in Wizard mode only) + close
	local rt <const> = r.hdr_title
	if rt and rt.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.title_fs, vm.title_str, rt.x, rt.y, rt.w, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end
	local rwt <const> = r.hdr_wt
	if rwt and rwt.w > 24 then
		local enc <const> = vm.encumbrance
		if vm.weight_known then
			local ft <const> = enc >= 3 and pui.CRIMSON or (enc >= 1 and 0xffc88a28 or 0xff267c4c)
			local fb <const> = enc >= 3 and pui.HP_BOT or (enc >= 1 and 0xff8c5a14 or 0xff165232)
			pui.bar(batch, ctx, rwt.x, rwt.y, rwt.w, rwt.h, vm.weight, math_max(1, vm.cap), ft, fb, vm.wt_str, ui_font, 10, enc >= 3 and pui.CRIMSON_RIM or nil)
		else
			local bg <const> = enc >= 3 and pui.CRIMSON_BG or (enc >= 1 and pui.AMBER_BG or pui.JADE_BG)
			local rim <const> = enc >= 3 and pui.CRIMSON_RIM or (enc >= 1 and pui.AMBER_RIM or pui.JADE_RIM)
			local fg <const> = enc >= 3 and pui.CRIMSON or (enc >= 1 and pui.AMBER or pui.JADE)
			pui.fill_rect(batch, rwt.x, rwt.y, rwt.w, rwt.h, bg)
			pui.outline_rect(batch, rwt.x, rwt.y, rwt.w, rwt.h, rim)
			pui.shadow_text(batch, ctx, ui_font, 10, vm.enc_str, rwt.x + 2, rwt.y, rwt.w - 4, rwt.h, fg, pui.INK, ALIGN_CV)
		end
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

	-- Item list trough (strictly clipped & bounded to actual Yoga list_box rect)
	local rlist <const> = r.list_box
	if rlist and rlist.w > 0 and rlist.h > 0 then
		pui.trough(batch, rlist.x, rlist.y, rlist.w, rlist.h, false, false)
		if vm.row_count == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("inv.empty"), rlist.x + 8, rlist.y, rlist.w - 16, rlist.h, pui.MUTED, pui.INK, ALIGN_CV)
		else
			local fs <const> = vm.row_fs
			local list_bot <const> = rlist.y + rlist.h - 2
			for i = 1, vm.row_count do
				local row <const> = vm.rows[i]
				local rr <const> = r[ROW_IDS[i]]
				if rr and rr.w > 0 and rr.y + rr.h <= list_bot then
					local hov <const> = pt_in(hover_x, hover_y, rr)
					if row.is_sel then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0xf028386e)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, pui.GOLD_HI)
					elseif hov then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0xd81f2c58)
						pui.outline_rect(batch, rr.x, rr.y, rr.w, rr.h, pui.TRIM)
					elseif (i % 2) == 0 then
						pui.fill_rect(batch, rr.x, rr.y, rr.w, rr.h, 0x48162042)
					end

					local lx <const> = rr.x + 4
					local ly <const> = rr.y + ((rr.h - 18) // 2)
					pui.fill_rect(batch, lx, ly, 18, 18, row.eq and 0xff2f3f7a or 0xff141c38)
					pui.outline_rect(batch, lx, ly, 18, 18, row.eq and pui.GOLD_HI or (row.is_sel and pui.GOLD or pui.TRIM))
					pui.shadow_text(batch, ctx, ui_font, 11, row.letter, lx, ly, 18, 18, row.eq and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_CV)

					local gx <const> = lx + 21
					pui.shadow_text(batch, ctx, ui_font, 12, row.glyph, gx, rr.y, 12, rr.h, row.gcol, pui.INK, ALIGN_CV)

					local rx = rr.x + rr.w - 4
					local pill_h <const> = math_min(18, rr.h - 4)
					local pill_y <const> = rr.y + ((rr.h - pill_h) // 2)
					if row.wtag then
						rx = rx - row.wtw
						pui.fill_rect(batch, rx, pill_y, row.wtw, pill_h, 0xd818264c)
						pui.outline_rect(batch, rx, pill_y, row.wtw, pill_h, row.wcol)
						pui.shadow_text(batch, ctx, ui_font, 10, row.wtag, rx, pill_y, row.wtw, pill_h, row.wcol, pui.INK, ALIGN_CV)
						rx = rx - 3
					end
					if row.etag then
						rx = rx - row.etw
						pui.shadow_text(batch, ctx, ui_font, 10, row.etag, rx, rr.y, row.etw, rr.h, row.ecol, pui.INK, ALIGN_RV)
						rx = rx - 3
					end
					if row.btag then
						rx = rx - row.btw
						pui.fill_rect(batch, rx, pill_y, row.btw, pill_h, 0xc8101628)
						pui.outline_rect(batch, rx, pill_y, row.btw, pill_h, row.bcol)
						pui.shadow_text(batch, ctx, ui_font, 10, row.btag, rx, pill_y, row.btw, pill_h, row.bcol, pui.INK, ALIGN_CV)
						rx = rx - 3
					end

					local nx <const> = gx + 14
					local nw <const> = math_max(24, rx - nx)
					batch:add(matclip.rect(nw, rr.h), nx, rr.y)
					pui.shadow_text(batch, ctx, ui_font, fs, row.title, nx, rr.y, 600, rr.h, row.ncol, pui.INK, ALIGN_LV)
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

	-- Selected item detail + count stepper + paginated action buttons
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
		if sel.qb_ok or vm.sel_pinned then
			pui.btn(batch, ctx, r.btn_pin, vm.sel_pin_lbl, hover_x, hover_y, ui_font, 11, vm.sel_pinned and "gold" or "subtle", vm.sel_pin_enabled, nil)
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
			local en <const> = (a.kind == "act_page") or can_cmd
			pui.btn(batch, ctx, r[ACT_IDS[i]], a.label, hover_x, hover_y, ui_font, vm.act_fs, a.style, en, nil)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, modal_kind_sig, quickbar, open_sig, set_open, bottom_top_y_sig)
	local self <const> = setmetatable(table_create(0, 14), InventoryDrawer)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local mobile_portrait <const> = layout.mobile_portrait
	local compact_h <const> = layout.compact_h

	if not open_sig then
		open_sig, set_open = S.signal(false)
	end
	local cat_sig <const>, set_cat <const> = S.signal(0)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	local sel_letter_sig <const>, set_sel_letter <const> = S.signal(nil)
	local count_val_sig <const>, set_count_val <const> = S.signal(0)
	local act_page_sig <const>, set_act_page <const> = S.signal(0)

	local vm <const> = S.memo(function()
		local is_open <const> = open_sig() and (modal_kind_sig() == nil)
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local mp <const> = mobile_portrait()
		local ch <const> = compact_h()
		local tiny <const> = cur_vh < 280 or cur_vw <= 340
		local bot_y <const> = (not mp and cur_vh >= 560 and bottom_top_y_sig) and bottom_top_y_sig() or nil

		local drawer_w <const> = tiny and math_max(260, cur_vw - 12)
			or (mp and math_min(374, cur_vw - 16)
			or (ch and math_min(430, cur_vw - 20)
			or math_min(436, math_max(368, math_floor(cur_vw * 0.34)))))
		local drawer_h <const> = bot_y
			and math_max(320, bot_y - 16)
			or math_max(200, cur_vh - (tiny and 6 or (ch and 14 or 20)))
		local outer_pad <const> = tiny and "3 6 3 0"
			or (bot_y and "10 10 0 0"
			or (ch and "7 10 7 0"
			or (mp and "10 8 10 0" or "10 10 10 0")))
		local drawer_pad <const> = tiny and "5 7" or 8
		local drawer_pad_v <const> = tiny and 10 or 16
		local drawer_pad_h <const> = tiny and 14 or 16
		local col_gap <const> = tiny and 3 or 5
		local scroll_h <const> = tiny and 18 or 24
		local deck_pad <const> = tiny and 4 or 6
		local deck_gap <const> = tiny and 3 or 5
		local sel_hdr_h <const> = tiny and 18 or 22
		local stepper_h <const> = tiny and 20 or 24
		local tab_gap <const> = tiny and 3 or 4
		local inner_w <const> = drawer_w - drawer_pad_h

		if not is_open then
			return {
				visible = false,
				drawer_w = drawer_w, drawer_h = drawer_h, outer_pad = outer_pad,
				drawer_pad = drawer_pad, col_gap = col_gap,
				hdr_h = 28, tab_h = 22, tab_gap = tab_gap, row_h = 28, act_h = 26, wt_w = 82,
				scroll_h = scroll_h, deck_pad = deck_pad, deck_gap = deck_gap,
				sel_hdr_h = sel_hdr_h, stepper_h = stepper_h,
				tab_count = 0, tabs = {}, row_count = 0, rows = {}, filtered = {},
				total = 0, vis_rows = 4, scroll = 0, has_scroll = false,
				selected = nil, sel_idx = nil, sel_pinned = false, sel_pin_enabled = false, sel_pin_lbl = "",
				show_stepper = false, count_val = 0, count_str = "",
				act_count = 0, acts = {}, act_page = 0, act_pages = 1, can_cmd = false,
				title_fs = 13, tab_fs = 11, row_fs = 12, act_fs = 11,
				weight_known = false, weight = 0, cap = 0, encumbrance = 0,
				wt_str = "", enc_str = "", title_str = "", scroll_str = "", sel_title = "",
			}
		end

		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local inv <const> = session.inv_sig()
		local items <const> = (inv and inv.items) or {}
		local item_n <const> = #items
		local weight_known <const> = (inv and inv.weight_known == true) or (hero and hero.weight_known == true) or false
		local weight <const> = weight_known and ((inv and inv.weight) or (hero and hero.inv_weight) or 0) or 0
		local cap <const> = weight_known and ((inv and inv.cap) or (hero and hero.inv_cap) or 1000) or 0
		local encumbrance <const> = math_max(0, math_min(5, (hero and hero.encumbrance) or 0))
		local enc_str <const> = lang.t(ENC_KEYS[encumbrance])
		local wt_str <const> = weight_known and string_format("%d/%d", weight, cap) or enc_str
		local wt_w <const> = math_max(68, math_min(104, ctx:ui_text_width(wt_str, 10) + 12))
		local can_cmd <const> = prompt.ui_cmd_sig()
		local cur_cat = cat_sig()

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
		local tab_h <const> = tiny and 17 or (mp and 26 or 22)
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

		local act_fs <const> = tiny and 10 or (mp and 12 or 11)
		local act_h <const> = tiny and 19 or (mp and 30 or 26)
		local all_acts <const> = table_create(MAX_ACTS, 0)
		local an = 0
		local show_stepper = false
		local count_val = 0
		local count_str = ""
		local sel_pinned = false
		local sel_pin_enabled = false
		local sel_pin_lbl = ""
		local sel_title = ""
		if sel then
			-- Upstream objnam.c:1707: individual item weight is strictly wizard+wizweight only
			if sel.weight ~= nil and sel.weight >= 0 then
				sel_title = string_format("[%s] %s (%d)", sel.letter, display_item_title(sel), sel.weight)
			else
				sel_title = string_format("[%s] %s", sel.letter, display_item_title(sel))
			end
			if quickbar then
				sel_pinned = quickbar:is_item_pinned(sel)
				if sel.qb_ok or sel_pinned then
					sel_pin_enabled = sel_pinned or not quickbar:is_full()
					sel_pin_lbl = sel_pinned and lang.t("inv.pinned")
						or (sel_pin_enabled and lang.t("inv.pin") or lang.t("inv.pin_full"))
				end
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
					local lbl_key = def.key
					local style = def.style
					if def.act == "apply" and sel.cat == 5 then
						lbl_key = "inv.act.break_wand"
						style = "danger"
					end
					local lbl <const> = lang.t(lbl_key)
					local bw <const> = math_max(tiny and 42 or (mp and 58 or 50), ctx:ui_text_width(lbl, act_fs) + 14)
					an = an + 1
					all_acts[an] = { act = def.act, label = lbl, style = style, w = math_min(inner_w - 16, bw) }
				end
			end
		end

		local hdr_h <const> = tiny and 20 or (ch and 26 or 30)
		local row_h <const> = tiny and 20 or (ch and 25 or (mp and 34 or 28))
		local tab_rows <const> = wrap_rows(tabs, tn, inner_w, tab_gap)
		local tabs_h <const> = tab_rows * tab_h + math_max(0, tab_rows - 1) * tab_gap

		-- Exact action pagination budget: never drop actions; paginate when height is constrained
		local act_wrap_w <const> = math_max(120, inner_w - deck_pad * 2)
		local full_act_rows <const> = sel and wrap_rows(all_acts, an, act_wrap_w, 4) or 0
		local min_list_rows <const> = tiny and 2 or 3
		local base_gaps <const> = sel and (col_gap * 3) or (col_gap * 2)
		local fixed_overhead <const> = drawer_pad_v + hdr_h + tabs_h + base_gaps + 6 -- drawer pad + hdr + tabs + gaps + list pad
		local scroll_reserve <const> = (fn > min_list_rows) and (scroll_h + col_gap) or 0
		local deck_base <const> = sel and (deck_pad * 2 + sel_hdr_h + (show_stepper and (stepper_h + deck_gap) or 0) + (an > 0 and deck_gap or 0)) or 0
		local max_acts_h <const> = drawer_h - fixed_overhead - scroll_reserve - row_h * min_list_rows - deck_base
		local max_act_rows <const> = math_max(1, math_floor((max_acts_h + 4) / (act_h + 4)))

		local acts, act_count, act_page, act_pages = all_acts, an, 0, 1
		local vis_act_rows = full_act_rows
		if sel and an > 0 and full_act_rows > max_act_rows then
			local pages <const>, pcnt <const> = paginate_actions(all_acts, an, act_wrap_w, 4, max_act_rows)
			if pcnt > 1 then
				act_pages = pcnt
				act_page = math_max(0, math_min(pcnt - 1, act_page_sig()))
				acts = pages[act_page + 1]
				act_count = #acts
				vis_act_rows = wrap_rows(acts, act_count, act_wrap_w, 4)
			end
		end

		local deck_h = 0
		if sel then
			deck_h = deck_pad * 2 + sel_hdr_h + (show_stepper and (stepper_h + deck_gap) or 0)
				+ (vis_act_rows > 0 and (deck_gap + vis_act_rows * act_h + (vis_act_rows - 1) * 4) or 0)
		end

		-- Exact Yoga list_box inner height (guarantees vis_rows * row_h <= list_box inner height)
		local list_avail_no_sc <const> = drawer_h - drawer_pad_v - hdr_h - tabs_h - deck_h - base_gaps - 6
		local vis_no_sc <const> = math_max(1, math_min(MAX_ROWS, math_floor(list_avail_no_sc / row_h)))
		local has_scroll <const> = fn > vis_no_sc
		local vis_rows = vis_no_sc
		if has_scroll then
			local list_avail_sc <const> = list_avail_no_sc - scroll_h - col_gap
			vis_rows = math_max(1, math_min(MAX_ROWS, math_floor(list_avail_sc / row_h)))
		end
		local max_sc <const> = math_max(0, fn - vis_rows)
		local scroll <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local rc = math_min(vis_rows, fn - scroll)
		if rc < 0 then rc = 0 end

		-- Pre-format visible rows inside memo (zero per-frame string.format / ui_text_width in draw)
		local rows <const> = table_create(rc, 0)
		local sel_let <const> = sel and sel.letter or nil
		for i = 1, rc do
			local it <const> = filtered[scroll + i]
			local is_sel <const> = (sel_let ~= nil and sel_let == it.letter)
			local wtag <const>, wcol <const> = format_worn_tag(it.worn or 0)
			local etag <const>, ecol <const> = format_ench_tag(it)
			local btag <const>, bcol <const> = format_buc_tag(it.buc or 0)
			rows[i] = {
				letter = it.letter,
				glyph = it.glyph or "*",
				gcol = CAT_GLYPH_COLOR[it.cat] or pui.SUB,
				eq = ((it.worn or 0) & EQUIP_MASK) ~= 0,
				is_sel = is_sel,
				title = display_item_title(it),
				ncol = (it.buc == 3) and pui.CRIMSON or (is_sel and pui.GOLD_HI or pui.TXT),
				wtag = wtag, wcol = wcol, wtw = wtag and (ctx:ui_text_width(wtag, 10) + 8) or 0,
				etag = etag, ecol = ecol, etw = etag and (ctx:ui_text_width(etag, 10) + 4) or 0,
				btag = btag, bcol = bcol, btw = btag and (ctx:ui_text_width(btag, 10) + 6) or 0,
			}
		end

		return {
			visible = true,
			drawer_w = drawer_w,
			drawer_h = drawer_h,
			outer_pad = outer_pad,
			drawer_pad = drawer_pad,
			col_gap = col_gap,
			hdr_h = hdr_h,
			tab_h = tab_h,
			tab_gap = tab_gap,
			row_h = row_h,
			act_h = act_h,
			wt_w = wt_w,
			scroll_h = scroll_h,
			deck_pad = deck_pad,
			deck_gap = deck_gap,
			sel_hdr_h = sel_hdr_h,
			stepper_h = stepper_h,
			title_fs = tiny and 12 or 13,
			tab_fs = tab_fs,
			row_fs = tiny and 11 or 12,
			act_fs = act_fs,
			title_str = string_format("%s (%d)", lang.t("inv.title"), item_n),
			wt_str = wt_str,
			enc_str = enc_str,
			weight_known = weight_known,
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
			sel_pin_enabled = sel_pin_enabled,
			sel_pin_lbl = sel_pin_lbl,
			show_stepper = show_stepper,
			count_val = count_val,
			count_str = count_str,
			act_count = act_count,
			acts = acts,
			act_page = act_page,
			act_pages = act_pages,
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
		gap = S.memo(function() return vm().tab_gap end),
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
		minHeight = S.memo(function() return vm().row_h + 6 end),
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
			padding = S.memo(function() return vm().drawer_pad end),
			gap = S.memo(function() return vm().col_gap end),
			display = S.memo(function() return vm().visible and "flex" or "none" end),
			Row {
				id = "hdr",
				width = "100%",
				height = S.memo(function() return vm().hdr_h end),
				alignItems = "center",
				gap = 6,
				Box { id = "hdr_title", flex = 1, height = "100%" },
				Box { id = "hdr_wt", width = S.memo(function() return vm().wt_w end), height = 16 },
				Box { id = "btn_close", width = 24, height = S.memo(function() return math_min(24, vm().hdr_h) end) },
			},
			Row(tab_nodes),
			Column(row_nodes),
			Row {
				id = "scroll_row",
				width = "100%",
				height = S.memo(function() return vm().scroll_h end),
				alignItems = "center",
				gap = 4,
				display = S.memo(function() return vm().has_scroll and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = S.memo(function() return math_min(22, vm().scroll_h) end) },
				Box { id = "btn_dn", width = 26, height = S.memo(function() return math_min(22, vm().scroll_h) end) },
				Box { id = "scroll_info", flex = 1, height = "100%" },
			},
			Column {
				id = "deck",
				width = "100%",
				padding = S.memo(function() return vm().deck_pad end),
				gap = S.memo(function() return vm().deck_gap end),
				display = S.memo(function() return vm().selected ~= nil and "flex" or "none" end),
				Row {
					id = "sel_hdr",
					width = "100%",
					height = S.memo(function() return vm().sel_hdr_h end),
					alignItems = "center",
					gap = 6,
					Box { id = "sel_name", flex = 1, height = "100%" },
					Box {
						id = "btn_pin",
						width = 64,
						height = S.memo(function() return vm().sel_hdr_h end),
						display = S.memo(function()
							local v <const> = vm()
							local s <const> = v.selected
							return (s and (s.qb_ok or v.sel_pinned)) and "flex" or "none"
						end),
					},
				},
				Row {
					id = "stepper",
					width = "100%",
					height = S.memo(function() return vm().stepper_h end),
					alignItems = "center",
					gap = 4,
					display = S.memo(function() return vm().show_stepper and "flex" or "none" end),
					Box { id = "cnt_lbl", width = 44, height = "100%" },
					Box { id = "btn_cnt_1", width = 26, height = S.memo(function() return math_min(22, vm().stepper_h) end) },
					Box { id = "btn_cnt_dec", width = 26, height = S.memo(function() return math_min(22, vm().stepper_h) end) },
					Box { id = "cnt_val", flex = 1, height = S.memo(function() return math_min(22, vm().stepper_h) end) },
					Box { id = "btn_cnt_inc", width = 26, height = S.memo(function() return math_min(22, vm().stepper_h) end) },
					Box { id = "btn_cnt_all", width = 46, height = S.memo(function() return math_min(22, vm().stepper_h) end) },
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
	self._set_act_page = set_act_page
	self._vm = vm
	self._rects = tree.rects
	self._drag_acc = 0
	return self
end

return mod
