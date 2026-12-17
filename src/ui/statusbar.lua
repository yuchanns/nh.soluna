-- Responsive bottom status bar (HP bar, width-checked status lines, dialog-agnostic hint).
-- Measures actual text width so side-by-side status lines never wrap onto each other (e.g. 640x480).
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

global <const> none

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local StatusBar <const> = {}
StatusBar.__index = StatusBar

function StatusBar:_sync_cache(snap)
	local gen <const> = snap.generation or -1
	if self._gen == gen then
		return
	end
	self._gen = gen

	local status <const> = snap.status
	local world <const> = snap.world
	local hero <const> = world and world.hero or nil
	self._line1 = (status and status[1]) or ""
	self._line2 = (status and status[2]) or ""

	if hero and (hero.hpmax or 0) > 0 then
		local hp <const> = hero.hp or 0
		local hpmax <const> = hero.hpmax or 1
		local pw <const> = hero.pw or 0
		local pwmax <const> = hero.pwmax or 0
		local ac <const> = hero.ac or 10
		local dlvl <const> = (world and world.dlevel) or 1
		local gold <const> = hero.gold or 0
		local turns <const> = hero.moves or 0
		self._hp_frac = clamp(hp / math_max(1, hpmax), 0, 1)
		self._compact_l1 = string_format("HP %d/%d  Pw %d/%d  AC %d", hp, hpmax, pw, pwmax, ac)
		self._compact_l2 = string_format("Dlvl:%d  $:%d  T:%d", dlvl, gold, turns)
	else
		self._hp_frac = nil
		self._compact_l1 = nil
		self._compact_l2 = nil
	end
end

function StatusBar:draw(batch, ctx, layout, snap, hint_key, mono_font, ui_font)
	local br <const> = layout.bot_rect
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h

	self:_sync_cache(snap)
	batch:add(matquad.quad(br.w, br.h, UI.hud_bar_bg), br.x, br.y)
	batch:add(matquad.quad(br.w, 1, UI.hud_border), br.x, br.y)

	local pad <const> = compact_w and 8 or 12
	local inner_w <const> = br.w - pad * 2
	local hp_frac <const> = self._hp_frac

	-- Decide side-by-side HP bar vs stacked HP bar from actual measured line width (zero overlap at 640px!).
	local side_hp_w <const> = math_min(240, math_floor(br.w * 0.24))
	local side_l1_avail <const> = inner_w - side_hp_w - 14
	local side_fs <const> = compact_h and 12 or 14
	local full_l1_w <const> = ctx:measure_width(mono_font, side_fs, self._line1)
	local full_l2_w <const> = ctx:measure_width(mono_font, side_fs, self._line2)
	local can_side_by_side <const> = (not compact_w) and (full_l1_w <= side_l1_avail) and (full_l2_w <= inner_w)

	if hp_frac then
		local bar_col <const> = hp_frac > 0.5 and UI.hp_ok or (hp_frac > 0.25 and UI.hp_mid or UI.hp_low)
		local bw <const> = can_side_by_side and side_hp_w or inner_w
		local bx <const> = can_side_by_side and (br.w - pad - bw) or pad
		local by <const> = can_side_by_side and (br.y + 10) or ((compact_w and compact_h) and (br.y + 3) or (br.y + 5))
		local bh <const> = can_side_by_side and 7 or ((compact_w and compact_h) and 4 or 5)
		batch:add(matquad.quad(bw, bh, UI.hp_bg), bx, by)
		local fw <const> = math_floor(bw * hp_frac)
		if fw > 0 then
			batch:add(matquad.quad(fw, bh, bar_col), bx, by)
		end
	end

	batch:add(matclip.rect(inner_w, br.h - 2), pad, br.y + 1)
	if compact_w and compact_h then
		local l1 <const> = self._compact_l1 or self._line1
		local l2 <const> = self._compact_l2 or self._line2
		local b1 <const> = ctx:block(mono_font, 11, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 11, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(l1), inner_w, 15), pad, br.y + 8)
		batch:add(b2(ctx:esc(l2), inner_w, 15), pad, br.y + 23)
	elseif not can_side_by_side then
		-- Stacked mode for narrow portrait (390px) and mid-width (640px): pick full line only if it fits on 1 line.
		local fs <const> = 12
		local l1 <const> = (ctx:measure_width(mono_font, fs, self._line1) <= inner_w) and self._line1 or (self._compact_l1 or self._line1)
		local l2 <const> = (ctx:measure_width(mono_font, fs, self._line2) <= inner_w) and self._line2 or (self._compact_l2 or self._line2)
		local b1 <const> = ctx:block(mono_font, fs, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, fs, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(l1), inner_w, 16), pad, br.y + 12)
		batch:add(b2(ctx:esc(l2), inner_w, 16), pad, br.y + 29)
		if not compact_w and not compact_h and hint_key then
			local h_blk <const> = ctx:block(ui_font, 11, UI.text_dim, ALIGN_LV)
			batch:add(h_blk(ctx:esc(lang.t(hint_key)), inner_w, 16), pad, br.y + 47)
		end
	elseif compact_h then
		local b1 <const> = ctx:block(mono_font, 12, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 12, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(self._line1), side_l1_avail, 17), pad, br.y + 3)
		batch:add(b2(ctx:esc(self._line2), inner_w, 17), pad, br.y + 20)
	else
		local b1 <const> = ctx:block(mono_font, 14, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 14, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(self._line1), side_l1_avail, 20), pad, br.y + 4)
		batch:add(b2(ctx:esc(self._line2), inner_w, 20), pad, br.y + 24)
		if hint_key then
			local h_blk <const> = ctx:block(ui_font, 12, UI.text_dim, ALIGN_LV)
			batch:add(h_blk(ctx:esc(lang.t(hint_key)), inner_w, 18), pad, br.y + 44)
		end
	end
	batch:add(matclip.rect())
end

local statusbar_mod <const> = {}

function statusbar_mod.new()
	local self <const> = setmetatable(table_create(0, 7), StatusBar)
	self._gen = -2
	self._line1 = ""
	self._line2 = ""
	self._hp_frac = nil
	self._compact_l1 = nil
	self._compact_l2 = nil
	return self
end

return statusbar_mod
