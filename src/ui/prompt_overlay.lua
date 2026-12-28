-- PromptOverlay: unified Style C reactive Yoga overlay for all NetHack inline prompts:
--   1. Top-center `getpos` ribbon (auto-cleared below HeroCard Fatal Banner) + multi-item tile inspect
--   2. Smart `yn` item-letter bar ([pixel icon + localized item name] + [From Bag], ZERO raw [f]/[?]/[*])
--   3. High-risk `paranoid_query` crimson two-step anti-misclick confirmation card
--   4. Engraving erase/append choice & pure localized "Insert Protective Ward" (ZERO "(Elbereth)" leak)
--   5. `msgmenu` single-item card, standard `yn`/`key` bar, and `getlin` input card + floor picker.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local string_gsub <const> = string.gsub
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create
local utf8_offset <const> = utf8.offset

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
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local MAX_BTNS <const> = 8
local BTN_IDS <const> = table_create(MAX_BTNS, 0)
for i = 1, MAX_BTNS do BTN_IDS[i] = "pbtn_" .. i end

local FLOOR_PILLS <const> = { "1", "5", "10", "15", "20", "home" }

local PromptOverlay <const> = {}
PromptOverlay.__index = PromptOverlay

function PromptOverlay:is_active()
	local m <const> = self._mode()
	return m ~= nil
end

function PromptOverlay:is_over(x, y)
	local m <const> = self._mode()
	if not m then return false end
	local r <const> = self._rects
	if m == "getpos" then
		return pt_in(x, y, r.getpos_bar)
	end
	return pt_in(x, y, r.card)
end

function PromptOverlay:hit_test(x, y, prompt, session)
	local m <const> = self._mode()
	if not m then return nil end
	local r <const> = self._rects

	if m == "getpos" then
		if not pt_in(x, y, r.getpos_bar) then return nil end
		if pt_in(x, y, r.gp_ok) then
			session:send_key(46) -- '.' confirm cursor tile
			return "consume"
		end
		if pt_in(x, y, r.gp_cancel) then
			session:send_key(27)
			return "consume"
		end
		return "consume"
	end

	if not pt_in(x, y, r.card) then
		return nil
	end

	local vm <const> = self._vm()
	if m == "line" then
		if vm.line_mode == "engrave" and pt_in(x, y, r.aux_ward) then
			prompt:set_line_text("Elbereth")
			return "consume"
		end
		if vm.line_mode == "levelport" then
			for i = 1, #FLOOR_PILLS do
				local rf <const> = r["fp_" .. i]
				if pt_in(x, y, rf) then
					session:send_line(FLOOR_PILLS[i])
					return "consume"
				end
			end
		end
	end

	for i = 1, vm.btn_n do
		if pt_in(x, y, r[BTN_IDS[i]]) then
			local b <const> = vm.btns[i]
			if b.paranoid_arm then
				if self._armed() then
					self._set_armed(false)
					if b.action == "line_ok" then
						session:send_line("yes")
					else
						prompt:on_button(b.action, b.byte, session)
					end
				else
					self._set_armed(true)
				end
				return "consume"
			end
			self._set_armed(false)
			prompt:on_button(b.action, b.byte, session)
			return "consume"
		end
	end
	return "consume"
end

function PromptOverlay:draw(batch, ctx, hover_x, hover_y, ui_font, mono_font)
	local m <const> = self._mode()
	if not m then return end
	local r <const> = self._rects
	local vm <const> = self._vm()

	-- 1. Top-center getpos ribbon (auto-cleared below Fatal Banner)
	if m == "getpos" then
		local rg <const> = r.getpos_bar
		if not rg or rg.w <= 0 then return end
		pui.indigo_panel(batch, rg.x, rg.y, rg.w, rg.h, false, false)
		if r.gp_title and r.gp_title.w > 0 then
			batch:add(matclip.rect(r.gp_title.w, r.gp_title.h), r.gp_title.x, r.gp_title.y)
			pui.shadow_text(batch, ctx, ui_font, 11, vm.gp_line, r.gp_title.x + 4, r.gp_title.y, r.gp_title.w - 8, r.gp_title.h, pui.CYAN, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		end
		if r.gp_ok and r.gp_ok.w > 0 then
			pui.btn(batch, ctx, ui_font, 11, r.gp_ok, vm.gp_ok_lbl, true, pt_in(hover_x, hover_y, r.gp_ok))
		end
		if r.gp_cancel and r.gp_cancel.w > 0 then
			pui.icon_close(batch, r.gp_cancel, pt_in(hover_x, hover_y, r.gp_cancel), false)
		end
		return
	end

	-- 2. Bottom inline prompt card (above ActionDock)
	local rc <const> = r.card
	if not rc or rc.w <= 0 then return end
	if vm.paranoid then
		-- High-risk crimson-gold warning frame
		batch:add(quad(rc.w + 2, rc.h + 2, pui.INK), rc.x - 1, rc.y - 1)
		batch:add(quad(rc.w, rc.h, 0xf238121c), rc.x, rc.y)
		draw_mod.border(batch, rc.x, rc.y, rc.w, rc.h, pui.RED)
		draw_mod.border(batch, rc.x + 1, rc.y + 1, rc.w - 2, rc.h - 2, pui.GOLD)
	else
		pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, true, false)
	end

	-- Query text
	if r.query and r.query.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, 12, vm.query_text, r.query.x + 2, r.query.y, r.query.w - 4, r.query.h,
			vm.paranoid and 0xfffff0d8 or pui.GOLD_HI, pui.INK, ALIGN_LV)
	end

	-- Input box for getlin
	if m == "line" and r.input_box and r.input_box.w > 0 then
		local ri <const> = r.input_box
		pui.trough(batch, ri.x, ri.y, ri.w, ri.h, true, false)
		local txt <const> = self._prompt.line_buf_sig() .. (self._blink() and "_" or "")
		batch:add(matclip.rect(ri.w - 10, ri.h), ri.x + 5, ri.y)
		pui.shadow_text(batch, ctx, mono_font, 13, txt, ri.x + 6, ri.y, ri.w - 12, ri.h, pui.TXT, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end

	-- Engraving helper button ("填入守护真言" — ZERO "(Elbereth)" text!)
	if m == "line" and vm.line_mode == "engrave" and r.aux_ward and r.aux_ward.w > 0 then
		pui.btn(batch, ctx, ui_font, 11, r.aux_ward, vm.ward_lbl, false, pt_in(hover_x, hover_y, r.aux_ward), false, false, "scroll")
	end

	-- Cross-level floor picker pills for levelport
	if m == "line" and vm.line_mode == "levelport" then
		for i = 1, #FLOOR_PILLS do
			local rf <const> = r["fp_" .. i]
			if rf and rf.w > 0 then
				pui.btn(batch, ctx, ui_font, 11, rf, FLOOR_PILLS[i], false, pt_in(hover_x, hover_y, rf))
			end
		end
	end

	-- Resolved smart action buttons
	local armed <const> = self._armed()
	for i = 1, vm.btn_n do
		local b <const> = vm.btns[i]
		local rb <const> = r[BTN_IDS[i]]
		if rb and rb.w > 0 then
			local lbl = b.label
			local prim = b.primary
			if b.paranoid_arm and armed then
				lbl = vm.confirm_risk_lbl
				prim = true
			end
			pui.btn(batch, ctx, ui_font, 11, rb, lbl, prim, pt_in(hover_x, hover_y, rb), b.paranoid_arm and armed, false, b.icon)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, blink_sig, fatal_h_sig, dock_h_fn)
	local self <const> = setmetatable(table_create(0, 10), PromptOverlay)
	self._prompt = prompt
	self._blink = blink_sig
	local armed <const>, set_armed <const> = S.signal(false)
	self._armed = armed
	self._set_armed = set_armed

	S.effect(function()
		local _ <const> = prompt.state_sig()
		set_armed(false)
	end)

	local mode <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if not ps then return nil end
		if ps.targeting then return "getpos" end
		if ps.kind == "yn" and ps.is_dir then return nil end -- handled by WorldInteract 8-dir compass!
		if ps.kind == "line" then return "line" end
		if ps.kind == "yn" or ps.kind == "msgmenu" or ps.kind == "key" then return ps.kind end
		return nil
	end)
	self._mode = mode

	local vm <const> = S.memo(function()
		local m <const> = mode()
		local _ <const> = lang.current()
		local touch <const> = layout.touch_ui()
		if not m then
			return { btn_n = 0, btns = {} }
		end
		local ps <const> = prompt.state_sig()
		local inv <const> = session.inv_sig()

		if m == "getpos" then
			local snap <const> = session.snap_sig()
			local cx <const>, cy <const> = snap and snap.curs_x, snap and snap.curs_y
			local desc = lang.t("hud.getpos_title")
			if cx and cy and cx > 0 then
				local ti <const> = session:inspect_tile(cx, cy)
				if ti then
					if ti.has_mon then
						desc = L.monster(ti.mon_name)
					elseif ti.obj_total and ti.obj_total > 0 and ti.objs and ti.objs[1] then
						desc = L.item(ti.objs[1].name) .. (ti.obj_total > 1 and (" (+" .. (ti.obj_total - 1) .. ")") or "")
					elseif ti.trap_known then
						desc = L.message(ti.trap_name, touch)
					end
				end
			end
			return {
				gp_line = desc,
				gp_ok_lbl = lang.t("hud.getpos_confirm"),
				btn_n = 0,
				btns = {},
			}
		end

		local btns <const> = table_create(MAX_BTNS, 0)
		local bn = 0
		local function add_btn(label, action, byte_val, primary, icon, paranoid_arm)
			if bn >= MAX_BTNS then return end
			bn = bn + 1
			local tw <const> = ctx:ui_text_width(label, 11)
			local w <const> = math_max(54, tw + (icon and 32 or 18))
			btns[bn] = {
				label = label, action = action, byte = byte_val,
				primary = primary, icon = icon, paranoid_arm = paranoid_arm, w = w,
			}
		end

		local q_tr <const> = L.prompt(ps.query, touch)

		if m == "line" then
			if ps.paranoid then
				add_btn(lang.t("prompt.ok"), "line_ok", nil, true, nil, true)
			else
				add_btn(lang.t("prompt.ok"), "line_ok", nil, true)
			end
			add_btn(lang.t("prompt.cancel"), "line_cancel", nil, false)
		elseif m == "msgmenu" then
			-- Single candidate item prompt
			local def <const> = ps.def or ""
			local ico = "bag"
			local item_lbl = q_tr
			if inv and #def == 1 then
				for i = 1, #inv do
					if inv[i].letter == def then
						local c_flg <const> = (inv[i].flags and (inv[i].flags & 16) ~= 0) and 4 or 0
						ico = icons.oclass_key(inv[i].oclass, c_flg)
						item_lbl = L.item(inv[i].name)
						break
					end
				end
			end
			add_btn(item_lbl, "key", string_byte(def, 1) or 13, true, ico)
			add_btn(lang.t("prompt.cancel"), "key", 27, false)
		elseif m == "key" then
			add_btn(lang.t("prompt.continue"), "key", 32, true)
			add_btn(lang.t("prompt.cancel"), "key", 27, false)
		elseif m == "yn" then
			if ps.engrave_add then
				add_btn(lang.t("prompt.engrave_append"), "key", string_byte("y"), true)
				add_btn(lang.t("prompt.engrave_erase"), "key", string_byte("n"), false)
				add_btn(lang.t("prompt.cancel"), "key", 27, false)
			elseif ps.item_yn then
				-- Smart item-letter resolution: expand `a-f` ranges cleanly and only treat standalone `-` as Hands/Fingers!
				local raw_resp = ps.resp or ""
				if raw_resp == "" and ps.query then
					local bracket <const> = string_match(ps.query, "%[([^%]]+)%]")
					if bracket then
						raw_resp = string_gsub(bracket, "%s+or%s+", " ")
					end
				end
				-- Expand character ranges like "a-f" / "A-D" into explicit letters without consuming standalone '-'
				local expanded <const> = {}
				local en = 0
				local idx_i = 1
				local rlen <const> = #raw_resp
				while idx_i <= rlen do
					local c1 <const> = string_sub(raw_resp, idx_i, idx_i)
					if c1 == " " or c1 == "," then
						idx_i = idx_i + 1
					elseif idx_i + 2 <= rlen and string_sub(raw_resp, idx_i + 1, idx_i + 1) == "-" then
						local b1 <const> = string_byte(c1, 1)
						local b2 <const> = string_byte(raw_resp, idx_i + 2)
						local is_lo <const> = b1 >= 97 and b1 <= 122 and b2 >= b1 and b2 <= 122
						local is_hi <const> = b1 >= 65 and b1 <= 90 and b2 >= b1 and b2 <= 90
						if is_lo or is_hi then
							for b = b1, b2 do
								en = en + 1
								expanded[en] = string_char(b)
							end
							idx_i = idx_i + 3
						else
							en = en + 1
							expanded[en] = c1
							idx_i = idx_i + 1
						end
					else
						en = en + 1
						expanded[en] = c1
						idx_i = idx_i + 1
					end
				end
				local inv_by_let <const> = {}
				if inv then
					for i = 1, #inv do
						if inv[i].letter and inv[i].letter ~= "" then
							inv_by_let[inv[i].letter] = inv[i]
						end
					end
				end
				local added_bag = false
				local seen_ch <const> = {}
				for i = 1, en do
					local ch <const> = expanded[i]
					if not seen_ch[ch] then
						seen_ch[ch] = true
						if ch == "-" then
							add_btn(lang.t("prompt.fingers"), "key", string_byte("-"), bn == 0, "action")
						elseif ch == "?" or ch == "*" then
							if not added_bag then
								added_bag = true
								add_btn(lang.t("prompt.pick_bag"), "key", string_byte("?"), bn == 0, "bag")
							end
						elseif inv_by_let[ch] then
							local it <const> = inv_by_let[ch]
							local nm = L.item(it.name)
							local cut <const> = utf8_offset(nm, 11)
							if cut then nm = string_sub(nm, 1, cut - 1) .. "..." end
							local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
							add_btn(nm, "key", string_byte(ch, 1), bn == 0, icons.oclass_key(it.oclass, c_flg))
						end
					end
				end
				if not added_bag then
					add_btn(lang.t("prompt.pick_bag"), "key", string_byte("?"), bn == 0, "bag")
				end
				add_btn(lang.t("prompt.cancel"), "key", 27, false)
			else
				-- Standard yn_function choices: cover y/n/a/q plus l/r/i/o/c and any extra valid resp chars!
				local snap <const> = session.snap_sig()
				local in_endgame <const> = snap and snap.in_endgame == true
				local resp <const> = ps.resp or ""
				local seen_q = false
				local seen_resp <const> = {}
				for i = 1, #resp do
					local ch <const> = string_sub(resp, i, i)
					if ch ~= " " and not seen_resp[ch] then
						seen_resp[ch] = true
						if ch == "y" then
							add_btn(lang.t("prompt.yes"), "key", string_byte("y"), true, nil, ps.paranoid)
						elseif ch == "n" then
							add_btn(lang.t("prompt.no"), "key", string_byte("n"), false)
						elseif ch == "a" then
							add_btn(lang.t("prompt.all"), "key", string_byte("a"), false)
						elseif ch == "q" then
							seen_q = true
							add_btn(lang.t(in_endgame and "end.skip_tomb" or "prompt.cancel"), "key", string_byte("q"), false)
						elseif ch == "l" then
							add_btn(lang.t("prompt.left_hand"), "key", string_byte("l"), bn == 0)
						elseif ch == "r" then
							add_btn(lang.t("prompt.right_hand"), "key", string_byte("r"), false)
						elseif ch == "c" then
							seen_q = true
							add_btn(lang.t("prompt.cancel"), "key", string_byte("c"), false)
						else
							local b <const> = string_byte(ch, 1)
							if b and b >= 33 and b <= 126 then
								add_btn(ch, "key", b, bn == 0)
							end
						end
					end
				end
				if bn == 0 then
					add_btn(lang.t("prompt.ok"), "key", 13, true)
				end
				if not seen_q then
					add_btn(lang.t("prompt.cancel"), "key", 27, false)
				end
			end
		end

		return {
			query_text = q_tr,
			paranoid = ps.paranoid == true,
			line_mode = ps.line_mode,
			ward_lbl = lang.t("prompt.engrave_ward"),
			confirm_risk_lbl = lang.t("prompt.confirm_risk"),
			btns = btns,
			btn_n = bn,
		}
	end)
	self._vm = vm

	local btn_nodes <const> = table_create(MAX_BTNS, 0)
	for i = 1, MAX_BTNS do
		local idx <const> = i
		btn_nodes[i] = Box {
			id = BTN_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return (idx <= v.btn_n and math_min(170, v.btns[idx].w)) or 0
			end),
			height = 28,
			display = S.memo(function() return idx <= vm().btn_n and "flex" or "none" end),
		}
	end
	local btn_row_props <const> = {
		width = "100%",
		wrap = "wrap",
		gap = 6,
		justify = "flex-end",
	}
	for i = 1, MAX_BTNS do btn_row_props[i] = btn_nodes[i] end

	local fp_nodes <const> = table_create(#FLOOR_PILLS, 0)
	for i = 1, #FLOOR_PILLS do
		fp_nodes[i] = Box { id = "fp_" .. i, width = 44, height = 24 }
	end
	local fp_row_props <const> = {
		width = "100%",
		gap = 4,
		wrap = "wrap",
		display = S.memo(function() return mode() == "line" and vm().line_mode == "levelport" and "flex" or "none" end),
	}
	for i = 1, #FLOOR_PILLS do fp_row_props[i] = fp_nodes[i] end

	local view <const> = Box {
		width = layout.vw_sig,
		height = layout.vh_sig,
		-- Top-center getpos ribbon (auto-cleared below HeroCard Fatal Banner!)
		Row {
			position = "absolute",
			left = 0,
			top = S.memo(function()
				local base <const> = layout.compact() and 68 or 12
				return base + fatal_h_sig()
			end),
			width = layout.vw_sig,
			justify = "center",
			display = S.memo(function() return mode() == "getpos" and "flex" or "none" end),
			Row {
				id = "getpos_bar",
				width = S.memo(function() return math_min(440, layout.vw_sig() - 20) end),
				height = 34,
				padding = "4 8 4 8",
				gap = 6,
				alignItems = "center",
				Box { id = "gp_title", flex = 1, height = "100%" },
				Box { id = "gp_ok", width = 76, height = 24 },
				Box { id = "gp_cancel", width = 24, height = 24 },
			},
		},
		-- Bottom-center inline prompt card (above ActionDock)
		Row {
			position = "absolute",
			left = 0,
			bottom = S.memo(function() return (dock_h_fn and dock_h_fn() or 64) + 10 end),
			width = layout.vw_sig,
			justify = "center",
			display = S.memo(function()
				local m <const> = mode()
				return (m ~= nil and m ~= "getpos") and "flex" or "none"
			end),
			Column {
				id = "card",
				width = S.memo(function() return math_min(520, layout.vw_sig() - 20) end),
				padding = "10 12 10 12",
				gap = 8,
				Box { id = "query", width = "100%", height = 22 },
				Box {
					id = "input_box",
					width = "100%",
					height = 28,
					display = S.memo(function() return mode() == "line" and "flex" or "none" end),
				},
				Box {
					id = "aux_ward",
					width = 148,
					height = 26,
					display = S.memo(function() return mode() == "line" and vm().line_mode == "engrave" and "flex" or "none" end),
				},
				Row(fp_row_props),
				Row(btn_row_props),
			},
		},
	}

	local ready <const> = S.memo(function()
		return mode() ~= nil and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
