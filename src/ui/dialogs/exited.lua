-- Session ended dialog (death / quit / ascend): offers clickable Return-to-Title button
-- plus Enter/Space/Esc keyboard return with zero page reload or process restart.
local math_max <const> = math.max
local require <const> = require

local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_CV <const> = draw_mod.ALIGN_CV

local exited_dlg <const> = {
	SPEC = {
		max_w = 460,
		max_h = 196,
		row_h = 24,
		compact_row_h = 20,
		extra_top = 0,
		hint_key = "hud.hint.exited",
	},
}

function exited_dlg.on_key(_self, keycode, _m, _ctx, _prompt, _session, on_return, is_repeat)
	if not is_repeat and on_return and (
		keycode == input_mod.K_ESCAPE
		or keycode == input_mod.K_ENTER
		or keycode == input_mod.K_KP_ENTER
		or keycode == input_mod.K_SPACE
	) then
		on_return()
		if keycode == input_mod.K_SPACE then
			return true, 32
		end
	end
	return true, nil
end

function exited_dlg.on_action(_self, id, _m, _ctx, _prompt, _session, on_return)
	if id == "return_create" and on_return then
		on_return()
	end
end

function exited_dlg.draw(_self, host, batch, ctx, layout, m, hover_x, hover_y, _prompt, _session, _clock, _mono_font, ui_font)
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("exit.title"), ui_font)

	local body_top <const> = m.y + m.header_h + 10
	local btn_h <const> = m.compact and 26 or 32
	local btn_y <const> = m.y + m.h - btn_h - (m.compact and 10 or 16)
	local body_h <const> = math_max(20, btn_y - body_top - 8)

	local h_blk <const> = ctx:block(ui_font, m.compact and 12 or 14, UI.text, ALIGN_CV)
	batch:add(h_blk(ctx:esc(lang.t("exit.hint")), m.w - 24, body_h), m.x + 12, body_top)

	local lbl <const> = lang.t("exit.return_btn")
	local bfs <const> = m.compact and 12 or 14
	local btn_w <const> = math_max(m.compact and 120 or 156, ctx:measure_width(ui_font, bfs, lbl) + 28)
	local btn_x <const> = m.x + (m.w - btn_w) // 2
	local rect <const> = host:push_action("return_create", btn_x, btn_y, btn_w, btn_h)
	ctx:button(batch, rect, lbl, hover_x, hover_y, ui_font, bfs, nil, UI.accent)
end

return exited_dlg
