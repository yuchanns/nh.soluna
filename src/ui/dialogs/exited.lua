-- Session ended dialog (death / quit / ascension): returns cleanly to CreateScreen.
-- Laid out via a declarative reactive Yoga tree (ui.view + ui.signal) with cached integer rects.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

local COL_DIM <const> = 0xb4060914

local ExitedDialog <const> = {}
ExitedDialog.__index = ExitedDialog

local function ExitedView(vw, vh, m)
	return Column {
		width = vw,
		height = vh,
		justify = "center",
		alignItems = "center",
		Column {
			id = "modal",
			width = m.modal_w,
			height = m.modal_h,
			Row {
				id = "header",
				width = "100%",
				height = m.hdr_h,
				padding = "0 12 0 12",
				alignItems = "center",
				Box { id = "title", flex = 1, height = m.hdr_h },
			},
			Column {
				id = "content",
				width = "100%",
				flex = 1,
				padding = m.content_pad,
				alignItems = "center",
				gap = 8,
				Box { id = "body", width = "100%", flex = 1 },
				Box { id = "btn", width = m.btn_w, height = m.btn_h },
			},
		},
	}
end

function ExitedDialog:on_key(keycode, _prompt, _session, on_return_to_create, is_repeat)
	if is_repeat then
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	if keycode == input_mod.K_ESCAPE
		or keycode == input_mod.K_ENTER
		or keycode == input_mod.K_KP_ENTER
		or keycode == input_mod.K_SPACE then
		if on_return_to_create then
			on_return_to_create()
		end
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	return true, nil
end

function ExitedDialog:handle_click(x, y, _prompt, _session, _on_cycle_tod, on_return_to_create)
	local r_btn <const> = self._rects and self._rects.btn
	if r_btn and r_btn.w > 0 and pt_in(x, y, r_btn) then
		if on_return_to_create then
			on_return_to_create()
		end
		return true
	end
	return false
end

function ExitedDialog:draw(batch, ctx, hover_x, hover_y, _mono_font, ui_font)
	local r <const> = self._rects
	local r_mod <const> = r.modal
	local r_hdr <const> = r.header
	local r_title <const> = r.title
	local r_body <const> = r.body
	local r_btn <const> = r.btn
	if not r_mod or r_mod.w <= 0 then
		return
	end
	local w <const> = self._vw()
	local h <const> = self._vh()
	local compact <const> = self._compact()
	local copy <const> = self._copy()

	batch:add(matquad.quad(w, h, COL_DIM), 0, 0)
	pui.indigo_panel(batch, r_mod.x, r_mod.y, r_mod.w, r_mod.h, true, false)

	pui.divider_h(batch, r_hdr.x + 10, r_hdr.x + r_hdr.w - 10, r_hdr.y + r_hdr.h - 1)
	local title_fs <const> = r_mod.h < 260 and 14 or 16
	batch:add(matclip.rect(r_title.w, r_title.h), r_title.x, r_title.y)
	pui.shadow_text(batch, ctx, ui_font, title_fs, copy.title, r_title.x, r_title.y, r_title.w, r_title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	batch:add(matclip.rect())

	if r_body and r_body.w > 8 and r_body.h > 8 then
		pui.trough(batch, r_body.x, r_body.y, r_body.w, r_body.h, false, false)
		local body_fs <const> = compact and 12 or 14
		batch:add(matclip.rect(math_max(0, r_body.w - 12), math_max(0, r_body.h - 6)), r_body.x + 6, r_body.y + 3)
		pui.shadow_text(batch, ctx, ui_font, body_fs, copy.hint, r_body.x + 8, r_body.y + 4, r_body.w - 16, r_body.h - 8, pui.FLANK, pui.INK, ALIGN_CV)
		batch:add(matclip.rect())
	end

	local bfs <const> = compact and 12 or 13
	pui.btn(batch, ctx, r_btn, copy.btn, hover_x, hover_y, ui_font, bfs, "primary", true, nil)
end

local exited_mod <const> = {}

function exited_mod.new(layout, ctx, is_active)
	local self <const> = setmetatable(table_create(0, 5), ExitedDialog)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local ui_font <const> = ctx.ui_font

	local compact <const> = S.memo(function() return vw() < 640 or vh() < 420 end)
	local copy <const> = S.memo(function()
		return {
			title = lang.t("exit.title"),
			hint = lang.t("exit.hint"),
			btn = lang.t("exit.return_btn"),
		}
	end)
	local ready <const> = S.memo(function()
		return is_active() and vw() > 0 and vh() > 0 and ui_font() > 0
	end)
	local m <const> = {
		modal_w = S.memo(function()
			local pad <const> = compact() and 16 or 48
			return math_max(180, math_min(480, vw() - pad))
		end),
		modal_h = S.memo(function()
			local pad <const> = compact() and 24 or 64
			return math_max(120, math_min(196, vh() - pad))
		end),
		hdr_h = S.memo(function() return compact() and 28 or 34 end),
		content_pad = S.memo(function() return compact() and "6 12 10 12" or "8 14 14 14" end),
		btn_h = S.memo(function() return compact() and 26 or 30 end),
		btn_w = S.memo(function()
			local min_w <const> = compact() and 92 or 116
			local bfs <const> = compact() and 12 or 13
			local tw <const> = ctx:ui_text_width(copy().btn, bfs)
			return tw > 0 and math_max(min_w, tw + 18) or min_w
		end),
	}

	local tree <const> = V.mount(ExitedView(vw, vh, m), { ready = ready })
	self._rects = tree.rects
	self._compact = compact
	self._copy = copy
	self._vw = vw
	self._vh = vh
	return self
end

return exited_mod
