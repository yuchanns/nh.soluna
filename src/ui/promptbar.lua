-- Floating message log & inline prompt card.
-- Declarative reactive Yoga tree (ui.view + ui.signal) with dynamically sized wrapped
-- inline action buttons (no fixed option cap) and Yoga-driven overflow hiding.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local matclip <const> = require "soluna.material.clip"
local lang <const> = require "core.language"
local theme <const> = require "ui.theme"
local draw_mod <const> = require "ui.draw"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local UI <const> = theme
local ALIGN_LT <const> = draw_mod.ALIGN_LT
local draw_border <const> = draw_mod.border
local pt_in <const> = draw_mod.pt_in

local MAX_MSGS <const> = 3
local INIT_BTN_CAP <const> = 16

local MSG_IDS <const> = table_create(MAX_MSGS, 0)
for i = 1, MAX_MSGS do
	MSG_IDS[i] = "msg_" .. i
end

local BTN_IDS <const> = table_create(32, 0)
local function btn_id(i)
	local id = BTN_IDS[i]
	if not id then
		id = "pbtn_" .. i
		BTN_IDS[i] = id
	end
	return id
end

local HIDDEN_VM <const> = {
	visible = false,
	is_inline = false,
	is_line = false,
	fs = 14,
	bfs = 12,
	btn_h = 26,
	btn_gap = 6,
	outer_pad = "44 12 0 12",
	max_box_h = 44,
	msg_count = 0,
	msgs = {},
	msg_hs = {},
	prompt_text = nil,
	prompt_h = 0,
	btn_count = 0,
	btns = {},
}

local PromptBar <const> = {}
PromptBar.__index = PromptBar

function PromptBar:is_over(x, y)
	local vm <const> = self._vm()
	return vm.visible and pt_in(x, y, self._rects.card)
end

function PromptBar:hit_test_button(x, y)
	local vm <const> = self._vm()
	if not vm.visible or vm.btn_count == 0 then
		return nil, nil
	end
	local r <const> = self._rects
	local btns <const> = vm.btns
	for i = 1, vm.btn_count do
		local rb <const> = r[btn_id(i)]
		if pt_in(x, y, rb) then
			local b <const> = btns[i]
			return b.action, b.byte
		end
	end
	return nil, nil
end

function PromptBar:draw(batch, ctx, hover_x, hover_y, mono_font, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return false
	end
	local r <const> = self._rects
	local rc <const> = r.card
	if not rc or rc.w <= 0 or rc.h <= 0 then
		return false
	end

	batch:add(matquad.quad(rc.w, rc.h, UI.hud_panel_bg), rc.x, rc.y)
	draw_border(batch, rc.x, rc.y, rc.w, rc.h, vm.is_inline and UI.accent or UI.hud_border)

	local fs <const> = vm.fs
	local mn <const> = self._hide_msgs() and 0 or vm.msg_count
	batch:add(matclip.rect(rc.w - 12, rc.h - 8), rc.x + 6, rc.y + 4)
	for i = 1, mn do
		local rm <const> = r[MSG_IDS[i]]
		local is_last <const> = (i == mn) and not vm.is_inline
		batch:add(ctx:make_text(mono_font, fs, is_last and UI.text or UI.text_dim, ALIGN_LT, vm.msgs[i], rm.w, rm.h + 4), rm.x, rm.y)
	end

	if vm.prompt_h > 0 then
		local rp <const> = r.prompt_box
		local ptext <const> = vm.is_line and self._line_text() or vm.prompt_text
		batch:add(matquad.quad(rp.w + 6, rp.h, UI.prompt_bg), rp.x - 3, rp.y)
		batch:add(ctx:make_text(mono_font, fs, UI.accent, ALIGN_LT, ptext, rp.w - 2, rp.h), rp.x + 1, rp.y + 3)
	end
	batch:add(matclip.rect())

	if vm.btn_count > 0 then
		local bfs <const> = vm.bfs
		local btns <const> = vm.btns
		for i = 1, vm.btn_count do
			local b <const> = btns[i]
			local rb <const> = r[btn_id(i)]
			if rb and rb.w > 0 then
				if b.primary then
					ctx:button(batch, rb, b.label, hover_x, hover_y, ui_font, bfs, UI.btn_prim_bg, UI.btn_prim_fg)
				else
					ctx:button(batch, rb, b.label, hover_x, hover_y, ui_font, bfs)
				end
			end
		end
	end
	return true
end

local promptbar_mod <const> = {}

function promptbar_mod.new(layout, ctx, session, prompt, blink_sig, top_h_sig, bot_h_sig)
	local self <const> = setmetatable(table_create(0, 5), PromptBar)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local compact_w <const> = layout.compact_w
	local compact_h <const> = layout.compact_h

	local cap_sig <const>, set_cap <const> = S.signal(INIT_BTN_CAP)
	local hide_msgs_sig <const>, set_hide_msgs <const> = S.signal(false)

	-- Cursor blink text lives in its own memo so 2 Hz blinks never trigger layout recalculation.
	local line_text <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		if not ps or ps.kind ~= "line" then
			return ""
		end
		return ps.query .. " " .. prompt.line_buf_sig() .. (blink_sig() and "_" or " ")
	end)

	local vm <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		local snap <const> = session.snap_sig()
		local pkind <const> = ps and ps.kind or "none"
		local is_inline <const> = ps and ps.is_inline == true or false
		local snap_msgs <const> = snap and snap.messages or nil
		local mcount <const> = snap_msgs and #snap_msgs or 0
		if not is_inline and mcount == 0 then
			return HIDDEN_VM
		end

		local w <const> = vw()
		local h <const> = vh()
		local cw <const> = compact_w()
		local ch <const> = compact_h()
		local compact <const> = cw or ch
		local top_h <const> = top_h_sig()
		local bot_h <const> = bot_h_sig()
		local margin <const> = cw and 6 or 12
		local box_w <const> = math_max(60, w - margin * 2)
		local text_w <const> = math_max(32, box_w - 16)
		local fs <const> = cw and 12 or 14
		local bfs <const> = compact and 11 or 12
		local max_msgs <const> = is_inline and (ch and 1 or 2) or (ch and 1 or (cw and 2 or 3))
		local show_msgs <const> = math_min(MAX_MSGS, math_min(mcount, max_msgs))
		local start_idx <const> = math_max(1, mcount - show_msgs + 1)
		local max_box_h <const> = math_max(44, (h - bot_h) - top_h - 12)

		local msgs <const> = table_create(MAX_MSGS, 0)
		local msg_hs <const> = table_create(MAX_MSGS, 0)
		local mn = 0
		for i = start_idx, mcount do
			mn = mn + 1
			local line <const> = snap_msgs[i]
			msgs[mn] = line
			msg_hs[mn] = ctx:mono_text_height(line, fs, text_w, 120)
		end

		local is_line <const> = pkind == "line"
		local prompt_text = nil
		local measure_prompt = nil
		if pkind == "yn" or pkind == "msgmenu" then
			prompt_text = ps.query
			measure_prompt = prompt_text
		elseif is_line then
			measure_prompt = ps.query .. " " .. prompt.line_buf_sig() .. "_"
		end
		local prompt_h = 0
		if measure_prompt and measure_prompt ~= "" then
			prompt_h = ctx:mono_text_height(measure_prompt, fs, text_w - 4, 140) + 6
		end

		local btn_h <const> = compact and 24 or 26
		local btn_gap <const> = compact and 4 or 6
		local btn_count = 0
		local btns <const> = is_inline and ps.option_count > 0 and table_create(ps.option_count, 0) or {}
		if is_inline and ps.option_count > 0 then
			local opts <const> = ps.options
			local n <const> = ps.option_count
			for i = 1, n do
				local opt <const> = opts[i]
				local lbl <const> = opt.label or (opt.label_key and lang.t(opt.label_key)) or ""
				local min_w <const> = (opt.kind == "dir") and (compact and 28 or 34)
					or (opt.kind == "char") and (compact and 30 or 36)
					or (opt.kind == "wide") and (compact and 56 or 72)
					or (compact and 42 or 54)
				local bw <const> = math_min(text_w, math_max(min_w, ctx:ui_text_width(lbl, bfs) + 12))
				btn_count = btn_count + 1
				btns[btn_count] = {
					label = lbl,
					w = bw,
					action = opt.action,
					byte = opt.byte,
					primary = opt.primary,
				}
			end
		end

		return {
			visible = true,
			is_inline = is_inline,
			is_line = is_line,
			fs = fs,
			bfs = bfs,
			btn_h = btn_h,
			btn_gap = btn_gap,
			outer_pad = string_format("%d %d 0 %d", top_h + 6, margin, margin),
			max_box_h = max_box_h,
			msg_count = mn,
			msgs = msgs,
			msg_hs = msg_hs,
			prompt_text = prompt_text,
			prompt_h = prompt_h,
			btn_count = btn_count,
			btns = btns,
		}
	end)

	-- Grow button pool capacity monotonically for prompts with >16 options (e.g. menustyle:traditional)
	-- and re-enable history messages whenever prompt/messages/viewport/language change.
	S.effect(function()
		local v <const> = vm()
		S.begin_batch()
		local cur_cap <const> = S.untrack(cap_sig)
		if v.btn_count > cur_cap then
			local next_cap = cur_cap
			while next_cap < v.btn_count do
				next_cap = next_cap * 2
			end
			set_cap(next_cap)
		end
		if S.untrack(hide_msgs_sig) then
			set_hide_msgs(false)
		end
		S.end_batch()
	end)

	local ready <const> = S.memo(function()
		return vm().visible and vw() > 0 and vh() > 0 and ctx.mono_font() > 0 and ctx.ui_font() > 0
	end)

	-- Hide history lines strictly from Yoga's actual wrapped layout whenever an inline prompt
	-- overflows max_box_h (zero manual wrap estimation).
	local function on_layout(rects)
		local v <const> = vm()
		if not v.visible or not v.is_inline or v.msg_count == 0 or hide_msgs_sig() then
			return
		end
		local rc <const> = rects.card
		local r_inner <const> = rects.content
		if rc and r_inner and (r_inner.y + r_inner.h + 5) > (rc.y + v.max_box_h) then
			set_hide_msgs(true)
		end
	end

	local function build_view(cap)
		local content_props <const> = {
			id = "content",
			width = "100%",
			flex = "0 0 auto",
			gap = 2,
		}
		for i = 1, MAX_MSGS do
			local idx <const> = i
			content_props[i] = Box {
				id = MSG_IDS[i],
				width = "100%",
				height = S.memo(function()
					local v <const> = vm()
					return (not hide_msgs_sig() and idx <= v.msg_count) and v.msg_hs[idx] or 0
				end),
				display = S.memo(function()
					return (not hide_msgs_sig() and idx <= vm().msg_count) and "flex" or "none"
				end),
			}
		end
		content_props[MAX_MSGS + 1] = Box {
			id = "prompt_box",
			width = "100%",
			height = S.memo(function() return vm().prompt_h end),
			margin = "2 0 2 0",
			display = S.memo(function() return vm().prompt_h > 0 and "flex" or "none" end),
		}

		local btn_row_props <const> = {
			id = "btns",
			width = "100%",
			wrap = "wrap",
			gap = S.memo(function() return vm().btn_gap end),
			margin = "2 0 1 0",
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
		content_props[MAX_MSGS + 2] = Row(btn_row_props)

		return Column {
			width = vw,
			height = vh,
			padding = S.memo(function() return vm().outer_pad end),
			Column {
				id = "card",
				width = "100%",
				maxHeight = S.memo(function() return vm().max_box_h end),
				padding = "5 8 5 8",
				overflow = "hidden",
				Column(content_props),
			},
		}
	end

	local active_dispose = nil
	S.on_cleanup(function()
		if active_dispose then
			active_dispose()
			active_dispose = nil
		end
	end)
	S.effect(function()
		local cap <const> = cap_sig()
		if active_dispose then
			active_dispose()
			active_dispose = nil
		end
		local tree <const>, disp <const> = S.root(function()
			return V.mount(build_view(cap), { ready = ready, on_layout = on_layout })
		end)
		active_dispose = disp
		self._rects = tree.rects
	end)

	self._vm = vm
	self._hide_msgs = hide_msgs_sig
	self._line_text = line_text
	return self
end

return promptbar_mod
