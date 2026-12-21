-- Responsive bottom status bar (HP bar, width-checked status lines, dialog-agnostic hint).
-- Declarative reactive Yoga tree (ui.view + ui.signal) driven directly by session.snap_sig.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local EMPTY_SNAP <const> = {
	line1 = "",
	line2 = "",
	hp_frac = nil,
	compact_l1 = nil,
	compact_l2 = nil,
}

local StatusBar <const> = {}
StatusBar.__index = StatusBar

function StatusBar:is_over(x, y)
	return pt_in(x, y, self._rects.bar)
end

function StatusBar:draw(batch, ctx, mono_font, ui_font)
	local r <const> = self._rects
	local r_bar <const> = r.bar
	if not r_bar or r_bar.w <= 0 then
		return
	end
	local vm <const> = self._vm()

	batch:add(matquad.quad(r_bar.w, r_bar.h, UI.hud_bar_bg), r_bar.x, r_bar.y)
	batch:add(matquad.quad(r_bar.w, 1, UI.hud_border), r_bar.x, r_bar.y)

	local hp_frac <const> = vm.hp_frac
	if hp_frac then
		local r_hp <const> = vm.side_by_side and r.hp_side or r.hp_top
		if r_hp and r_hp.w > 0 and r_hp.h > 0 then
			local bar_col <const> = hp_frac > 0.5 and UI.hp_ok or (hp_frac > 0.25 and UI.hp_mid or UI.hp_low)
			batch:add(matquad.quad(r_hp.w, r_hp.h, UI.hp_bg), r_hp.x, r_hp.y)
			local fw <const> = math_floor(r_hp.w * hp_frac)
			if fw > 0 then
				batch:add(matquad.quad(fw, r_hp.h, bar_col), r_hp.x, r_hp.y)
			end
		end
	end

	local r_clip <const> = r.inner
	batch:add(matclip.rect(r_clip.w, r_clip.h), r_clip.x, r_clip.y)
	local r_l1 <const> = r.l1
	local r_l2 <const> = r.l2
	batch:add(ctx:make_text(mono_font, vm.fs, UI.text, ALIGN_LV, vm.l1, r_l1.w, r_l1.h), r_l1.x, r_l1.y)
	batch:add(ctx:make_text(mono_font, vm.fs, UI.accent, ALIGN_LV, vm.l2, r_l2.w, r_l2.h), r_l2.x, r_l2.y)
	if vm.hint_text then
		local r_hint <const> = r.hint
		batch:add(ctx:make_text(ui_font, vm.hint_fs, UI.text_dim, ALIGN_LV, vm.hint_text, r_hint.w, r_hint.h), r_hint.x, r_hint.y)
	end
	batch:add(matclip.rect())
end

local statusbar_mod <const> = {}

function statusbar_mod.new(layout, ctx, session, hint_key_sig)
	local self <const> = setmetatable(table_create(0, 4), StatusBar)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h

	local h_sig <const> = S.memo(function()
		if compact_h() then return 40 end
		if compact_w() then return 50 end
		return 66
	end)

	local snap_vm <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		if not snap then
			return EMPTY_SNAP
		end
		local status <const> = snap.status
		local world <const> = snap.world
		local hero <const> = world and world.hero or nil
		local line1 <const> = (status and status[1]) or ""
		local line2 <const> = (status and status[2]) or ""
		if hero and (hero.hpmax or 0) > 0 then
			local hp <const> = hero.hp or 0
			local hpmax <const> = hero.hpmax or 1
			local pw <const> = hero.pw or 0
			local pwmax <const> = hero.pwmax or 0
			local ac <const> = hero.ac or 10
			local dlvl <const> = (world and world.dlevel) or 1
			local gold <const> = hero.gold or 0
			local turns <const> = hero.moves or 0
			return {
				line1 = line1,
				line2 = line2,
				hp_frac = clamp(hp / math_max(1, hpmax), 0, 1),
				compact_l1 = string_format("HP %d/%d  Pw %d/%d  AC %d", hp, hpmax, pw, pwmax, ac),
				compact_l2 = string_format("Dlvl:%d  $:%d  T:%d", dlvl, gold, turns),
			}
		end
		return {
			line1 = line1,
			line2 = line2,
			hp_frac = nil,
			compact_l1 = nil,
			compact_l2 = nil,
		}
	end)

	local vm <const> = S.memo(function()
		local w <const> = vw()
		local cw <const> = compact_w()
		local ch <const> = compact_h()
		local sv <const> = snap_vm()
		local hk <const> = hint_key_sig()

		local pad <const> = cw and 8 or 12
		local inner_w <const> = math_max(16, w - pad * 2)
		local side_hp_w <const> = math_min(240, math_floor(w * 0.24))
		local side_l1_avail <const> = inner_w - side_hp_w - 14
		local side_fs <const> = ch and 12 or 14
		local full_l1_w <const> = ctx:mono_text_width(sv.line1, side_fs)
		local full_l2_w <const> = ctx:mono_text_width(sv.line2, side_fs)
		local side_by_side <const> = (not cw) and (full_l1_w <= side_l1_avail) and (full_l2_w <= inner_w)

		local l1, l2, fs, l1_h, l2_h, hint_text, hint_fs, hint_h, bar_pad, hp_top_h, hp_top_margin
		if cw and ch then
			l1 = sv.compact_l1 or sv.line1
			l2 = sv.compact_l2 or sv.line2
			fs = 11
			l1_h, l2_h = 15, 15
			bar_pad = "3 8 1 8"
			hp_top_h = 4
			hp_top_margin = "0 0 1 0"
			hint_fs, hint_h = 11, 0
		elseif not side_by_side then
			fs = 12
			l1 = (ctx:mono_text_width(sv.line1, fs) <= inner_w) and sv.line1 or (sv.compact_l1 or sv.line1)
			l2 = (ctx:mono_text_width(sv.line2, fs) <= inner_w) and sv.line2 or (sv.compact_l2 or sv.line2)
			l1_h, l2_h = 16, 16
			bar_pad = cw and "5 8 1 8" or "5 12 1 12"
			hp_top_h = 5
			hp_top_margin = "0 0 2 0"
			hint_fs = 11
			if not cw and not ch and hk then
				hint_text = lang.t(hk)
				hint_h = 16
			else
				hint_h = 0
			end
		elseif ch then
			l1, l2 = sv.line1, sv.line2
			fs = 12
			l1_h, l2_h = 17, 17
			bar_pad = "3 12 1 12"
			hp_top_h = 0
			hp_top_margin = "0 0 0 0"
			hint_fs, hint_h = 12, 0
		else
			l1, l2 = sv.line1, sv.line2
			fs = 14
			l1_h, l2_h = 20, 20
			bar_pad = "4 12 1 12"
			hp_top_h = 0
			hp_top_margin = "0 0 0 0"
			hint_fs = 12
			if hk then
				hint_text = lang.t(hk)
				hint_h = 18
			else
				hint_h = 0
			end
		end

		return {
			hp_frac = sv.hp_frac,
			side_by_side = side_by_side,
			side_hp_w = side_hp_w,
			l1 = l1,
			l2 = l2,
			fs = fs,
			l1_h = l1_h,
			l2_h = l2_h,
			hint_text = hint_text,
			hint_fs = hint_fs,
			hint_h = hint_h,
			bar_pad = bar_pad,
			hp_top_h = hp_top_h,
			hp_top_margin = hp_top_margin,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.mono_font() > 0 and ctx.ui_font() > 0
	end)

	local view <const> = Column {
		width = vw,
		height = vh,
		justify = "flex-end",
		Column {
			id = "bar",
			width = "100%",
			height = h_sig,
			padding = S.memo(function() return vm().bar_pad end),
			Column {
				id = "inner",
				width = "100%",
				flex = 1,
				overflow = "hidden",
				Box {
					id = "hp_top",
					width = "100%",
					height = S.memo(function() return vm().hp_top_h end),
					margin = S.memo(function() return vm().hp_top_margin end),
					display = S.memo(function()
						local v <const> = vm()
						return (v.hp_frac ~= nil and not v.side_by_side) and "flex" or "none"
					end),
				},
				Row {
					id = "row1",
					width = "100%",
					height = S.memo(function() return vm().l1_h end),
					alignItems = "center",
					gap = 14,
					Box { id = "l1", flex = 1, height = "100%" },
					Box {
						id = "hp_side",
						width = S.memo(function() return vm().side_hp_w end),
						height = 7,
						display = S.memo(function()
							local v <const> = vm()
							return (v.hp_frac ~= nil and v.side_by_side) and "flex" or "none"
						end),
					},
				},
				Box {
					id = "l2",
					width = "100%",
					height = S.memo(function() return vm().l2_h end),
				},
				Box {
					id = "hint",
					width = "100%",
					height = S.memo(function() return vm().hint_h end),
					display = S.memo(function() return vm().hint_text ~= nil and "flex" or "none" end),
				},
			},
		},
	}

	local tree <const> = V.mount(view, { ready = ready })
	self.h_sig = h_sig
	self._vm = vm
	self._rects = tree.rects
	return self
end

return statusbar_mod
