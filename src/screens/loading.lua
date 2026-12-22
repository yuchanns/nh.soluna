-- Loading and unsupported-viewport screens built as declarative reactive Yoga
-- component trees (ui.view + ui.signal) with cached integer rects and signal-derived copy.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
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

local UI <const> = theme
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local draw_border <const> = draw_mod.border

local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local TITLE_SIZES <const> = { 28, 24, 22, 20, 18, 16 }

local function LoadingView(rw, rh, compact, card_w, title_h)
	return Column {
		width = rw,
		height = rh,
		justify = "center",
		alignItems = "center",
		Column {
			id = "card",
			width = card_w,
			height = function() return compact() and 168 or 194 end,
			padding = 16,
			justify = "space-between",
			Box { id = "title", height = title_h },
			Box { id = "status", height = 46 },
			Column {
				padding = 0,
				height = 10,
				Box { id = "bar", height = 10, margin = 0 },
			},
			Box { id = "detail", height = 22 },
		},
	}
end

local function UnsupportedView(rw, rh)
	return Column {
		width = rw,
		height = rh,
		padding = 12,
		justify = "center",
		alignItems = "center",
		Column {
			id = "card",
			width = "100%",
			maxWidth = 296,
			height = function() return math_min(130, rh() - 24) end,
			padding = 8,
			justify = "center",
			gap = 6,
			Box { id = "title", height = 36 },
			Box { id = "body", height = 44 },
		},
	}
end

local Screens <const> = {}
Screens.__index = Screens

function Screens:draw_unsupported(batch, ctx)
	local ui_font <const> = ctx.ui_font()
	local w <const>, h <const> = self._w(), self._h()
	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local r <const> = self._unsup_rects
	local c <const>, t <const>, b <const> = r.card, r.title, r.body
	local copy <const> = self._unsup_copy()

	batch:add(matquad.quad(c.w, c.h, UI.panel), c.x, c.y)
	draw_border(batch, c.x, c.y, c.w, c.h, UI.err_fg)

	local small <const> = (c.w < 200 or c.h < 100)
	local t_blk <const> = ctx:block(ui_font, small and 13 or 16, UI.accent, ALIGN_CV)
	local b_blk <const> = ctx:block(ui_font, small and 11 or 13, UI.text_dim, ALIGN_CV)
	batch:add(matclip.rect(c.w - 8, c.h - 8), c.x + 4, c.y + 4)
	batch:add(t_blk(ctx:esc(copy.title), t.w, t.h), t.x, t.y)
	batch:add(b_blk(ctx:esc(copy.body), b.w, b.h), b.x, b.y)
	batch:add(matclip.rect())
end

function Screens:draw_loading(batch, ctx)
	local mono_font <const>, ui_font <const> = ctx.mono_font(), ctx.ui_font()
	local w <const>, h <const> = self._w(), self._h()
	batch:add(matquad.quad(w, h, UI.bg), 0, 0)

	local r <const> = self._load_rects
	local c <const>, t <const>, s <const>, b <const>, d <const> = r.card, r.title, r.status, r.bar, r.detail
	local compact <const> = self._compact()
	local vm <const> = self._load_vm()

	batch:add(matquad.quad(c.w, c.h, UI.panel), c.x, c.y)
	draw_border(batch, c.x, c.y, c.w, c.h, UI.panel_border)

	local title_blk <const> = ctx:block(ui_font, vm.title_fs, UI.accent, ALIGN_CV)
	batch:add(title_blk(ctx:esc(vm.title), t.w, t.h), t.x, t.y)

	local stage_blk <const> = ctx:block(ui_font, compact and 13 or 14, vm.is_err and UI.err_fg or UI.text, ALIGN_CV)
	batch:add(matclip.rect(s.w, s.h), s.x, s.y)
	batch:add(stage_blk(ctx:esc(vm.label), s.w, s.h), s.x, s.y)
	batch:add(matclip.rect())

	batch:add(matquad.quad(b.w, b.h, UI.bar_bg), b.x, b.y)
	draw_border(batch, b.x, b.y, b.w, b.h, UI.panel_border)
	local fill_w <const> = math_floor((b.w - 2) * vm.frac)
	if fill_w > 0 then
		batch:add(matquad.quad(fill_w, b.h - 2, vm.is_err and UI.err_fg or UI.bar_fill), b.x + 1, b.y + 1)
	end

	if vm.detail ~= "" then
		local det_blk <const> = ctx:block(mono_font, 12, UI.text_muted, ALIGN_CV)
		batch:add(det_blk(ctx:esc(vm.detail), d.w, d.h), d.x, d.y)
	end
end

local screens_mod <const> = {}

function screens_mod.new(layout, tracker, draw_ctx)
	local self <const> = setmetatable(table_create(0, 8), Screens)

	S.root(function()
		local rw <const> = layout.vw_sig
		local rh <const> = layout.vh_sig
		local compact <const> = S.memo(function()
			return rw() < 460 or rh() < 300
		end)
		local card_w <const> = S.memo(function()
			local w <const> = rw()
			local target <const> = math_floor(w * (compact() and 0.88 or 0.50))
			return math_min(540, math_max(math_min(280, w - 16), target))
		end)
		local ready <const> = S.memo(function()
			return rw() > 0 and rh() > 0 and draw_ctx.ui_font() > 0
		end)

		self._w = rw
		self._h = rh
		self._compact = compact
		self._unsup_copy = S.memo(function()
			return {
				title = lang.t("screen.unsupported_title"),
				body = lang.t("screen.unsupported_body"),
			}
		end)
		-- Separate memo so progress ticks never re-measure title font size or wrapped height.
		local title_vm <const> = S.memo(function()
			local title <const> = lang.t("loading.title")
			local max_fs <const> = compact() and 22 or 28
			local inner_w <const> = math_max(64, card_w() - 32)
			local ui_fid <const> = draw_ctx.ui_font()
			local title_fs = max_fs
			local title_h = 38
			if ui_fid > 0 then
				for i = 1, #TITLE_SIZES do
					local fs <const> = TITLE_SIZES[i]
					if fs <= max_fs then
						title_fs = fs
						if draw_ctx:ui_text_width(title, fs) <= inner_w then
							break
						end
					end
				end
				title_h = math_max(32, draw_ctx:measure_height(ui_fid, title_fs, title, inner_w, 80) + 6)
			end
			return {
				title = title,
				title_fs = title_fs,
				title_h = title_h,
			}
		end)
		local load_vm <const> = S.memo(function()
			local stage <const> = tracker and tracker.current_sig() or nil
			local err <const> = stage and stage.error or nil
			local label
			if err then
				label = (err == true) and lang.t("loading.failed") or err
			elseif stage and stage.label_key then
				label = lang.t(stage.label_key)
			elseif stage and stage.label then
				label = stage.label
			else
				label = lang.t("loading.boot")
			end
			local frac = 0
			if stage then
				if stage.ready then
					frac = 1
				elseif stage.total and stage.total > 0 then
					frac = clamp(stage.done / stage.total, 0, 1)
				end
			end
			local tv <const> = title_vm()
			return {
				title = tv.title,
				title_fs = tv.title_fs,
				label = label,
				detail = (stage and stage.current) or "",
				frac = frac,
				is_err = err ~= nil,
			}
		end)
		self._load_vm = load_vm
		local title_h_sig <const> = S.memo(function() return title_vm().title_h end)

		local load_tree <const> = V.mount(LoadingView(rw, rh, compact, card_w, title_h_sig), { ready = ready })
		local unsup_tree <const> = V.mount(UnsupportedView(rw, rh), { ready = ready })
		self._load_rects = load_tree.rects
		self._unsup_rects = unsup_tree.rects
	end)
	return self
end

return screens_mod
