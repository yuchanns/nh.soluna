-- Bottom-Center Plan A Action Dock (Desktop 1-row / Mobile Portrait 2x3 thumb grid).
-- Dynamically adapts its Cinnabar-Gold Primary Context Button to world.underfoot_kind,
-- hides all keyboard shortcut tags on touch_ui, and yields cleanly to blocking inline prompts.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create

local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in

local SLOT_IDS <const> = { "btn_wait", "btn_search", "btn_primary", "btn_bag", "btn_spell", "btn_actions" }

local function resolve_primary_action(world)
	local uk <const> = world and world.underfoot_kind or "none"
	local cnt <const> = world and world.underfoot_count or 0
	local ulabel <const> = (world and world.underfoot_label and world.underfoot_label ~= "") and world.underfoot_label or nil

	if uk == "item" then
		local lbl <const> = (cnt > 1) and lang.t("hud.act.pickup_n", { n = cnt }) or lang.t("hud.act.pickup")
		local pill <const> = (cnt > 1 and ulabel) and string_format("%s (+%d)", ulabel, cnt - 1) or ulabel
		return lbl, ",", "act_pickup", pill
	elseif uk == "container" then
		return lang.t("hud.act.loot"), nil, "act_loot", ulabel
	elseif uk == "stairs_up" then
		return lang.t("hud.act.stairs_up"), "<", "act_stairs_up", nil
	elseif uk == "stairs_down" then
		return lang.t("hud.act.stairs_down"), ">", "act_stairs_down", nil
	elseif uk == "shop_pay" then
		return lang.t("hud.act.pay"), "p", "act_pay", nil
	elseif uk == "fountain" or uk == "sink" then
		return lang.t("hud.act.drink"), "q", "act_drink", nil
	elseif uk == "altar" then
		return lang.t("hud.act.offer"), nil, "act_offer", nil
	elseif uk == "throne" then
		return lang.t("hud.act.sit"), nil, "act_sit", nil
	elseif uk == "trap" then
		return lang.t("hud.act.untrap"), nil, "act_untrap", nil
	end
	return lang.t("hud.act.examine"), ";", "act_examine", nil
end

local ActionDock <const> = {}
ActionDock.__index = ActionDock

function ActionDock:top_y()
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if vm.pill_text and r.underfoot_pill and r.underfoot_pill.h > 0 then
		return r.underfoot_pill.y
	end
	return r.dock and r.dock.y or nil
end

function ActionDock:is_over(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return false
	end
	local r <const> = self._rects
	return pt_in(x, y, r.dock) or (vm.pill_text ~= nil and pt_in(x, y, r.underfoot_pill))
end

function ActionDock:hit_test(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not vm.can_cmd then
		return self:is_over(x, y) and "consume" or nil
	end
	for i = 1, 6 do
		if pt_in(x, y, r[SLOT_IDS[i]]) then
			return vm.slots[i].action
		end
	end
	if vm.pill_text ~= nil and pt_in(x, y, r.underfoot_pill) then
		return vm.slots[3].action
	end
	if pt_in(x, y, r.dock) then
		return "consume"
	end
	return nil
end

function ActionDock:draw(batch, ctx, hover_x, hover_y, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rd <const> = r.dock
	if not rd or rd.w <= 0 then
		return
	end

	-- Optional underfoot item caption pill right above dock
	if vm.pill_text then
		local rp <const> = r.underfoot_pill
		if rp and rp.w > 0 then
			local hov <const> = vm.can_cmd and pt_in(hover_x, hover_y, rp)
			pui.fill_rect(batch, rp.x - 1, rp.y - 1, rp.w + 2, rp.h + 2, pui.INK)
			pui.fill_rect(batch, rp.x + 1, rp.y + 1, rp.w - 2, rp.h - 2, pui.BODY)
			pui.outline_rect(batch, rp.x, rp.y, rp.w, rp.h, hov and pui.GOLD_HI or pui.GOLD)
			pui.shadow_text(batch, ctx, ui_font, 11, vm.pill_text, rp.x + 8, rp.y, rp.w - 16, rp.h, pui.GOLD_HI, pui.INK, ALIGN_CV)
		end
	end

	pui.indigo_panel(batch, rd.x, rd.y, rd.w, rd.h, true, false)
	local slots <const> = vm.slots
	local fs <const> = vm.fs
	local en <const> = vm.can_cmd
	for i = 1, 6 do
		local s <const> = slots[i]
		pui.btn(batch, ctx, r[SLOT_IDS[i]], s.label, hover_x, hover_y, ui_font, fs, s.style, en, s.hotkey)
	end
end

local function opt_hk(touch, k)
	return (not touch) and k or nil
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, modal_kind_sig, map_open_sig)
	local self <const> = setmetatable(table_create(0, 6), ActionDock)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local mobile_portrait <const> = layout.mobile_portrait
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	-- Decouple ActionDock from raw snap_sig & prompt.state_sig so idle/orbit 2 Hz ticks
	-- never rebuild button widths or trigger Yoga prop checks when underfoot state is unchanged.
	local prompt_blocks_sig <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		return (ps ~= nil and (ps.is_inline or ps.targeting or ps.kind == "exited")) and true or false
	end)
	local dock_world_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		if not w or not w.ready then
			return ""
		end
		local hs <const> = (w.hero and w.hero.has_spells == true) and 1 or 0
		return string_format("%s|%d|%s|%d", w.underfoot_kind or "none", w.underfoot_count or 0, w.underfoot_label or "", hs)
	end)

	local vm <const> = S.memo(function()
		local mk <const> = modal_kind_sig()
		local visible <const> = (mk == nil)
			and (not map_open_sig())
			and (not prompt_blocks_sig())

		local mp <const> = mobile_portrait()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local ui_cmd <const> = prompt.ui_cmd_sig()
		local _ <const> = dock_world_sig()
		local snap <const> = S.untrack(session.snap_sig)
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local has_spells <const> = hero and hero.has_spells == true

		local prim_lbl <const>, prim_key <const>, prim_act <const>, pill_text <const> = resolve_primary_action(w)

		local fs = (mp or ch) and 12 or 13
		local btn_h <const> = mp and 38 or (ch and 30 or 36)
		local dock_gap <const> = mp and 5 or (ch and 4 or 6)
		local outer_pad <const> = ch and "0 8 8 8" or (mp and "0 8 10 8" or "0 12 12 12")

		local slots <const> = {
			{ label = lang.t("hud.dock.wait"),    hotkey = opt_hk(touch, "."),      action = "act_wait",    style = "indigo" },
			{ label = lang.t("hud.dock.search"),  hotkey = opt_hk(touch, "s"),      action = "act_search",  style = "indigo" },
			{ label = prim_lbl,                   hotkey = opt_hk(touch, prim_key), action = prim_act,      style = "primary" },
			{ label = lang.t("hud.dock.bag"),     hotkey = opt_hk(touch, "i"),      action = "act_bag",     style = "indigo" },
			{ label = lang.t("hud.dock.spell"),   hotkey = opt_hk(touch, "Z"),      action = "act_spell",   style = has_spells and "gold" or "indigo" },
			{ label = lang.t("hud.dock.actions"), hotkey = opt_hk(touch, "#"),      action = "act_actions", style = "indigo" },
		}

		local cur_vw <const> = vw()
		local btn_ws <const> = table_create(6, 0)
		local dock_w
		if mp then
			dock_w = math_max(260, math_min(368, cur_vw - 16))
			local cell_w <const> = (dock_w - 14 - dock_gap * 2) // 3
			for i = 1, 6 do
				btn_ws[i] = cell_w
			end
		else
			local total_w = 16 + dock_gap * 5
			for i = 1, 6 do
				local min_w <const> = (i == 3) and (ch and 76 or 92) or (ch and 54 or 66)
				local bw <const> = math_max(min_w, ctx:ui_text_width(slots[i].label, fs) + (touch and 18 or 24))
				btn_ws[i] = bw
				total_w = total_w + bw
			end
			local max_dock <const> = math_max(280, cur_vw - 20)
			if total_w > max_dock then
				local scale <const> = (max_dock - 16 - dock_gap * 5) / (total_w - 16 - dock_gap * 5)
				total_w = 16 + dock_gap * 5
				local tight = false
				for i = 1, 6 do
					local bw <const> = math_max(42, (btn_ws[i] * scale) // 1)
					btn_ws[i] = bw
					total_w = total_w + bw
					if (not tight) and ctx:ui_text_width(slots[i].label, fs) > bw - 4 then
						tight = true
					end
				end
				if tight then
					fs = 10
				end
			end
			dock_w = total_w
		end

		local pill_w = 0
		if pill_text then
			pill_w = math_min(cur_vw - 24, math_max(84, ctx:ui_text_width(pill_text, 11) + 20))
		end

		return {
			visible = visible,
			mp = mp,
			fs = fs,
			btn_h = btn_h,
			dock_gap = dock_gap,
			dock_w = dock_w,
			outer_pad = outer_pad,
			can_cmd = ui_cmd,
			slots = slots,
			btn_ws = btn_ws,
			pill_text = pill_text,
			pill_w = pill_w,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	-- Reactive single-row vs 2x3 portrait dock using Yoga flex wrap with explicit computed widths
	local dock_children <const> = {
		id = "dock",
		width = S.memo(function() return vm().dock_w end),
		padding = "6 7 6 7",
		wrap = "wrap",
		gap = S.memo(function() return vm().dock_gap end),
		justify = "center",
		alignItems = "center",
		display = S.memo(function() return vm().visible and "flex" or "none" end),
	}
	for i = 1, 6 do
		local idx <const> = i
		dock_children[i] = Box {
			id = SLOT_IDS[i],
			width = S.memo(function() return vm().btn_ws[idx] end),
			height = S.memo(function() return vm().btn_h end),
		}
	end

	local view <const> = Column {
		width = vw,
		height = vh,
		justify = "flex-end",
		alignItems = "center",
		padding = S.memo(function() return vm().outer_pad end),
		gap = 4,
		Box {
			id = "underfoot_pill",
			width = S.memo(function() return vm().pill_w end),
			height = 22,
			display = S.memo(function() return (vm().visible and vm().pill_text ~= nil) and "flex" or "none" end),
		},
		Row(dock_children),
	}

	local tree <const> = V.mount(view, { ready = ready })
	local top_y_sig <const> = S.memo(function()
		local _ <const> = tree.layout_ver()
		local v <const> = vm()
		if not v.visible then
			return nil
		end
		local r <const> = tree.rects
		if v.pill_text and r.underfoot_pill and r.underfoot_pill.h > 0 then
			return r.underfoot_pill.y
		end
		return r.dock and r.dock.y or nil
	end)
	self._vm = vm
	self._rects = tree.rects
	self.top_y_sig = top_y_sig
	return self
end

return mod
