-- Top-Left Style C Hero Status Card (Plan A), reactive abnormal condition badges,
-- and Top-Center Crimson-Gold Fatal / Urgent Alert Banner.
-- Declarative Yoga layout (ui.signal + ui.view) with zero steady-frame allocations.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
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
local pt_in <const> = draw_mod.pt_in
local resolve_top_center_y <const> = draw_mod.resolve_top_center_y

local MAX_BADGES <const> = 10
local BADGE_IDS <const> = table_create(MAX_BADGES, 0)
for i = 1, MAX_BADGES do
	BADGE_IDS[i] = "badge_" .. i
end

local EMPTY_PORTRAIT <const> = { sprites = {}, n = 0 }

-- All 30 NetHack BL_MASK_* bit constants (3rd/nh/include/botl.h), split by display priority
-- so fatal conditions, hunger, and encumbrance can never be silently pushed off by buffs.
local FATAL_CONDS <const> = {
	{ mask = 0x00100000, key = "hud.cond.stone",     fatal = "hud.fatal.stone",    tier = "fatal" },
	{ mask = 0x00040000, key = "hud.cond.slime",     fatal = "hud.fatal.slime",    tier = "fatal" },
	{ mask = 0x00200000, key = "hud.cond.strngl",    fatal = "hud.fatal.strngl",   tier = "fatal" },
	{ mask = 0x00000080, key = "hud.cond.foodpois",  fatal = "hud.fatal.foodpois", tier = "fatal" },
	{ mask = 0x01000000, key = "hud.cond.termill",   fatal = "hud.fatal.termill",  tier = "fatal" },
	{ mask = 0x00002000, key = "hud.cond.inlava",    fatal = "hud.fatal.inlava",   tier = "fatal" },
	{ mask = 0x00000200, key = "hud.cond.grab",      fatal = "hud.fatal.grab",     tier = "fatal" },
}

local SEVERE_CONDS <const> = {
	{ mask = 0x00000002, key = "hud.cond.blind",     tier = "violet" },
	{ mask = 0x00000008, key = "hud.cond.conf",      tier = "violet" },
	{ mask = 0x00400000, key = "hud.cond.stun",      tier = "amber" },
	{ mask = 0x00000400, key = "hud.cond.hallu",     tier = "violet" },
	{ mask = 0x00000010, key = "hud.cond.deaf",      tier = "amber" },
	{ mask = 0x00008000, key = "hud.cond.parlyz",    tier = "crimson" },
	{ mask = 0x08000000, key = "hud.cond.unconsc",   tier = "crimson" },
	{ mask = 0x00020000, key = "hud.cond.sleeping",  tier = "amber" },
	{ mask = 0x04000000, key = "hud.cond.trapped",   tier = "crimson" },
	{ mask = 0x00000800, key = "hud.cond.held",      tier = "amber" },
	{ mask = 0x10000000, key = "hud.cond.woundedl",  tier = "amber" },
	{ mask = 0x00080000, key = "hud.cond.slippery",  tier = "amber" },
	{ mask = 0x00800000, key = "hud.cond.submerged", tier = "cyan" },
	{ mask = 0x02000000, key = "hud.cond.tethered",  tier = "amber" },
	{ mask = 0x00000004, key = "hud.cond.busy",      tier = "amber" },
	{ mask = 0x00000020, key = "hud.cond.elf_iron",  tier = "amber" },
	{ mask = 0x00001000, key = "hud.cond.icy",       tier = "cyan" },
	{ mask = 0x00000001, key = "hud.cond.bareh",     tier = "amber" },
}

local BUFF_CONDS <const> = {
	{ mask = 0x00004000, key = "hud.cond.lev",       tier = "cyan" },
	{ mask = 0x00000040, key = "hud.cond.fly",       tier = "cyan" },
	{ mask = 0x00010000, key = "hud.cond.ride",      tier = "jade" },
	{ mask = 0x00000100, key = "hud.cond.glowhands", tier = "jade" },
	{ mask = 0x20000000, key = "hud.cond.holding",   tier = "jade" },
}

local ROLE_KEY <const> = roles_mod.ROLE_KEY

local function tier_colors(tier)
	if tier == "fatal" or tier == "crimson" then
		return pui.CRIMSON_BG, pui.CRIMSON_RIM, pui.CRIMSON
	elseif tier == "violet" then
		return pui.VIOLET_BG, pui.VIOLET_RIM, pui.VIOLET
	elseif tier == "cyan" then
		return pui.CYAN_BG, pui.CYAN_RIM, pui.CYAN
	elseif tier == "jade" then
		return pui.JADE_BG, pui.JADE_RIM, pui.JADE
	end
	return pui.AMBER_BG, pui.AMBER_RIM, pui.AMBER
end

local function push_badge(badges, bn, overflow, ctx, label, tier, action)
	if bn < MAX_BADGES then
		bn = bn + 1
		local bg <const>, rim <const>, fg <const> = tier_colors(tier)
		local bw <const> = math_max(36, ctx:ui_text_width(label, 11) + 12)
		badges[bn] = { label = label, bg = bg, rim = rim, fg = fg, w = bw, action = action }
		return bn, overflow
	end
	return bn, overflow + 1
end

local function draw_bust_portrait(batch, r, portrait, hovered)
	local x <const>, y <const>, sz <const> = r.x, r.y, r.w
	pui.fill_rect(batch, x - 1, y - 1, sz + 2, sz + 2, pui.INK)
	pui.fill_rect(batch, x + 1, y + 1, sz - 2, sz - 2, 0xff192344)
	local ln <const> = portrait.n
	if ln > 0 then
		local sprs <const> = portrait.sprites
		local cx <const> = x + (sz // 2)
		local foot_y <const> = y + sz + (sz >= 48 and 10 or 12)
		batch:add(matclip.rect(sz - 2, sz - 2), x + 1, y + 1)
		batch:depth(1.0)
		for i = 1, ln do
			batch:add(sprs[i], cx, foot_y)
		end
		batch:depth()
		batch:add(matclip.rect())
	end
	pui.outline_rect(batch, x, y, sz, sz, hovered and pui.GOLD_HI or pui.GOLD)
	pui.outline_rect(batch, x + 1, y + 1, sz - 2, sz - 2, pui.GOLD_DK)
end

local HeroCard <const> = {}
HeroCard.__index = HeroCard

function HeroCard:is_over(x, y)
	local r <const> = self._rects
	if pt_in(x, y, r.card) then
		return true
	end
	local vm <const> = self._vm()
	if vm.badge_count > 0 then
		for i = 1, vm.badge_count do
			if pt_in(x, y, r[BADGE_IDS[i]]) then
				return true
			end
		end
	end
	if self._banner_vm().visible and pt_in(x, y, self._banner_rects.banner) then
		return true
	end
	return false
end

function HeroCard:hit_test(x, y)
	local bvm <const> = self._banner_vm()
	if bvm.visible and pt_in(x, y, self._banner_rects.banner) then
		return bvm.dismissable and "dismiss_urgent" or "char_sheet"
	end
	local r <const> = self._rects
	local vm <const> = self._vm()
	if pt_in(x, y, r.portrait) then
		return "char_sheet"
	end
	if pt_in(x, y, r.weapon) then
		return "swap_wep"
	end
	if pt_in(x, y, r.card) then
		return "char_sheet"
	end
	for i = 1, vm.badge_count do
		if pt_in(x, y, r[BADGE_IDS[i]]) then
			return vm.badges[i].action
		end
	end
	return nil
end

function HeroCard:draw(batch, ctx, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local rc <const> = r.card
	if not rc or rc.w <= 0 then
		return
	end
	local vm <const> = self._vm()
	if not vm.ready then
		return
	end

	-- 1. Top-Left Ornate Style C Hero Status Card
	pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, true, false)

	local rp <const> = r.portrait
	draw_bust_portrait(batch, rp, self._portrait_sig(), pt_in(hover_x, hover_y, rp))

	local rn <const> = r.name_row
	if vm.lv_str then
		pui.shadow_text(batch, ctx, ui_font, vm.name_fs, vm.lv_str, rn.x, rn.y, rn.w, rn.h, pui.GOLD_HI, pui.INK, ALIGN_RV)
		local pw <const> = rn.w - vm.lv_w - 4
		if pw > 4 then
			batch:add(matclip.rect(pw, rn.h), rn.x, rn.y)
			pui.shadow_text(batch, ctx, ui_font, vm.name_fs, vm.title_prefix, rn.x, rn.y, 600, rn.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		end
	elseif vm.title_tw > rn.w then
		batch:add(matclip.rect(rn.w, rn.h), rn.x, rn.y)
		pui.shadow_text(batch, ctx, ui_font, vm.name_fs, vm.title_str, rn.x, rn.y, 600, rn.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	else
		pui.shadow_text(batch, ctx, ui_font, vm.name_fs, vm.title_str, rn.x, rn.y, rn.w + 2, rn.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	end

	local rhp <const> = r.hp_bar
	pui.bar(
		batch, ctx, rhp.x, rhp.y, rhp.w, rhp.h,
		vm.hp, vm.hpmax,
		vm.low_hp and pui.HP_LOW or pui.HP_TOP, pui.HP_BOT,
		vm.hp_str, ui_font, vm.bar_fs,
		vm.low_hp and pui.CRIMSON_RIM or nil
	)

	local rmp <const> = r.mp_bar
	pui.bar(
		batch, ctx, rmp.x, rmp.y, rmp.w, rmp.h,
		vm.pw, vm.pwmax,
		pui.MP_TOP, pui.MP_BOT,
		vm.mp_str, ui_font, vm.bar_fs, nil
	)

	local rs <const> = r.stats
	if vm.stats_tw > rs.w then
		batch:add(matclip.rect(rs.w, rs.h), rs.x, rs.y)
		pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, vm.stats_str, rs.x, rs.y, 600, rs.h, pui.FLANK, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	else
		pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, vm.stats_str, rs.x, rs.y, rs.w + 2, rs.h, pui.FLANK, pui.INK, ALIGN_LV)
	end

	local rw <const> = r.weapon
	if rw and rw.w > 10 then
		local whov <const> = pt_in(hover_x, hover_y, rw)
		pui.fill_rect(batch, rw.x, rw.y, rw.w, rw.h, whov and 0xe8243260 or pui.TROUGH)
		pui.outline_rect(batch, rw.x, rw.y, rw.w, rw.h, whov and pui.GOLD_HI or pui.TRIM)
		local use_hk <const> = vm.wep_str_hk and vm.wep_hk_w <= rw.w - 6
		local wstr <const> = use_hk and vm.wep_str_hk or vm.wep_str
		local wtw <const> = use_hk and vm.wep_hk_w or vm.wep_tw
		if wtw > rw.w - 6 then
			batch:add(matclip.rect(rw.w - 4, rw.h), rw.x + 2, rw.y)
			pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, wstr, rw.x + 3, rw.y, 600, rw.h, whov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		else
			pui.shadow_text(batch, ctx, ui_font, vm.sub_fs, wstr, rw.x + 3, rw.y, rw.w - 4, rw.h, whov and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_LV)
		end
	end

	-- 2. Reactive Abnormal Condition / Hunger / Encumbrance Badges
	if vm.badge_count > 0 then
		local badges <const> = vm.badges
		for i = 1, vm.badge_count do
			local rb <const> = r[BADGE_IDS[i]]
			if rb and rb.w > 0 then
				local b <const> = badges[i]
				pui.badge(batch, ctx, rb.x, rb.y, rb.w, rb.h, b.label, b.bg, b.rim, b.fg, ui_font, 11, pt_in(hover_x, hover_y, rb))
			end
		end
	end

	-- 3. Top-Center Crimson-Gold Urgent / Fatal Alert Banner
	local bvm <const> = self._banner_vm()
	if bvm.visible then
		local rban <const> = self._banner_rects.banner
		if rban and rban.w > 0 then
			local hov <const> = pt_in(hover_x, hover_y, rban)
			pui.fill_rect(batch, rban.x - 1, rban.y - 1, rban.w + 2, rban.h + 2, pui.INK)
			pui.fill_rect(batch, rban.x + 1, rban.y + 1, rban.w - 2, rban.h - 2, pui.CRIMSON_BG)
			pui.outline_rect(batch, rban.x, rban.y, rban.w, rban.h, hov and pui.GOLD_HI or pui.GOLD)
			pui.outline_rect(batch, rban.x + 1, rban.y + 1, rban.w - 2, rban.h - 2, pui.CRIMSON_RIM)
			pui.shadow_text(batch, ctx, ui_font, bvm.fs, bvm.text, rban.x + 8, rban.y, rban.w - 16, rban.h, pui.PRI_TXT, pui.INK, ALIGN_CV)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, world, feedback, top_right_obstacles_sig, prompt)
	local self <const> = setmetatable(table_create(0, 8), HeroCard)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local narrow_w <const> = layout.narrow_w
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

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

	-- Primitive signature memos decoupled from snap_sig & prompt.state_sig so idle/orbit
	-- 2 Hz wait ticks never rebuild HeroCard, condition badges, or top-center obstacle layouts.
	local hero_key_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local h <const> = w and w.ready and w.hero or nil
		if not h then
			return false
		end
		return string_format("%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d|%s|%s|%s|%d",
			h.hp or 0, h.hpmax or 1, h.pw or 0, h.pwmax or 0, h.ac or 10, h.xl or 1,
			h.gold or 0, h.hungry or 1, h.encumbrance or 0, h.cond_mask or 0, h.flags or 0,
			h.name or "", h.role or "", h.wep_name or "", h.twoweap and 1 or 0)
	end)
	local is_inline_sig <const> = S.memo(function()
		local ps <const> = prompt and prompt.state_sig() or nil
		return (ps ~= nil and ps.is_inline == true) and true or false
	end)

	local vm <const> = S.memo(function()
		local hkey <const> = hero_key_sig()
		local snap <const> = hkey and S.untrack(session.snap_sig) or nil
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local suppress_sub <const> = is_inline_sig() and cur_vh > 0 and cur_vh < 300

		local compact <const> = nw or ch
		local card_w <const> = nw and math_max(162, math_min(204, cur_vw - 178))
			or (ch and 228 or 264)
		local card_h <const> = nw and 72 or (ch and 70 or 80)
		local port_sz <const> = nw and 44 or (ch and 42 or 54)
		local name_h <const> = compact and 13 or 15
		local sub_h <const> = compact and 14 or 15
		local bar_h <const> = compact and 13 or 15
		local card_pad <const> = compact and "5 7 5 5" or "6 8 6 6"
		local info_gap <const> = compact and 1 or 2
		local sub_gap <const> = nw and 2 or 5
		local info_w <const> = card_w - (compact and 12 or 14) - 7 - port_sz
		local name_fs <const> = compact and 11 or 12
		local bar_fs <const> = compact and 10 or 11
		local sub_fs <const> = compact and 10 or 11
		local outer_top <const> = (nw or ch) and 8 or 10
		local left_pad <const> = nw and 8 or (ch and 10 or 12)
		local outer_pad <const> = nw and "8 8 0 8" or (ch and "8 10 0 10" or "10 12 0 12")
		local badge_wrap_w = nw and math_max(180, cur_vw - left_pad * 2) or (card_w + 48)
		local right_obs <const> = top_right_obstacles_sig and top_right_obstacles_sig() or nil
		if right_obs then
			-- Reserve width on the right for any top-right obstacle extending into the badge row
			-- (e.g. rotated N↑ on narrow viewports or desktop minimap), so badges wrap cleanly.
			local badge_y0 <const> = outer_top + card_h + 5
			for i = 1, #right_obs do
				local ro <const> = right_obs[i]
				if ro and ro.w > 0 and ro.h > 0 and (ro.y + ro.h) > (badge_y0 - 4) then
					local avail <const> = ro.x - left_pad - 6
					if avail < badge_wrap_w then
						badge_wrap_w = math_max(120, avail)
					end
				end
			end
		end

		if not hero then
			return {
				ready = false,
				card_w = card_w, card_h = card_h, port_sz = port_sz, bar_h = bar_h,
				name_h = name_h, sub_h = sub_h, card_pad = card_pad, info_gap = info_gap, sub_gap = sub_gap,
				name_fs = name_fs, bar_fs = bar_fs, sub_fs = sub_fs, outer_pad = outer_pad,
				badge_wrap_w = badge_wrap_w,
				stats_w = 64, badge_count = 0, badges = {}, fatal_key = nil, low_hp = false,
			}
		end

		local hp <const> = hero.hp or 0
		local hpmax <const> = hero.hpmax or 1
		local pw <const> = hero.pw or 0
		local pwmax <const> = hero.pwmax or 0
		local ac <const> = hero.ac or 10
		local xl <const> = hero.xl or 1
		local gold <const> = hero.gold or 0
		local hungry <const> = hero.hungry or 1
		local enc <const> = hero.encumbrance or 0
		local cmask <const> = hero.cond_mask or 0
		local hflags <const> = hero.flags or 0
		local low_hp <const> = hpmax > 0 and hp > 0 and (hp * 4 <= hpmax)

		local hname <const> = (hero.name and hero.name ~= "") and hero.name or (session.player_name or "")
		local rcode <const> = (hero.role and hero.role ~= "") and hero.role
			or (session.active_run and session.active_run.role) or "Sam"
		local role_s <const> = lang.t(ROLE_KEY[rcode] or "cc.role.Sam")
		local lv_s <const> = lang.t("hud.lv", { n = xl })
		local title_prefix <const> = nw and hname or string_format("%s · %s", hname, role_s)
		local title_str <const> = string_format("%s %s", title_prefix, lv_s)
		local title_tw <const> = ctx:ui_text_width(title_str, name_fs)
		local lv_str, lv_w = nil, 0
		if title_tw + 2 > info_w then
			lv_str = lv_s
			lv_w = ctx:ui_text_width(lv_s, name_fs)
		end

		local hp_str <const> = string_format("HP %d/%d", hp, hpmax)
		local mp_str <const> = string_format("MP %d/%d", pw, pwmax)

		-- Select the widest AC + gold format that keeps every digit unclipped and preserves
		-- a comfortable weapon-swap hit target across narrow viewports and large gold counts.
		local pref_wep_w <const> = nw and 44 or (ch and 54 or 64)
		local pref_stats_w <const> = math_max(44, info_w - sub_gap - pref_wep_w)
		local hard_stats_w <const> = math_max(48, info_w - sub_gap - 24)
		local ac_full <const> = lang.t("hud.ac", { n = ac })
		local stats_str = string_format("%s · $%d", ac_full, gold)
		local stats_tw = ctx:ui_text_width(stats_str, sub_fs)
		if stats_tw + 3 > pref_stats_w then
			local s2 <const> = string_format("%s $%d", ac_full, gold)
			local w2 <const> = ctx:ui_text_width(s2, sub_fs)
			if w2 + 3 <= pref_stats_w then
				stats_str, stats_tw = s2, w2
			else
				local ac_short <const> = lang.t("hud.ac_short", { n = ac })
				local s3 <const> = string_format("%s $%d", ac_short, gold)
				local w3 <const> = ctx:ui_text_width(s3, sub_fs)
				stats_str, stats_tw = s3, w3
				if w3 + 3 > hard_stats_w then
					local s4 <const> = string_format("%s$%d", ac_short, gold)
					local w4 <const> = ctx:ui_text_width(s4, sub_fs)
					stats_str, stats_tw = s4, w4
				end
			end
		end
		local stats_w <const> = math_min(hard_stats_w, math_max(36, stats_tw + 3))

		local raw_wep <const> = (hero.wep_name and hero.wep_name ~= "") and hero.wep_name or lang.t("hud.bare_hand")
		local wep_label <const> = hero.twoweap and (lang.t("hud.dual_wield") .. " " .. raw_wep) or raw_wep
		local wep_tw <const> = ctx:ui_text_width(wep_label, sub_fs)
		local wep_str_hk <const> = (not touch and not nw) and (wep_label .. " (x)") or nil
		local wep_hk_w <const> = wep_str_hk and ctx:ui_text_width(wep_str_hk, sub_fs) or 0

		-- Build priority-ordered abnormal condition / hunger / encumbrance badges with +N overflow.
		local badges <const> = table_create(MAX_BADGES, 0)
		local bn = 0
		local overflow = 0
		local fatal_key = nil

		-- Merge fallback hero_flags if BL_CONDITION hasn't fired yet on turn 0
		local eff_mask = cmask
		if (hflags & 1) ~= 0 then eff_mask = eff_mask | 0x00000002 end
		if (hflags & 2) ~= 0 then eff_mask = eff_mask | 0x00000008 end
		if (hflags & 4) ~= 0 then eff_mask = eff_mask | 0x00400000 end
		if (hflags & 8) ~= 0 then eff_mask = eff_mask | 0x00000400 end

		-- Priority 1: Fatal conditions
		for i = 1, #FATAL_CONDS do
			local d <const> = FATAL_CONDS[i]
			if (eff_mask & d.mask) ~= 0 then
				if not fatal_key then
					fatal_key = d.fatal
				end
				bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t(d.key), d.tier, "char_sheet")
			end
		end
		-- Priority 2: Severe hunger (Hungry..Starved) & severe encumbrance (Stressed..Overloaded)
		if hungry >= 2 then
			local htier <const> = (hungry >= 4) and "crimson" or "amber"
			bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t("hud.hunger." .. hungry), htier, "eat")
		end
		if enc >= 2 and enc <= 5 then
			local etier <const> = (enc >= 3) and "crimson" or "amber"
			bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t("hud.enc." .. enc), etier, "drop")
		end
		-- Priority 3: Debilitating conditions
		for i = 1, #SEVERE_CONDS do
			local d <const> = SEVERE_CONDS[i]
			if (eff_mask & d.mask) ~= 0 then
				bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t(d.key), d.tier, "char_sheet")
			end
		end
		-- Priority 4: Mild hunger (Satiated), mild encumbrance (Burdened), and positive/situational buffs
		if hungry == 0 then
			bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t("hud.hunger.0"), "jade", "char_sheet")
		end
		if enc == 1 then
			bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t("hud.enc.1"), "amber", "drop")
		end
		for i = 1, #BUFF_CONDS do
			local d <const> = BUFF_CONDS[i]
			if (eff_mask & d.mask) ~= 0 then
				bn, overflow = push_badge(badges, bn, overflow, ctx, lang.t(d.key), d.tier, "char_sheet")
			end
		end
		-- If badges overflowed MAX_BADGES, replace last slot with clickable "+N" opening ^X status sheet.
		if overflow > 0 then
			local ov_lbl <const> = string_format("+%d", overflow + 1)
			local bg <const>, rim <const>, fg <const> = tier_colors("amber")
			local bw <const> = math_max(32, ctx:ui_text_width(ov_lbl, 11) + 12)
			badges[MAX_BADGES] = { label = ov_lbl, bg = bg, rim = rim, fg = fg, w = bw, action = "char_sheet" }
		end

		return {
			ready = true,
			card_w = card_w,
			card_h = card_h,
			port_sz = port_sz,
			bar_h = bar_h,
			name_h = name_h,
			sub_h = sub_h,
			card_pad = card_pad,
			info_gap = info_gap,
			sub_gap = sub_gap,
			name_fs = name_fs,
			bar_fs = bar_fs,
			sub_fs = sub_fs,
			outer_pad = outer_pad,
			badge_wrap_w = badge_wrap_w,
			hp = hp, hpmax = hpmax,
			pw = pw, pwmax = pwmax,
			low_hp = low_hp,
			title_str = title_str,
			title_tw = title_tw,
			title_prefix = title_prefix,
			lv_str = lv_str,
			lv_w = lv_w,
			hp_str = hp_str,
			mp_str = mp_str,
			stats_str = stats_str,
			stats_tw = stats_tw,
			stats_w = stats_w,
			wep_str = wep_label,
			wep_tw = wep_tw,
			wep_str_hk = wep_str_hk,
			wep_hk_w = wep_hk_w,
			badge_count = suppress_sub and 0 or bn,
			badges = badges,
			fatal_key = fatal_key,
			suppress_sub = suppress_sub,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local badge_nodes <const> = {
		id = "badges",
		width = S.memo(function() return vm().badge_wrap_w end),
		wrap = "wrap",
		gap = 4,
		display = S.memo(function() return vm().badge_count > 0 and "flex" or "none" end),
	}
	for i = 1, MAX_BADGES do
		local idx <const> = i
		badge_nodes[i] = Box {
			id = BADGE_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return idx <= v.badge_count and v.badges[idx].w or 0
			end),
			height = 20,
			display = S.memo(function() return idx <= vm().badge_count and "flex" or "none" end),
		}
	end

	local view <const> = Column {
		width = vw,
		height = vh,
		padding = S.memo(function() return vm().outer_pad end),
		gap = 5,
		Row {
			id = "card",
			width = S.memo(function() return vm().card_w end),
			height = S.memo(function() return vm().card_h end),
			padding = S.memo(function() return vm().card_pad end),
			gap = 7,
			alignItems = "center",
			Box {
				id = "portrait",
				width = S.memo(function() return vm().port_sz end),
				height = S.memo(function() return vm().port_sz end),
			},
			Column {
				id = "info",
				flex = 1,
				height = "100%",
				justify = "space-between",
				gap = S.memo(function() return vm().info_gap end),
				Box { id = "name_row", width = "100%", height = S.memo(function() return vm().name_h end) },
				Box { id = "hp_bar", width = "100%", height = S.memo(function() return vm().bar_h end) },
				Box { id = "mp_bar", width = "100%", height = S.memo(function() return vm().bar_h end) },
				Row {
					id = "sub_row",
					width = "100%",
					height = S.memo(function() return vm().sub_h end),
					alignItems = "center",
					gap = S.memo(function() return vm().sub_gap end),
					Box { id = "stats", width = S.memo(function() return vm().stats_w end), height = "100%" },
					Box { id = "weapon", flex = 1, height = "100%" },
				},
			},
		},
		Row(badge_nodes),
	}

	local tree <const> = V.mount(view, { ready = ready })

	-- Actual Yoga rects of top-left HeroCard + visible badges combined with top-right
	-- controls so top-center banners and targeting ribbons never overlap side chrome.
	local side_obstacles_sig <const> = S.memo(function()
		local _ <const> = tree.layout_ver()
		local v <const> = vm()
		local r <const> = tree.rects
		local right_obs <const> = top_right_obstacles_sig and top_right_obstacles_sig() or nil
		local rn <const> = right_obs and #right_obs or 0
		local obs <const> = table_create(1 + v.badge_count + rn, 0)
		local n = 0
		if v.ready then
			local rc <const> = r.card
			if rc and rc.w > 0 and rc.h > 0 then
				n = n + 1
				obs[n] = { x = rc.x, y = rc.y, w = rc.w, h = rc.h }
			end
			for i = 1, v.badge_count do
				local rb <const> = r[BADGE_IDS[i]]
				if rb and rb.w > 0 and rb.h > 0 then
					n = n + 1
					obs[n] = { x = rb.x, y = rb.y, w = rb.w, h = rb.h }
				end
			end
		end
		for i = 1, rn do
			n = n + 1
			obs[n] = right_obs[i]
		end
		return obs
	end)

	local banner_vm <const> = S.memo(function()
		local v <const> = vm()
		if v.suppress_sub then
			return { visible = false, text = "", w = 0, h = 0, fs = 12, pad = "10 12 0 12", bottom_y = 0, dismissable = false }
		end
		local urg <const> = feedback and feedback.urgent_sig() or nil
		local text, dismissable = nil, false
		if v.fatal_key then
			text = lang.t(v.fatal_key)
		elseif urg and urg ~= "" then
			text = urg
			dismissable = true
		elseif v.low_hp then
			text = lang.t("hud.fatal.low_hp")
		end
		if not text then
			return { visible = false, text = "", w = 0, h = 0, fs = 12, pad = "10 12 0 12", bottom_y = 0, dismissable = false }
		end
		local cur_vw <const> = vw()
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local fs <const> = nw and 11 or 12
		local side <const> = nw and 8 or (ch and 10 or 12)
		local outer_top <const> = (nw or ch) and 8 or 10
		local max_w <const> = math_min(460, math_max(180, cur_vw - side * 2))
		local tw <const> = math_min(max_w, math_max(150, ctx:ui_text_width(text, fs) + 22))
		local h <const> = nw and 24 or 28
		local top_y <const> = resolve_top_center_y(cur_vw, tw, h, outer_top, 6, side_obstacles_sig())
		local pad <const> = string_format("%d %d 0 %d", top_y, side, side)
		return {
			visible = true,
			text = text,
			w = tw,
			h = h,
			fs = fs,
			pad = pad,
			bottom_y = top_y + h,
			dismissable = dismissable,
		}
	end)

	-- Shared top-center clearance descriptor so PromptOverlay's targeting ribbon clears
	-- HeroCard, condition badges, TopRightHud (including rotated N↑), and active banners.
	local top_center_layout_sig <const> = S.memo(function()
		local b <const> = banner_vm()
		return {
			obstacles = side_obstacles_sig(),
			banner_bottom_y = b.visible and b.bottom_y or 0,
		}
	end)

	local banner_view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "center",
		padding = S.memo(function() return banner_vm().pad end),
		Box {
			id = "banner",
			width = S.memo(function() return banner_vm().w end),
			height = S.memo(function() return banner_vm().h end),
			display = S.memo(function() return banner_vm().visible and "flex" or "none" end),
		},
	}

	local banner_tree <const> = V.mount(banner_view, { ready = ready })
	self._vm = vm
	self._banner_vm = banner_vm
	self.top_center_layout_sig = top_center_layout_sig
	self._portrait_sig = portrait_sig
	self._rects = tree.rects
	self._banner_rects = banner_tree.rects
	return self
end

return mod
