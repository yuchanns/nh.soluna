-- PromptOverlay: unified Style C reactive Yoga overlay for all NetHack inline prompts:
--   1. Top-center `getpos` ribbon (auto-cleared below HeroCard Fatal Banner) + multi-item tile inspect
--   2. Smart `yn` item-letter bar with paginated candidates (handles 14..52 items cleanly!) AND
--      an ALWAYS-VISIBLE fixed footer row holding [From Bag] & [Cancel] so they are NEVER dropped!
--   3. Touch-friendly `Split N to what [k-zA-Z]` destination slot picker + `Split off how many?` / `Count: N`
--   4. High-risk `paranoid_query` crimson two-step anti-misclick confirmation card
--   5. Engraving erase/append choice & pure localized "Insert Protective Ward" (ZERO "(Elbereth)" leak)
--   6. `msgmenu` single-item card, standard `yn`/`key` bar, and `getlin` input card + floor picker.
local math_ceil <const> = math.ceil
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local string_find <const> = string.find
local string_format <const> = string.format
local string_gsub <const> = string.gsub
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create
local utf8_offset <const> = utf8.offset

local soluna_app <const> = require "soluna.app"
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
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local MAX_CAND_BTNS <const> = 10
local MAX_FIXED_BTNS <const> = 4
local BTN_IDS <const> = table_create(MAX_CAND_BTNS, 0)
for i = 1, MAX_CAND_BTNS do BTN_IDS[i] = "pbtn_" .. i end
local FIX_IDS <const> = table_create(MAX_FIXED_BTNS, 0)
for i = 1, MAX_FIXED_BTNS do FIX_IDS[i] = "pfix_" .. i end

local FLOOR_PILLS <const> = { "1", "5", "10", "15", "20", "home" }

local function apply_ime_rect(rect)
	if not soluna_app.set_ime_rect then
		return
	end
	if not rect then
		pcall(soluna_app.set_ime_rect, nil)
		return
	end
	pcall(soluna_app.set_ime_rect, {
		x = rect.x,
		y = rect.y,
		width = rect.w,
		height = rect.h,
		text_color = 0xfff8faff,
	})
end

-- Expand NetHack bracket letter ranges like "a-n", "k-zA-Z" into an array of single chars
-- without misinterpreting standalone '-' (Hands/Fingers).
local function expand_nh_chars(raw)
	local out <const> = {}
	local n = 0
	local i = 1
	local len <const> = #raw
	while i <= len do
		local c1 <const> = string_sub(raw, i, i)
		if c1 == " " or c1 == "," then
			i = i + 1
		elseif i + 2 <= len and string_sub(raw, i + 1, i + 1) == "-" then
			local b1 <const> = string_byte(c1, 1)
			local b2 <const> = string_byte(raw, i + 2)
			local is_lo <const> = b1 >= 97 and b1 <= 122 and b2 >= b1 and b2 <= 122
			local is_hi <const> = b1 >= 65 and b1 <= 90 and b2 >= b1 and b2 <= 90
			if is_lo or is_hi then
				for b = b1, b2 do
					n = n + 1
					out[n] = string_char(b)
				end
				i = i + 3
			else
				n = n + 1
				out[n] = c1
				i = i + 1
			end
		else
			n = n + 1
			out[n] = c1
			i = i + 1
		end
	end
	return out, n
end

local TERR_FEATURE_KEY <const> = {
	[9]  = "nh.terr.stairs_up",
	[10] = "nh.terr.stairs_down",
	[11] = "nh.terr.fountain",
	[12] = "nh.terr.altar",
	[13] = "nh.terr.sink",
	[14] = "nh.terr.throne",
	[18] = "nh.terr.grave",
}

local PromptOverlay <const> = {}
PromptOverlay.__index = PromptOverlay

function PromptOverlay:is_active()
	return self._mode() ~= nil
end

function PromptOverlay:has_bottom_card()
	local m <const> = self._mode()
	return m ~= nil and m ~= "getpos"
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

function PromptOverlay:on_scroll(delta)
	local vm <const> = self._vm()
	if not vm or (vm.total_pages or 1) <= 1 then return false end
	local np <const> = math_max(1, math_min(vm.total_pages, self._page_idx() + (delta > 0 and 1 or -1)))
	self._set_page_idx(np)
	return true
end

function PromptOverlay:on_touch_drag(dy)
	local vm <const> = self._vm()
	if not vm or (vm.total_pages or 1) <= 1 then return false end
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 28)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
	return true
end

function PromptOverlay:reset_drag()
	self._drag_acc = 0
end

function PromptOverlay:_trigger_btn(b, prompt, session)
	if b.paranoid_arm then
		if self._armed() then
			self._set_armed(false)
			if b.action == "line_ok" and self._vm().paranoid then
				session:send_line("yes")
			else
				prompt:on_button(b.action, b.byte, session)
			end
		else
			self._set_armed(true)
		end
		return
	end
	self._set_armed(false)
	prompt:on_button(b.action, b.byte, session)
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
		if r.input_box and r.input_box.w > 0 and pt_in(x, y, r.input_box) then
			self:_sync_ime(r.input_box, true)
			return "consume"
		end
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

	-- Pager controls for multi-page candidate prompts
	if vm.total_pages and vm.total_pages > 1 then
		if r.p_prev and pt_in(x, y, r.p_prev) then
			self:on_scroll(-1)
			return "consume"
		end
		if r.p_next and pt_in(x, y, r.p_next) then
			self:on_scroll(1)
			return "consume"
		end
	end

	-- Candidate buttons
	for i = 1, vm.btn_n do
		if pt_in(x, y, r[BTN_IDS[i]]) then
			self:_trigger_btn(vm.btns[i], prompt, session)
			return "consume"
		end
	end

	-- Fixed footer buttons ([From Bag], [Cancel], [OK], etc.) — NEVER displaced!
	for i = 1, vm.fix_n do
		if pt_in(x, y, r[FIX_IDS[i]]) then
			self:_trigger_btn(vm.fixed[i], prompt, session)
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
		batch:add(quad(rc.w + 2, rc.h + 2, pui.INK), rc.x - 1, rc.y - 1)
		batch:add(quad(rc.w, rc.h, 0xf238121c), rc.x, rc.y)
		draw_mod.border(batch, rc.x, rc.y, rc.w, rc.h, pui.RED)
		draw_mod.border(batch, rc.x + 1, rc.y + 1, rc.w - 2, rc.h - 2, pui.GOLD)
	else
		pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, self._layout.vh_sig() >= 300, false)
	end

	if r.query and r.query.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, vm.query_fs or 12, vm.query_text, r.query.x + 2, r.query.y, r.query.w - 4, r.query.h,
			vm.paranoid and 0xfffff0d8 or pui.GOLD_HI, pui.INK, ALIGN_LT)
	end

	if m == "line" and r.input_box and r.input_box.w > 0 then
		local ri <const> = r.input_box
		pui.trough(batch, ri.x, ri.y, ri.w, ri.h, true, false)
		local txt <const> = self._prompt.line_buf_sig() .. (self._blink() and "_" or "")
		batch:add(matclip.rect(ri.w - 10, ri.h), ri.x + 5, ri.y)
		pui.shadow_text(batch, ctx, mono_font, 13, txt, ri.x + 6, ri.y, ri.w - 12, ri.h, pui.TXT, pui.INK, ALIGN_LV)
		batch:add(matclip.rect())
	end

	if m == "line" and vm.line_mode == "engrave" and r.aux_ward and r.aux_ward.w > 0 then
		pui.btn(batch, ctx, ui_font, 11, r.aux_ward, vm.ward_lbl, false, pt_in(hover_x, hover_y, r.aux_ward), false, false, "scroll")
	end

	if m == "line" and vm.line_mode == "levelport" then
		for i = 1, #FLOOR_PILLS do
			local rf <const> = r["fp_" .. i]
			if rf and rf.w > 0 then
				pui.btn(batch, ctx, ui_font, 10, rf, FLOOR_PILLS[i], false, pt_in(hover_x, hover_y, rf))
			end
		end
	end

	local armed <const> = self._armed()
	local bfs <const> = vm.btn_fs or 11
	for i = 1, vm.btn_n do
		local b <const> = vm.btns[i]
		local rb <const> = r[BTN_IDS[i]]
		if rb and rb.w > 0 then
			local lbl <const> = (b.paranoid_arm and armed) and vm.confirm_risk_lbl or b.label
			local pri <const> = b.primary or (b.paranoid_arm and armed)
			pui.btn(batch, ctx, ui_font, bfs, rb, lbl, pri, pt_in(hover_x, hover_y, rb), false, false, b.icon)
		end
	end

	-- Fixed footer row: optional candidate pager (◀ 1/2 ▶) on left + guaranteed [From Bag] & [Cancel] on right!
	if vm.total_pages and vm.total_pages > 1 then
		if r.p_prev and r.p_prev.w > 0 then
			pui.icon_btn(batch, r.p_prev, "arrow_left", true, pt_in(hover_x, hover_y, r.p_prev), false, vm.page <= 1)
		end
		if r.p_info and r.p_info.w > 0 then
			local ptxt <const> = string_format("%d/%d", vm.page, vm.total_pages)
			pui.shadow_text(batch, ctx, ui_font, 10, ptxt, r.p_info.x, r.p_info.y, r.p_info.w, r.p_info.h, pui.SUB, pui.INK, ALIGN_CV)
		end
		if r.p_next and r.p_next.w > 0 then
			pui.icon_btn(batch, r.p_next, "arrow_right", true, pt_in(hover_x, hover_y, r.p_next), false, vm.page >= vm.total_pages)
		end
	end
	for i = 1, vm.fix_n do
		local b <const> = vm.fixed[i]
		local rb <const> = r[FIX_IDS[i]]
		if rb and rb.w > 0 then
			local lbl <const> = (b.paranoid_arm and armed) and vm.confirm_risk_lbl or b.label
			local pri <const> = b.primary or (b.paranoid_arm and armed)
			pui.btn(batch, ctx, ui_font, bfs, rb, lbl, pri, pt_in(hover_x, hover_y, rb), false, false, b.icon)
		end
	end
end

function PromptOverlay:_sync_ime(rect, force)
	if not rect or rect.w <= 0 or rect.h <= 0 then
		if self._ime_on then
			self._ime_on = false
			self._ime_x = nil
			apply_ime_rect(nil)
		end
		return
	end
	if force or not self._ime_on or self._ime_x ~= rect.x or self._ime_y ~= rect.y or self._ime_w ~= rect.w or self._ime_h ~= rect.h then
		self._ime_on = true
		self._ime_x, self._ime_y, self._ime_w, self._ime_h = rect.x, rect.y, rect.w, rect.h
		apply_ime_rect(rect)
	end
end

function PromptOverlay:clear_ime()
	self:_sync_ime(nil)
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, blink_sig, fatal_h_sig, dock_h_fn, top_safe_fn)
	local self <const> = setmetatable(table_create(0, 10), PromptOverlay)
	self._layout = layout
	self._prompt = prompt
	self._blink = blink_sig
	self._drag_acc = 0

	local armed_sig <const>, set_armed <const> = S.signal(false)
	local page_sig <const>, set_page <const> = S.signal(1)
	self._armed = armed_sig
	self._set_armed = set_armed
	self._page_idx = page_sig
	self._set_page_idx = set_page

	local mode <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if not ps then return nil end
		local k <const> = ps.kind
		if k == "getpos" or (k == "poskey" and ps.targeting) then return "getpos" end
		if k == "line" then return "line" end
		if k == "yn" and not ps.is_dir then return "yn" end
		if k == "msgmenu" then return "msgmenu" end
		if k == "key" then return "key" end
		return nil
	end)
	self._mode = mode

	S.effect(function()
		local _ <const> = prompt.state_sig()
		set_armed(false)
		set_page(1)
	end)

	local vm <const> = S.memo(function()
		local m <const> = mode()
		local ps <const> = prompt.state_sig()
		local _ <const> = lang.current()
		local touch <const> = layout.touch_ui()
		local vw <const> = layout.vw_sig()
		local vh <const> = layout.vh_sig()
		local short <const> = vh < 300
		local ui_font <const> = ctx.ui_font()
		local inv <const> = session.inv_sig()
		local cur_page <const> = page_sig()

		if not m or not ps then
			return { btn_n = 0, btns = {}, fix_n = 0, fixed = {}, page = 1, total_pages = 1, query_h = 20, query_fs = 12, btn_fs = 11 }
		end

		if m == "getpos" then
			local snap <const> = session.snap_sig()
			local cx <const> = snap and snap.curs_x
			local cy <const> = snap and snap.curs_y
			local desc = lang.t("hud.getpos_hint")
			if cx and cy and cx > 0 and cy >= 0 then
				local ti <const> = session:inspect_tile(cx, cy)
				if ti then
					local obj_total <const> = ti.obj_total or 0
					local top_item <const> = (ti.objs and ti.objs[1] and ti.objs[1].name) or ""
					if ti.has_mon and ti.mon_name and ti.mon_name ~= "" then
						desc = L.monster(ti.mon_name)
					elseif obj_total > 1 and top_item ~= "" then
						desc = L.item(top_item) .. " (+" .. (obj_total - 1) .. ")"
					elseif top_item ~= "" then
						desc = L.item(top_item)
					elseif ti.trap_known and ti.trap_name and ti.trap_name ~= "" then
						desc = L.message(ti.trap_name, touch)
					elseif ti.door_state and ti.door_state > 0 then
						local ds <const> = ti.door_state
						desc = lang.t(ds == 1 and "tile.door_open" or (ds == 2 and "tile.door_closed" or (ds == 3 and "tile.door_locked" or "tile.door_broken")))
					elseif ti.terrain and TERR_FEATURE_KEY[ti.terrain] then
						desc = lang.t(TERR_FEATURE_KEY[ti.terrain])
					end
				end
			end
			local ok_lbl <const> = lang.t("hud.getpos_confirm")
			local ok_w <const> = math_max(68, ctx:ui_text_width(ok_lbl, 11) + 18)
			return {
				gp_line = desc,
				gp_ok_lbl = ok_lbl,
				gp_ok_w = ok_w,
				btn_n = 0, btns = {}, fix_n = 0, fixed = {}, page = 1, total_pages = 1, query_h = 20, query_fs = 12, btn_fs = 11,
			}
		end

		local card_w <const> = math_min(520, vw - 14)
		local pad_h <const> = short and 16 or 24
		local pad_v <const> = short and 10 or 16
		local col_gap <const> = short and 4 or 7
		local cand_gap <const> = short and 4 or 5
		local btn_h <const> = short and 22 or 26
		local btn_fs <const> = short and 10 or 11
		local query_fs <const> = short and 11 or 12
		local inner_w <const> = math_max(120, card_w - pad_h)

		local all_cands <const> = {}
		local all_n = 0
		local fixed <const> = table_create(MAX_FIXED_BTNS, 0)
		local fix_n = 0

		local function make_btn(label, action, byte_val, primary, icon, paranoid_arm, force_w)
			local tw <const> = ctx:ui_text_width(label, btn_fs)
			local max_bw <const> = math_min(short and 140 or 170, inner_w)
			local min_bw <const> = short and 42 or 48
			local w <const> = force_w or math_max(min_bw, math_min(max_bw, tw + (icon and 30 or 16)))
			return {
				label = label, action = action, byte = byte_val,
				primary = primary, icon = icon, paranoid_arm = paranoid_arm, w = math_min(inner_w, w),
			}
		end
		local function add_cand(label, action, byte_val, primary, icon, paranoid_arm, force_w)
			all_n = all_n + 1
			all_cands[all_n] = make_btn(label, action, byte_val, primary, icon, paranoid_arm, force_w)
		end
		local function add_fixed(label, action, byte_val, primary, icon, paranoid_arm, force_w)
			if fix_n >= MAX_FIXED_BTNS then return end
			fix_n = fix_n + 1
			fixed[fix_n] = make_btn(label, action, byte_val, primary, icon, paranoid_arm, force_w)
		end

		local raw_q <const> = ps.query or ""
		local q_tr = L.prompt(raw_q, touch)

		if m == "line" then
			add_fixed(lang.t("prompt.ok"), "line_ok", nil, true, nil, ps.paranoid)
			add_fixed(lang.t("prompt.cancel"), "line_cancel", nil, false)
		elseif m == "msgmenu" then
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
			add_cand(item_lbl, "key", string_byte(def, 1) or 13, true, ico)
			add_fixed(lang.t("prompt.cancel"), "key", 27, false)
		elseif m == "key" then
			if string_find(raw_q, "^Count:") then
				-- NetHack get_count() loop (e.g. adjust_split): full touch digits + confirm (Space), backspace, cancel (ESC)
				local cdigits <const> = string_match(raw_q, "^Count:%s*(%d+)")
				local dw <const> = short and 24 or 30
				for d = 1, 9 do
					local ds <const> = string_char(48 + d)
					add_cand(ds, "key", 48 + d, false, nil, nil, dw)
				end
				add_cand("0", "key", 48, false, nil, nil, dw)
				if cdigits and cdigits ~= "" and cdigits ~= "0" then
					add_fixed(lang.t("prompt.ok"), "key", 32, true)
				end
				add_fixed(lang.t("prompt.backspace"), "key", 8, false)
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			else
				add_fixed(lang.t("prompt.continue"), "key", 32, true)
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			end
		elseif m == "yn" then
			-- 1. Touch-friendly destination slot picker for `Split N to what [k-zA-Z] (? see used letters)?` / `Adjust letter to what [...]?`
			local split_bracket <const> = string_match(raw_q, "^Split %d+ to what %[([^%]]+)%]")
				or string_match(raw_q, "^Adjust letter to what %[([^%]]+)%]")
			if split_bracket then
				local free_chars <const>, fn <const> = expand_nh_chars(split_bracket)
				local used_let <const> = {}
				if inv then
					for i = 1, #inv do
						if inv[i].letter and inv[i].letter ~= "" then
							used_let[inv[i].letter] = true
						end
					end
				end
				local first_free = nil
				for i = 1, fn do
					local c <const> = free_chars[i]
					local b <const> = string_byte(c, 1)
					if ((b >= 97 and b <= 122) or (b >= 65 and b <= 90)) and not used_let[c] then
						if not first_free then first_free = c end
						if not touch and all_n < 6 then
							add_cand(c, "key", b, false)
						end
					end
				end
				if first_free then
					local slot_lbl <const> = touch
						and lang.t("prompt.free_slot_touch")
						or lang.t("prompt.free_slot", { ch = first_free })
					add_fixed(slot_lbl, "key", string_byte(first_free, 1), true, "bag")
				end
				add_fixed(lang.t("prompt.choose_slot"), "key", string_byte("?"), not first_free, "bag")
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			elseif string_find(raw_q, "Split off how many", 1, true) then
				-- Full 1..9 touch digit keypad for adjust_split's initial digit prompt
				local dw <const> = short and 24 or 30
				for d = 1, 9 do
					local ds <const> = string_char(48 + d)
					add_cand(ds, "key", 48 + d, d == 1, nil, nil, dw)
				end
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			elseif ps.engrave_add then
				add_fixed(lang.t("prompt.engrave_append"), "key", string_byte("y"), true)
				add_fixed(lang.t("prompt.engrave_erase"), "key", string_byte("n"), false)
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			elseif ps.item_yn then
				-- Smart item-letter resolution with pagination + GUARANTEED [From Bag] & [Cancel] in fixed footer!
				local raw_resp = ps.resp or ""
				if raw_resp == "" and raw_q ~= "" then
					local bracket <const> = string_match(raw_q, "%[([^%]]+)%]")
					if bracket then
						raw_resp = string_gsub(bracket, "%s+or%s+", " ")
					end
				end
				local expanded <const>, en <const> = expand_nh_chars(raw_resp)
				local inv_by_let <const> = {}
				if inv then
					for i = 1, #inv do
						if inv[i].letter and inv[i].letter ~= "" then
							inv_by_let[inv[i].letter] = inv[i]
						end
					end
				end
				local seen_ch <const> = {}
				for i = 1, en do
					local ch <const> = expanded[i]
					if not seen_ch[ch] then
						seen_ch[ch] = true
						if ch == "-" then
							add_cand(lang.t("prompt.fingers"), "key", string_byte("-"), all_n == 0, "action")
						elseif ch == "?" or ch == "*" then
							-- Handled unconditionally in fixed footer below so it can NEVER be crowded out!
						elseif inv_by_let[ch] then
							local it <const> = inv_by_let[ch]
							local nm = L.item(it.name)
							local cut <const> = utf8_offset(nm, 11)
							if cut then nm = string_sub(nm, 1, cut - 1) .. "..." end
							local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
							add_cand(nm, "key", string_byte(ch, 1), all_n == 0, icons.oclass_key(it.oclass, c_flg))
						end
					end
				end
				add_fixed(lang.t("prompt.pick_bag"), "key", string_byte("?"), all_n == 0, "bag")
				add_fixed(lang.t("prompt.cancel"), "key", 27, false)
			else
				-- Standard yn_function choices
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
							add_cand(lang.t("prompt.yes"), "key", string_byte("y"), true, nil, ps.paranoid)
						elseif ch == "n" then
							add_cand(lang.t("prompt.no"), "key", string_byte("n"), false)
						elseif ch == "a" then
							add_cand(lang.t("prompt.all"), "key", string_byte("a"), false)
						elseif ch == "q" then
							seen_q = true
							add_fixed(lang.t(in_endgame and "end.skip_tomb" or "prompt.cancel"), "key", string_byte("q"), false)
						elseif ch == "l" then
							add_cand(lang.t("prompt.left_hand"), "key", string_byte("l"), all_n == 0)
						elseif ch == "r" then
							add_cand(lang.t("prompt.right_hand"), "key", string_byte("r"), false)
						elseif ch == "c" then
							seen_q = true
							add_fixed(lang.t("prompt.cancel"), "key", string_byte("c"), false)
						else
							local b <const> = string_byte(ch, 1)
							if b and b >= 33 and b <= 126 then
								add_cand(ch, "key", b, all_n == 0)
							end
						end
					end
				end
				if all_n == 0 and fix_n == 0 then
					add_fixed(lang.t("prompt.ok"), "key", 13, true)
				end
				if not seen_q then
					add_fixed(lang.t("prompt.cancel"), "key", 27, false)
				end
			end
		end

		-- Compute exact safe vertical budget strictly between HeroCard/TopRightHud and ActionDock
		local measured_qh = short and 16 or 20
		if ui_font > 0 and q_tr ~= "" then
			measured_qh = math_max(measured_qh, math_min(short and 28 or 44, ctx:measure_height(ui_font, query_fs, q_tr, inner_w - 4, 48) + 2))
		end
		local top_safe <const> = top_safe_fn and top_safe_fn(card_w) or (layout.compact() and 66 or 16)
		local dock_bot <const> = (dock_h_fn and dock_h_fn() or 64) + (short and 4 or 8)
		local avail_h <const> = math_max(82, vh - top_safe - dock_bot - 4)
		local fix_h <const> = (fix_n > 0 or all_n > 1) and (btn_h + col_gap) or 0
		local extra_h = 0
		if m == "line" then
			extra_h = 26 + col_gap
			if ps.line_mode == "engrave" or ps.line_mode == "levelport" then
				extra_h = extra_h + 24 + col_gap
			end
		end
		local max_cand_h <const> = avail_h - pad_v - measured_qh - col_gap - fix_h - extra_h
		local max_rows <const> = math_max(1, math_floor((max_cand_h + cand_gap) / (btn_h + cand_gap)))

		-- Greedy real-width row-aware pagination so NO page ever overflows top_safe or ActionDock!
		local page_starts <const> = {}
		local page_ends <const> = {}
		local total_pages = 0
		if all_n > 0 then
			local idx = 1
			while idx <= all_n do
				total_pages = total_pages + 1
				page_starts[total_pages] = idx
				local rows_used = 1
				local row_w = 0
				local on_page = 0
				while idx <= all_n and on_page < MAX_CAND_BTNS do
					local bw <const> = all_cands[idx].w
					local need <const> = (row_w == 0) and bw or (row_w + cand_gap + bw)
					if need <= inner_w then
						row_w = need
						idx = idx + 1
						on_page = on_page + 1
					elseif rows_used < max_rows then
						rows_used = rows_used + 1
						row_w = bw
						idx = idx + 1
						on_page = on_page + 1
					else
						if on_page == 0 then
							idx = idx + 1
							on_page = 1
						end
						break
					end
				end
				page_ends[total_pages] = idx - 1
			end
		else
			total_pages = 1
		end

		local pg <const> = math_max(1, math_min(total_pages, cur_page))
		local start_i <const> = page_starts[pg] or 1
		local end_i <const> = page_ends[pg] or 0
		local btns <const> = table_create(MAX_CAND_BTNS, 0)
		local bn = 0
		for i = start_i, end_i do
			bn = bn + 1
			btns[bn] = all_cands[i]
		end

		local ward_lbl <const> = lang.t("prompt.engrave_ward")
		local ward_w <const> = math_min(inner_w, math_max(120, math_ceil(ctx:ui_text_width(ward_lbl, 11) + 38)))
		return {
			query_text = q_tr,
			query_h = measured_qh,
			query_fs = query_fs,
			btn_fs = btn_fs,
			btn_h = btn_h,
			paranoid = ps.paranoid == true,
			line_mode = ps.line_mode,
			ward_lbl = ward_lbl,
			ward_w = ward_w,
			confirm_risk_lbl = lang.t("prompt.confirm_risk"),
			btns = btns,
			btn_n = bn,
			fixed = fixed,
			fix_n = fix_n,
			page = pg,
			total_pages = total_pages,
		}
	end)
	self._vm = vm

	local is_short <const> = S.memo(function() return layout.vh_sig() < 300 end)
	local btn_h_sig <const> = S.memo(function() return is_short() and 22 or 26 end)
	local cand_gap_sig <const> = S.memo(function() return is_short() and 4 or 5 end)

	local btn_row_props <const> = {
		width = "100%",
		wrap = "wrap",
		gap = cand_gap_sig,
		justify = "flex-start",
		display = S.memo(function() return vm().btn_n > 0 and "flex" or "none" end),
	}
	for i = 1, MAX_CAND_BTNS do
		local idx <const> = i
		btn_row_props[i] = Box {
			id = BTN_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return (idx <= v.btn_n and v.btns[idx].w) or 0
			end),
			height = btn_h_sig,
			display = S.memo(function() return idx <= vm().btn_n and "flex" or "none" end),
		}
	end

	local has_pager <const> = S.memo(function() return (vm().total_pages or 1) > 1 end)
	local fix_row_props <const> = {
		width = "100%",
		gap = cand_gap_sig,
		alignItems = "center",
		justify = "space-between",
		display = S.memo(function() return (vm().fix_n > 0 or has_pager()) and "flex" or "none" end),
		Row {
			gap = S.memo(function() return is_short() and 3 or 4 end),
			alignItems = "center",
			display = S.memo(function() return has_pager() and "flex" or "none" end),
			Box { id = "p_prev", width = btn_h_sig, height = btn_h_sig },
			Box { id = "p_info", width = S.memo(function() return is_short() and 28 or 34 end), height = btn_h_sig },
			Box { id = "p_next", width = btn_h_sig, height = btn_h_sig },
		},
	}
	local fix_right <const> = { gap = cand_gap_sig, alignItems = "center", justify = "flex-end", flex = 1 }
	for i = 1, MAX_FIXED_BTNS do
		local idx <const> = i
		fix_right[i] = Box {
			id = FIX_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return (idx <= v.fix_n and v.fixed[idx].w) or 0
			end),
			height = btn_h_sig,
			display = S.memo(function() return idx <= vm().fix_n and "flex" or "none" end),
		}
	end
	fix_row_props[#fix_row_props + 1] = Row(fix_right)

	local fp_row_props <const> = {
		width = "100%",
		gap = 4,
		wrap = "wrap",
		display = S.memo(function() return mode() == "line" and vm().line_mode == "levelport" and "flex" or "none" end),
	}
	for i = 1, #FLOOR_PILLS do
		fp_row_props[i] = Box { id = "fp_" .. i, width = 44, height = 24 }
	end

	local view <const> = Box {
		width = layout.vw_sig,
		height = layout.vh_sig,
		-- Top-center getpos ribbon (auto-cleared below HeroCard/TopRight/Fatal Banner!)
		Row {
			position = "absolute",
			left = 0,
			top = S.memo(function()
				local gw <const> = math_min(440, layout.vw_sig() - 20)
				if top_safe_fn then
					return top_safe_fn(gw)
				end
				return (layout.compact() and 68 or 12) + fatal_h_sig()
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
				Box { id = "gp_ok", width = S.memo(function() return vm().gp_ok_w or 76 end), height = 24 },
				Box { id = "gp_cancel", width = 24, height = 24 },
			},
		},
		-- Bottom-center inline prompt card (strictly bounded between HeroCard/TopRightHud and ActionDock)
		Row {
			position = "absolute",
			left = 0,
			bottom = S.memo(function() return (dock_h_fn and dock_h_fn() or 64) + (is_short() and 4 or 8) end),
			width = layout.vw_sig,
			justify = "center",
			display = S.memo(function()
				local m <const> = mode()
				return (m ~= nil and m ~= "getpos") and "flex" or "none"
			end),
			Column {
				id = "card",
				width = S.memo(function() return math_min(520, layout.vw_sig() - 14) end),
				padding = S.memo(function() return is_short() and "5 8 5 8" or "8 12 8 12" end),
				gap = S.memo(function() return is_short() and 4 or 7 end),
				Box { id = "query", width = "100%", height = S.memo(function() return vm().query_h or 20 end) },
				Box {
					id = "input_box",
					width = "100%",
					height = 26,
					display = S.memo(function() return mode() == "line" and "flex" or "none" end),
				},
				Box {
					id = "aux_ward",
					width = S.memo(function() return vm().ward_w or 160 end),
					height = 24,
					display = S.memo(function() return mode() == "line" and vm().line_mode == "engrave" and "flex" or "none" end),
				},
				Row(fp_row_props),
				Row(btn_row_props),
				Row(fix_row_props),
			},
		},
	}

	local ready <const> = S.memo(function()
		return mode() ~= nil and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	-- Reactive IME input lifecycle for getlin (engrave/name/teleport/wish) matching ExtCmdDialog & CreateScreen
	S.on_cleanup(function()
		self:_sync_ime(nil)
	end)
	S.effect(function()
		if mode() ~= "line" then
			self:_sync_ime(nil)
			return
		end
		if tree.layout_ver() > 0 then
			self:_sync_ime(tree.rects.input_box)
		end
	end)
	self._rects = tree.rects
	return self
end

return mod
