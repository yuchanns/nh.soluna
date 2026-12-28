-- Non-blocking Style C Character Sheet Modal (^X or clicking top-left HeroCard).
-- 3 clean tabs: (1) Attributes & Vitals (6 stats with exact insight.c hide_innate_value & 18/xx),
-- (2) Resistances & Traits (strictly spoiler-safe: visible status always; hidden resistances/intrinsics
-- ONLY in wizard/discover mode matching doattributes()), (3) Voluntary Conducts & Journey (#conduct).
-- Declarative Yoga layout (ui.signal + ui.view), zero steady-frame allocations.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_concat <const> = table.concat
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local roles_mod <const> = require "nh.roles"
local stage_mod <const> = require "world.stage"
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
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local pt_in <const> = draw_mod.pt_in
local step_touch_drag <const> = draw_mod.step_touch_drag

local ENC_KEYS <const> = {
	[0] = "inv.enc.0",
	[1] = "inv.enc.1",
	[2] = "inv.enc.2",
	[3] = "inv.enc.3",
	[4] = "inv.enc.4",
	[5] = "inv.enc.5",
}

local EMPTY_PORTRAIT <const> = { sprites = {}, n = 0 }
local MAX_LINES <const> = 14
local STAT_KEYS <const> = { "sheet.stat.str", "sheet.stat.dex", "sheet.stat.con", "sheet.stat.int", "sheet.stat.wis", "sheet.stat.cha" }
local TAB_IDS <const> = { "ctab_1", "ctab_2", "ctab_3" }
local STAT_IDS <const> = { "cstat_1", "cstat_2", "cstat_3", "cstat_4", "cstat_5", "cstat_6" }
local LINE_IDS <const> = table_create(MAX_LINES, 0)
for i = 1, MAX_LINES do LINE_IDS[i] = "cline_" .. i end

local function tone_colors(tone)
	if tone == 1 then return pui.JADE_BG, pui.JADE_RIM, pui.JADE end
	if tone == 2 then return pui.AMBER_BG, pui.AMBER_RIM, pui.AMBER end
	if tone == 3 then return pui.CRIMSON_BG, pui.CRIMSON_RIM, pui.CRIMSON end
	if tone == 4 then return pui.CYAN_BG, pui.CYAN_RIM, pui.CYAN end
	if tone == 5 then return pui.VIOLET_BG, pui.VIOLET_RIM, pui.VIOLET end
	return 0xd0141c38, pui.TRIM, pui.SUB
end

local function draw_bust_portrait(batch, r, portrait)
	local x <const>, y <const>, sz <const> = r.x, r.y, r.w
	if sz <= 4 then return end
	pui.fill_rect(batch, x - 1, y - 1, sz + 2, sz + 2, pui.INK)
	pui.fill_rect(batch, x + 1, y + 1, sz - 2, sz - 2, 0xff192344)
	local ln <const> = portrait.n
	if ln > 0 then
		local sprs <const> = portrait.sprites
		local cx <const> = x + (sz // 2)
		local foot_y <const> = y + sz + (sz >= 44 and 10 or 11)
		batch:add(matclip.rect(sz - 2, sz - 2), x + 1, y + 1)
		batch:depth(1.0)
		for i = 1, ln do
			batch:add(sprs[i], cx, foot_y)
		end
		batch:depth()
		batch:add(matclip.rect())
	end
	pui.outline_rect(batch, x, y, sz, sz, pui.GOLD)
	pui.outline_rect(batch, x + 1, y + 1, sz - 2, sz - 2, pui.GOLD_DK)
end

local CharSheet <const> = {}
CharSheet.__index = CharSheet

function CharSheet:is_open()
	return self.open_sig()
end

function CharSheet:open(tab_idx)
	S.begin_batch()
	if tab_idx and tab_idx >= 1 and tab_idx <= 3 then
		self._set_tab(tab_idx)
	end
	self._set_scroll(0)
	self._set_open(true)
	S.end_batch()
end

function CharSheet:close()
	if self.open_sig() then
		self._set_open(false)
		return true
	end
	return false
end

function CharSheet:toggle()
	if self.open_sig() then
		self:close()
	else
		self:open()
	end
end

function CharSheet:reset()
	S.begin_batch()
	self._set_open(false)
	self._set_tab(1)
	self._set_scroll(0)
	self._drag_acc = 0
	S.end_batch()
end

function CharSheet:set_tab(idx)
	if idx >= 1 and idx <= 3 then
		S.begin_batch()
		self._set_tab(idx)
		self._set_scroll(0)
		S.end_batch()
	end
end

function CharSheet:scroll_by(delta)
	local vm <const> = self._vm()
	if not vm.visible or vm.total_lines <= vm.vis_lines then
		return false
	end
	local max_sc <const> = math_max(0, vm.total_lines - vm.vis_lines)
	local nxt <const> = math_max(0, math_min(max_sc, vm.scroll + delta))
	if nxt == vm.scroll then
		return false
	end
	self._set_scroll(nxt)
	return true
end

function CharSheet:reset_touch_drag()
	self._drag_acc = 0
end

function CharSheet:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm.visible or vm.total_lines <= vm.vis_lines then
		return
	end
	local acc <const>, delta <const> = step_touch_drag(self._drag_acc, dy, math_max(18, vm.line_h))
	self._drag_acc = acc
	if delta ~= 0 and not self:scroll_by(delta) then
		self._drag_acc = 0
	end
end

function CharSheet:is_over(x, y)
	if not self.open_sig() then
		return false
	end
	return pt_in(x, y, self._rects.modal)
end

function CharSheet:hit_test(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not pt_in(x, y, r.modal) then
		return { kind = "close" }
	end
	if pt_in(x, y, r.btn_close) then
		return { kind = "close" }
	end
	for i = 1, 3 do
		if pt_in(x, y, r[TAB_IDS[i]]) then
			return { kind = "tab", idx = i }
		end
	end
	if vm.has_scroll then
		if pt_in(x, y, r.btn_up) then return { kind = "scroll", delta = -math_max(1, vm.vis_lines - 1) } end
		if pt_in(x, y, r.btn_dn) then return { kind = "scroll", delta = math_max(1, vm.vis_lines - 1) } end
	end
	return { kind = "consume" }
end

function CharSheet:apply_local_hit(hit)
	if not hit then return false end
	if hit.kind == "close" then
		self:close()
		return true
	elseif hit.kind == "tab" then
		self:set_tab(hit.idx)
		return true
	elseif hit.kind == "scroll" then
		self:scroll_by(hit.delta)
		return true
	elseif hit.kind == "consume" then
		return true
	end
	return false
end

function CharSheet:draw(batch, ctx, hover_x, hover_y, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 or rm.h <= 0 then
		return
	end

	pui.fill_rect(batch, 0, 0, self._vw(), self._vh(), 0x70060812)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	-- Header: Hero portrait + Name/Rank/Identity + close
	if r.portrait and r.portrait.w > 0 then
		draw_bust_portrait(batch, r.portrait, self._portrait_sig())
	end
	local rh1 <const> = r.hdr_line1
	if rh1 and rh1.w > 0 then
		batch:add(matclip.rect(rh1.w, rh1.h), rh1.x, rh1.y)
		pui.shadow_text(batch, ctx, ui_font, vm.title_fs, vm.hdr_title, rh1.x, rh1.y, 600, rh1.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end
	local rh2 <const> = r.hdr_line2
	if rh2 and rh2.w > 0 then
		batch:add(matclip.rect(rh2.w, rh2.h), rh2.x, rh2.y)
		pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, vm.hdr_sub, rh2.x, rh2.y, 600, rh2.h, pui.FLANK, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end
	local rh3 <const> = r.hdr_line3
	if rh3 and rh3.w > 0 and vm.hdr_loc ~= "" then
		batch:add(matclip.rect(rh3.w, rh3.h), rh3.x, rh3.y)
		pui.shadow_text(batch, ctx, ui_font, 10, vm.hdr_loc, rh3.x, rh3.y, 600, rh3.h, pui.SUB, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end
	pui.btn(batch, ctx, r.btn_close, "×", hover_x, hover_y, ui_font, 13, "subtle", true, nil)

	-- 3 Tabs
	for i = 1, 3 do
		pui.btn(batch, ctx, r[TAB_IDS[i]], vm.tab_labels[i], hover_x, hover_y, ui_font, vm.tab_fs, vm.tab == i and "gold" or "subtle", true, nil)
	end

	-- Body trough
	local rb <const> = r.body
	if rb and rb.w > 0 and rb.h > 0 then
		pui.trough(batch, rb.x, rb.y, rb.w, rb.h, false, false)

		-- Tab 1 top: 6 Core Characteristics grid (2x3)
		if vm.tab == 1 and vm.stats then
			for i = 1, 6 do
				local rs <const> = r[STAT_IDS[i]]
				local st <const> = vm.stats[i]
				if rs and rs.w > 0 and st then
					pui.fill_rect(batch, rs.x, rs.y, rs.w, rs.h, 0xe0162044)
					pui.outline_rect(batch, rs.x, rs.y, rs.w, rs.h, st.buffed and pui.JADE_RIM or (st.drained and pui.CRIMSON_RIM or pui.TRIM))
					local top_h <const> = st.sub ~= "" and math_floor(rs.h * 0.56) or rs.h
					pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, st.label, rs.x + 6, rs.y, 38, top_h, pui.SUB, pui.INK, ALIGN_LV)
					pui.shadow_text(batch, ctx, ui_font, vm.val_fs, st.cur_str, rs.x + 42, rs.y, rs.w - 48, top_h, st.val_col, pui.INK, ALIGN_RV)
					if st.sub ~= "" then
						batch:add(matclip.rect(rs.w - 8, rs.h - top_h), rs.x + 4, rs.y + top_h)
						pui.shadow_text(batch, ctx, ui_font, 10, st.sub, rs.x + 4, rs.y + top_h, 240, rs.h - top_h, pui.MUTED, pui.INK, ALIGN_LV)
						batch:add(matclip.rect())
					end
				end
			end
		end

		-- Scrollable body lines (Vitals on Tab 1; Status + Traits on Tab 2; Conducts on Tab 3)
		for i = 1, vm.line_count do
			local ln <const> = vm.lines[i]
			local rl <const> = r[LINE_IDS[i]]
			if rl and rl.w > 0 and ln then
				if ln.kind == "hdr" then
					pui.fill_rect(batch, rl.x, rl.y + rl.h - 1, rl.w, 1, pui.GOLD_DK)
					pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, ln.text, rl.x + 2, rl.y, rl.w - 4, rl.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
				elseif ln.kind == "kv" then
					if (i % 2) == 0 then
						pui.fill_rect(batch, rl.x, rl.y, rl.w, rl.h, 0x38162042)
					end
					local lbl_w <const> = math_floor(rl.w * 0.36)
					local val_x <const> = rl.x + lbl_w + 4
					local val_w <const> = math_max(40, rl.x + rl.w - val_x - 4)
					batch:add(matclip.rect(lbl_w, rl.h), rl.x + 4, rl.y)
					pui.shadow_text(batch, ctx, ui_font, vm.line_fs, ln.k, rl.x + 4, rl.y, lbl_w, rl.h, pui.SUB, pui.INK, ALIGN_LV)
					batch:add(matclip.rect())
					batch:add(matclip.rect(val_w, rl.h), val_x, rl.y)
					pui.shadow_text(batch, ctx, ui_font, vm.line_fs, ln.v, val_x, rl.y, val_w, rl.h, ln.col or pui.TXT, pui.INK, ALIGN_RV)
					batch:add(matclip.rect())
				elseif ln.kind == "lock" then
					pui.fill_rect(batch, rl.x, rl.y + 1, rl.w, rl.h - 2, pui.AMBER_BG)
					pui.outline_rect(batch, rl.x, rl.y + 1, rl.w, rl.h - 2, pui.AMBER_RIM)
					batch:add(matclip.rect(rl.w - 10, rl.h - 4), rl.x + 5, rl.y + 2)
					pui.shadow_text(batch, ctx, ui_font, ln.fs or 11, ln.text, rl.x + 5, rl.y + 2, rl.w - 10, rl.h - 4, pui.AMBER, pui.INK, ln.multiline and ALIGN_LT or ALIGN_CV)
					batch:add(matclip.rect())
				else
					local bg <const>, rim <const>, fg <const> = tone_colors(ln.tone)
					pui.fill_rect(batch, rl.x, rl.y + 1, rl.w, rl.h - 2, bg)
					pui.outline_rect(batch, rl.x, rl.y + 1, rl.w, rl.h - 2, rim)
					batch:add(matclip.rect(rl.w - 10, rl.h), rl.x + 5, rl.y)
					pui.shadow_text(batch, ctx, ui_font, vm.line_fs, ln.text, rl.x + 5, rl.y, 600, rl.h, fg, pui.INK, ALIGN_LV)
					batch:add(matclip.rect())
				end
			end
		end
	end

	-- Footer
	local rf <const> = r.ftr_info
	if rf and rf.w > 20 then
		batch:add(matclip.rect(rf.w, rf.h), rf.x, rf.y)
		pui.shadow_text(batch, ctx, ui_font, 10, vm.footer_str, rf.x, rf.y, 600, rf.h, pui.SUB, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end
	if vm.has_scroll then
		pui.btn(batch, ctx, r.btn_up, "▲", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll > 0, nil)
		pui.btn(batch, ctx, r.btn_dn, "▼", hover_x, hover_y, ui_font, 11, "subtle", vm.scroll + vm.vis_lines < vm.total_lines, nil)
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, world, modal_kind_sig)
	local self <const> = setmetatable(table_create(0, 10), CharSheet)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local open_sig <const>, set_open <const> = S.signal(false)
	local tab_sig <const>, set_tab <const> = S.signal(1)
	local scroll_sig <const>, set_scroll <const> = S.signal(0)

	local portrait_sig <const> = S.memo(function()
		if not world.ready_sig() or not world._sheets then
			return EMPTY_PORTRAIT
		end
		local pairs_buf <const> = table_create(12, 0)
		local ln <const> = stage_mod.collect_char_layers(world._sheets, 1, 1, pairs_buf)
		local sprs <const> = table_create(ln, 0)
		for i = 1, ln do
			sprs[i] = pairs_buf[i][1]
		end
		return { sprites = sprs, n = ln }
	end)

	local vm <const> = S.memo(function()
		local is_open <const> = open_sig() and (modal_kind_sig() == nil)
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local tiny <const> = cur_vh < 280 or cur_vw <= 340

		local modal_w <const> = tiny and math_max(280, cur_vw - 12) or math_min(580, cur_vw - 16)
		local modal_h <const> = math_max(204, math_min(tiny and 228 or 500, cur_vh - (ch and 14 or 32)))
		local port_sz <const> = tiny and 0 or (ch and 38 or 48)
		local hdr_h <const> = tiny and 34 or (ch and 42 or 52)
		local tab_h <const> = tiny and 22 or 26
		local tab <const> = tab_sig()

		local tab_labels <const> = {
			lang.t("sheet.tab.attrs"),
			lang.t("sheet.tab.traits"),
			lang.t("sheet.tab.conducts"),
		}

		if not is_open then
			return {
				visible = false,
				modal_w = modal_w, modal_h = modal_h, port_sz = port_sz, hdr_h = hdr_h, tab_h = tab_h,
				stat_w = 80, stat_h = 34, line_h = 22, tab = tab, tab_labels = tab_labels,
				title_fs = 13, sub_fs = 11, val_fs = 13, tab_fs = 11, line_fs = 11,
				hdr_title = "", hdr_sub = "", hdr_loc = "", footer_str = "",
				stats = nil, total_lines = 0, vis_lines = 4, scroll = 0, has_scroll = false,
				line_count = 0, lines = {},
			}
		end

		local cs <const> = session:char_sheet()
		if not cs or not cs.ready then
			return {
				visible = true,
				modal_w = modal_w, modal_h = modal_h, port_sz = port_sz, hdr_h = hdr_h, tab_h = tab_h,
				stat_w = 80, stat_h = 34, line_h = 22, tab = tab, tab_labels = tab_labels,
				title_fs = 13, sub_fs = 11, val_fs = 13, tab_fs = 11, line_fs = 11,
				hdr_title = lang.t("sheet.title"), hdr_sub = "", hdr_loc = "", footer_str = "",
				stats = nil, total_lines = 0, vis_lines = 4, scroll = 0, has_scroll = false,
				line_count = 0, lines = {},
			}
		end

		local role_s <const> = lang.t(roles_mod.ROLE_KEY[cs.role] or "cc.role.Sam")
		local rank_s <const> = (cs.rank and cs.rank ~= "") and cs.rank or role_s
		local hdr_title <const> = string_format("%s · %s (%s)", cs.name or "", rank_s, lang.t("hud.lv", { n = cs.xl or 1 }))
		local hdr_sub <const> = string_format("%s · %s · %s · %s", cs.race or "", cs.gender or "", cs.align or "", cs.deity or "")
		local hdr_loc <const> = string_format("%s · %s: %d", cs.location or "", lang.t("sheet.turns"), cs.moves or 0)

		-- Build 6 core characteristic cards (Tab 1)
		local stats_cards = nil
		if tab == 1 and cs.stats then
			stats_cards = table_create(6, 0)
			for i = 1, 6 do
				local st <const> = cs.stats[i]
				local sub = ""
				local buffed, drained = false, false
				if st and not st.hide_innate then
					if st.cur > st.base then buffed = true
					elseif st.cur < st.base or st.base < st.peak then drained = true end
					local parts <const> = {}
					if st.cur ~= st.base then
						parts[#parts + 1] = lang.t("sheet.base") .. ":" .. (st.base_str or "")
					end
					if st.base ~= st.peak then
						parts[#parts + 1] = lang.t("sheet.peak") .. ":" .. (st.peak_str or "")
					end
					if #parts == 0 and st.limit_str and st.limit_str ~= "" then
						parts[#parts + 1] = lang.t("sheet.max") .. ":" .. st.limit_str
					end
					sub = table_concat(parts, " ")
				end
				stats_cards[i] = {
					label = lang.t(STAT_KEYS[i]),
					cur_str = st and st.cur_str or "?",
					sub = sub,
					buffed = buffed,
					drained = drained,
					val_col = buffed and pui.JADE or (drained and pui.CRIMSON or pui.GOLD_HI),
				}
			end
		end

		-- Build scrollable body rows per active tab
		local inner_w <const> = modal_w - 28
		local line_h <const> = tiny and 20 or (ch and 21 or 24)
		local ufid <const> = ctx.ui_font()
		local all_lines <const> = {}
		local function add_hdr(txt)
			all_lines[#all_lines + 1] = { kind = "hdr", text = txt, h = line_h }
		end
		local function add_kv(k, v, col)
			all_lines[#all_lines + 1] = { kind = "kv", k = k, v = v, col = col, h = line_h }
		end
		local function add_item(txt, tone)
			all_lines[#all_lines + 1] = { kind = "item", text = txt, tone = tone or 0, h = line_h }
		end
		local function add_lock(txt)
			local lfs <const> = tiny and 10 or 11
			local tw <const> = math_max(60, inner_w - 12)
			local mh <const> = (ufid > 0) and ctx:measure_height(ufid, lfs, txt, tw, 64) or lfs
			local multi <const> = mh > (lfs + 4)
			local lh <const> = math_max(line_h, mh + 10)
			all_lines[#all_lines + 1] = { kind = "lock", text = txt, h = lh, fs = lfs, multiline = multi }
		end

		if tab == 1 then
			add_hdr(lang.t("sheet.sec.vitals"))
			add_kv("HP / MP", string_format("%d/%d  ·  %d/%d", cs.hp or 0, cs.hpmax or 0, cs.pw or 0, cs.pwmax or 0), pui.GOLD_HI)
			add_kv(lang.t("sheet.ac_xp"), string_format("AC %d  ·  XP %d%s",
				cs.ac or 10, cs.exp or 0,
				(cs.exp_next and cs.exp_next > 0) and string_format(" (+%d)", cs.exp_next) or ""), pui.TXT)
			local gold_v <const> = (cs.hidden_gold and cs.hidden_gold > 0)
				and string_format("$%d (+$%d)", cs.gold or 0, cs.hidden_gold)
				or string_format("$%d", cs.gold or 0)
			-- Match upstream insight.c:1236/1246: exact carry weight is strictly wizard-only;
			-- normal play displays qualitative encumbrance level only.
			local load_v <const> = cs.weight_known
				and string_format("%d / %d", cs.inv_weight or 0, cs.weight_cap or 1000)
				or lang.t(ENC_KEYS[math_max(0, math_min(5, cs.encumbrance or 0))])
			add_kv(lang.t("sheet.gold_wt"), string_format("%s  ·  %s", gold_v, load_v), pui.FLANK)
			add_kv(lang.t("sheet.weapon"), cs.wep_summary or "", pui.TXT)
			if cs.wep_skill and cs.wep_skill ~= "" then
				add_kv(lang.t("sheet.skill"), cs.wep_skill, pui.CYAN)
			end
			if cs.armor_note and cs.armor_note ~= "" then
				add_kv(lang.t("sheet.armor"), cs.armor_note, pui.SUB)
			end
			if cs.orig_align and cs.orig_align ~= "" then
				add_kv(lang.t("sheet.orig_align"), cs.orig_align, pui.AMBER)
			end
		elseif tab == 2 then
			add_hdr(lang.t("sheet.sec.status"))
			local st_list <const> = cs.statuses or {}
			if #st_list == 0 then
				add_item(lang.t("sheet.status_normal"), 1)
			else
				for i = 1, #st_list do
					add_item(st_list[i].text, st_list[i].tone)
				end
			end
			add_hdr(lang.t("sheet.sec.intrinsics"))
			if cs.magic_enlight then
				local mg_list <const> = cs.magics or {}
				if #mg_list == 0 then
					add_item(lang.t("sheet.no_intrinsics"), 0)
				else
					for i = 1, #mg_list do
						add_item(mg_list[i].text, mg_list[i].tone)
					end
				end
			else
				add_lock(lang.t("sheet.hidden_intrinsics"))
			end
		else
			add_hdr(lang.t("sheet.sec.conducts"))
			local cd_list <const> = cs.conducts or {}
			for i = 1, #cd_list do
				local c <const> = cd_list[i]
				local prefix <const> = (c.kind == 3) and "★ " or ((c.kind == 4) and "· " or "◆ ")
				add_item(prefix .. c.text, c.tone)
			end
		end

		local stat_cols <const> = 3
		local stat_w <const> = math_max(68, (inner_w - (stat_cols - 1) * 5) // stat_cols)
		local stat_h <const> = tiny and 28 or (ch and 32 or 38)
		local stats_block_h <const> = (tab == 1) and (stat_h * 2 + 11) or 0

		local ftr_h <const> = 24
		local avail_h <const> = math_max(line_h * 2, modal_h - hdr_h - tab_h - ftr_h - stats_block_h - 42)
		local total_lines <const> = #all_lines
		-- Height-budget line fit so multiline banners never overflow the body trough
		local function fit_from(start_idx)
			local used = 0
			local cnt = 0
			for k = start_idx, total_lines do
				local h <const> = all_lines[k].h + (cnt > 0 and 2 or 0)
				if cnt > 0 and used + h > avail_h then
					break
				end
				used = used + h
				cnt = cnt + 1
				if cnt >= MAX_LINES then break end
			end
			return cnt
		end
		local base_fit <const> = fit_from(1)
		local has_scroll <const> = base_fit < total_lines
		local max_sc = 0
		if has_scroll then
			max_sc = math_max(0, total_lines - 1)
			while max_sc > 0 and (max_sc + fit_from(max_sc + 1)) >= total_lines do
				if (max_sc - 1 + fit_from(max_sc)) < total_lines then
					break
				end
				max_sc = max_sc - 1
			end
		end
		local scroll <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local lc <const> = fit_from(scroll + 1)
		local vis_lines <const> = math_max(1, lc)
		local lines <const> = table_create(lc, 0)
		for i = 1, lc do
			lines[i] = all_lines[scroll + i]
		end

		local ftr_str <const> = has_scroll
			and string_format("%d-%d / %d", scroll + 1, scroll + lc, total_lines)
			or (touch and lang.t("sheet.hint_touch") or lang.t("sheet.hint_desktop"))

		return {
			visible = true,
			modal_w = modal_w,
			modal_h = modal_h,
			port_sz = port_sz,
			hdr_h = hdr_h,
			tab_h = tab_h,
			stat_w = stat_w,
			stat_h = stat_h,
			line_h = line_h,
			tab = tab,
			tab_labels = tab_labels,
			title_fs = tiny and 11 or 13,
			sub_fs = tiny and 10 or 11,
			val_fs = tiny and 12 or 13,
			tab_fs = tiny and 10 or 11,
			line_fs = tiny and 10 or 11,
			hdr_title = hdr_title,
			hdr_sub = hdr_sub,
			hdr_loc = hdr_loc,
			footer_str = ftr_str,
			stats = stats_cards,
			total_lines = total_lines,
			vis_lines = vis_lines,
			scroll = scroll,
			has_scroll = has_scroll,
			line_count = lc,
			lines = lines,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local stat_nodes <const> = {
		id = "stats_grid",
		width = "100%",
		wrap = "wrap",
		gap = 5,
		display = S.memo(function() return (vm().visible and vm().tab == 1) and "flex" or "none" end),
	}
	for i = 1, 6 do
		stat_nodes[i] = Box {
			id = STAT_IDS[i],
			width = S.memo(function() return vm().stat_w end),
			height = S.memo(function() return vm().stat_h end),
		}
	end

	local line_nodes <const> = {
		id = "lines_col",
		width = "100%",
		flex = 1,
		gap = 2,
		overflow = "hidden",
	}
	for i = 1, MAX_LINES do
		local idx <const> = i
		line_nodes[i] = Box {
			id = LINE_IDS[i],
			width = "100%",
			height = S.memo(function()
				local v <const> = vm()
				local ln <const> = idx <= v.line_count and v.lines[idx] or nil
				return (ln and ln.h) or v.line_h
			end),
			display = S.memo(function() return idx <= vm().line_count and "flex" or "none" end),
		}
	end

	local view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "center",
		justify = "center",
		Column {
			id = "modal",
			width = S.memo(function() return vm().modal_w end),
			height = S.memo(function() return vm().modal_h end),
			padding = 8,
			gap = 6,
			display = S.memo(function() return vm().visible and "flex" or "none" end),
			Row {
				id = "hdr",
				width = "100%",
				height = S.memo(function() return vm().hdr_h end),
				alignItems = "center",
				gap = 7,
				Box {
					id = "portrait",
					width = S.memo(function() return vm().port_sz end),
					height = S.memo(function() return vm().port_sz end),
					display = S.memo(function() return vm().port_sz > 0 and "flex" or "none" end),
				},
				Column {
					id = "hdr_text",
					flex = 1,
					height = "100%",
					justify = "space-between",
					Box { id = "hdr_line1", width = "100%", height = 16 },
					Box { id = "hdr_line2", width = "100%", height = 14 },
					Box {
						id = "hdr_line3",
						width = "100%",
						height = 13,
						display = S.memo(function() return vm().port_sz > 0 and "flex" or "none" end),
					},
				},
				Box { id = "btn_close", width = 26, height = 24 },
			},
			Row {
				id = "tabs",
				width = "100%",
				height = S.memo(function() return vm().tab_h end),
				gap = 5,
				Box { id = TAB_IDS[1], flex = 1, height = "100%" },
				Box { id = TAB_IDS[2], flex = 1, height = "100%" },
				Box { id = TAB_IDS[3], flex = 1, height = "100%" },
			},
			Column {
				id = "body",
				width = "100%",
				flex = 1,
				padding = 6,
				gap = 6,
				overflow = "hidden",
				Row(stat_nodes),
				Column(line_nodes),
			},
			Row {
				id = "ftr",
				width = "100%",
				height = 24,
				alignItems = "center",
				gap = 4,
				Box { id = "ftr_info", flex = 1, height = "100%" },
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
	self._set_tab = set_tab
	self._set_scroll = set_scroll
	self._portrait_sig = portrait_sig
	self._vw = vw
	self._vh = vh
	self._vm = vm
	self._rects = tree.rects
	self._drag_acc = 0
	return self
end

return mod
