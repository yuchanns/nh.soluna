-- Session saved / exited dialog (self-contained layout spec, quit handling, and view).
local require <const> = require

local soluna <const> = require "soluna"
local lang <const> = require "core.language"
local input_mod <const> = require "nh.input"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local BODY_HINT_KEY <const> = (soluna.platform == "wasm") and "hud.hint.exited" or "exit.hint"

local exited_dlg <const> = {
	SPEC = {
		max_w = 480,
		max_h = 180,
		row_h = 24,
		compact_row_h = 20,
		extra_top = 0,
		hint_key = "hud.hint.exited",
	},
}

function exited_dlg.on_key(_self, keycode, _m, _ctx, _prompt, _session, on_quit, is_repeat)
	if not is_repeat and keycode == input_mod.K_ESCAPE and on_quit then
		on_quit()
	end
	return true, nil
end

function exited_dlg.draw(_self, host, batch, ctx, layout, m, _hover_x, _hover_y, _prompt, _session, _clock, _mono_font, ui_font)
	host:draw_frame(batch, ctx, layout.w, layout.h, m, lang.t("exit.title"), ui_font)
	local h_blk <const> = ctx:block(ui_font, 14, UI.text, ALIGN_CV)
	batch:add(h_blk(ctx:esc(lang.t(BODY_HINT_KEY)), m.w - 24, m.h - m.header_h - 16), m.x + 12, m.y + m.header_h + 8)
end

return exited_dlg
