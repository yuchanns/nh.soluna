-- Top floating status & action bar (brand, paused/modal/exited/debug badges, quick buttons).
-- Declarative reactive Yoga tree (ui.view + ui.signal) with cached integer rects and direct hit-testing.
local math_max <const> = math.max
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Row <const> = V.Row

local UI <const> = theme
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local draw_border <const> = draw_mod.border
local pt_in <const> = draw_mod.pt_in

local function btn_width(ctx, font_sz, label, min_w, pad_x)
	return math_max(min_w, ctx:ui_text_width(label, font_sz) + pad_x)
end

local function draw_btn(batch, ctx, rect, label, hover_x, hover_y, ui_font, font_sz, enabled)
	if not rect or rect.w <= 0 then
		return
	end
	if not enabled then
		batch:add(matquad.quad(rect.w, rect.h, UI.panel), rect.x, rect.y)
		draw_border(batch, rect.x, rect.y, rect.w, rect.h, UI.panel_border)
		local blk <const> = ctx:block(ui_font, font_sz, UI.text_muted, ALIGN_CV)
		batch:add(blk(ctx:esc(label), rect.w, rect.h), rect.x, rect.y)
		return
	end
	ctx:button(batch, rect, label, hover_x, hover_y, ui_font, font_sz)
end

local function hit_debug(vm, r, x, y)
	if not vm.can_dbg then
		return false
	end
	return (vm.dbg_s ~= nil and pt_in(x, y, r.btn_debug))
		or (vm.show_dbg_badge and pt_in(x, y, r.debug_badge))
end

local TopBar <const> = {}
TopBar.__index = TopBar

function TopBar:is_over(x, y)
	return pt_in(x, y, self._rects.bar)
end

function TopBar:hit_test_overlay(x, y)
	local r <const> = self._rects
	if pt_in(x, y, r.btn_lang) then
		return "lang"
	end
	local vm <const> = self._vm()
	if hit_debug(vm, r, x, y) then
		return "debug"
	end
	if vm.in_tutorial and vm.can_save and pt_in(x, y, r.btn_save) then
		return "exit_tutorial"
	end
	return nil
end

function TopBar:hit_test(x, y)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if pt_in(x, y, r.btn_lang) then
		return "lang"
	end
	if hit_debug(vm, r, x, y) then
		return "debug"
	end
	if vm.can_help and pt_in(x, y, r.btn_help) then
		return "help"
	end
	if vm.can_save and pt_in(x, y, r.btn_save) then
		return vm.in_tutorial and "exit_tutorial" or "save"
	end
	if vm.can_pause and pt_in(x, y, r.btn_pause) then
		return "pause"
	end
	return nil
end

function TopBar:draw(batch, ctx, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local r_bar <const> = r.bar
	if not r_bar or r_bar.w <= 0 then
		return
	end
	local vm <const> = self._vm()

	batch:add(matquad.quad(r_bar.w, r_bar.h, UI.hud_bar_bg), r_bar.x, r_bar.y)
	batch:add(matquad.quad(r_bar.w, 1, UI.hud_border), r_bar.x, r_bar.y + r_bar.h - 1)

	if vm.show_brand then
		local rb <const> = r.brand
		local title_blk <const> = ctx:block(ui_font, 16, UI.accent, ALIGN_LV)
		batch:add(title_blk(ctx:esc(vm.brand_lbl), rb.w, rb.h), rb.x, rb.y)
	end

	if vm.status_lbl then
		local rs <const> = r.status_badge
		batch:add(matquad.quad(rs.w, rs.h, vm.badge_bg), rs.x, rs.y)
		draw_border(batch, rs.x, rs.y, rs.w, rs.h, vm.badge_fg)
		local b_blk <const> = ctx:block(ui_font, vm.badge_fs, vm.badge_fg, ALIGN_CV)
		batch:add(b_blk(ctx:esc(vm.status_lbl), rs.w, rs.h), rs.x, rs.y)
	end

	if vm.show_dbg_badge then
		local rd <const> = r.debug_badge
		local dbg_en <const> = vm.can_dbg
		local dbg_bg <const> = dbg_en and (pt_in(hover_x, hover_y, rd) and UI.btn_hover or UI.debug_bg) or UI.panel
		local dbg_fg <const> = dbg_en and UI.debug_fg or UI.text_muted
		local dbg_bd <const> = dbg_en and UI.debug_fg or UI.panel_border
		batch:add(matquad.quad(rd.w, rd.h, dbg_bg), rd.x, rd.y)
		draw_border(batch, rd.x, rd.y, rd.w, rd.h, dbg_bd)
		local d_blk <const> = ctx:block(ui_font, vm.badge_fs, dbg_fg, ALIGN_CV)
		batch:add(d_blk(ctx:esc(vm.debug_lbl), rd.w, rd.h), rd.x, rd.y)
	end

	local bfs <const> = vm.btn_fs
	draw_btn(batch, ctx, r.btn_pause, vm.pause_s, hover_x, hover_y, ui_font, bfs, vm.can_pause)
	draw_btn(batch, ctx, r.btn_save, vm.save_s, hover_x, hover_y, ui_font, bfs, vm.can_save)
	draw_btn(batch, ctx, r.btn_help, vm.help_s, hover_x, hover_y, ui_font, bfs, vm.can_help)
	if vm.dbg_s then
		draw_btn(batch, ctx, r.btn_debug, vm.dbg_s, hover_x, hover_y, ui_font, bfs, vm.can_dbg)
	end
	draw_btn(batch, ctx, r.btn_lang, vm.lang_s, hover_x, hover_y, ui_font, bfs, true)
end

local topbar_mod <const> = {}

function topbar_mod.new(layout, ctx, session, prompt, modal_kind_sig)
	local self <const> = setmetatable(table_create(0, 4), TopBar)
	local vw <const> = layout.vw_sig
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h
	local h_sig <const> = S.memo(function() return compact_h() and 30 or 38 end)

	local vm <const> = S.memo(function()
		local w <const> = vw()
		local cw <const> = compact_w()
		local ps <const> = prompt.state_sig()
		local pkind <const> = ps and ps.kind or "none"
		local targeting <const> = ps and ps.targeting == true or false
		local ui_cmd <const> = prompt.ui_cmd_sig()
		local paused <const> = session.paused_sig()
		local mk <const> = modal_kind_sig()
		local is_debug <const> = session.debug == true
		local in_tutorial <const> = session:is_tutorial()

		local status_key, badge_bg, badge_fg
		if pkind == "exited" then
			status_key, badge_bg, badge_fg = "hud.exited", UI.panel, UI.text_dim
		elseif mk ~= nil or targeting or not ui_cmd then
			status_key, badge_bg, badge_fg = "hud.modal", UI.row_selected, UI.cursor_frame
		elseif paused then
			status_key, badge_bg, badge_fg = "hud.paused", UI.paused_bg, UI.paused_fg
		end

		local status_lbl <const> = status_key and lang.t(status_key) or nil
		local debug_lbl <const> = is_debug and lang.t("hud.debug") or nil
		local pad <const> = cw and 6 or 12
		local gap <const> = cw and 3 or 6

		local lang_full <const> = lang.t("hud.btn.lang")
		local dbg_full <const> = is_debug and lang.t("hud.btn.debug") or nil
		local help_full <const> = lang.t("hud.btn.help")
		local save_full <const> = lang.t(in_tutorial and "hud.btn.exit_tutorial" or "hud.btn.save")
		local pause_full <const> = lang.t(paused and "hud.btn.resume" or "hud.btn.pause")

		local brand_lbl <const> = lang.t("app.title")
		local brand_w <const> = math_max(48, ctx:ui_text_width(brand_lbl, 16) + 8)
		local badge_lead_gap <const> = (status_lbl or debug_lbl) and 5 or 0
		local full_badge_w <const> = status_lbl and btn_width(ctx, 12, status_lbl, 70, 14) or 0
		local full_dbg_badge_w <const> = debug_lbl and ((status_lbl and 5 or 0) + btn_width(ctx, 12, debug_lbl, 50, 12)) or 0
		local full_left_w <const> = pad + brand_w + badge_lead_gap + full_badge_w + full_dbg_badge_w

		local full_w_lang <const> = btn_width(ctx, 12, lang_full, 68, 16)
		local full_w_dbg <const> = dbg_full and btn_width(ctx, 12, dbg_full, 76, 16) or 0
		local full_w_help <const> = btn_width(ctx, 12, help_full, 64, 16)
		local full_w_save <const> = btn_width(ctx, 12, save_full, 68, 16)
		local full_w_pause <const> = btn_width(ctx, 12, pause_full, 96, 16)
		local full_right_w <const> = full_w_lang + full_w_help + full_w_save + full_w_pause + gap * 3
			+ (dbg_full and (full_w_dbg + gap) or 0) + pad

		local use_short <const> = cw or (full_left_w + full_right_w + 12 > w)

		local lang_s <const> = use_short and lang.t("hud.btn.lang_s") or lang_full
		local dbg_s <const> = is_debug and (use_short and lang.t("hud.btn.debug_s") or dbg_full) or nil
		local help_s <const> = use_short and lang.t("hud.btn.help_s") or help_full
		local save_s <const> = use_short and lang.t(in_tutorial and "hud.btn.exit_tutorial_s" or "hud.btn.save_s") or save_full
		local pause_s <const> = use_short and lang.t(paused and "hud.btn.resume_s" or "hud.btn.pause_s") or pause_full

		local btn_fs <const> = use_short and 11 or 12
		local btn_gap <const> = use_short and 3 or 6
		local w_lang <const> = use_short and btn_width(ctx, btn_fs, lang_s, 30, 10) or full_w_lang
		local w_dbg <const> = dbg_s and (use_short and btn_width(ctx, btn_fs, dbg_s, 28, 10) or full_w_dbg) or 0
		local w_help <const> = use_short and btn_width(ctx, btn_fs, help_s, 22, 10) or full_w_help
		local w_save <const> = use_short and btn_width(ctx, btn_fs, save_s, 30, 10) or full_w_save
		local w_pause <const> = use_short and btn_width(ctx, btn_fs, pause_s, 38, 10) or full_w_pause
		local right_w <const> = w_lang + w_help + w_save + w_pause + btn_gap * 3
			+ (dbg_s and (w_dbg + btn_gap) or 0) + pad

		local badge_fs <const> = cw and 11 or 12
		local badge_w <const> = status_lbl and btn_width(ctx, badge_fs, status_lbl, cw and 52 or 70, cw and 10 or 14) or 0
		local dbg_badge_w <const> = debug_lbl and btn_width(ctx, badge_fs, debug_lbl, cw and 36 or 50, cw and 8 or 12) or 0
		local dbg_gap <const> = (status_lbl and debug_lbl) and 5 or 0
		local badges_total <const> = badge_w + dbg_gap + dbg_badge_w
		local show_brand <const> = (not cw) and (pad + brand_w + badge_lead_gap + badges_total + right_w + 10 <= w)
		local badge_x <const> = show_brand and (pad + brand_w + badge_lead_gap) or pad
		local show_dbg_badge <const> = debug_lbl ~= nil and (badge_x + badge_w + dbg_gap + dbg_badge_w + 4 <= w - right_w)

		local no_modal <const> = mk == nil
		local can_cmd <const> = no_modal and ui_cmd
		local can_save <const> = (in_tutorial and pkind ~= "exited") or (not in_tutorial and can_cmd)
		local can_help <const> = no_modal and (ui_cmd or targeting)
		local can_dbg <const> = mk == "debug" or (no_modal and (ui_cmd or (paused and not targeting)))
		local can_pause <const> = no_modal and pkind ~= "exited"

		return {
			pad_str = cw and "0 6 0 6" or "0 12 0 12",
			btn_gap = btn_gap,
			btn_h = cw and 22 or 24,
			btn_fs = btn_fs,
			badge_h = cw and 20 or 22,
			badge_fs = badge_fs,
			status_lbl = status_lbl,
			badge_bg = badge_bg,
			badge_fg = badge_fg,
			badge_w = badge_w,
			debug_lbl = debug_lbl,
			dbg_badge_w = dbg_badge_w,
			brand_lbl = brand_lbl,
			brand_w = brand_w,
			show_brand = show_brand,
			show_dbg_badge = show_dbg_badge,
			in_tutorial = in_tutorial,
			lang_s = lang_s,
			dbg_s = dbg_s,
			help_s = help_s,
			save_s = save_s,
			pause_s = pause_s,
			w_lang = w_lang,
			w_dbg = w_dbg,
			w_help = w_help,
			w_save = w_save,
			w_pause = w_pause,
			can_save = can_save,
			can_help = can_help,
			can_dbg = can_dbg,
			can_pause = can_pause,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and ctx.ui_font() > 0
	end)

	local view <const> = Row {
		id = "bar",
		width = vw,
		height = h_sig,
		padding = S.memo(function() return vm().pad_str end),
		alignItems = "center",
		Row {
			id = "left",
			flex = 1,
			height = "100%",
			alignItems = "center",
			gap = 5,
			Box {
				id = "brand",
				width = S.memo(function() return vm().brand_w end),
				height = "100%",
				display = S.memo(function() return vm().show_brand and "flex" or "none" end),
			},
			Box {
				id = "status_badge",
				width = S.memo(function() return vm().badge_w end),
				height = S.memo(function() return vm().badge_h end),
				display = S.memo(function() return vm().status_lbl ~= nil and "flex" or "none" end),
			},
			Box {
				id = "debug_badge",
				width = S.memo(function() return vm().dbg_badge_w end),
				height = S.memo(function() return vm().badge_h end),
				display = S.memo(function() return vm().show_dbg_badge and "flex" or "none" end),
			},
		},
		Row {
			id = "right",
			height = "100%",
			alignItems = "center",
			gap = S.memo(function() return vm().btn_gap end),
			Box { id = "btn_pause", width = S.memo(function() return vm().w_pause end), height = S.memo(function() return vm().btn_h end) },
			Box { id = "btn_save",  width = S.memo(function() return vm().w_save end),  height = S.memo(function() return vm().btn_h end) },
			Box { id = "btn_help",  width = S.memo(function() return vm().w_help end),  height = S.memo(function() return vm().btn_h end) },
			Box {
				id = "btn_debug",
				width = S.memo(function() return vm().w_dbg end),
				height = S.memo(function() return vm().btn_h end),
				display = S.memo(function() return vm().dbg_s ~= nil and "flex" or "none" end),
			},
			Box { id = "btn_lang",  width = S.memo(function() return vm().w_lang end),  height = S.memo(function() return vm().btn_h end) },
		},
	}

	local tree <const> = V.mount(view, { ready = ready })
	self.h_sig = h_sig
	self._vm = vm
	self._rects = tree.rects
	return self
end

return topbar_mod
