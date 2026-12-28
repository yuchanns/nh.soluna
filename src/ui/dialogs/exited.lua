-- Endgame Tombstone Stele / Imperial Gold Ascension Plaque (Board 10):
-- Carved stone stele on death/quit or imperial gold plaque on Ascension with hero name,
-- localized cause of death, score/gold/dlevel epitaph, genocided species pills, and Return CTA.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local input_mod <const> = require "nh.input"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in

-- Upstream 3rd/nh/include/hack.h enum game_end_types
local END_QUIT     <const> = 13
local END_ESCAPED  <const> = 14
local END_ASCENDED <const> = 15

local ExitedDialog <const> = {
	HINT_KEY = "hud.hint.exited",
}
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
			padding = "26 20 18 20",
			alignItems = "center",
			justify = "space-between",
			gap = 6,
			Box { id = "emblem", width = 32, height = 32 },
			Box { id = "banner", width = "100%", height = 22 },
			Box { id = "hero_name", width = "100%", height = 22 },
			Box { id = "cause", width = "100%", height = 38 },
			Box { id = "stats", width = "100%", height = 20 },
			Box { id = "btn", width = m.btn_w, height = m.btn_h },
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
		if on_return_to_create then on_return_to_create() end
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	return true, nil
end

function ExitedDialog:handle_click(x, y, _prompt, _session, _on_cycle_tod, on_return_to_create)
	local r_btn <const> = self._rects and self._rects.btn
	if r_btn and r_btn.w > 0 and pt_in(x, y, r_btn) then
		if on_return_to_create then on_return_to_create() end
		return true
	end
	return true
end

function ExitedDialog:draw(batch, ctx, hover_x, hover_y, _mono_font, ui_font)
	local r <const> = self._rects
	local r_mod <const> = r.modal
	if not r_mod or r_mod.w <= 0 then return end
	local w <const>, h <const> = self._vw(), self._vh()
	local vm <const> = self._vm()

	batch:add(matquad.quad(w, h, 0xc8040610), 0, 0)
	pui.tombstone_stele(batch, r_mod.x, r_mod.y, r_mod.w, r_mod.h, vm.golden)

	icons.draw(batch, vm.emblem, r.emblem.x, r.emblem.y, r.emblem.w, r.emblem.h, 2)
	pui.shadow_text(batch, ctx, ui_font, 14, vm.banner, r.banner.x, r.banner.y, r.banner.w, r.banner.h,
		vm.golden and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_CV)
	pui.shadow_text(batch, ctx, ui_font, 14, vm.hero_name, r.hero_name.x, r.hero_name.y, r.hero_name.w, r.hero_name.h,
		pui.GOLD_HI, pui.INK, ALIGN_CV)
	pui.shadow_text(batch, ctx, ui_font, 12, vm.cause, r.cause.x, r.cause.y, r.cause.w, r.cause.h,
		pui.TXT, pui.INK, ALIGN_CV)
	pui.shadow_text(batch, ctx, ui_font, 11, vm.stats, r.stats.x, r.stats.y, r.stats.w, r.stats.h,
		pui.GOLD, pui.INK, ALIGN_CV)

	pui.btn(batch, ctx, ui_font, 12, r.btn, vm.btn, true, pt_in(hover_x, hover_y, r.btn))
end

local exited_mod <const> = {}

function exited_mod.new(layout, ctx, session, is_active)
	local self <const> = setmetatable(table_create(0, 6), ExitedDialog)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local ui_font <const> = ctx.ui_font

	local compact <const> = S.memo(function() return vw() < 560 or vh() < 400 end)
	local vm <const> = S.memo(function()
		local _ <const> = lang.current()
		local snap <const> = session.snap_sig()
		local rip <const> = snap and snap.outrip
		local w <const> = snap and snap.world
		local h <const> = w and w.hero
		local how <const> = rip and rip.how or nil
		local ascended <const> = (how == END_ASCENDED)
		local escaped <const> = (how == END_ESCAPED)
		local quit <const> = (how == END_QUIT)
		local golden <const> = ascended or escaped
		local emblem <const> = ascended and "trophy" or (escaped and "stairs_up" or (quit and "door" or "skull"))
		local banner_key <const> = ascended and "end.tomb_asc"
			or (escaped and "end.tomb_esc"
			or (quit and "end.tomb_quit" or "end.tomb_rip"))
		local killer <const> = rip and rip.killer or ""
		local score <const> = (rip and rip.score) or (h and h.score) or 0
		local gold <const> = (rip and rip.gold) or (h and h.gold) or 0
		local dlvl <const> = (rip and rip.dlevel and rip.dlevel > 0 and rip.dlevel) or (w and w.dlevel) or 1
		local cause_txt <const> = (killer ~= "" or how ~= nil) and L.death_cause(killer, how) or lang.t("exit.hint")
		return {
			ascended = ascended,
			golden = golden,
			emblem = emblem,
			banner = lang.t(banner_key),
			hero_name = session:hero_display_name(),
			cause = cause_txt,
			stats = lang.t("end.tomb_score", { s = score, g = gold, d = dlvl }),
			btn = lang.t("exit.return_btn"),
		}
	end)

	local ready <const> = S.memo(function()
		return is_active() and vw() > 0 and vh() > 0 and ui_font() > 0
	end)
	local m <const> = {
		modal_w = S.memo(function() return math_max(240, math_min(360, vw() - 28)) end),
		modal_h = S.memo(function() return math_max(220, math_min(310, vh() - 32)) end),
		btn_h = S.memo(function() return compact() and 30 or 32 end),
		btn_w = S.memo(function()
			local tw <const> = ctx:ui_text_width(vm().btn, 12)
			return math_max(120, tw + 28)
		end),
	}

	local tree <const> = V.mount(ExitedView(vw, vh, m), { ready = ready })
	self._rects = tree.rects
	self._vm = vm
	self._vw = vw
	self._vh = vh
	return self
end

return exited_mod
