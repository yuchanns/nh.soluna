-- CharSheet + Chronicle (^P) + Discoveries (\): 5 clean visual tabs:
--   1. Attributes (bust portrait, 6 stats, 20 resistances & intrinsics pills — scrollable on short screens!)
--   2. Skills & Vows (weapon/spell proficiency + Yoga-mounted #enhance CTA + 13 conducts)
--   3. Bestiary (total vanquished, slain monsters list, genocided species badges)
--   4. Chronicle (localized message history log with turn stamps)
--   5. Codex (identified discoveries with class pixel icons)
local math_ceil <const> = math.ceil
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

local ALIGN_LT <const> = draw_mod.ALIGN_LT
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local TABS <const> = {
	{ id = "attr",  key = "sheet.tab_attr",  short_key = "sheet.tab_attr_s" },
	{ id = "skill", key = "sheet.tab_skill", short_key = "sheet.tab_skill_s" },
	{ id = "vanq",  key = "sheet.tab_vanq" },
	{ id = "log",   key = "sheet.tab_log" },
	{ id = "disc",  key = "sheet.tab_disc" },
}
local STAT_KEYS <const> = {
	"sheet.stat.1", "sheet.stat.2", "sheet.stat.3",
	"sheet.stat.4", "sheet.stat.5", "sheet.stat.6",
}

local ATTR_SCROLL_STEP <const> = 22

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

local function skill_layout_metrics(bh, compact)
	local cols <const> = compact and 5 or 7
	local c_rows <const> = compact and 3 or 2
	local cnd_block_h <const> = 20 + c_rows * 22
	local avail_h <const> = bh - 26 - cnd_block_h
	local vis <const> = math_max(1, math_floor((avail_h + 1) / 23))
	return cols, c_rows, cnd_block_h, vis
end

local function disc_vis_rows(bh)
	return math_max(1, math_floor(math_max(24, bh - 4) / 24))
end

function CharSheet:_max_scroll()
	local r <const> = self._rects
	local body <const> = r and r.body
	local bh <const> = (body and body.h and body.h > 0) and body.h or 120
	local cur_tab <const> = self._tab()
	local cs <const> = self._session.sheet_sig()
	if cur_tab == "attr" then
		local compact <const> = self._layout.compact()
		local psz <const> = compact and 42 or 52
		local r_rows <const> = compact and 5 or 4
		local content_h <const> = 4 + psz + 10 + 18 + 44 + 18 + r_rows * 22 + 8
		return math_max(0, math_ceil((content_h - bh) / ATTR_SCROLL_STEP))
	elseif cur_tab == "skill" then
		local skills <const> = cs and cs.skills or {}
		local _, _, _, vis = skill_layout_metrics(bh, self._layout.compact())
		return math_max(0, #skills - vis)
	elseif cur_tab == "vanq" then
		local rows <const> = self._vanq_rows()
		local n <const> = #rows
		if n == 0 then return 0 end
		local avail_h <const> = math_max(20, bh - 8)
		local tail_h = 0
		local tail_start = n
		for i = n, 1, -1 do
			local rh <const> = rows[i].h
			if tail_h > 0 and tail_h + rh > avail_h then
				break
			end
			tail_h = tail_h + rh
			tail_start = i
		end
		return math_max(0, tail_start - 1)
	elseif cur_tab == "log" then
		local rows <const> = self._log_rows()
		local n <const> = #rows
		if n == 0 then return 0 end
		local avail_h <const> = math_max(20, bh - 8)
		local tail_h = 0
		local tail_start = n
		for i = n, 1, -1 do
			local rh <const> = rows[i].h + 1
			if tail_h > 0 and tail_h + rh > avail_h then
				break
			end
			tail_h = tail_h + rh
			tail_start = i
		end
		return math_max(0, tail_start - 1)
	elseif cur_tab == "disc" then
		local dlist <const> = cs and cs.discoveries or {}
		local vis <const> = disc_vis_rows(bh)
		return math_max(0, #dlist - vis)
	end
	return 0
end

function CharSheet:on_scroll(delta)
	local ms <const> = self:_max_scroll()
	self._set_scroll(math_max(0, math_min(ms, self._scroll() + delta)))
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
	if self._can_enh() and r.btn_enhance and r.btn_enhance.w > 0 and pt_in(x, y, r.btn_enhance) then
		self:close()
		session:request_ext_cmd("enhance")
		return true
	end
	local ms <const> = self:_max_scroll()
	if ms > 0 then
		local step = 2
		local body <const> = r and r.body
		local bh <const> = (body and body.h and body.h > 0) and body.h or 120
		local cur_tab <const> = self._tab()
		if cur_tab == "skill" then
			local _, _, _, vis = skill_layout_metrics(bh, self._layout.compact())
			step = math_max(1, math_min(2, vis))
		elseif cur_tab == "disc" then
			step = math_max(1, math_min(2, disc_vis_rows(bh)))
		end
		if pt_in(x, y, r.btn_up) then
			self:on_scroll(-step)
			return true
		end
		if pt_in(x, y, r.btn_down) then
			self:on_scroll(step)
			return true
		end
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
	local short <const> = vh < 300
	local touch <const> = self._layout.touch_ui()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, not short, false)

	-- Header & close 'x'
	pui.shadow_text(batch, ctx, ui_font, compact and 12 or 14, lang.t("sheet.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	if self._can_enh() and r.btn_enhance and r.btn_enhance.w > 0 then
		pui.btn(batch, ctx, ui_font, 10, r.btn_enhance, lang.t("sheet.enhance"), true, pt_in(hover_x, hover_y, r.btn_enhance))
	end
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	-- 5 Tab buttons (compact font & short labels on narrow viewports so zero labels clip at 320x240)
	local cur_tab <const> = self._tab()
	local narrow <const> = vw < 380
	local tab_fs <const> = narrow and 9 or (compact and 10 or 11)
	for i = 1, #TABS do
		local rt <const> = r["tab_" .. i]
		local tkey <const> = (narrow and TABS[i].short_key) or TABS[i].key
		pui.btn(batch, ctx, ui_font, tab_fs, rt, lang.t(tkey), false, pt_in(hover_x, hover_y, rt), TABS[i].id == cur_tab)
	end

	local body <const> = r.body
	local snap <const> = self._session.snap
	local w <const> = snap and snap.world
	local h <const> = w and w.hero
	local cs <const> = self._session.sheet_sig()
	local max_sc <const> = self:_max_scroll()
	local sc <const> = math_max(0, math_min(max_sc, self._scroll()))

	batch:add(matclip.rect(body.w, body.h), body.x, body.y)

	if cur_tab == "attr" then
		-- Scrollable attributes view so 6 stats + all 20 resistances are reachable on 320x240!
		local scroll_px <const> = sc * ATTR_SCROLL_STEP
		local bw_inner <const> = max_sc > 0 and (body.w - 8) or body.w
		local px <const>, py <const> = body.x + 4, body.y + 4 - scroll_px
		local psz <const> = compact and 42 or 52
		if py + psz > body.y and py < body.y + body.h then
			batch:add(quad(psz, psz, 0xff0d1328), px, py)
			draw_mod.border(batch, px, py, psz, psz, pui.GOLD)
			-- Clip portrait strictly to intersection with body clip
			local clip_y0 <const> = math_max(body.y, py + 1)
			local clip_y1 <const> = math_min(body.y + body.h, py + psz - 1)
			if clip_y1 > clip_y0 then
				world:draw_hero_portrait(batch, px, py, psz)
				batch:add(matclip.rect(body.w, body.h), body.x, body.y)
			end
		end

		local ix <const> = px + psz + 10
		local iw <const> = bw_inner - psz - 18
		local role_lbl <const> = lang.t("cc.role." .. ((h and h.role_code and h.role_code ~= "" and h.role_code) or "Wiz"))
		pui.shadow_text(batch, ctx, ui_font, compact and 12 or 13, self._session:hero_display_name() .. " · " .. role_lbl, ix, py + 2, iw, 18, pui.GOLD_HI, pui.INK, ALIGN_LV)
		local sub1 <const> = string_format("%s %d/%d  %s %d/%d  %s %d",
			lang.t("hud.hp"), h and h.hp or (cs and cs.hp) or 0, h and h.hpmax or (cs and cs.hpmax) or 1,
			lang.t("hud.mp"), h and h.pw or (cs and cs.pw) or 0, h and h.pwmax or (cs and cs.pwmax) or 0,
			lang.t("hud.ac"), h and h.ac or (cs and cs.ac) or 10)
		pui.shadow_text(batch, ctx, ui_font, compact and 10 or 11, sub1, ix, py + 20, iw, 16, pui.TXT, pui.INK, ALIGN_LV)
		local sub2 <const> = string_format("%s %d  %s %d  $%d  %s %d",
			lang.t("hud.lv"), h and h.xl or (cs and cs.xl) or 1,
			lang.t("sheet.xp"), h and h.exp or (cs and cs.exp) or 0,
			h and h.gold or (cs and cs.gold) or 0,
			lang.t("sheet.score"), h and h.score or (cs and cs.score) or 0)
		pui.shadow_text(batch, ctx, ui_font, 10, sub2, ix, py + 36, iw, 14, pui.SUB, pui.INK, ALIGN_LV)

		-- 6 Stats Grid
		local sy = py + psz + 10
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.stats"), body.x + 4, sy, bw_inner - 8, 16, pui.GOLD, pui.INK, ALIGN_LV)
		sy = sy + 18
		local stats <const> = cs and cs.stats
		local smax <const> = cs and cs.stats_max
		local sw <const> = math_floor((bw_inner - 28) / 6)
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
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.resists"), body.x + 4, sy, bw_inner - 8, 16, pui.GOLD, pui.INK, ALIGN_LV)
		sy = sy + 18
		local rmask <const> = cs and cs.resists_mask or 0
		local cols <const> = compact and 4 or 5
		local pw <const> = math_floor((bw_inner - 8 - (cols - 1) * 4) / cols)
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
		pui.shadow_text(batch, ctx, ui_font, 11, lang.t("sheet.skills"), body.x + 4, sy, body.w - 8, 20, pui.GOLD, pui.INK, ALIGN_LV)
		sy = sy + 22

		local skills <const> = cs and cs.skills or {}
		local cols, _, cnd_block_h, vis = skill_layout_metrics(body.h, compact)
		local end_i <const> = math_min(#skills, sc + vis)
		for i = sc + 1, end_i do
			local sk <const> = skills[i]
			if not sk then break end
			local row_bg <const> = (i % 2 == 0) and 0xff121932 or 0xff161f3d
			batch:add(quad(body.w - 14, 22, row_bg), body.x + 4, sy)
			pui.shadow_text(batch, ctx, ui_font, 11, L.skill(sk.name), body.x + 10, sy, body.w - 116, 22, sk.can_advance and pui.GOLD_HI or pui.TXT, pui.INK, ALIGN_LV)
			local lv_str <const> = L.skill_level(sk.level or 1)
			pui.shadow_text(batch, ctx, ui_font, 10, lv_str, body.x + body.w - 100, sy, 84, 22, sk.can_advance and pui.JADE or pui.SUB, pui.INK, ALIGN_RV)
			sy = sy + 23
		end

		-- 13 Voluntary Conducts strip at bottom
		local cy = body.y + body.h - cnd_block_h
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
		local rows <const> = self._vanq_rows()
		local sy = body.y + 4
		local bot <const> = body.y + body.h
		for k = sc + 1, #rows do
			local row <const> = rows[k]
			if k > sc + 1 and sy + row.h > bot then break end
			if row.kind == "total" then
				pui.shadow_text(batch, ctx, ui_font, 12, row.text, body.x + 4, sy, body.w - 8, 20, pui.GOLD_HI, pui.INK, ALIGN_LV)
			elseif row.kind == "mon" then
				batch:add(quad(body.w - 14, 21, (row.idx % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
				pui.shadow_text(batch, ctx, ui_font, 11, row.name, body.x + 10, sy, body.w - 72, 21, pui.TXT, pui.INK, ALIGN_LV)
				pui.shadow_text(batch, ctx, ui_font, 11, row.cnt, body.x + body.w - 60, sy, 44, 21, pui.GOLD_HI, pui.INK, ALIGN_RV)
			elseif row.kind == "geno_hdr" then
				pui.shadow_text(batch, ctx, ui_font, 11, row.text, body.x + 4, sy + 2, body.w - 8, 18, pui.RED, pui.INK, ALIGN_LV)
			elseif row.kind == "geno_row" then
				local gx = body.x + 4
				local pills <const> = row.pills
				for j = 1, #pills do
					local p <const> = pills[j]
					pui.badge(batch, ctx, ui_font, 10, gx, sy, p.w, 20, p.name, pui.RED_BG, pui.RED, 0xffffe6e8)
					gx = gx + p.w + 4
				end
			end
			sy = sy + row.h
		end

	elseif cur_tab == "log" then
		local rows <const> = self._log_rows()
		if #rows == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("sheet.empty_log"), body.x, body.y + 20, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
		else
			local log_fs <const> = compact and 10 or 11
			local turn_w <const> = compact and 30 or 36
			local msg_x <const> = body.x + 8 + turn_w + 4
			local msg_w <const> = math_max(60, body.w - turn_w - 28)
			local sy = body.y + 4
			local bot <const> = body.y + body.h
			for k = sc + 1, #rows do
				local row <const> = rows[k]
				local rh <const> = row.h
				if k > sc + 1 and sy + rh > bot then break end
				batch:add(quad(body.w - 14, rh, (k % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
				pui.shadow_text(batch, ctx, ui_font, compact and 9 or 10, row.tstr, body.x + 8, sy + 3, turn_w, rh - 4, pui.DIM, pui.INK, ALIGN_LT)
				pui.shadow_text(batch, ctx, ui_font, log_fs, row.msg, msg_x, sy + 3, msg_w, rh - 4, row.urgent and pui.AMBER or pui.TXT, pui.INK, ALIGN_LT)
				sy = sy + rh + 1
			end
		end

	elseif cur_tab == "disc" then
		local dlist <const> = cs and cs.discoveries or {}
		if #dlist == 0 then
			pui.shadow_text(batch, ctx, ui_font, 12, lang.t("sheet.empty_disc"), body.x, body.y + 20, body.w, 24, pui.DIM, pui.INK, ALIGN_CV)
		else
			local sy = body.y + 4
			local end_i <const> = math_min(#dlist, sc + disc_vis_rows(body.h))
			for i = sc + 1, end_i do
				local d <const> = dlist[i]
				batch:add(quad(body.w - 14, 23, (i % 2 == 0) and 0xff121932 or 0xff161f3d), body.x + 4, sy)
				icons.draw(batch, icons.oclass_key(d.oclass or 0, 0), body.x + 8, sy, 18, 23, 1)
				pui.shadow_text(batch, ctx, ui_font, 11, L.discovery(d.name or "", d.oclass or 0, d.known), body.x + 30, sy, body.w - 48, 23, d.known and pui.GOLD_HI or pui.SUB, pui.INK, ALIGN_LV)
				sy = sy + 24
			end
		end
	end

	batch:add(matclip.rect())

	if max_sc > 0 then
		pui.scrollbar(batch, body.x + body.w - 5, body.y, 5, body.h, sc, 1, max_sc + 1)
		if r.btn_up and r.btn_up.w > 0 then
			pui.icon_btn(batch, r.btn_up, "tri_up", true, pt_in(hover_x, hover_y, r.btn_up))
			pui.icon_btn(batch, r.btn_down, "tri_down", true, pt_in(hover_x, hover_y, r.btn_down))
		end
	end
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

	local can_enh <const> = S.memo(function()
		local cs <const> = session.sheet_sig()
		return tab_sig() == "skill" and cs ~= nil and (cs.can_enhance_count or 0) > 0
	end)
	self._can_enh = can_enh

	local modal_w <const> = S.memo(function()
		return math_min(layout.compact() and 376 or 580, layout.vw_sig() - (layout.compact() and 10 or 44))
	end)
	local modal_h <const> = S.memo(function()
		return math_min(layout.compact() and 460 or 440, layout.vh_sig() - (layout.compact() and 12 or 48))
	end)
	local short_sig <const> = S.memo(function() return layout.vh_sig() < 320 end)

	-- Memoized uncapped Bestiary rows (slain list + full wrapped Genocided species badges)
	local EMPTY_VANQ <const> = {}
	local vanq_rows <const> = S.memo(function()
		if not open_sig() or tab_sig() ~= "vanq" then return EMPTY_VANQ end
		local cs <const> = session.sheet_sig()
		local _ <const> = lang.current()
		local vlist <const> = cs and cs.vanquished or {}
		local geno <const> = cs and cs.genocided or {}
		local out <const> = table_create(#vlist + 4, 0)
		local n = 1
		out[1] = { kind = "total", text = lang.t("sheet.vanq_total", { n = cs and cs.total_vanquished or 0 }), h = 24 }
		for i = 1, #vlist do
			local v <const> = vlist[i]
			n = n + 1
			out[n] = {
				kind = "mon",
				idx = i,
				name = L.monster(v.name),
				cnt = "x" .. tostring(v.count or 1),
				h = 22,
			}
		end
		if #geno > 0 then
			n = n + 1
			out[n] = { kind = "geno_hdr", text = lang.t("sheet.geno_hdr", { n = #geno }), h = 22 }
			local pad_x <const> = short_sig() and 16 or 20
			local max_w <const> = math_max(80, modal_w() - pad_x - 14)
			local cur_pills = {}
			local cur_x = 0
			for i = 1, #geno do
				local nm <const> = L.monster(geno[i])
				local bw <const> = math_min(max_w, math_max(44, ctx:ui_text_width(nm, 10) + 12))
				if #cur_pills > 0 and cur_x + bw > max_w then
					n = n + 1
					out[n] = { kind = "geno_row", pills = cur_pills, h = 24 }
					cur_pills = {}
					cur_x = 0
				end
				cur_pills[#cur_pills + 1] = { name = nm, w = bw }
				cur_x = cur_x + bw + 4
			end
			if #cur_pills > 0 then
				n = n + 1
				out[n] = { kind = "geno_row", pills = cur_pills, h = 24 }
			end
		end
		return out
	end)
	self._vanq_rows = vanq_rows

	-- Memoized wrapped Chronicle rows with measured heights so 320x240 never clips long lines!
	local EMPTY_LOGS <const> = {}
	local log_rows <const> = S.memo(function()
		if not open_sig() or tab_sig() ~= "log" then return EMPTY_LOGS end
		local hist <const> = session.history_sig()
		if not hist or #hist == 0 then return EMPTY_LOGS end
		local ui_font <const> = ctx.ui_font()
		if ui_font <= 0 then return EMPTY_LOGS end
		local _ <const> = lang.current()
		local touch <const> = layout.touch_ui()
		local is_tut <const> = session:is_tutorial()
		local role_code <const> = session:role_code()
		local hero_name <const> = session:hero_display_name()
		local compact <const> = layout.compact()
		local pad_x <const> = short_sig() and 16 or 20
		local bw <const> = math_max(80, modal_w() - pad_x)
		local turn_w <const> = compact and 30 or 36
		local msg_w <const> = math_max(60, bw - turn_w - 28)
		local log_fs <const> = compact and 10 or 11
		local n <const> = #hist
		local out <const> = table_create(n, 0)
		for k = 1, n do
			local entry <const> = hist[n - k + 1]
			local msg <const> = L.message(entry.text or "", touch, is_tut, role_code, hero_name, false, entry.custom_names or "")
			local mh <const> = ctx:measure_height(ui_font, log_fs, msg, msg_w, 160)
			local eturn <const> = entry.turn
			out[k] = {
				tstr = (eturn and eturn >= 0) and string_format("T%d", eturn) or "--",
				msg = msg,
				urgent = ((entry.flags or 0) & 1) ~= 0,
				h = math_max(20, mh + 6),
			}
		end
		return out
	end)
	self._log_rows = log_rows

	local tab_row <const> = { width = "100%", height = S.memo(function() return short_sig() and 22 or 26 end), gap = 3 }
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
			padding = S.memo(function() return short_sig() and "5 8 5 8" or "8 10 8 10" end),
			gap = S.memo(function() return short_sig() and 3 or 6 end),
			Row {
				width = "100%",
				height = S.memo(function() return short_sig() and 22 or 26 end),
				gap = 6,
				alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box {
					id = "btn_enhance",
					width = 88,
					height = 22,
					display = S.memo(function() return can_enh() and "flex" or "none" end),
				},
				Box { id = "btn_close", width = 24, height = 24 },
			},
			Row(tab_row),
			Box { id = "body", width = "100%", flex = 1 },
			Row {
				width = "100%",
				height = 20,
				gap = 4,
				alignItems = "center",
				display = S.memo(function() return short_sig() and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = 20 },
				Box { id = "btn_down", width = 26, height = 20 },
			},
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
