-- Style C Blocking Inline Prompt Card (yn / msgmenu / key / line, bottom-center)
-- and Slim Top-Center getpos Targeting Ribbon.
-- Replaces the old top promptbar.lua scrolling ticker completely; hides keyboard
-- shortcut tags on touch_ui and renders a clean 3x3 compass pad for directional prompts.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_format <const> = string.format
local string_gsub <const> = string.gsub
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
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
local resolve_top_center_y <const> = draw_mod.resolve_top_center_y

local INIT_BTN_CAP <const> = 16
local BTN_IDS <const> = table_create(32, 0)
local function btn_id(i)
	local id = BTN_IDS[i]
	if not id then
		id = "pbtn_" .. i
		BTN_IDS[i] = id
	end
	return id
end

local DIR_ARROWS <const> = {
	NW = "↖", N = "↑", NE = "↗",
	W  = "←", ["."] = "·", E = "→",
	SW = "↙", S = "↓", SE = "↘",
}

local FRIENDLY_YN <const> = {
	y = "prompt.yes",
	n = "prompt.no",
	q = "prompt.quit",
	a = "prompt.all",
}

local HIDDEN_VM <const> = {
	visible = false,
	is_line = false,
	is_dir_grid = false,
	is_dir_bar = false,
	is_npc_dlg = false,
	npc_speaker = nil,
	plate_w = 0,
	npc_speech = nil,
	npc_speech_h = 0,
	card_w = 320,
	card_pad = "8 10 8 10",
	card_gap = 7,
	fs = 13,
	bfs = 12,
	btn_h = 30,
	btn_gap = 6,
	outer_pad = "0 12 14 12",
	prompt_text = nil,
	prompt_h = 0,
	btn_count = 0,
	btns = {},
}

local PromptOverlay <const> = {}
PromptOverlay.__index = PromptOverlay

function PromptOverlay:is_over(x, y)
	local vm <const> = self._vm()
	if vm.visible then
		local r <const> = self._rects
		if r then
			if pt_in(x, y, r.card) then
				return true
			end
			if vm.plate_w > 0 and r.plate and r.plate.w > 0 and r.plate.h > 0 and pt_in(x, y, r.plate) then
				return true
			end
		end
	end
	if self._target_vm().visible and pt_in(x, y, self._target_rects.ribbon) then
		return true
	end
	return false
end

function PromptOverlay:card_top_y()
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not r then
		return nil
	end
	if vm.plate_w > 0 and r.plate and r.plate.h > 0 then
		return r.plate.y
	end
	local rc <const> = r.card
	if rc and rc.h > 0 then
		return rc.y
	end
	return nil
end

function PromptOverlay:hit_test_button(x, y)
	local tvm <const> = self._target_vm()
	if tvm.visible then
		local tr <const> = self._target_rects
		if pt_in(x, y, tr.t_ok) then
			-- NetHack getpos() confirms the current cursor tile with NHKF_GETPOS_PICK ('.' = 46),
			-- whereas Space (32) belongs to quitchars.
			return "key", 46
		end
		if pt_in(x, y, tr.t_cancel) then
			return "key", 27
		end
	end
	local vm <const> = self._vm()
	if not vm.visible or vm.btn_count == 0 then
		return nil, nil
	end
	local r <const> = self._rects
	local btns <const> = vm.btns
	for i = 1, vm.btn_count do
		if pt_in(x, y, r[btn_id(i)]) then
			local b <const> = btns[i]
			return b.action, b.byte
		end
	end
	return nil, nil
end

function PromptOverlay:step_slot_page(delta)
	local vm <const> = self._vm()
	if not vm.visible or not vm.slot_pages or vm.slot_pages <= 1 then
		return
	end
	local nxt <const> = math_max(0, math_min(vm.slot_pages - 1, (vm.slot_page or 0) + delta))
	if nxt ~= vm.slot_page then
		self._set_slot_page(nxt)
	end
end

function PromptOverlay:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	-- 1. Slim Top-Center getpos Targeting Ribbon
	local tvm <const> = self._target_vm()
	if tvm.visible then
		local tr <const> = self._target_rects
		local rr <const> = tr.ribbon
		if rr and rr.w > 0 then
			pui.indigo_panel(batch, rr.x, rr.y, rr.w, rr.h, false, false)
			local rt <const> = tr.t_text
			batch:add(matclip.rect(rt.w, rt.h), rt.x, rt.y)
			pui.shadow_text(batch, ctx, ui_font, tvm.fs, tvm.text, rt.x, rt.y, 600, rt.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
			pui.btn(batch, ctx, tr.t_ok, tvm.ok_lbl, hover_x, hover_y, ui_font, 11, "primary", true, nil)
			pui.btn(batch, ctx, tr.t_cancel, tvm.cancel_lbl, hover_x, hover_y, ui_font, 11, "indigo", true, nil)
		end
	end

	-- 2. Bottom-Center Style C Blocking Inline Prompt Card
	local vm <const> = self._vm()
	if not vm.visible then
		return false
	end
	local r <const> = self._rects
	local rc <const> = r.card
	if not rc or rc.w <= 0 or rc.h <= 0 then
		return false
	end

	pui.indigo_panel(batch, rc.x, rc.y, rc.w, rc.h, true, false)

	-- Portrait-less Style C NPC Dialogue Speaker Nameplate Tab (STRICTLY NO PORTRAIT)
	if vm.plate_w > 0 and vm.npc_speaker and r.plate and r.plate.w > 0 then
		pui.speaker_nameplate(batch, ctx, ui_font, r.plate, vm.npc_speaker)
	end

	local fs <const> = vm.fs
	if vm.npc_speech_h > 0 and vm.npc_speech then
		local rns <const> = r.npc_speech_box
		if rns and rns.w > 0 then
			batch:add(matclip.rect(rns.w, rns.h), rns.x, rns.y)
			pui.shadow_text(batch, ctx, ui_font, fs, vm.npc_speech, rns.x, rns.y, rns.w, rns.h - 4, 0xffffe8a4, pui.INK, ALIGN_LT)
			batch:add(matclip.rect())
			batch:add(matquad.quad(rns.w, 1, pui.GOLD_DK), rns.x, rns.y + rns.h - 2)
		end
	end

	if vm.prompt_h > 0 then
		local rp <const> = r.prompt_box
		if vm.is_line then
			if vm.prompt_text and vm.prompt_text ~= "" then
				pui.shadow_text(batch, ctx, ui_font, fs, vm.prompt_text, rp.x, rp.y, rp.w, vm.query_h, pui.GOLD_HI, pui.INK, ALIGN_LT)
			end
			local ri <const> = r.line_input
			if ri and ri.w > 0 then
				pui.trough(batch, ri.x, ri.y, ri.w, ri.h, true, false)
				batch:add(matclip.rect(ri.w - 10, ri.h), ri.x + 5, ri.y)
				pui.shadow_text(batch, ctx, mono_font, fs, self._line_text(), ri.x + 6, ri.y, ri.w - 12, ri.h, pui.TXT, pui.INK, ALIGN_LV)
				batch:add(matclip.rect())
			end
		else
			batch:add(matclip.rect(rp.w, rp.h + 2), rp.x, rp.y)
			pui.shadow_text(batch, ctx, ui_font, fs, vm.prompt_text or "", rp.x, rp.y, rp.w, rp.h + 2, pui.GOLD_HI, pui.INK, ALIGN_LT)
			batch:add(matclip.rect())
		end
	end

	if vm.btn_count > 0 then
		local bfs <const> = vm.bfs
		local btns <const> = vm.btns
		for i = 1, vm.btn_count do
			local b <const> = btns[i]
			local rb <const> = r[btn_id(i)]
			if rb and rb.w > 0 then
				local style <const> = b.primary and "primary" or (b.is_cancel and "subtle" or "indigo")
				pui.btn(batch, ctx, rb, b.label, hover_x, hover_y, ui_font, bfs, style, true, b.hotkey)
			end
		end
	end
	return true
end

local function clean_touch_prompt(text, pkind)
	if not text or text == "" then
		return text
	end
	if pkind == "msgmenu" and string_match(text, "^[a-zA-Z] %- ") then
		return string_sub(text, 5)
	end
	if pkind == "yn" then
		-- Strip trailing NetHack key-choice brackets & keyboard hints such as
		-- " [yn] (n)", " [a or ?*]", or " [df-zA-Z] (? see used letters)?".
		local had_q <const> = string_sub(text, -1) == "?"
		local stripped <const> = string_gsub(text, "%s+%[[^%]]*%].*$", "")
		if stripped ~= "" then
			if had_q and string_sub(stripped, -1) ~= "?" then
				return stripped .. "?"
			end
			return stripped
		end
	end
	return text
end

local mod <const> = {}

function mod.new(layout, ctx, prompt, blink_sig, modal_kind_sig, top_center_layout_sig, npc_speech_sig)
	local self <const> = setmetatable(table_create(0, 8), PromptOverlay)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local narrow_w <const> = layout.narrow_w
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local cap_sig <const>, set_cap <const> = S.signal(INIT_BTN_CAP)
	local slot_page_sig <const>, set_slot_page <const> = S.signal(0)
	local last_slot_q = nil
	S.effect(function()
		local ps <const> = prompt.state_sig()
		local qk <const> = ps and ((ps.kind or "") .. "|" .. (ps.query or "")) or ""
		if qk ~= last_slot_q then
			last_slot_q = qk
			set_slot_page(0)
		end
	end)

	local line_text <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "line" then
			return ""
		end
		return prompt.line_buf_sig() .. (blink_sig() and "_" or " ")
	end)

	local vm <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if modal_kind_sig() ~= nil or not ps or not ps.is_inline then
			return HIDDEN_VM
		end

		local w <const> = vw()
		local cur_vh <const> = vh()
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local compact <const> = nw or ch
		local pkind <const> = ps.kind
		local is_line <const> = pkind == "line"
		local is_dir_bar <const> = (pkind == "yn" and ps.is_dir == true)
		local is_dir_grid <const> = (not is_dir_bar) and (ps.option_count >= 10 and ps.options[1] and ps.options[1].kind == "dir")
		local raw_query_chk <const> = (ps.query and ps.query ~= "") and ps.query or nil
		local quoted_npc_q <const> = (not is_dir_bar and not is_dir_grid and (pkind == "yn" or pkind == "line")
			and raw_query_chk ~= nil and string_sub(raw_query_chk, 1, 1) == '"')
		local npc_sp <const> = (npc_speech_sig and not is_dir_bar and not is_dir_grid and (pkind == "yn" or pkind == "line"))
			and npc_speech_sig() or nil
		local known_spk <const> = (npc_sp and npc_sp.speaker and npc_sp.speaker ~= "") and npc_sp.speaker or nil
		-- Only attach a speaker nameplate when an actual speaker was resolved or the prompt itself is quoted speech;
		-- unknown/divine voices (known_spk == nil, not quoted_npc_q) show cleanly as nameless quotes.
		local is_npc_dlg <const> = (known_spk ~= nil) or quoted_npc_q
		local npc_speaker <const> = known_spk or (quoted_npc_q and lang.t("hud.npc.dialogue") or nil)
		local npc_speech <const> = (npc_sp ~= nil) and npc_sp.text or nil

		local card_w <const> = is_dir_grid and math_min(w - 16, compact and 216 or 236)
			or math_max(220, math_min(is_dir_bar and 420 or 520, w - (nw and 16 or 32)))
		local text_w <const> = math_max(120, card_w - 20)
		local fs = compact and 12 or 13
		local bfs = 12
		local base_btn_h <const> = ch and 26 or (nw and 34 or 30)
		local btn_h = base_btn_h
		local btn_gap = compact and 5 or 6
		local card_pad_v = 8
		local card_gap = 7
		local outer_side <const> = compact and 8 or 12
		local outer_bottom = ch and 8 or (nw and 12 or 14)

		local raw_query <const> = (ps.query and ps.query ~= "") and ps.query or nil
		local prompt_text
		if is_dir_bar then
			local base_q <const> = raw_query and clean_touch_prompt(raw_query, pkind) or ""
			if ch and nw and base_q ~= "" then
				prompt_text = base_q
			else
				local hint <const> = lang.t((touch or nw) and "hud.compass.hint_touch" or "hud.compass.hint_desktop")
				prompt_text = (base_q ~= "") and (base_q .. " · " .. hint) or hint
			end
		else
			prompt_text = (touch and raw_query) and clean_touch_prompt(raw_query, pkind) or raw_query
		end
		local npc_speech_h = 0
		if npc_speech and npc_speech ~= "" then
			local ufid <const> = ctx.ui_font()
			npc_speech_h = (ufid > 0 and ctx:measure_height(ufid, fs, npc_speech, text_w, 88) or (fs + 6)) + 8
		end
		local query_h = 0
		if prompt_text then
			local ufid <const> = ctx.ui_font()
			if ufid > 0 then
				query_h = ctx:measure_height(ufid, fs, prompt_text, text_w, 120) + 2
			else
				query_h = fs + 6
			end
		end
		local prompt_h = is_line and (query_h + (query_h > 0 and 4 or 0) + 28) or query_h

		-- Only translate y/n/q/a into Yes/No/Quit/All for genuine yes/no confirmation prompts
		-- (pkind == "yn" containing both 'y' and 'n'), and Right/Left strictly for NetHack's
		-- ring-finger "Right or Left?" prompt (do_wear.c:2270-2284, rightleftchars = "rl").
		local is_yn_confirm = false
		local is_right_left = false
		if pkind == "yn" and not is_dir_grid and ps.option_count >= 2 then
			local has_y, has_n, has_r, has_l = false, false, false, false
			for i = 1, ps.option_count do
				local b <const> = ps.options[i].byte
				if b == 121 then has_y = true
				elseif b == 110 then has_n = true
				elseif b == 114 then has_r = true
				elseif b == 108 then has_l = true
				end
			end
			is_yn_confirm = has_y and has_n
			is_right_left = has_r and has_l and raw_query ~= nil and string_find(raw_query, "Right or Left?", 1, true) ~= nil
		end

		local btn_count = 0
		local slot_page = 0
		local slot_pages = 1
		local slot_n = 0
		if ps.option_count > 0 then
			for i = 1, ps.option_count do
				if ps.options[i].kind == "slot" then
					slot_n = slot_n + 1
				end
			end
		end
		local btns <const> = ps.option_count > 0 and table_create(math_min(ps.option_count + 2, 28), 0) or {}
		if slot_n > 0 then
			local per_page <const> = (nw or ch) and 12 or 18
			slot_pages = math_max(1, (slot_n + per_page - 1) // per_page)
			slot_page = math_max(0, math_min(slot_pages - 1, slot_page_sig()))
			local start_s <const> = slot_page * per_page + 1
			local end_s <const> = math_min(slot_n, start_s + per_page - 1)
			local chip_w <const> = compact and 30 or 32
			local opts <const> = ps.options
			local seen_s = 0
			for i = 1, ps.option_count do
				local opt <const> = opts[i]
				if opt.kind == "slot" then
					seen_s = seen_s + 1
					if seen_s >= start_s and seen_s <= end_s then
						btn_count = btn_count + 1
						btns[btn_count] = {
							label = opt.label or "",
							hotkey = nil,
							w = chip_w,
							action = opt.action,
							byte = opt.byte,
							primary = false,
							is_cancel = false,
						}
					end
				end
			end
			if slot_pages > 1 then
				if slot_page > 0 then
					btn_count = btn_count + 1
					btns[btn_count] = { label = "◀", hotkey = nil, w = 30, action = "slot_page", byte = -1, primary = false, is_cancel = false }
				end
				if slot_page + 1 < slot_pages then
					btn_count = btn_count + 1
					btns[btn_count] = { label = "▶", hotkey = nil, w = 30, action = "slot_page", byte = 1, primary = false, is_cancel = false }
				end
			end
			for i = 1, ps.option_count do
				local opt <const> = opts[i]
				if opt.kind ~= "slot" then
					local lk = opt.label_key
					if touch and lk == "prompt.cancel" then
						lk = "prompt.cancel_t"
					end
					local lbl <const> = lk and lang.t(lk) or (opt.label or "")
					local hk <const> = (not touch and opt.kind == "action" and opt.label and opt.label ~= "") and opt.label or nil
					local bw <const> = math_min(text_w, math_max(compact and 52 or 62, ctx:ui_text_width(lbl, bfs) + (hk and 24 or 16)))
					btn_count = btn_count + 1
					btns[btn_count] = {
						label = lbl,
						hotkey = hk,
						w = bw,
						action = opt.action,
						byte = opt.byte,
						primary = opt.primary,
						is_cancel = opt.kind == "cancel",
					}
				end
			end
		elseif ps.option_count > 0 then
			local opts <const> = ps.options
			local n <const> = ps.option_count
			local dir_cell_w <const> = is_dir_grid and ((text_w - btn_gap * 2) // 3) or 36
			local extra_n <const> = is_dir_grid and (n - 9) or 0
			local extra_w <const> = is_dir_grid and ((text_w - btn_gap * (extra_n - 1)) // extra_n) or text_w
			for i = 1, n do
				local opt <const> = opts[i]
				local lbl, hk = "", nil
				if opt.kind == "dir" then
					lbl = DIR_ARROWS[opt.label] or opt.label or ""
				elseif opt.label_key then
					local lk = opt.label_key
					if touch then
						if lk == "prompt.cancel" then lk = "prompt.cancel_t"
						elseif lk == "prompt.continue" then lk = "prompt.continue_t"
						end
					elseif is_dir_bar and opt.label and opt.label ~= "" then
						hk = opt.label
					end
					lbl = lang.t(lk)
				elseif pkind == "msgmenu" and opt.kind == "char" then
					-- Single-candidate selection prompt (e.g. 'a' slot): show "Select" (with optional desktop hotkey).
					lbl = lang.t("prompt.select")
					if not touch and opt.label and opt.label ~= "" then
						hk = opt.label
					end
				elseif is_yn_confirm and opt.label and FRIENDLY_YN[opt.label] then
					lbl = lang.t(FRIENDLY_YN[opt.label])
					if not touch then
						hk = opt.label
					end
				elseif is_right_left and (opt.byte == 114 or opt.byte == 108) then
					lbl = lang.t(opt.byte == 114 and "prompt.right_hand" or "prompt.left_hand")
					if not touch then
						hk = opt.label
					end
				elseif touch and opt.byte == 63 then
					lbl = lang.t("prompt.pick_list")
				elseif touch and opt.byte == 42 then
					lbl = lang.t("prompt.pick_all")
				else
					lbl = opt.label or ""
				end

				local bw
				if is_dir_grid and opt.kind == "dir" then
					bw = dir_cell_w
				elseif is_dir_grid then
					bw = extra_w
				else
					local min_w <const> = (opt.kind == "dir") and (compact and 32 or 36)
						or (opt.kind == "char") and (compact and 44 or 52)
						or (opt.kind == "wide") and (compact and 68 or 84)
						or (compact and 56 or 68)
					bw = math_min(text_w, math_max(min_w, ctx:ui_text_width(lbl, bfs) + (hk and 26 or 18)))
				end
				btn_count = btn_count + 1
				btns[btn_count] = {
					label = lbl,
					hotkey = hk,
					w = bw,
					action = opt.action,
					byte = opt.byte,
					primary = opt.primary,
					is_cancel = opt.kind == "cancel",
				}
			end
		end

		-- Keep inline cards (especially the 4-row 3x3 direction pad on 320x240 / 426x240)
		-- cleanly below any horizontally overlapping top-corner HUD chrome.
		local btn_rows = 0
		if is_dir_grid then
			btn_rows = 4
		elseif btn_count > 0 then
			btn_rows = 1
			local row_w = 0
			for i = 1, btn_count do
				local bw <const> = btns[i].w
				if row_w > 0 and row_w + btn_gap + bw > text_w then
					btn_rows = btn_rows + 1
					row_w = bw
				else
					row_w = row_w > 0 and (row_w + btn_gap + bw) or bw
				end
			end
		end

		local tc <const> = top_center_layout_sig and top_center_layout_sig() or nil
		local top_clear_y = (tc and tc.banner_bottom_y > 0) and (tc.banner_bottom_y + 4) or 0
		local obs <const> = tc and tc.obstacles or nil
		if obs then
			local cx0 <const> = (w - card_w + 1) // 2
			local cx1 <const> = cx0 + card_w
			for i = 1, #obs do
				local ro <const> = obs[i]
				if ro and ro.w > 0 and ro.h > 0
					and (cx1 + 4) > ro.x and (cx0 - 4) < (ro.x + ro.w) then
					local bot <const> = ro.y + ro.h + 4
					if bot > top_clear_y then
						top_clear_y = bot
					end
				end
			end
		end

		local sp_total <const> = (npc_speech_h > 0) and (npc_speech_h + card_gap) or 0
		local prompt_total <const> = (prompt_h > 0) and (prompt_h + (btn_rows > 0 and card_gap or 0)) or 0
		local btns_total <const> = (btn_rows > 0) and (btn_rows * btn_h + (btn_rows - 1) * btn_gap) or 0
		local est_h <const> = card_pad_v * 2 + sp_total + prompt_total + btns_total
		if cur_vh > 0 and top_clear_y > 0 and (top_clear_y + est_h + outer_bottom + (is_npc_dlg and 14 or 0)) > cur_vh then
			outer_bottom = 4
			card_pad_v = 5
			card_gap = 4
			btn_gap = 3
			fs = 11
			if npc_speech and npc_speech ~= "" then
				local ufid <const> = ctx.ui_font()
				npc_speech_h = (ufid > 0 and ctx:measure_height(ufid, fs, npc_speech, text_w, 60) or (fs + 4)) + 6
			end
			if prompt_text then
				local ufid <const> = ctx.ui_font()
				query_h = (ufid > 0) and (ctx:measure_height(ufid, fs, prompt_text, text_w, 120) + 2) or (fs + 6)
				prompt_h = is_line and (query_h + (query_h > 0 and 4 or 0) + 28) or query_h
			end
			if is_dir_grid then
				local dir_cell_w <const> = (text_w - btn_gap * 2) // 3
				local extra_n <const> = btn_count - 9
				local extra_w <const> = (text_w - btn_gap * (extra_n - 1)) // extra_n
				for i = 1, btn_count do
					btns[i].w = (i <= 9) and dir_cell_w or extra_w
				end
			end
			local avail_h <const> = math_max(1, cur_vh - top_clear_y - outer_bottom - (is_npc_dlg and 14 or 0))
			if btn_rows > 0 then
				local s_tot <const> = (npc_speech_h > 0) and (npc_speech_h + card_gap) or 0
				local p_tot <const> = (prompt_h > 0) and (prompt_h + card_gap) or 0
				local avail_btns <const> = avail_h - card_pad_v * 2 - s_tot - p_tot - (btn_rows - 1) * btn_gap
				btn_h = math_max(18, math_min(base_btn_h, avail_btns // btn_rows))
				if btn_h <= 21 then
					bfs = 11
				end
			end
		end

		local plate_w <const> = (is_npc_dlg and npc_speaker)
			and pui.speaker_nameplate_width(ctx, ctx.ui_font(), card_w, npc_speaker) or 0

		return {
			visible = true,
			is_line = is_line,
			is_dir_grid = is_dir_grid,
			is_dir_bar = is_dir_bar,
			is_npc_dlg = is_npc_dlg,
			npc_speaker = npc_speaker,
			plate_w = plate_w,
			npc_speech = npc_speech,
			npc_speech_h = npc_speech_h,
			card_w = card_w,
			card_pad = string_format("%d 10 %d 10", card_pad_v, card_pad_v),
			card_gap = card_gap,
			fs = fs,
			bfs = bfs,
			btn_h = btn_h,
			btn_gap = btn_gap,
			outer_pad = string_format("0 %d %d %d", outer_side, outer_bottom, outer_side),
			prompt_text = prompt_text,
			query_h = query_h,
			prompt_h = prompt_h,
			btn_count = btn_count,
			btns = btns,
			slot_page = slot_page,
			slot_pages = slot_pages,
		}
	end)

	local target_vm <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if modal_kind_sig() ~= nil or not ps or not ps.targeting then
			return { visible = false, text = "", w = 0, h = 0, fs = 12, pad = "10 12 0 12", ok_lbl = "", cancel_lbl = "", ok_w = 0, cancel_w = 0 }
		end
		local cur_vw <const> = vw()
		local nw <const> = narrow_w()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local fs <const> = nw and 11 or 12
		local text <const> = lang.t((touch or nw) and "hud.target.touch" or "hud.target.desktop")
		local ok_lbl <const> = lang.t("hud.target.confirm")
		local cancel_lbl <const> = lang.t("prompt.cancel_t")
		local ok_w <const> = math_max(44, ctx:ui_text_width(ok_lbl, 11) + 14)
		local cancel_w <const> = math_max(44, ctx:ui_text_width(cancel_lbl, 11) + 14)
		local side <const> = nw and 8 or (ch and 10 or 12)
		local outer_top <const> = (nw or ch) and 8 or 10
		local max_w <const> = math_min(520, math_max(180, cur_vw - side * 2))
		local want_w <const> = ctx:ui_text_width(text, fs) + ok_w + cancel_w + 34
		local rib_w <const> = math_max(180, math_min(max_w, want_w))
		local rib_h <const> = nw and 30 or 32
		local tc <const> = top_center_layout_sig and top_center_layout_sig() or nil
		local start_y <const> = (tc and tc.banner_bottom_y > 0) and (tc.banner_bottom_y + 6) or outer_top
		local top_y <const> = resolve_top_center_y(cur_vw, rib_w, rib_h, start_y, 6, tc and tc.obstacles or nil)
		local pad <const> = string_format("%d %d 0 %d", top_y, side, side)
		return {
			visible = true,
			text = text,
			w = rib_w,
			h = rib_h,
			fs = fs,
			pad = pad,
			ok_lbl = ok_lbl,
			cancel_lbl = cancel_lbl,
			ok_w = ok_w,
			cancel_w = cancel_w,
		}
	end)

	S.effect(function()
		local v <const> = vm()
		local cur_cap <const> = S.untrack(cap_sig)
		if v.btn_count > cur_cap then
			local next_cap = cur_cap
			while next_cap < v.btn_count do
				next_cap = next_cap * 2
			end
			set_cap(next_cap)
		end
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.mono_font() > 0 and ctx.ui_font() > 0
	end)

	local function build_view(cap)
		local btn_row_props <const> = {
			id = "btns",
			width = "100%",
			wrap = "wrap",
			justify = "center",
			gap = S.memo(function() return vm().btn_gap end),
			display = S.memo(function() return vm().btn_count > 0 and "flex" or "none" end),
		}
		for i = 1, cap do
			local idx <const> = i
			btn_row_props[i] = Box {
				id = btn_id(i),
				width = S.memo(function()
					local v <const> = vm()
					return idx <= v.btn_count and v.btns[idx].w or 0
				end),
				height = S.memo(function() return vm().btn_h end),
				display = S.memo(function() return idx <= vm().btn_count and "flex" or "none" end),
			}
		end

		return Column {
			width = vw,
			height = vh,
			justify = "flex-end",
			alignItems = "center",
			padding = S.memo(function() return vm().outer_pad end),
			Column {
				width = S.memo(function() return vm().card_w end),
				alignItems = "flex-start",
				display = S.memo(function() return vm().visible and "flex" or "none" end),
				Box {
					id = "plate",
					width = S.memo(function()
						local pw <const> = vm().plate_w
						return pw > 0 and (pw + 2) or 0
					end),
					height = 13,
					margin = "0 0 0 11",
					display = S.memo(function() return vm().plate_w > 0 and "flex" or "none" end),
				},
				Column {
					id = "card",
					width = "100%",
					padding = S.memo(function() return vm().card_pad end),
					gap = S.memo(function() return vm().card_gap end),
					Box {
						id = "npc_speech_box",
						width = "100%",
						height = S.memo(function() return vm().npc_speech_h end),
						display = S.memo(function() return vm().npc_speech_h > 0 and "flex" or "none" end),
					},
					Column {
						id = "prompt_box",
						width = "100%",
						height = S.memo(function() return vm().prompt_h end),
						justify = "flex-end",
						display = S.memo(function() return vm().prompt_h > 0 and "flex" or "none" end),
						Box {
							id = "line_input",
							width = "100%",
							height = 26,
							display = S.memo(function() return vm().is_line and "flex" or "none" end),
						},
					},
					Row(btn_row_props),
				},
			},
		}
	end

	local target_view <const> = Column {
		width = vw,
		height = vh,
		alignItems = "center",
		padding = S.memo(function() return target_vm().pad end),
		Row {
			id = "ribbon",
			width = S.memo(function() return target_vm().w end),
			height = S.memo(function() return target_vm().h end),
			padding = "0 8 0 10",
			alignItems = "center",
			gap = 6,
			display = S.memo(function() return target_vm().visible and "flex" or "none" end),
			Box { id = "t_text", flex = 1, height = "100%" },
			Box { id = "t_ok", width = S.memo(function() return target_vm().ok_w end), height = 22 },
			Box { id = "t_cancel", width = S.memo(function() return target_vm().cancel_w end), height = 22 },
		},
	}

	S.effect(function()
		local tree <const> = V.mount(build_view(cap_sig()), { ready = S.memo(function() return ready() and vm().visible end) })
		self._rects = tree.rects
	end)
	local target_tree <const> = V.mount(target_view, { ready = S.memo(function() return ready() and target_vm().visible end) })

	self._vm = vm
	self._set_slot_page = set_slot_page
	self.visible_sig = S.memo(function() return vm().visible end)
	self._target_vm = target_vm
	self._target_rects = target_tree.rects
	self._line_text = line_text
	return self
end

return mod
