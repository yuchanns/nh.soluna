-- Endgame Step 6 (Tombstone Stele / Imperial Gold Ascension Plaque) -> Step 7 (Hall of Fame):
-- Always presents the carved stone stele (death/quit) or imperial gold plaque (ascension/escape)
-- FIRST, then cleanly transitions to the cached Hall of Fame (仙途英烈榜) leaderboard before
-- returning to the Mountain Gate. 100% reactive ui.signal + ui.view (Yoga) layout.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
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
local Row <const> = V.Row

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in

-- Upstream 3rd/nh/include/hack.h enum game_end_types
local END_QUIT     <const> = 13
local END_ESCAPED  <const> = 14
local END_ASCENDED <const> = 15

local MAX_TT_ROWS <const> = 24
local TT_ROW_IDS <const> = table_create(MAX_TT_ROWS, 0)
for i = 1, MAX_TT_ROWS do TT_ROW_IDS[i] = "tt_r_" .. i end

local EMPTY_TT <const> = { scroll = 0, count = 0, max_scroll = 0, row_hs = {}, lines = nil, total = 0 }

local function tt_line_height(ctx, ui_font, fs, min_row_h, entry, tw)
	local text <const> = (entry and entry.text) or ""
	if text == "" then
		return math_max(8, min_row_h // 2)
	end
	local h <const> = ctx:measure_height(ui_font, fs, text, tw, 120)
	return math_max(min_row_h, h + 4)
end

local ExitedDialog <const> = {
	HINT_KEY = "hud.hint.exited",
}
ExitedDialog.__index = ExitedDialog

function ExitedDialog:on_scroll(delta)
	if self._stage() ~= "topten" then return end
	local p <const> = self._tt_page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function ExitedDialog:on_key(keycode, _prompt, _session, on_return_to_create, is_repeat)
	local stage <const> = self._stage()
	if stage == "topten" then
		local p <const> = self._tt_page()
		local step <const> = math_max(1, p.count - 1)
		if keycode == input_mod.K_UP then
			self:on_scroll(-1)
			return true, nil
		elseif keycode == input_mod.K_DOWN then
			self:on_scroll(1)
			return true, nil
		elseif keycode == input_mod.K_PAGE_UP then
			self:on_scroll(-step)
			return true, nil
		elseif keycode == input_mod.K_PAGE_DOWN then
			self:on_scroll(step)
			return true, nil
		end
	end
	if is_repeat then
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	if keycode == input_mod.K_ESCAPE then
		if on_return_to_create then on_return_to_create() end
		return true, nil
	elseif keycode == input_mod.K_ENTER
		or keycode == input_mod.K_KP_ENTER
		or keycode == input_mod.K_SPACE then
		if stage == "tomb" and self._vm().has_topten then
			self._set_scroll(0)
			self._set_stage("topten")
		elseif on_return_to_create then
			on_return_to_create()
		end
		return true, (keycode == input_mod.K_SPACE) and 32 or nil
	end
	return true, nil
end

function ExitedDialog:handle_click(x, y, _prompt, _session, _on_cycle_tod, on_return_to_create)
	local r <const> = self._rects
	if not r then return true end
	local stage <const> = self._stage()
	if stage == "tomb" then
		if self._vm().has_topten and pt_in(x, y, r.btn_topten) then
			self._set_scroll(0)
			self._set_stage("topten")
			return true
		end
		if pt_in(x, y, r.btn) then
			if on_return_to_create then on_return_to_create() end
			return true
		end
		return true
	end
	-- Stage E7: Hall of Fame
	if pt_in(x, y, r.tt_close) or pt_in(x, y, r.tt_ret) then
		if on_return_to_create then on_return_to_create() end
		return true
	end
	if pt_in(x, y, r.tt_back) then
		self._set_stage("tomb")
		return true
	end
	local p <const> = self._tt_page()
	if p.total > p.count then
		local step <const> = math_max(1, p.count - 1)
		if pt_in(x, y, r.tt_up) then
			self:on_scroll(-step)
			return true
		elseif pt_in(x, y, r.tt_down) then
			self:on_scroll(step)
			return true
		end
	end
	return true
end

function ExitedDialog:draw(batch, ctx, hover_x, hover_y, _mono_font, ui_font)
	local r <const> = self._rects
	local w <const>, h <const> = self._vw(), self._vh()
	local vm <const> = self._vm()
	local stage <const> = self._stage()

	batch:add(matquad.quad(w, h, 0xc8040610), 0, 0)

	if stage == "tomb" then
		local r_mod <const> = r.modal
		if not r_mod or r_mod.w <= 0 then return end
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

		if vm.has_topten and r.btn_topten and r.btn_topten.w > 0 then
			pui.btn(batch, ctx, ui_font, 11, r.btn, vm.btn, false, pt_in(hover_x, hover_y, r.btn))
			pui.btn(batch, ctx, ui_font, 11, r.btn_topten, vm.btn_topten, true, pt_in(hover_x, hover_y, r.btn_topten), false, false, "trophy")
		else
			pui.btn(batch, ctx, ui_font, 12, r.btn, vm.btn, true, pt_in(hover_x, hover_y, r.btn))
		end
		return
	end

	-- Stage E7: Hall of Fame (仙途英烈榜)
	local rt <const> = r.tt_modal
	if not rt or rt.w <= 0 then return end
	pui.indigo_panel(batch, rt.x, rt.y, rt.w, rt.h, true, false)

	local rh <const> = r.tt_hdr
	local rti <const> = r.tt_title
	icons.draw(batch, "trophy", rti.x, rti.y, 18, rti.h, 1)
	pui.shadow_text(batch, ctx, ui_font, 14, vm.tt_title, rti.x + 22, rti.y, rti.w - 22, rti.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	pui.icon_close(batch, r.tt_close, pt_in(hover_x, hover_y, r.tt_close), false)
	batch:add(matquad.quad(rh.w - 8, 1, pui.GOLD_DK), rh.x + 4, rh.y + rh.h)

	local p <const> = self._tt_page()
	local rb <const> = r.tt_body
	local fs <const> = self._compact() and 11 or 12
	if rb and rb.w > 0 and p.lines and p.count > 0 then
		batch:add(matclip.rect(rb.w - 10, rb.h), rb.x, rb.y)
		for i = 1, p.count do
			local entry <const> = p.lines[p.scroll + i]
			if not entry then break end
			local txt <const> = entry.text or ""
			if txt ~= "" then
				local rr <const> = r[TT_ROW_IDS[i]]
				local is_hi <const> = (entry.attr and entry.attr ~= 0) or (p.scroll + i <= 2)
				local col <const> = is_hi and pui.GOLD_HI or pui.TXT
				pui.shadow_text(batch, ctx, ui_font, fs, txt, rr.x, rr.y + 1, rr.w, rr.h, col, pui.INK, ALIGN_LT)
			end
		end
		batch:add(matclip.rect())
		if p.total > p.count then
			pui.scrollbar(batch, rb.x + rb.w - 7, rb.y + 2, 6, rb.h - 4, p.scroll, p.count, p.total)
		end
	end

	local rf <const> = r.tt_ftr
	batch:add(matquad.quad(rf.w - 8, 1, pui.TRIM), rf.x + 4, rf.y)
	if p.total > p.count then
		pui.icon_btn(batch, r.tt_up, "tri_up", true, pt_in(hover_x, hover_y, r.tt_up))
		pui.icon_btn(batch, r.tt_down, "tri_down", true, pt_in(hover_x, hover_y, r.tt_down))
	end
	pui.btn(batch, ctx, ui_font, 11, r.tt_back, vm.btn_back, false, pt_in(hover_x, hover_y, r.tt_back))
	pui.btn(batch, ctx, ui_font, 11, r.tt_ret, vm.btn, true, pt_in(hover_x, hover_y, r.tt_ret))
end

local exited_mod <const> = {}

function exited_mod.new(layout, ctx, session, is_active)
	local self <const> = setmetatable(table_create(0, 10), ExitedDialog)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local ui_font <const> = ctx.ui_font

	local stage_sig <const>, set_stage <const> = S.signal("tomb")
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._stage = stage_sig
	self._set_stage = set_stage
	self._set_scroll = set_scroll

	local was_active = false
	S.effect(function()
		local act <const> = is_active()
		if act and not was_active then
			set_stage("tomb")
			set_scroll(0)
		end
		was_active = act
	end)

	local compact <const> = S.memo(function() return vw() < 560 or vh() < 400 end)
	self._compact = compact

	local vm <const> = S.memo(function()
		local _ <const> = lang.current()
		local snap <const> = session.snap_sig()
		local tt <const> = session.topten_sig()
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
		local dlvl <const> = (rip and rip.dlevel) or (w and w.dlevel) or 1
		local lvl_desc <const> = (rip and rip.level_desc and rip.level_desc ~= "" and rip.level_desc) or (w and w.level_desc) or ""
		local loc_str <const> = L.dungeon(lvl_desc, dlvl)
		local cause_txt <const> = (killer ~= "" or how ~= nil) and L.death_cause(killer, how) or lang.t("exit.hint")
		return {
			ascended = ascended,
			golden = golden,
			emblem = emblem,
			banner = lang.t(banner_key),
			hero_name = session:hero_display_name(),
			cause = cause_txt,
			stats = lang.t("end.tomb_score", { s = score, g = gold, d = loc_str }),
			btn = lang.t("exit.return_btn"),
			btn_topten = lang.t("end.view_topten"),
			btn_back = lang.t("end.back_tomb"),
			tt_title = lang.t("end.topten_title"),
			has_topten = (tt ~= nil and #tt > 0),
		}
	end)

	local tt_w <const> = S.memo(function() return math_max(260, math_min(600, vw() - (compact() and 16 or 48))) end)
	local tt_h <const> = S.memo(function() return math_max(180, math_min(360, vh() - (compact() and 20 or 56))) end)
	local tt_hdr_h <const> = S.memo(function() return compact() and 30 or 34 end)
	local tt_ftr_h <const> = S.memo(function() return compact() and 34 or 40 end)
	local tt_row_h <const> = S.memo(function() return compact() and 18 or 20 end)

	local tt_lines <const> = S.memo(function()
		if not is_active() then return nil end
		local raw <const> = session.topten_sig()
		if not raw or #raw == 0 then return nil end
		local _ <const> = lang.current()
		local snap <const> = session.snap_sig()
		local role_code <const> = (snap and snap.world and snap.world.hero and snap.world.hero.role_code) or (session.active_run and session.active_run.role) or "Wiz"
		return L.scroll_lines(raw, nil, role_code)
	end)

	local tt_page <const> = S.memo(function()
		if not is_active() or stage_sig() ~= "topten" then return EMPTY_TT end
		local lines <const> = tt_lines()
		local total <const> = lines and #lines or 0
		if total == 0 then return EMPTY_TT end
		local uf <const> = ui_font()
		if uf <= 0 then return EMPTY_TT end
		local body_h <const> = math_max(tt_row_h(), tt_h() - tt_hdr_h() - tt_ftr_h() - 16)
		local list_w <const> = math_max(80, tt_w() - 34)
		local fs <const> = compact() and 11 or 12
		local row_hs <const> = table_create(MAX_TT_ROWS, 0)
		local sc <const>, cnt_raw <const>, max_sc <const> = draw_mod.measure_page(
			scroll_sig(), total, body_h, row_hs, lines,
			tt_line_height, ctx, uf, fs, tt_row_h(), list_w)
		return {
			scroll = sc,
			count = math_min(MAX_TT_ROWS, cnt_raw),
			max_scroll = max_sc,
			row_hs = row_hs,
			lines = lines,
			total = total,
		}
	end)
	self._tt_page = tt_page

	local tt_body_props <const> = {
		id = "tt_body",
		width = "100%",
		flex = 1,
		padding = "6 14 6 12",
		overflow = "hidden",
	}
	for i = 1, MAX_TT_ROWS do
		local idx <const> = i
		tt_body_props[i] = Box {
			id = TT_ROW_IDS[i],
			width = "100%",
			height = S.memo(function()
				local p <const> = tt_page()
				return idx <= p.count and (p.row_hs[idx] or tt_row_h()) or 0
			end),
			display = S.memo(function() return idx <= tt_page().count and "flex" or "none" end),
		}
	end

	local tt_has_scroll <const> = S.memo(function()
		local p <const> = tt_page()
		return p.total > p.count
	end)

	local modal_w <const> = S.memo(function() return math_max(256, math_min(380, vw() - 24)) end)
	local modal_h <const> = S.memo(function() return math_max(216, math_min(314, vh() - 24)) end)
	local btn_h <const> = S.memo(function() return compact() and 28 or 32 end)
	local ret_w <const> = S.memo(function()
		local tw <const> = ctx:ui_text_width(vm().btn, 11)
		return math_max(vm().has_topten and 92 or 124, tw + 22)
	end)
	local tt_cta_w <const> = S.memo(function()
		local tw <const> = ctx:ui_text_width(vm().btn_topten, 11)
		return math_max(114, tw + 34)
	end)
	local back_w <const> = S.memo(function()
		local tw <const> = ctx:ui_text_width(vm().btn_back, 11)
		return math_max(72, tw + 20)
	end)

	local view <const> = Column {
		width = vw,
		height = vh,
		justify = "center",
		alignItems = "center",
		-- Stage E6: Tombstone Stele / Ascension Plaque
		Column {
			id = "modal",
			width = modal_w,
			height = modal_h,
			padding = S.memo(function() return vh() < 280 and "20 14 12 14" or "26 18 16 18" end),
			alignItems = "center",
			justify = "space-between",
			gap = 4,
			display = S.memo(function() return stage_sig() == "tomb" and "flex" or "none" end),
			Box { id = "emblem", width = 32, height = 32 },
			Box { id = "banner", width = "100%", height = 20 },
			Box { id = "hero_name", width = "100%", height = 20 },
			Box { id = "cause", width = "100%", height = 36 },
			Box { id = "stats", width = "100%", height = 18 },
			Row {
				width = "100%",
				height = btn_h,
				justify = "center",
				alignItems = "center",
				gap = 8,
				Box { id = "btn", width = ret_w, height = btn_h },
				Box {
					id = "btn_topten",
					width = tt_cta_w,
					height = btn_h,
					display = S.memo(function() return vm().has_topten and "flex" or "none" end),
				},
			},
		},
		-- Stage E7: Hall of Fame (仙途英烈榜)
		Column {
			id = "tt_modal",
			width = tt_w,
			height = tt_h,
			display = S.memo(function() return stage_sig() == "topten" and "flex" or "none" end),
			Row {
				id = "tt_hdr",
				width = "100%",
				height = tt_hdr_h,
				padding = "0 8 0 12",
				gap = 6,
				alignItems = "center",
				Box { id = "tt_title", flex = 1, height = tt_hdr_h },
				Box { id = "tt_close", width = 26, height = 26 },
			},
			Column(tt_body_props),
			Row {
				id = "tt_ftr",
				width = "100%",
				height = tt_ftr_h,
				padding = "0 10 0 10",
				gap = 6,
				alignItems = "center",
				Box { id = "tt_up", width = 26, height = 26, display = S.memo(function() return tt_has_scroll() and "flex" or "none" end) },
				Box { id = "tt_down", width = 26, height = 26, display = S.memo(function() return tt_has_scroll() and "flex" or "none" end) },
				Box { flex = 1, height = 1 },
				Box { id = "tt_back", width = back_w, height = 26 },
				Box { id = "tt_ret", width = ret_w, height = 26 },
			},
		},
	}

	local ready <const> = S.memo(function()
		return is_active() and vw() > 0 and vh() > 0 and ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	self._vm = vm
	self._vw = vw
	self._vh = vh
	return self
end

return exited_mod
