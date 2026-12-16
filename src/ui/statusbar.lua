-- 4-mode responsive bottom status bar (HP bar, cached compact/full status lines, context hints).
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

function StatusBar:_sync_cache(snap, compact_w)
	local gen <const> = snap.generation or -1
	if self._gen == gen and self._compact == compact_w then
		return
	end
	self._gen = gen
	self._compact = compact_w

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
		if compact_w then
			self._compact_l1 = string_format("HP %d/%d  Pw %d/%d  AC %d", hp, hpmax, pw, pwmax, ac)
			self._compact_l2 = string_format("Dlvl:%d  $:%d  T:%d", dlvl, gold, turns)
		else
			self._compact_l1 = nil
			self._compact_l2 = nil
		end
	else
		self._hp_frac = nil
		self._compact_l1 = nil
		self._compact_l2 = nil
	end
end

function StatusBar:draw(batch, ctx, layout, snap, session, prompt, modal_kind, mono_font, ui_font)
	local br <const> = layout.bot_rect
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h

	self:_sync_cache(snap, compact_w)
	batch:add(matquad.quad(br.w, br.h, UI.hud_bar_bg), br.x, br.y)
	batch:add(matquad.quad(br.w, 1, UI.hud_border), br.x, br.y)

	local pad <const> = compact_w and 8 or 12
	local hp_frac <const> = self._hp_frac
	if hp_frac then
		local bar_col <const> = hp_frac > 0.5 and UI.hp_ok or (hp_frac > 0.25 and UI.hp_mid or UI.hp_low)
		local bw <const> = compact_w and (br.w - pad * 2) or math_min(260, math_floor(br.w * 0.24))
		local bx <const> = compact_w and pad or (br.w - pad - bw)
		local by <const> = (compact_w and compact_h) and (br.y + 3) or (compact_w and (br.y + 5) or (br.y + 10))
		local bh <const> = (compact_w and compact_h) and 4 or (compact_w and 5 or 7)
		batch:add(matquad.quad(bw, bh, UI.hp_bg), bx, by)
		local fw <const> = math_floor(bw * hp_frac)
		if fw > 0 then
			batch:add(matquad.quad(fw, bh, bar_col), bx, by)
		end
	end

	batch:add(matclip.rect(br.w - pad * 2, br.h - 2), pad, br.y + 1)
	if compact_w and compact_h then
		local l1 <const> = self._compact_l1 or self._line1
		local l2 <const> = self._compact_l2 or self._line2
		local b1 <const> = ctx:block(mono_font, 11, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 11, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(l1), br.w - pad * 2, 15), pad, br.y + 8)
		batch:add(b2(ctx:esc(l2), br.w - pad * 2, 15), pad, br.y + 23)
	elseif compact_w then
		local l1 <const> = self._compact_l1 or self._line1
		local l2 <const> = self._compact_l2 or self._line2
		local b1 <const> = ctx:block(mono_font, 12, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 12, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(l1), br.w - pad * 2, 18), pad, br.y + 13)
		batch:add(b2(ctx:esc(l2), br.w - pad * 2, 18), pad, br.y + 31)
	elseif compact_h then
		local b1 <const> = ctx:block(mono_font, 12, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 12, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(self._line1), br.w - pad * 2 - 270, 17), pad, br.y + 3)
		batch:add(b2(ctx:esc(self._line2), br.w - pad * 2, 17), pad, br.y + 20)
	else
		local b1 <const> = ctx:block(mono_font, 14, UI.text, ALIGN_LV)
		local b2 <const> = ctx:block(mono_font, 14, UI.accent, ALIGN_LV)
		batch:add(b1(ctx:esc(self._line1), br.w - pad * 2 - 270, 20), pad, br.y + 4)
		batch:add(b2(ctx:esc(self._line2), br.w - pad * 2, 20), pad, br.y + 24)

		local pkind <const> = prompt.kind
		local hint_key = "hud.hint.live"
		if modal_kind == "debug" then hint_key = "hud.hint.modal_debug"
		elseif pkind == "exited" then hint_key = "hud.hint.exited"
		elseif pkind == "menu" then hint_key = "hud.hint.modal_menu"
		elseif pkind == "text" then hint_key = "hud.hint.modal_text"
		elseif pkind == "extcmd" then hint_key = "hud.hint.modal_ext"
		elseif pkind == "yn" then hint_key = "hud.hint.yn"
		elseif pkind == "line" then hint_key = "hud.hint.line"
		elseif pkind == "key" then hint_key = "hud.hint.key"
		elseif session.paused then hint_key = "hud.hint.paused"
		end
		local h_blk <const> = ctx:block(ui_font, 12, UI.text_dim, ALIGN_LV)
		batch:add(h_blk(ctx:esc(lang.t(hint_key)), br.w - pad * 2, 18), pad, br.y + 44)
	end
	batch:add(matclip.rect())
end

local statusbar_mod <const> = {}

function statusbar_mod.new()
	local self <const> = setmetatable(table_create(0, 8), StatusBar)
	self._gen = -2
	self._compact = nil
	self._line1 = ""
	self._line2 = ""
	self._hp_frac = nil
	self._compact_l1 = nil
	self._compact_l2 = nil
	return self
end

return statusbar_mod
