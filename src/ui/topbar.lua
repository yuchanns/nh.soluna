-- Top floating status & action bar (brand, live/paused/modal/debug badges, quick buttons).
local math_floor <const> = math.floor
local require <const> = require

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"

global <const> none

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local draw_border <const> = draw_mod.border

local topbar <const> = {}

local function add_btn(batch, ctx, hud, rx, top_y, btn_h, id, label, btn_w, font_id, font_sz, gap)
	local bx <const> = rx - btn_w
	local rect <const> = hud:push_button(id, bx, top_y, btn_w, btn_h)
	ctx:button(batch, rect, label, hud.hover_x, hud.hover_y, font_id, font_sz)
	return bx - gap
end

function topbar.draw(batch, ctx, hud, layout, session, prompt, modal_kind, lang_loading, mono_font, ui_font)
	local tr <const> = layout.top_rect
	local compact_w <const> = layout.compact_w

	batch:add(matquad.quad(tr.w, tr.h, UI.hud_bar_bg), tr.x, tr.y)
	batch:add(matquad.quad(tr.w, 1, UI.hud_border), tr.x, tr.y + tr.h - 1)

	local pad <const> = compact_w and 6 or 12
	local badge_x = pad
	if not compact_w then
		local title_blk <const> = ctx:block(mono_font, 16, UI.accent, ALIGN_LV)
		batch:add(title_blk("nh.soluna", 104, tr.h), pad, 0)
		badge_x = pad + 104
	end

	local pkind <const> = prompt.kind
	local status_key, badge_bg, badge_fg
	if pkind == "exited" then
		status_key, badge_bg, badge_fg = "hud.exited", UI.panel, UI.text_dim
	elseif modal_kind ~= nil or pkind ~= "poskey" then
		status_key, badge_bg, badge_fg = "hud.modal", UI.row_selected, UI.cursor_frame
	elseif session.paused then
		status_key, badge_bg, badge_fg = "hud.paused", UI.paused_bg, UI.paused_fg
	else
		status_key, badge_bg, badge_fg = "hud.running", UI.live_bg, UI.live_fg
	end

	local badge_w <const> = compact_w and 58 or 84
	local badge_h <const> = compact_w and 20 or 22
	local badge_y <const> = math_floor((tr.h - badge_h) * 0.5)
	batch:add(matquad.quad(badge_w, badge_h, badge_bg), badge_x, badge_y)
	draw_border(batch, badge_x, badge_y, badge_w, badge_h, badge_fg)
	local b_blk <const> = ctx:block(ui_font, compact_w and 11 or 12, badge_fg, ALIGN_CV)
	batch:add(b_blk(ctx:esc(lang.t(status_key)), badge_w, badge_h), badge_x, badge_y)

	if session.debug then
		local dx <const> = badge_x + badge_w + 5
		local dw <const> = compact_w and 38 or 58
		batch:add(matquad.quad(dw, badge_h, UI.debug_bg), dx, badge_y)
		draw_border(batch, dx, badge_y, dw, badge_h, UI.debug_fg)
		local d_blk <const> = ctx:block(ui_font, compact_w and 11 or 12, UI.debug_fg, ALIGN_CV)
		batch:add(d_blk(ctx:esc(lang.t("hud.debug")), dw, badge_h), dx, badge_y)
	end

	local btn_h <const> = compact_w and 22 or 24
	local btn_y <const> = math_floor((tr.h - btn_h) * 0.5)
	local btn_fs <const> = compact_w and 11 or 12
	local gap <const> = compact_w and 3 or 6
	local rx = tr.w - pad

	local lang_key <const> = lang_loading
		and (compact_w and "hud.btn.lang_loading_s" or "hud.btn.lang_loading")
		or (compact_w and "hud.btn.lang_s" or "hud.btn.lang")

	if compact_w then
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "lang", lang.t(lang_key), 34, ui_font, btn_fs, gap)
		if session.debug then
			rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "debug", lang.t("hud.btn.debug_s"), 30, ui_font, btn_fs, gap)
		end
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "help", lang.t("hud.btn.help_s"), 22, ui_font, btn_fs, gap)
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "save", lang.t("hud.btn.save_s"), 34, ui_font, btn_fs, gap)
		local p_key <const> = session.paused and "hud.btn.resume_s" or "hud.btn.pause_s"
		add_btn(batch, ctx, hud, rx, btn_y, btn_h, "pause", lang.t(p_key), 42, ui_font, btn_fs, gap)
	else
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "lang", lang.t(lang_key), 82, ui_font, btn_fs, gap)
		if session.debug then
			rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "debug", lang.t("hud.btn.debug"), 88, ui_font, btn_fs, gap)
		end
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "help", lang.t("hud.btn.help"), 76, ui_font, btn_fs, gap)
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "save", lang.t("hud.btn.save"), 78, ui_font, btn_fs, gap)
		local p_key <const> = session.paused and "hud.btn.resume" or "hud.btn.pause"
		add_btn(batch, ctx, hud, rx, btn_y, btn_h, "pause", lang.t(p_key), 108, ui_font, btn_fs, gap)
	end
end

return topbar
