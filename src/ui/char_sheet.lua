-- CharSheet + Chronicle (^P) + Discoveries (\): 5 clean visual tabs:
--   1. Attributes (bust portrait, 6 stats, 16 resistances & intrinsics pills)
--   2. Skills & Vows (weapon/spell proficiency pips + #enhance promotion button + 12 conducts)
--   3. Bestiary (total vanquished, slain monsters list, genocided species badges)
--   4. Chronicle (localized message history log with turn stamps)
--   5. Codex (identified discoveries with class pixel icons)
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create
local tostring <const> = tostring

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local TABS <const> = {
	{ id = "attr",  key = "sheet.tab_attr" },
	{ id = "skill", key = "sheet.tab_skill" },
	{ id = "vanq",  key = "sheet.tab_vanq" },
	{ id = "log",   key = "sheet.tab_log" },
	{ id = "disc",  key = "sheet.tab_disc" },
}
local STAT_KEYS <const> = {
	"sheet.stat.1", "sheet.stat.2", "sheet.stat.3",
	"sheet.stat.4", "sheet.stat.5", "sheet.stat.6",
}

local CharSheet <const> = {}
CharSheet.__index = CharSheet

function CharSheet:open(tab_id)
	S.begin_batch()
	self._set_tab(tab_id or "attr")
	self._set_scroll(0)
	self._set_open(true)
	S.end_batch()
end

function CharSheet:close()
	self._set_open(false)
end

function CharSheet:on_scroll(delta)
	self._set_scroll(math_max(0, self._scroll() + delta))
end

function CharSheet:on_touch_drag(dy)
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 24)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
end

function CharSheet:reset_drag()
	self._drag_acc = 0
end

function CharSheet:handle_click(x, y, session)
	local r <const> = self._rects
	if not pt_in(x, y, r.modal) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_close) then
		self:close()
		return true
	end
	for i = 1, #TABS do
		if pt_in(x, y, r["tab_" .. i]) then
			S.begin_batch()
			self._set_tab(TABS[i].id)
			self._set_scroll(0)
			S.end_batch()
			return true
		end
	end
	if self._enh_rect and pt_in(x, y, self._enh_rect) then
		self:close()
		session:request_ext_cmd("enhance")
		return true
	end
	return true
end

function CharSheet:draw(batch, ctx, world, hover_x, hover_y, ui_font)
	if not self.open_sig() then return end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 then return end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local compact <const> = self._layout.compact()
	local touch <const> = self._layout.touch_ui()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	-- Header & close 'x'
	pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, lang.t("sheet.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	-- 5 Tab buttons
	local cur_tab <const> = self._tab()
	for i = 1, #TABS do
		local rt <const> = r["tab_" .. i]
		pui.btn(batch, ctx, ui_font, compact and 10 or 11, rt, lang.t(TABS[i].key), false, pt_in(hover_x, hover_y, rt), TABS[i].id == cur_tab)
	end

	local body <const> = r.body
	local snap <const> = self._session.snap
	local w <const> = snap and snap.world
	local h <const> = w and w.hero
	local cs <const> = self._session.sheet_sig()
	self._enh_rect = nil

	batch:add(matclip.rect(body.w, body.h), body.x, body.y)

	if cur_tab == "attr" then
		-- Top identity row with Hero Bust Portrait
		local px <const>, py <const> = body.x + 4, body.y + 4
		local psz <const> = compact and 42 or 52
		batch:add(quad(psz, psz, 0xff0d1328), px, py)
		draw_mod.border(batch, px, py, psz, psz, pui.GOLD)
		world:draw_hero_portrait(batch, px, py, psz)

		local ix <const> = px + psz + 10
		local iw <const> = body.w - psz - 18
		local role_lbl <const> = lang.t("cc.role." .. ((h and h.role_code and h.role_code ~= "" and h.role_code) or "Wiz"))
		pui.shadow_text(batch, ctx, ui_font, 13, self._session:hero_display_name() .. " · " .. role_lbl, ix, py + 2, iw, 18, pui.GOLD_HI, pui.INK, ALIGN_LV)
		local sub1 <const> = string_format("%s %d/%d  %s %d/%d  %s %d",
			lang.t("hud.hp"), h and h.hp or (cs and cs.hp) or 0, h and h.hpmax or (cs and cs.hpmax) or 1,
			lang.t("hud.mp"), h and h.pw or (cs and cs.pw) or 0, h and h.pwmax or (cs and cs.pwmax) or 0,
			lang.t("hud.ac"), h and h.ac or (cs and cs.ac) or 10)
		pui.shadow_text(batch, ctx, ui_font, 11, sub1, ix, py + 20, iw, 16, pui.TXT, pui.INK, ALIGN_LV)
		local sub2 <const> = string_format("%s %d  %s %d  $%d  %s %d",
			lang.t("hud.lv"), h and h.xl or (cs and cs.xl) or 1,
			lang.t("sheet.xp"), h and h.exp or (cs and cs.exp) or 0,
			h and h.gold or (cs and cs.gold) or 0,
			lang.t("sheet.score"), h and h.score or (cs and cs.score) or 0)
		pui.shadow_text(batch, ctx, ui_font, 10, sub2, ix, py + 36, iw, 14, pui.SUB, pui.INK, ALIGN_LV)

		-- 6 Stats Grid
		local sy = py + psz + 10
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.stats"), body.x + 4, sy, body.w - 8, 16, pui.GOLD, pui.INK, ALIGN_LV)
		sy = sy + 18
		local stats <const> = cs and cs.stats
		local smax <const> = cs and cs.stats_max
		local sw <const> = math_floor((body.w - 28) / 6)
		for i = 1, 6 do
			local bx <const> = body.x + 4 + (i - 1) * (sw + 4)
			batch:add(quad(sw, 34, pui.TROUGH), bx, sy)
			draw_mod.border(batch, bx, sy, sw, 34, pui.TRIM)
			pui.shadow_text(batch, ctx, ui_font, 9, lang.t(STAT_KEYS[i]), bx, sy + 2, sw, 12, pui.SUB, pui.INK, ALIGN_CV)
			local sv <const> = stats and stats[i] or 10
			local mv <const> = smax and smax[i] or sv
			local scol <const> = sv < mv and pui.AMBER or pui.GOLD_HI
			local s_txt
			if i == 1 and sv > 18 then
				if sv > 118 then s_txt = tostring(sv - 100)
				elseif sv == 118 then s_txt = "18/**"
				else s_txt = string_format("18/%02d", sv - 18) end
			else
				s_txt = tostring(sv)
			end
			pui.shadow_text(batch, ctx, ui_font, 12, s_txt, bx, sy + 14, sw, 18, scol, pui.INK, ALIGN_CV)
		end

		-- 20 Resistances & Intrinsics pills (matching nh_runtime.c build_resists_mask_readonly)
		sy = sy + 44
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.resists"), body.x + 4, sy, body.w - 8, 16, pui.GOLD, pui.INK, ALIGN_LV)
		sy = sy + 18
		local rmask <const> = cs and cs.resists_mask or 0
		local cols <const> = compact and 4 or 5
		local pw <const> = math_floor((body.w - 8 - (cols - 1) * 4) / cols)
		for bit = 0, 19 do
			local col_i <const> = bit % cols
			local row_i <const> = bit // cols
			local px2 <const> = body.x + 4 + col_i * (pw + 4)
			local py2 <const> = sy + row_i * 22
			local on <const> = (rmask & (1 << bit)) ~= 0
			pui.badge(batch, ctx, ui_font, 10, px2, py2, pw, 19, lang.t("res." .. bit),
				on and pui.JADE_BG or pui.TROUGH, on and pui.JADE or 0x803c4868, on and 0xffd8fff0 or pui.DIM)
		end

	elseif cur_tab == "skill" then
		local sy = body.y + 4
		-- Header + #enhance promotion CTA
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.skills"), body.x + 4, sy, body.w - 110, 22, pui.GOLD, pui.INK, ALIGN_LV)
		if cs and (cs.can_enhance_count or 0) > 0 then
			local er <const> = { x = body.x + body.w - 98, y = sy, w = 92, h = 22 }
			self._enh_rect = er
			pui.btn(batch, ctx, ui_font, 10, er, lang.t("sheet.enhance"), true, pt_in(hover_x, hover_y, er))
		end
		sy = sy + 26

		local skills <const> = cs and cs.skills or {}
		local sc <const> = self._scroll()
		local max_sk <const> = math_min(#skills, sc + 7)
		for i = sc + 1, max_sk do
			local sk <const> = skills[i]
			if not sk or sy + 22 > body.y + body.h - 70 then break end
			local row_bg <const> = (i % 2 == 0) and 0xff121932 or 0xff161f3d
			batch:add(quad(body.w - 8, 22, row_bg), body.x + 4, sy)
			pui.shadow_text(batch, ctx, ui_font, 11, L.skill(sk.name), body.x + 10, sy, body.w - 110, 22, sk.can_advance and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)
			local lv_str <const> = L.skill_level(sk.level or 1)
			pui.shadow_text(batch, ctx, ui_font, 10, lv_str, body.x + body.w - 94, sy, 84, 22, sk.can_advance and pui.JADE or pui.SUB, pui.INK, ALIGN_RV)
			sy = sy + 23
		end

		-- 13 Voluntary Conducts strip at bottom (matching nh_runtime.c build_conducts_mask_readonly)
		local cols <const> = compact and 5 or 7
		local c_rows <const> = compact and 3 or 2
		local cy = body.y + body.h - (20 + c_rows * 22)
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.conducts"), body.x + 4, cy, body.w - 8, 16, pui.GOLD, pui.INK, ALIGN_LV)
		cy = cy + 18
		local cmask <const> = cs and cs.conducts_mask or 0
		local pw <const> = math_floor((body.w - 8 - (cols - 1) * 4) / cols)
		for bit = 0, 12 do
			local ci <const> = bit % cols
			local ri <const> = bit // cols
			local on <const> = (cmask & (1 << bit)) ~= 0
			pui.badge(batch, ctx, ui_font, 9, body.x + 4 + ci * (pw + 4), cy + ri * 22, pw, 19, lang.t("cnd." .. bit),
				on and pui.CYAN_BG or pui.TROUGH, on and pui.CYAN or 0x803c4868, on and pui.TXT or pui.DIM)
		end

	elseif cur_tab == "vanq" then
		local sy = body.y + 4
		local tot <const> = cs and cs.total_vanquished or 0
		pui.shadow_text(batch, ctx, ui_font, 12, lang.t("sheet.vanq_total", { n = tot }), body.x + 4, sy, body.w - 8, 20, pui.GOLD_HI, pui.INK, ALIGN_LV)
		sy = sy + 24
		local vlist <const> = cs and cs.vanquished or {}
		local sc <const> = self._scroll()
		for i = sc + 1, #vlist do
			if sy + 22 > body.y + body.h - 32 then break end
			local v <const> = vlist[i]
			batch:add(quad(body.w - 14, 21, (i % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
			pui.shadow_text(batch, ctx, ui_font, 11, L.monster(v.name), body.x + 10, sy, body.w - 72, 21, pui.TXT, pui.INK, ALIGN_LV)
			pui.shadow_text(batch, ctx, ui_font, 11, "x" .. tostring(v.count or 1), body.x + body.w - 60, sy, 44, 21, pui.GOLD_HI, pui.INK, ALIGN_RV)
			sy = sy + 22
		end
		-- Genocided species strip
		local geno <const> = cs and cs.genocided or {}
		if #geno > 0 then
			local gy = body.y + body.h - 28
			local gx = body.x + 4
			for i = 1, math_min(6, #geno) do
				local nm <const> = L.monster(geno[i])
				local bw <const> = math_max(44, ctx:ui_text_width(nm, 10) + 12)
				if gx + bw > body.x + body.w - 4 then break end
				pui.badge(batch, ctx, ui_font, 10, gx, gy, bw, 20, nm, pui.RED_BG, pui.RED, 0xffffe6e8)
				gx = gx + bw + 4
			end
		end

	elseif cur_tab == "log" then
		local hist <const> = self._session.history_sig() or {}
		if #hist == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("sheet.empty_log"), body.x, body.y + 20, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
		else
			local sy = body.y + 4
			local sc <const> = self._scroll()
			-- Show newest entries first
			for k = 1, #hist do
				local idx <const> = #hist - sc - k + 1
				if idx < 1 or sy + 22 > body.y + body.h then break end
				local entry <const> = hist[idx]
				local tstr <const> = string_format("T%d", entry.turn or 0)
				local msg <const> = L.message(entry.text or "", touch)
				batch:add(quad(body.w - 14, 21, (k % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
				pui.shadow_text(batch, ctx, ui_font, 10, tstr, body.x + 8, sy, 36, 21, pui.DIM, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 11, msg, body.x + 46, sy, body.w - 64, 21, ((entry.flags or 0) & 1) ~= 0 and pui.AMBER or pui.TXT, pui.INK, ALIGN_LV)
				sy = sy + 22
			end
		end

	elseif cur_tab == "disc" then
		local dlist <const> = cs and cs.discoveries or {}
		if #dlist == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("sheet.empty_disc"), body.x, body.y + 20, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
		else
			local sy = body.y + 4
			local sc <const> = self._scroll()
			for i = sc + 1, #dlist do
				if sy + 24 > body.y + body.h then break end
				local d <const> = dlist[i]
				batch:add(quad(body.w - 14, 23, (i % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
				icons.draw(batch, icons.oclass_key(d.oclass or 0, 0), body.x + 8, sy, 18, 23, 1)
				pui.shadow_text(batch, ctx, ui_font, 11, L.discovery(d.name or "", d.oclass or 0, d.known), body.x + 30, sy, body.w - 48, 23, d.known and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_LV)
				sy = sy + 24
			end
		end
	end

	batch:add(matclip.rect())
end

local mod <const> = {}

function mod.new(layout, ctx, session, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 12), CharSheet)
	self._layout = layout
	self._session = session
	self.open_sig = open_sig
	self._set_open = set_open
	self._drag_acc = 0

	local tab_sig <const>, set_tab <const> = S.signal("attr")
	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._tab = tab_sig; self._set_tab = set_tab
	self._scroll = scroll_sig; self._set_scroll = set_scroll

	local modal_w <const> = S.memo(function()
		return math_min(layout.compact() and 376 or 580, layout.vw_sig() - (layout.compact() and 10 or 44))
	end)
	local modal_h <const> = S.memo(function()
		return math_min(layout.compact() and 460 or 440, layout.vh_sig() - (layout.compact() and 16 or 48))
	end)

	local tab_row <const> = { width = "100%", height = 26, gap = 3 }
	for i = 1, #TABS do
		tab_row[i] = Box { id = "tab_" .. i, flex = 1, height = "100%" }
	end

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column {
			id = "modal",
			width = modal_w, height = modal_h,
			padding = "8 10 8 10", gap = 6,
			Row {
				width = "100%", height = 26, gap = 6, alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box { id = "btn_close", width = 26, height = 26 },
			},
			Row(tab_row),
			Box { id = "body", width = "100%", flex = 1 },
		},
	}

	local ready <const> = S.memo(function()
		return open_sig() and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
