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
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local COL_BG <const> = 0xff080b18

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
	batch:add(matquad.quad(w, h, COL_BG), 0, 0)

	local r <const> = self._unsup_rects
	local c <const>, t <const>, b <const> = r.card, r.title, r.body
	local copy <const> = self._unsup_copy()

	pui.indigo_panel(batch, c.x, c.y, c.w, c.h, c.w >= 140 and c.h >= 80, false)
	pui.outline_rect(batch, c.x + 1, c.y + 1, c.w - 2, c.h - 2, pui.CRIMSON_RIM)

	local small <const> = (c.w < 200 or c.h < 100)
	batch:add(matclip.rect(math_max(0, c.w - 8), math_max(0, c.h - 8)), c.x + 4, c.y + 4)
	pui.shadow_text(batch, ctx, ui_font, small and 13 or 16, copy.title, t.x, t.y, t.w, t.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
	pui.shadow_text(batch, ctx, ui_font, small and 11 or 13, copy.body, b.x, b.y, b.w, b.h, pui.FLANK, pui.INK, ALIGN_CV)
	batch:add(matclip.rect())
end

function Screens:draw_loading(batch, ctx)
	local mono_font <const>, ui_font <const> = ctx.mono_font(), ctx.ui_font()
	local w <const>, h <const> = self._w(), self._h()
	batch:add(matquad.quad(w, h, COL_BG), 0, 0)

	local r <const> = self._load_rects
	local c <const>, t <const>, s <const>, b <const>, d <const> = r.card, r.title, r.status, r.bar, r.detail
	local compact <const> = self._compact()
	local vm <const> = self._load_vm()

	pui.indigo_panel(batch, c.x, c.y, c.w, c.h, true, false)
	pui.shadow_text(batch, ctx, ui_font, vm.title_fs, vm.title, t.x, t.y, t.w, t.h, pui.GOLD_HI, pui.INK, ALIGN_CV)

	batch:add(matclip.rect(s.w, s.h), s.x, s.y)
	pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, vm.label, s.x, s.y, s.w, s.h, vm.is_err and pui.CRIMSON or pui.FLANK, pui.INK, ALIGN_CV)
	batch:add(matclip.rect())

	local fill_top <const> = vm.is_err and pui.CRIMSON or pui.GOLD_HI
	local fill_bot <const> = vm.is_err and pui.HP_BOT or pui.GOLD_DK
	pui.bar(batch, ctx, b.x, b.y, b.w, b.h, math_floor(vm.frac * 1000 + 0.5), 1000, fill_top, fill_bot, nil, ui_font, 10, vm.is_err and pui.CRIMSON_RIM or pui.GOLD)

	if vm.detail ~= "" then
		pui.shadow_text(batch, ctx, mono_font, 12, vm.detail, d.x, d.y, d.w, d.h, pui.SUB, pui.INK, ALIGN_CV)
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
