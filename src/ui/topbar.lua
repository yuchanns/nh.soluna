-- Top floating status & action bar (brand, live/paused/modal/debug badges, quick buttons).
-- Measures required widths dynamically so badges and buttons never collide (including 640x480 debug).
local math_floor <const> = math.floor
local math_max <const> = math.max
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

local function btn_width(ctx, font_id, font_sz, label, min_w, pad_x)
	return math_max(min_w, ctx:measure_width(font_id, font_sz, label) + pad_x)
end

local function add_btn(batch, ctx, hud, rx, top_y, btn_h, id, label, bw, font_id, font_sz, gap, enabled)
	local bx <const> = rx - bw
	if not enabled then
		batch:add(matquad.quad(bw, btn_h, UI.panel), bx, top_y)
		draw_border(batch, bx, top_y, bw, btn_h, UI.panel_border)
		local blk <const> = ctx:block(font_id, font_sz, UI.text_muted, ALIGN_CV)
		batch:add(blk(ctx:esc(label), bw, btn_h), bx, top_y)
		return bx - gap
	end
	local rect <const> = hud:push_button(id, bx, top_y, bw, btn_h)
	ctx:button(batch, rect, label, hud.hover_x, hud.hover_y, font_id, font_sz)
	return bx - gap
end

function topbar.draw(batch, ctx, hud, layout, session, prompt, modal_kind, lang_loading, mono_font, ui_font)
	local tr <const> = layout.top_rect
	local compact_w <const> = layout.compact_w

	batch:add(matquad.quad(tr.w, tr.h, UI.hud_bar_bg), tr.x, tr.y)
	batch:add(matquad.quad(tr.w, 1, UI.hud_border), tr.x, tr.y + tr.h - 1)

	local pkind <const> = prompt.kind
	local ui_cmd <const> = prompt:is_ui_command()
	local status_key, badge_bg, badge_fg
	if pkind == "exited" then
		status_key, badge_bg, badge_fg = "hud.exited", UI.panel, UI.text_dim
	elseif modal_kind ~= nil or prompt.targeting or not ui_cmd then
		status_key, badge_bg, badge_fg = "hud.modal", UI.row_selected, UI.cursor_frame
	elseif session.paused then
		status_key, badge_bg, badge_fg = "hud.paused", UI.paused_bg, UI.paused_fg
	end

	local status_lbl <const> = status_key and lang.t(status_key) or nil
	local debug_lbl <const> = session.debug and lang.t("hud.debug") or nil
	local pad <const> = compact_w and 6 or 12
	local gap <const> = compact_w and 3 or 6

	-- Measure full desktop button set first to decide cleanly whether full labels fit beside badges.
	local lang_full <const> = lang.t(lang_loading and "hud.btn.lang_loading" or "hud.btn.lang")
	local dbg_full <const> = session.debug and lang.t("hud.btn.debug") or nil
	local help_full <const> = lang.t("hud.btn.help")
	local save_full <const> = lang.t("hud.btn.save")
	local pause_full <const> = lang.t(session.paused and "hud.btn.resume" or "hud.btn.pause")

	local full_badge_w <const> = status_lbl and btn_width(ctx, ui_font, 12, status_lbl, 70, 14) or 0
	local full_dbg_badge_w <const> = debug_lbl and ((status_lbl and 5 or 0) + btn_width(ctx, ui_font, 12, debug_lbl, 50, 12)) or 0
	local full_left_w <const> = pad + 104 + full_badge_w + full_dbg_badge_w

	local full_w_lang <const> = btn_width(ctx, ui_font, 12, lang_full, 68, 16)
	local full_w_dbg <const> = dbg_full and btn_width(ctx, ui_font, 12, dbg_full, 76, 16) or 0
	local full_w_help <const> = btn_width(ctx, ui_font, 12, help_full, 64, 16)
	local full_w_save <const> = btn_width(ctx, ui_font, 12, save_full, 68, 16)
	local full_w_pause <const> = btn_width(ctx, ui_font, 12, pause_full, 96, 16)
	local full_right_w <const> = full_w_lang + full_w_help + full_w_save + full_w_pause + gap * 3
		+ (dbg_full and (full_w_dbg + gap) or 0) + pad

	local use_short_btns <const> = compact_w or (full_left_w + full_right_w + 12 > tr.w)

	local lang_s <const> = use_short_btns and lang.t(lang_loading and "hud.btn.lang_loading_s" or "hud.btn.lang_s") or lang_full
	local dbg_s <const> = session.debug and (use_short_btns and lang.t("hud.btn.debug_s") or dbg_full) or nil
	local help_s <const> = use_short_btns and lang.t("hud.btn.help_s") or help_full
	local save_s <const> = use_short_btns and lang.t("hud.btn.save_s") or save_full
	local pause_s <const> = use_short_btns and lang.t(session.paused and "hud.btn.resume_s" or "hud.btn.pause_s") or pause_full

	local btn_fs <const> = use_short_btns and 11 or 12
	local btn_gap <const> = use_short_btns and 3 or 6
	local w_lang <const> = use_short_btns and btn_width(ctx, ui_font, btn_fs, lang_s, 30, 10) or full_w_lang
	local w_dbg <const> = dbg_s and (use_short_btns and btn_width(ctx, ui_font, btn_fs, dbg_s, 28, 10) or full_w_dbg) or 0
	local w_help <const> = use_short_btns and btn_width(ctx, ui_font, btn_fs, help_s, 22, 10) or full_w_help
	local w_save <const> = use_short_btns and btn_width(ctx, ui_font, btn_fs, save_s, 30, 10) or full_w_save
	local w_pause <const> = use_short_btns and btn_width(ctx, ui_font, btn_fs, pause_s, 38, 10) or full_w_pause
	local right_w <const> = w_lang + w_help + w_save + w_pause + btn_gap * 3
		+ (dbg_s and (w_dbg + btn_gap) or 0) + pad

	local badge_fs <const> = compact_w and 11 or 12
	local badge_w <const> = status_lbl and btn_width(ctx, ui_font, badge_fs, status_lbl, compact_w and 52 or 70, compact_w and 10 or 14) or 0
	local dbg_badge_w <const> = debug_lbl and btn_width(ctx, ui_font, badge_fs, debug_lbl, compact_w and 36 or 50, compact_w and 8 or 12) or 0
	local dbg_gap <const> = (status_lbl and debug_lbl) and 5 or 0
	local badges_total <const> = badge_w + dbg_gap + dbg_badge_w
	local show_brand <const> = (not compact_w) and (pad + 104 + badges_total + right_w + 10 <= tr.w)

	local badge_x = pad
	if show_brand then
		local title_blk <const> = ctx:block(mono_font, 16, UI.accent, ALIGN_LV)
		batch:add(title_blk("nh.soluna", 104, tr.h), pad, 0)
		badge_x = pad + 104
	end

	local badge_h <const> = compact_w and 20 or 22
	local badge_y <const> = math_floor((tr.h - badge_h) * 0.5)
	if status_lbl then
		batch:add(matquad.quad(badge_w, badge_h, badge_bg), badge_x, badge_y)
		draw_border(batch, badge_x, badge_y, badge_w, badge_h, badge_fg)
		local b_blk <const> = ctx:block(ui_font, badge_fs, badge_fg, ALIGN_CV)
		batch:add(b_blk(ctx:esc(status_lbl), badge_w, badge_h), badge_x, badge_y)
	end

	local dx <const> = badge_x + badge_w + dbg_gap
	local show_dbg_badge <const> = debug_lbl ~= nil and (dx + dbg_badge_w + 4 <= tr.w - right_w)
	if show_dbg_badge then
		batch:add(matquad.quad(dbg_badge_w, badge_h, UI.debug_bg), dx, badge_y)
		draw_border(batch, dx, badge_y, dbg_badge_w, badge_h, UI.debug_fg)
		local d_blk <const> = ctx:block(ui_font, badge_fs, UI.debug_fg, ALIGN_CV)
		batch:add(d_blk(ctx:esc(debug_lbl), dbg_badge_w, badge_h), dx, badge_y)
	end

	local btn_h <const> = compact_w and 22 or 24
	local btn_y <const> = math_floor((tr.h - btn_h) * 0.5)
	local no_modal <const> = modal_kind == nil
	local can_cmd <const> = no_modal and ui_cmd
	local can_help <const> = no_modal and (ui_cmd or prompt.targeting)
	local can_dbg <const> = modal_kind == "debug" or can_cmd
	local can_pause <const> = no_modal and pkind ~= "exited"
	local rx = tr.w - pad
	rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "lang", lang_s, w_lang, ui_font, btn_fs, btn_gap, true)
	if dbg_s then
		rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "debug", dbg_s, w_dbg, ui_font, btn_fs, btn_gap, can_dbg)
	end
	rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "help", help_s, w_help, ui_font, btn_fs, btn_gap, can_help)
	rx = add_btn(batch, ctx, hud, rx, btn_y, btn_h, "save", save_s, w_save, ui_font, btn_fs, btn_gap, can_cmd)
	add_btn(batch, ctx, hud, rx, btn_y, btn_h, "pause", pause_s, w_pause, ui_font, btn_fs, btn_gap, can_pause)
end

return topbar
