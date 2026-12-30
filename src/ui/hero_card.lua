-- HeroCard, 30-condition + 6-hunger + 6-encumbrance abnormal badge strip with 1-tap tooltips,
-- top-center Fatal Banner, and 3-way Time/Occupation/Incapacitated state badge.
-- Built strictly with ui.signal + ui.view (Yoga) for 0 idle rebuilds and exact pixel centering.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local string_match <const> = string.match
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

local MAX_BADGES <const> = 12
local BADGE_IDS <const> = table_create(MAX_BADGES, 0)
for i = 1, MAX_BADGES do
	BADGE_IDS[i] = "bdg_" .. i
end

-- State flag bits matching clibs/nhbridge/nh_runtime.h NHRT_SFLAG_*
local SF_OCC_ACTIVE    <const> = 2048
local SF_INCAPACITATED <const> = 4096

-- Condition bit indices matching 3rd/nh/include/botl.h BL_MASK_* (bits 0..29)
local BL_BIT_FOODPOIS <const> = 7
local BL_BIT_INLAVA   <const> = 13
local BL_BIT_SLIME    <const> = 18
local BL_BIT_STONE    <const> = 20
local BL_BIT_STRNGL   <const> = 21
local BL_BIT_TERMILL  <const> = 24

local BL_MASK_FOODPOIS <const> = 1 << BL_BIT_FOODPOIS
local BL_MASK_INLAVA   <const> = 1 << BL_BIT_INLAVA
local BL_MASK_SLIME    <const> = 1 << BL_BIT_SLIME
local BL_MASK_STONE    <const> = 1 << BL_BIT_STONE
local BL_MASK_STRNGL   <const> = 1 << BL_BIT_STRNGL
local BL_MASK_TERMILL  <const> = 1 << BL_BIT_TERMILL

-- Priority display order: fatal first, then incapacitating/negative, then positive buffs
local COND_ORDER <const> = {
	20, 21, 18, 24, 7, 13,
	9, 11, 15, 17, 27, 1, 3, 22, 10, 4, 23, 26, 28, 12, 19, 25, 5, 0, 2,
	6, 14, 16, 8, 29,
}

-- Condition severity palette aligned 1:1 with 3rd/nh/include/botl.h BL_MASK_*
local function cond_style(bit)
	if bit == 7 or bit == 13 or bit == 18 or bit == 20 or bit == 21 or bit == 24 then
		return pui.RED_BG, pui.RED, 0xffffe6e8
	elseif bit == 10 or bit == 15 or bit == 17 or bit == 27 then
		return pui.VIOLET_BG, pui.VIOLET, 0xfff4e6ff
	elseif bit == 6 or bit == 8 or bit == 14 or bit == 16 or bit == 29 then
		return pui.JADE_BG, pui.JADE, 0xffd8fff0
	else
		return pui.AMBER_BG, pui.AMBER, 0xfffff0cc
	end
end

local function split_badge_copy(raw)
	local short, tip = string_match(raw, "^([^|]+)|(.*)$")
	if short then
		return short, tip
	end
	return raw, raw
end

local HeroCard <const> = {}
HeroCard.__index = HeroCard

function HeroCard:is_over(x, y)
	local r <const> = self._rects
	if pt_in(x, y, r.card) then return true end
	if self._vm().has_fatal and pt_in(x, y, r.fatal) then return true end
	if self._vm().time_mode ~= nil and pt_in(x, y, r.time_bar) then return true end
	local bn <const> = self._vm().badge_n
	for i = 1, bn do
		if pt_in(x, y, r[BADGE_IDS[i]]) then return true end
	end
	if self.tip_open_sig() and pt_in(x, y, r.tip_box) then return true end
	return false
end

local function rect_safe_bottom(safe, rect, c_left, c_right)
	if rect and rect.w > 0 and rect.h > 0 and c_left < rect.x + rect.w + 4 and c_right > rect.x - 4 then
		local b <const> = rect.y + rect.h + 4
		if b > safe then return b end
	end
	return safe
end

function HeroCard:top_safe_for_span(c_left, c_right)
	if self._layout_ver then self._layout_ver() end
	local r <const> = self._rects
	local vm <const> = self._vm()
	local safe = 12
	if vm.ready then safe = rect_safe_bottom(safe, r.card, c_left, c_right) end
	if vm.has_fatal then safe = rect_safe_bottom(safe, r.fatal, c_left, c_right) end
	if vm.time_mode then safe = rect_safe_bottom(safe, r.time_bar, c_left, c_right) end
	for i = 1, vm.badge_n do safe = rect_safe_bottom(safe, r[BADGE_IDS[i]], c_left, c_right) end
	if self.tip_open_sig() then safe = rect_safe_bottom(safe, r.tip_box, c_left, c_right) end
	return safe
end

function HeroCard:hit_test(x, y)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if vm.time_mode == "occ" and pt_in(x, y, r.occ_stop) then
		return "interrupt_occ"
	end
	if vm.time_mode == "paused" and pt_in(x, y, r.time_bar) then
		return "toggle_pause"
	end
	if not vm.compact and pt_in(x, y, r.swap_slot) then
		return "swap_weapon"
	end
	if pt_in(x, y, r.card) then
		self._set_tip_id(nil)
		return "open_sheet"
	end
	if self.tip_open_sig() and pt_in(x, y, r.tip_box) then
		return "consume"
	end
	local badges <const> = vm.badges
	for i = 1, vm.badge_n do
		if pt_in(x, y, r[BADGE_IDS[i]]) then
			local bid <const> = badges[i].id
			if self._tip_id() == bid then
				self._set_tip_id(nil)
			else
				self._set_tip_id(bid)
			end
			return "consume"
		end
	end
	return nil
end

function HeroCard:clear_tooltip()
	if self._tip_id() ~= nil then
		self._set_tip_id(nil)
	end
end

function HeroCard:draw(batch, ctx, world, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if not vm.ready or not r.card or r.card.w <= 0 then
		return
	end

	-- 1. HeroCard main frame (2-pass: all quads/icons first, crisp text second!)
	local rc <const> = r.card
	local card_hov <const> = pt_in(hover_x, hover_y, rc) and not pt_in(hover_x, hover_y, r.swap_slot)
	pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, not vm.compact, card_hov)

	local rp <const> = r.portrait
	if rp and rp.w > 0 then
		batch:add(matquad.quad(rp.w, rp.h, 0xff0d1328), rp.x, rp.y)
		draw_mod.border(batch, rp.x, rp.y, rp.w, rp.h, pui.GOLD)
		world:draw_hero_portrait(batch, rp.x, rp.y, rp.w)
	end

	local rhp <const> = r.hp_bar
	if rhp and rhp.w > 0 then
		local hp_col <const> = vm.hp_frac <= 0.25 and 0xffe84048 or 0xffc83842
		pui.bar(batch, rhp.x, rhp.y, rhp.w, rhp.h, vm.hp_frac, hp_col, 0xff1c0c12, 0xff7c3038)
	end
	local rmp <const> = r.mp_bar
	if rmp and rmp.w > 0 then
		pui.bar(batch, rmp.x, rmp.y, rmp.w, rmp.h, vm.mp_frac, 0xff3b9ec4, 0xff0c1928, 0xff306080)
	end
	local rsw <const> = r.swap_slot
	if not vm.compact and rsw and rsw.w > 0 then
		local sw_hov <const> = pt_in(hover_x, hover_y, rsw)
		pui.icon_btn(batch, rsw, vm.wep_icon, false, sw_hov, vm.twoweap, false)
		icons.draw_mask(batch, "arrow_right", rsw.x + rsw.w - 11, rsw.y + rsw.h - 11, 9, 9, pui.GOLD_HI, pui.INK, 1)
	end

	-- Pass 2: HeroCard text labels
	local rn <const> = r.name_row
	if rn and rn.w > 0 then
		batch:add(matclip.rect(rn.w, rn.h), rn.x, rn.y)
		batch:add(ctx:make_text(ui_font, vm.compact and 11 or 12, pui.GOLD_HI, ALIGN_LV, vm.name_line, rn.w, rn.h), rn.x, rn.y)
		batch:add(matclip.rect())
	end
	if rhp and rhp.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.compact and 9 or 10, vm.hp_text, rhp.x + 3, rhp.y, rhp.w - 6, rhp.h, pui.TXT, pui.INK, ALIGN_CV)
	end
	if rmp and rmp.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.compact and 9 or 10, vm.mp_text, rmp.x + 3, rmp.y, rmp.w - 6, rmp.h, pui.TXT, pui.INK, ALIGN_CV)
	end
	local rs <const> = r.stats_row
	if rs and rs.w > 0 then
		batch:add(matclip.rect(rs.w, rs.h), rs.x, rs.y)
		batch:add(ctx:make_text(ui_font, vm.compact and 10 or 11, pui.SUB, ALIGN_LV, vm.stats_line, rs.w, rs.h), rs.x, rs.y)
		batch:add(matclip.rect())
	end

	-- 2. Abnormal Status / Hunger / Encumbrance Badges Row
	local badges <const> = vm.badges
	local sel_tip <const> = self._active_tip_idx()
	for i = 1, vm.badge_n do
		local b <const> = badges[i]
		local rb <const> = r[BADGE_IDS[i]]
		if rb and rb.w > 0 then
			local hov <const> = pt_in(hover_x, hover_y, rb) or sel_tip == i
			pui.badge(batch, ctx, ui_font, 10, rb.x, rb.y, rb.w, rb.h, b.short, b.bg, hov and pui.GOLD_HI or b.rim, b.fg)
		end
	end

	-- 1-Tap Condition Tooltip Popover
	if sel_tip and badges[sel_tip] and r.tip_box and r.tip_box.w > 0 then
		local rt <const> = r.tip_box
		local b <const> = badges[sel_tip]
		pui.indigo_panel(batch, rt.x, rt.y, rt.w, rt.h, false, false)
		pui.shadow_text(batch, ctx, ui_font, 11, b.tip, rt.x + 8, rt.y + 2, rt.w - 16, rt.h - 4, pui.TXT, pui.INK, ALIGN_LV)
	end

	-- 3. 3-Way Time / Occupation / Incapacitated Badge
	if vm.time_mode and r.time_bar and r.time_bar.w > 0 then
		local rtb <const> = r.time_bar
		local bg, rim, fg
		if vm.time_mode == "paused" then
			bg, rim, fg = pui.AMBER_BG, pui.AMBER, 0xffffecc4
		elseif vm.time_mode == "occ" then
			bg, rim, fg = pui.CYAN_BG, pui.CYAN, 0xffe0f8ff
		else
			bg, rim, fg = pui.VIOLET_BG, pui.VIOLET, 0xfff4e6ff
		end
		batch:add(matquad.quad(rtb.w, rtb.h, bg), rtb.x, rtb.y)
		draw_mod.border(batch, rtb.x, rtb.y, rtb.w, rtb.h, rim)
		local rlbl <const> = r.time_lbl
		if rlbl and rlbl.w > 0 then
			pui.shadow_text(batch, ctx, ui_font, 11, vm.time_label, rlbl.x + 4, rlbl.y, rlbl.w - 6, rlbl.h, fg, pui.INK, ALIGN_LV)
		end
		if vm.time_mode == "occ" and r.occ_stop and r.occ_stop.w > 0 then
			pui.btn(batch, ctx, ui_font, 10, r.occ_stop, vm.stop_label, true, pt_in(hover_x, hover_y, r.occ_stop))
		end
	end

	-- 4. Top-Center Fatal Banner
	if vm.has_fatal and r.fatal and r.fatal.w > 0 then
		local rf <const> = r.fatal
		batch:add(matquad.quad(rf.w + 2, rf.h + 2, pui.INK), rf.x - 1, rf.y - 1)
		batch:add(matquad.quad(rf.w, rf.h, 0xf062141e), rf.x, rf.y)
		draw_mod.border(batch, rf.x, rf.y, rf.w, rf.h, pui.RED)
		draw_mod.border(batch, rf.x + 1, rf.y + 1, rf.w - 2, rf.h - 2, pui.GOLD)
		pui.shadow_text(batch, ctx, ui_font, vm.compact and 11 or 12, vm.fatal_text, rf.x + 8, rf.y, rf.w - 16, rf.h, 0xfffff2dc, pui.INK, ALIGN_CV)
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session)
	local self <const> = setmetatable(table_create(0, 8), HeroCard)
	local tip_id_sig <const>, set_tip_id <const> = S.signal(nil)
	self._tip_id = tip_id_sig
	self._set_tip_id = set_tip_id

	-- Coarse-grained hero key so unrelated world/map snapshot ticks never rebuild HeroCard Yoga tree.
	local hero_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world
		local h <const> = w and w.ready and w.hero or nil
		if not h then return nil end
		local paused <const> = session.paused_sig()
		return {
			hp = h.hp or 0,
			hpmax = math_max(1, h.hpmax or 1),
			en = h.pw or 0,
			enmax = math_max(0, h.pwmax or 0),
			ac = h.ac or 10,
			level = h.xl or 1,
			gold = h.gold or 0,
			hunger = h.hungry or 1,
			encumb = h.encumb or 0,
			cond_mask = h.cond_mask or 0,
			state_flags = h.state_flags or 0,
			occ_text = h.occ_text or "",
			role_code = (h.role_code and h.role_code ~= "" and h.role_code) or (session.active_run and session.active_run.role) or "Wiz",
			paused = paused,
			name = session:hero_display_name(),
		}
	end)

	-- Real wielded weapon icon from inventory (or "swap" when bare-handed)
	local uwep_icon_sig <const> = S.memo(function()
		local inv <const> = session.inv_sig()
		if inv then
			for i = 1, #inv do
				local it <const> = inv[i]
				if it and ((it.worn_mask or 0) & 1) ~= 0 then
					return icons.oclass_key(it.oclass)
				end
			end
		end
		return "swap"
	end)

	local vm <const> = S.memo(function()
		local h <const> = hero_sig()
		local compact <const> = layout.compact()
		local wep_icon <const> = uwep_icon_sig()
		local _ <const> = lang.current()
		if not h then
			return { ready = false, compact = compact, badge_n = 0, badges = {}, has_fatal = false, time_mode = nil, wep_icon = "swap" }
		end

		local hp_frac <const> = math_max(0, math_min(1, h.hp / h.hpmax))
		local mp_frac <const> = h.enmax > 0 and math_max(0, math_min(1, h.en / h.enmax)) or 0
		local role_lbl <const> = lang.t("cc.role." .. h.role_code)
		local name_line <const> = compact and h.name or (h.name .. " · " .. role_lbl)
		local stats_line <const> = string_format("%s%d  %s%d  $%d",
			lang.t("hud.lv"), h.level, lang.t("hud.ac"), h.ac, h.gold)

		-- Collect abnormal-only badges (all 30 botl.h BL_MASK bits + hunger + encumbrance)
		local badges <const> = table_create(MAX_BADGES, 0)
		local bn = 0
		local cm <const> = h.cond_mask
		for ci = 1, 30 do
			local bit <const> = COND_ORDER[ci]
			if (cm & (1 << bit)) ~= 0 and bn < MAX_BADGES then
				local short <const>, tip <const> = split_badge_copy(lang.t("cond." .. bit))
				local bg <const>, rim <const>, fg <const> = cond_style(bit)
				local bw <const> = math_max(26, ctx:ui_text_width(short, 10) + 10)
				bn = bn + 1
				badges[bn] = { id = bit, short = short, tip = tip, bg = bg, rim = rim, fg = fg, w = bw }
			end
		end
		if h.hunger ~= 1 and bn < MAX_BADGES then
			local key <const> = "hung." .. h.hunger
			local raw <const> = lang.t(key)
			if raw ~= key then
				local short <const>, tip <const> = split_badge_copy(raw)
				local is_bad <const> = h.hunger >= 3
				local bw <const> = math_max(28, ctx:ui_text_width(short, 10) + 10)
				bn = bn + 1
				badges[bn] = {
					id = 100 + h.hunger,
					short = short, tip = tip,
					bg = is_bad and pui.RED_BG or pui.AMBER_BG,
					rim = is_bad and pui.RED or pui.AMBER,
					fg = 0xfffff0cc, w = bw,
				}
			end
		end
		if h.encumb > 0 and bn < MAX_BADGES then
			local key <const> = "enc." .. h.encumb
			local raw <const> = lang.t(key)
			if raw ~= key then
				local short <const>, tip <const> = split_badge_copy(raw)
				local is_bad <const> = h.encumb >= 3
				local bw <const> = math_max(32, ctx:ui_text_width(short, 10) + 10)
				bn = bn + 1
				badges[bn] = {
					id = 200 + h.encumb,
					short = short, tip = tip,
					bg = is_bad and pui.RED_BG or pui.AMBER_BG,
					rim = is_bad and pui.RED or pui.AMBER,
					fg = 0xfffff0cc, w = bw,
				}
			end
		end

		-- Fatal banner precedence (exact 3rd/nh/include/botl.h BL_MASK_*):
		-- Stoned > Strangled > Slime > Terminally Ill > FoodPois > InLava > Critical HP
		local fatal_text = nil
		if (cm & BL_MASK_STONE) ~= 0 then fatal_text = lang.t("hud.fatal_stone")
		elseif (cm & BL_MASK_STRNGL) ~= 0 then fatal_text = lang.t("hud.fatal_strang")
		elseif (cm & BL_MASK_SLIME) ~= 0 then fatal_text = lang.t("hud.fatal_slime")
		elseif (cm & BL_MASK_TERMILL) ~= 0 then fatal_text = lang.t("hud.fatal_ill")
		elseif (cm & BL_MASK_FOODPOIS) ~= 0 then fatal_text = lang.t("hud.fatal_food")
		elseif (cm & BL_MASK_INLAVA) ~= 0 then fatal_text = lang.t("hud.fatal_lava")
		elseif h.hp > 0 and h.hp <= math_max(3, math_floor(h.hpmax * 0.15)) then
			fatal_text = lang.t("hud.fatal_hp")
		end

		-- 3-way time/occupation/incapacitated state: active occupation & incapacitation take
		-- precedence over paused auto-wait so the Stop button & status badge stay visible.
		local time_mode, time_label = nil, nil
		local occ_active <const> = (h.state_flags & SF_OCC_ACTIVE) ~= 0
		local incap <const> = (h.state_flags & SF_INCAPACITATED) ~= 0
		if occ_active then
			time_mode = "occ"
			time_label = (h.occ_text ~= "" and L.occ_text(h.occ_text)) or lang.t("hud.busy")
			if time_label == "" then time_label = lang.t("hud.busy") end
		elseif incap then
			time_mode = "incap"
			time_label = lang.t("hud.incapacitated")
		elseif h.paused then
			time_mode = "paused"
			time_label = lang.t("hud.paused")
		end

		local stop_label <const> = lang.t("hud.interrupt")
		local stop_w <const> = math_max(44, ctx:ui_text_width(stop_label, 10) + 12)
		local time_bar_w = 92
		if time_mode == "occ" then
			local lbl_w <const> = ctx:ui_text_width(time_label or "", 11) + 12
			time_bar_w = math_min(compact and 216 or 260, math_max(148, lbl_w + stop_w + 16))
		elseif time_mode ~= nil then
			local lbl_w <const> = ctx:ui_text_width(time_label or "", 11) + 16
			time_bar_w = math_min(compact and 180 or 220, math_max(92, lbl_w))
		end
		return {
			ready = true,
			compact = compact,
			name_line = name_line,
			hp_frac = hp_frac,
			mp_frac = mp_frac,
			hp_text = string_format("%d/%d", h.hp, h.hpmax),
			mp_text = string_format("%d/%d", h.en, h.enmax),
			stats_line = stats_line,
			twoweap = (h.state_flags & 1) ~= 0,
			wep_icon = wep_icon,
			badges = badges,
			badge_n = bn,
			has_fatal = fatal_text ~= nil,
			fatal_text = fatal_text or "",
			time_mode = time_mode,
			time_label = time_label or "",
			stop_label = stop_label,
			stop_w = stop_w,
			time_bar_w = time_bar_w,
		}
	end)

	self._vm = vm
	local active_tip_idx <const> = S.memo(function()
		local tid <const> = tip_id_sig()
		if not tid then return nil end
		local v <const> = vm()
		local badges <const> = v.badges
		for i = 1, v.badge_n do
			if badges[i].id == tid then
				return i
			end
		end
		return nil
	end)
	self._active_tip_idx = active_tip_idx
	local tip_open_sig <const> = S.memo(function()
		return active_tip_idx() ~= nil
	end)
	self.tip_open_sig = tip_open_sig
	S.effect(function()
		if active_tip_idx() == nil and S.untrack(tip_id_sig) ~= nil then
			set_tip_id(nil)
		end
	end)
	self.fatal_h_sig = S.memo(function()
		return vm().has_fatal and 34 or 0
	end)

	local badge_nodes <const> = table_create(MAX_BADGES, 0)
	for i = 1, MAX_BADGES do
		local idx <const> = i
		badge_nodes[i] = Box {
			id = BADGE_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return (idx <= v.badge_n and v.badges[idx].w) or 0
			end),
			height = 18,
			display = S.memo(function() return idx <= vm().badge_n and "flex" or "none" end),
		}
	end

	local badge_row_props <const> = {
		width = S.memo(function() return layout.compact() and math_min(230, layout.vw_sig() - 16) or 300 end),
		wrap = "wrap",
		gap = 4,
		margin = "4 0 0 0",
		display = S.memo(function() return vm().badge_n > 0 and "flex" or "none" end),
	}
	for i = 1, MAX_BADGES do badge_row_props[i] = badge_nodes[i] end

	local card_w <const> = S.memo(function()
		local vw <const> = layout.vw_sig()
		if vw < 360 then return math_min(148, math_floor(vw * 0.46)) end
		return layout.compact() and math_min(176, math_floor(vw * 0.48)) or 264
	end)
	local card_h <const> = S.memo(function()
		return layout.compact() and 56 or 78
	end)
	local port_sz <const> = S.memo(function()
		return layout.compact() and 36 or 52
	end)
	local bar_h <const> = S.memo(function()
		return layout.compact() and 10 or 12
	end)

	local view <const> = Box {
		width = layout.vw_sig,
		height = layout.vh_sig,
		-- Top-left HeroCard + Badges + Tooltip + Time badge
		Column {
			position = "absolute",
			left = S.memo(function() return layout.compact() and 8 or 12 end),
			top = S.memo(function() return layout.compact() and 8 or 12 end),
			Row {
				id = "card",
				width = card_w,
				height = card_h,
				padding = S.memo(function() return layout.compact() and "5 6 5 6" or "8 8 8 8" end),
				gap = S.memo(function() return layout.compact() and 6 or 8 end),
				alignItems = "center",
				Box { id = "portrait", width = port_sz, height = port_sz },
				Column {
					flex = 1,
					height = "100%",
					justify = "space-between",
					Box { id = "name_row", width = "100%", height = S.memo(function() return layout.compact() and 13 or 15 end) },
					Box { id = "hp_bar", width = "100%", height = bar_h },
					Box { id = "mp_bar", width = "100%", height = bar_h },
					Box { id = "stats_row", width = "100%", height = S.memo(function() return layout.compact() and 11 or 13 end) },
				},
				Box {
					id = "swap_slot",
					width = 36,
					height = 36,
					display = S.memo(function() return layout.compact() and "none" or "flex" end),
				},
			},
			Row(badge_row_props),
			Box {
				id = "tip_box",
				width = S.memo(function() return math_min(260, layout.vw_sig() - 16) end),
				height = 28,
				margin = "4 0 0 0",
				display = S.memo(function()
					return tip_open_sig() and "flex" or "none"
				end),
			},
			Row {
				id = "time_bar",
				width = S.memo(function() return vm().time_bar_w or 92 end),
				height = 24,
				margin = "4 0 0 0",
				padding = "2 4 2 4",
				gap = 4,
				alignItems = "center",
				display = S.memo(function() return vm().time_mode ~= nil and "flex" or "none" end),
				Box { id = "time_lbl", flex = 1, height = "100%" },
				Box {
					id = "occ_stop",
					width = S.memo(function() return vm().stop_w or 44 end),
					height = 18,
					display = S.memo(function() return vm().time_mode == "occ" and "flex" or "none" end),
				},
			},
		},
		-- Fatal Banner: top-center on desktop; top-right below TopRight on compact so it never
		-- overlaps HeroCard, abnormal badges, or PAUSED on 320x240 / 390x664!
		Row {
			position = "absolute",
			left = 0,
			top = S.memo(function() return layout.compact() and 68 or 12 end),
			width = layout.vw_sig,
			padding = S.memo(function() return layout.compact() and "0 8 0 0" or "0 0 0 0" end),
			justify = S.memo(function() return layout.compact() and "flex-end" or "center" end),
			display = S.memo(function() return vm().has_fatal and "flex" or "none" end),
			Box {
				id = "fatal",
				width = S.memo(function()
					local vw <const> = layout.vw_sig()
					if not layout.compact() then return math_min(vw - 24, 320) end
					return math_min(math_max(150, vw - 116), 240)
				end),
				height = S.memo(function() return (layout.compact() and layout.vw_sig() < 380) and 24 or 26 end),
			},
		},
	}

	local ready <const> = S.memo(function()
		return vm().ready and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	self._layout_ver = tree.layout_ver
	local tip_refs <const> = table_create(MAX_BADGES + 1, 0)
	tip_refs[1] = tree:ref("tip_box")
	for i = 1, MAX_BADGES do
		tip_refs[i + 1] = tree:ref(BADGE_IDS[i])
	end
	self.tip_refs = tip_refs
	return self
end

return mod
