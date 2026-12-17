-- Loading and unsupported-viewport screens powered by Soluna Yoga layouts (asset/layout/*.dl)
-- and reactive signals (ui.signal) so layouts recalculate automatically on viewport changes.
local math_floor <const> = math.floor
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local soluna_layout <const> = require "soluna.layout"
local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local S <const> = require "ui.signal"

global <const> none

local UI <const> = theme
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local draw_border <const> = draw_mod.border

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local Screens <const> = {}
Screens.__index = Screens

function Screens:resize(w, h)
	if not w or w <= 0 or not h or h <= 0 then
		return
	end
	S.begin_batch()
	self._set_w(w)
	self._set_h(h)
	S.end_batch()
end

function Screens:dispose()
	if self._dispose then
		self._dispose()
		self._dispose = nil
	end
end

function Screens:draw_unsupported(batch, ctx)
	local _, ui_font <const> = ctx:sync_fonts()
	local w <const>, h <const> = self._w(), self._h()
	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local udom <const> = self._unsup_dom
	local cx <const>, cy <const>, cw <const>, ch <const> = udom.card:get()
	local tx <const>, ty <const>, tw <const>, th <const> = udom.title:get()
	local bx <const>, by <const>, bw <const>, bh <const> = udom.body:get()

	batch:add(matquad.quad(cw, ch, UI.panel), cx, cy)
	draw_border(batch, cx, cy, cw, ch, UI.err_fg)

	local small <const> = (cw < 200 or ch < 100)
	local t_blk <const> = ctx:block(ui_font, small and 13 or 16, UI.accent, ALIGN_CV)
	local b_blk <const> = ctx:block(ui_font, small and 11 or 13, UI.text_dim, ALIGN_CV)
	batch:add(matclip.rect(cw - 8, ch - 8), cx + 4, cy + 4)
	batch:add(t_blk(ctx:esc(lang.t("screen.unsupported_title")), tw, th), tx, ty)
	batch:add(b_blk(ctx:esc(lang.t("screen.unsupported_body")), bw, bh), bx, by)
	batch:add(matclip.rect())
end

function Screens:draw_loading(batch, ctx, tracker, err_msg)
	local mono_font <const>, ui_font <const> = ctx:sync_fonts()
	local w <const>, h <const> = self._w(), self._h()
	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local ldom <const> = self._load_dom
	local cx <const>, cy <const>, cw <const>, ch <const> = ldom.card:get()
	local tx <const>, ty <const>, tw <const>, th <const> = ldom.title:get()
	local sx <const>, sy <const>, sw <const>, sh <const> = ldom.status:get()
	local bx <const>, by <const>, bw <const>, bh <const> = ldom.bar:get()
	local dx <const>, dy <const>, dw <const>, dh <const> = ldom.detail:get()
	local compact <const> = self._compact()

	batch:add(matquad.quad(cw, ch, UI.panel), cx, cy)
	draw_border(batch, cx, cy, cw, ch, UI.panel_border)

	local title_blk <const> = ctx:block(mono_font, compact and 22 or 28, UI.accent, ALIGN_CV)
	batch:add(title_blk(ctx:esc(lang.t("loading.title")), tw, th), tx, ty)

	local stage <const> = tracker and tracker:current() or nil
	local label <const> = err_msg or (stage and stage.error) or (stage and stage.label) or lang.t("loading.boot")
	local detail <const> = stage and stage.current or ""
	local frac = 0
	if stage then
		if stage.ready then
			frac = 1
		elseif stage.total and stage.total > 0 then
			frac = clamp(stage.done / stage.total, 0, 1)
		end
	end

	local is_err <const> = (err_msg ~= nil) or (stage and stage.error ~= nil)
	local stage_blk <const> = ctx:block(ui_font, compact and 13 or 14, is_err and UI.err_fg or UI.text, ALIGN_CV)
	batch:add(matclip.rect(sw, sh), sx, sy)
	batch:add(stage_blk(ctx:esc(label), sw, sh), sx, sy)
	batch:add(matclip.rect())

	batch:add(matquad.quad(bw, bh, UI.bar_bg), bx, by)
	draw_border(batch, bx, by, bw, bh, UI.panel_border)
	local fill_w <const> = math_floor((bw - 2) * frac)
	if fill_w > 0 then
		batch:add(matquad.quad(fill_w, bh - 2, is_err and UI.err_fg or UI.bar_fill), bx + 1, by + 1)
	end

	if detail ~= "" then
		local det_blk <const> = ctx:block(mono_font, 12, UI.text_muted, ALIGN_CV)
		batch:add(det_blk(ctx:esc(detail), dw, dh), dx, dy)
	end
end

local screens_mod <const> = {}

function screens_mod.new(w, h)
	local self <const> = setmetatable(table_create(0, 10), Screens)
	local ldom <const> = soluna_layout.load("asset/layout/loading.dl")
	local udom <const> = soluna_layout.load("asset/layout/unsupported.dl")
	self._load_dom = ldom
	self._unsup_dom = udom

	local _, dispose <const> = S.root(function()
		local rw <const>, set_w <const> = S.signal(w or 1280)
		local rh <const>, set_h <const> = S.signal(h or 720)
		local compact <const> = S.memo(function()
			return rw() < 460 or rh() < 300
		end)

		self._w = rw
		self._h = rh
		self._set_w = set_w
		self._set_h = set_h
		self._compact = compact

		S.effect(function()
			local vw <const>, vh <const> = rw(), rh()
			if vw <= 0 or vh <= 0 then
				return
			end
			local is_compact <const> = compact()
			ldom.screen.width = vw
			ldom.screen.height = vh
			ldom.card.width = is_compact and "88%" or "50%"
			ldom.card.minWidth = math_min(280, vw - 16)
			ldom.card.height = is_compact and 168 or 194
			soluna_layout.calc(ldom)

			udom.screen.width = vw
			udom.screen.height = vh
			udom.card.height = math_min(130, vh - 24)
			soluna_layout.calc(udom)
		end)
	end)
	self._dispose = dispose
	return self
end

return screens_mod
