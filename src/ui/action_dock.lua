-- Unified Plan A Bottom ActionDock across all 4 viewports:
--   - Desktop 1280x720: Single-row [Bag][Spells][Actions][Sheet] | 5 40x40 quickslots + [Edit] | [Swap][Wait][Search][Crimson Primary]
--   - Mobile Portrait 390x844 & Safari 390x664: Compact 2-tier thumb dock:
--       Tier 1: 4 36x36 quickslots (xN / Nmp tags, ZERO 1..4 digits!) + [Bag][Spells][Actions][Edit]
--       Tier 2: [Swap][Wait][Search][flex:1 Crimson Context Primary]
--   - Mobile Landscape 844x390: Compact single-row dock leaving >80% playable viewport.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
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
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local MAX_SLOTS <const> = 5
local SLOT_IDS <const> = { "qslot_1", "qslot_2", "qslot_3", "qslot_4", "qslot_5" }
local KEY_LABELS <const> = { "1", "2", "3", "4", "5" }

-- Underfoot kind constants matching clibs/nhbridge/nh_runtime.h NHRT_UF_*
local UF_ITEM        <const> = 1
local UF_STAIRS_DOWN <const> = 2
local UF_STAIRS_UP   <const> = 3
local UF_FOUNTAIN    <const> = 4
local UF_ALTAR       <const> = 5
local UF_SINK        <const> = 6
local UF_THRONE      <const> = 7
local UF_CHEST       <const> = 8
local UF_UNPAID      <const> = 9

local ActionDock <const> = {}
ActionDock.__index = ActionDock

function ActionDock:dock_height()
	local r <const> = self._rects
	if r and r.dock and r.dock.h > 0 then
		return r.dock.h + (self._layout.compact() and 8 or 12)
	end
	return 60
end

function ActionDock:is_over(x, y)
	return pt_in(x, y, self._rects.dock)
end

function ActionDock:hit_test(x, y)
	local r <const> = self._rects
	if not pt_in(x, y, r.dock) then
		return nil
	end
	if pt_in(x, y, r.btn_bag) then return "open_bag" end
	if pt_in(x, y, r.btn_spell) then return "open_spells" end
	if pt_in(x, y, r.btn_act) then return "open_actions" end
	if pt_in(x, y, r.btn_sheet) then return "open_sheet" end
	if pt_in(x, y, r.btn_edit) then return "toggle_qedit" end
	if pt_in(x, y, r.btn_swap) then return "swap_weapon" end
	if pt_in(x, y, r.btn_wait) then return "wait_turn" end
	if pt_in(x, y, r.btn_search) then return "search_area" end
	if pt_in(x, y, r.btn_primary) then return "primary_action", self._vm().prim_action end
	local cnt <const> = self._slot_count()
	for i = 1, cnt do
		if pt_in(x, y, r[SLOT_IDS[i]]) then
			return "quickslot", i
		end
	end
	return "consume"
end

function ActionDock:draw(batch, ctx, hover_x, hover_y, ui_font)
	local r <const> = self._rects
	local vm <const> = self._vm()
	if not vm.ready or not r.dock or r.dock.w <= 0 then
		return
	end

	local rd <const> = r.dock
	pui.indigo_panel(batch, rd.x, rd.y, rd.w, rd.h, not vm.compact, false)

	local touch <const> = self._layout.touch_ui()
	local portrait <const> = self._layout.is_portrait()
	local land_mob <const> = self._layout.is_landscape_mobile()
	local qedit <const> = self._quickbar.edit_sig()
	local qsel <const> = self._quickbar.sel_slot_sig()
	local resolved <const> = self._quickbar.resolved_sig()
	local active_drawer <const> = self._active_drawer_sig()

	-- Drawer tabs: Bag / Spells / Actions (/ Sheet on desktop)
	local compact_ico <const> = portrait or land_mob or (self._layout.vw_sig() < 360)
	if compact_ico then
		pui.icon_btn(batch, r.btn_bag, "bag", false, pt_in(hover_x, hover_y, r.btn_bag), active_drawer == "bag", false)
		pui.icon_btn(batch, r.btn_spell, "spell", false, pt_in(hover_x, hover_y, r.btn_spell), active_drawer == "spells", false)
		pui.icon_btn(batch, r.btn_act, "action", false, pt_in(hover_x, hover_y, r.btn_act), active_drawer == "actions", false)
	else
		pui.btn(batch, ctx, ui_font, 11, r.btn_bag, vm.lbl_bag, false, pt_in(hover_x, hover_y, r.btn_bag), active_drawer == "bag", false, "bag")
		pui.btn(batch, ctx, ui_font, 11, r.btn_spell, vm.lbl_spell, false, pt_in(hover_x, hover_y, r.btn_spell), active_drawer == "spells", false, "spell")
		pui.btn(batch, ctx, ui_font, 11, r.btn_act, vm.lbl_act, false, pt_in(hover_x, hover_y, r.btn_act), active_drawer == "actions", false, "action")
		pui.btn(batch, ctx, ui_font, 11, r.btn_sheet, vm.lbl_sheet, false, pt_in(hover_x, hover_y, r.btn_sheet), active_drawer == "sheet", false, "hero")
	end

	-- Quickslots (4 on mobile, 5 on desktop) — ZERO 1..5 digits on touch_ui!
	local cnt <const> = self._slot_count()
	for i = 1, cnt do
		local rs <const> = r[SLOT_IDS[i]]
		if rs and rs.w > 0 then
			local sl <const> = resolved and resolved[i]
			local hov <const> = pt_in(hover_x, hover_y, rs)
			local is_sel <const> = qedit and qsel == i
			local bg <const> = is_sel and 0xff364a8a or (hov and pui.SEC_HOV or pui.TROUGH)
			local rim <const> = is_sel and pui.GOLD_HI or (qedit and pui.AMBER or (hov and pui.GOLD_HI or (sl and pui.GOLD_DK or pui.TRIM)))
			batch:add(quad(rs.w, rs.h, bg), rs.x, rs.y)
			draw_mod.border(batch, rs.x, rs.y, rs.w, rs.h, rim)
			if sl then
				local sl_alpha = nil
				if not sl.enabled then sl_alpha = 0x60 end
				icons.draw(batch, sl.icon, rs.x, rs.y, rs.w, rs.h, 1, sl_alpha)
				if sl.tag then
					local tcol <const> = sl.is_mp and pui.CYAN or pui.GOLD_HI
					pui.shadow_text(batch, ctx, ui_font, 9, sl.tag, rs.x + 2, rs.y + rs.h - 12, rs.w - 4, 11, tcol, pui.INK, ALIGN_RV)
				end
			elseif qedit then
				icons.draw_mask(batch, "plus", rs.x, rs.y, rs.w, rs.h, pui.SUB, pui.INK, 1)
			end
			-- Desktop-only subtle key digit in top-left corner (STRICTLY omitted on touch_ui!)
			if not touch and not qedit then
				pui.shadow_text(batch, ctx, ui_font, 9, KEY_LABELS[i], rs.x + 3, rs.y + 1, 10, 10, pui.DIM, pui.INK, draw_mod.ALIGN_LV)
			end
		end
	end

	-- Edit pin button
	if r.btn_edit and r.btn_edit.w > 0 then
		pui.icon_btn(batch, r.btn_edit, qedit and "check" or "edit", true,
			pt_in(hover_x, hover_y, r.btn_edit), qedit, false, qedit and pui.JADE or pui.GOLD)
	end

	-- Tactical buttons: Swap Weapon, Wait, Search, Crimson Context Primary
	if r.btn_swap and r.btn_swap.w > 0 then
		pui.icon_btn(batch, r.btn_swap, "swap", false, pt_in(hover_x, hover_y, r.btn_swap), false, false)
	end
	if r.btn_wait and r.btn_wait.w > 0 then
		if compact_ico then
			pui.icon_btn(batch, r.btn_wait, "wait", false, pt_in(hover_x, hover_y, r.btn_wait), false, false)
		else
			pui.btn(batch, ctx, ui_font, 11, r.btn_wait, vm.lbl_wait, false, pt_in(hover_x, hover_y, r.btn_wait), false, false, "wait")
		end
	end
	if r.btn_search and r.btn_search.w > 0 then
		if compact_ico then
			pui.icon_btn(batch, r.btn_search, "search", false, pt_in(hover_x, hover_y, r.btn_search), false, false)
		else
			pui.btn(batch, ctx, ui_font, 11, r.btn_search, vm.lbl_search, false, pt_in(hover_x, hover_y, r.btn_search), false, false, "search")
		end
	end
	if r.btn_primary and r.btn_primary.w > 0 then
		pui.btn(batch, ctx, ui_font, portrait and 12 or 12, r.btn_primary, vm.prim_label, true,
			pt_in(hover_x, hover_y, r.btn_primary), false, false, vm.prim_icon)
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, quickbar, active_drawer_sig)
	local self <const> = setmetatable(table_create(0, 8), ActionDock)
	self._layout = layout
	self._quickbar = quickbar
	self._active_drawer_sig = active_drawer_sig

	local uf_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world
		local h <const> = w and w.ready and w.hero or nil
		if not h then return nil end
		return {
			kind = h.uf_kind or 0,
			count = h.uf_count or 0,
		}
	end)

	local slot_count <const> = S.memo(function()
		return layout.compact() and 4 or 5
	end)
	self._slot_count = slot_count

	local vm <const> = S.memo(function()
		local uf <const> = uf_sig()
		local compact <const> = layout.compact()
		local _ <const> = lang.current()
		if not uf then
			return { ready = false, compact = compact }
		end
		local k <const> = uf.kind
		local prim_label, prim_icon, prim_action
		if k == UF_UNPAID then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_pay"), "coin", "pay"
		elseif k == UF_CHEST then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_loot"), "chest", "loot"
		elseif k == UF_ITEM then
			prim_label = uf.count > 1 and lang.t("hud.prim_pickup_n", { n = uf.count }) or lang.t("hud.prim_pickup")
			prim_icon, prim_action = "bag", "pickup"
		elseif k == UF_STAIRS_DOWN then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_down"), "stairs_down", "down"
		elseif k == UF_STAIRS_UP then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_up"), "stairs_up", "up"
		elseif k == UF_FOUNTAIN or k == UF_SINK then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_drink"), "fountain", "drink"
		elseif k == UF_ALTAR then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_pray"), "altar", "pray"
		elseif k == UF_THRONE then
			prim_label, prim_icon, prim_action = lang.t("hud.prim_sit"), "hero", "sit"
		else
			prim_label, prim_icon, prim_action = lang.t("hud.prim_inspect"), "eye", "look"
		end

		return {
			ready = true,
			compact = compact,
			lbl_bag = lang.t("hud.dock_bag"),
			lbl_spell = lang.t("hud.dock_spell"),
			lbl_act = lang.t("hud.dock_act"),
			lbl_sheet = lang.t("hud.dock_log"),
			lbl_wait = lang.t("hud.dock_wait"),
			lbl_search = lang.t("hud.dock_search"),
			prim_label = prim_label,
			prim_icon = prim_icon,
			prim_action = prim_action,
		}
	end)
	self._vm = vm

	local is_port <const> = layout.is_portrait
	local is_land_mob <const> = layout.is_landscape_mobile
	local is_tiny <const> = S.memo(function() return layout.vw_sig() < 360 end)
	local qsz <const> = S.memo(function()
		if is_tiny() then return 28 end
		if is_port() then return 36 end
		if is_land_mob() then return 32 end
		return 40
	end)

	local qnodes <const> = table_create(MAX_SLOTS, 0)
	for i = 1, MAX_SLOTS do
		local idx <const> = i
		qnodes[i] = Box {
			id = SLOT_IDS[i],
			width = qsz,
			height = qsz,
			display = S.memo(function() return idx <= slot_count() and "flex" or "none" end),
		}
	end

	-- Adaptive Yoga tree: switches seamlessly between Desktop single-row, Mobile Portrait 2-tier,
	-- and Mobile Landscape compact single-row with zero manual pixel coordinates!
	local view <const> = Box {
		width = layout.vw_sig,
		height = layout.vh_sig,
		Column {
			position = "absolute",
			left = 0,
			bottom = S.memo(function() return layout.compact() and 6 or 12 end),
			width = layout.vw_sig,
			alignItems = "center",
			Column {
				id = "dock",
			width = S.memo(function()
				if is_tiny() then return math_max(280, layout.vw_sig() - 8) end
				if is_port() then return math_min(374, layout.vw_sig() - 12) end
				if is_land_mob() then return math_min(580, layout.vw_sig() - 24) end
				return math_min(820, layout.vw_sig() - 32)
			end),
			padding = S.memo(function() return is_tiny() and "3 4 3 4" or (layout.compact() and "5 6 5 6" or "6 8 6 8") end),
			gap = S.memo(function() return is_port() and (is_tiny() and 3 or 5) or 0 end),
			-- Row 1 (Desktop: full single row; Mobile Portrait: Tier 1 quickslots + tabs; Mobile Landscape: full single row)
			Row {
				width = "100%",
				height = S.memo(function() return is_tiny() and 28 or (is_port() and 36 or (is_land_mob() and 34 or 40)) end),
				alignItems = "center",
				justify = "space-between",
				gap = S.memo(function() return is_tiny() and 2 or 4 end),
				-- Desktop/Landscape left tabs
				Row {
					gap = S.memo(function() return is_tiny() and 2 or 4 end),
					height = "100%",
					alignItems = "center",
					Box { id = "btn_bag", width = S.memo(function() return is_tiny() and 26 or (is_port() and 34 or (is_land_mob() and 32 or 62)) end), height = "100%" },
					Box { id = "btn_spell", width = S.memo(function() return is_tiny() and 26 or (is_port() and 34 or (is_land_mob() and 32 or 62)) end), height = "100%" },
					Box { id = "btn_act", width = S.memo(function() return is_tiny() and 26 or (is_port() and 34 or (is_land_mob() and 32 or 62)) end), height = "100%" },
					Box {
						id = "btn_sheet",
						width = 62,
						height = "100%",
						display = S.memo(function() return layout.compact() and "none" or "flex" end),
					},
				},
				-- Quickslots + Edit
				Row {
					gap = S.memo(function() return is_tiny() and 2 or 4 end),
					height = "100%",
					alignItems = "center",
					qnodes[1], qnodes[2], qnodes[3], qnodes[4], qnodes[5],
					Box { id = "btn_edit", width = S.memo(function() return is_tiny() and 22 or (is_port() and 28 or 26) end), height = "100%" },
				},
				-- Desktop/Landscape right tactical cluster (hidden here on Portrait, shown in Tier 2 below)
				Row {
					gap = S.memo(function() return is_tiny() and 2 or 4 end),
					height = "100%",
					alignItems = "center",
					display = S.memo(function() return (is_port() or is_tiny()) and "none" or "flex" end),
					Box { id = "btn_swap", width = S.memo(function() return is_land_mob() and 32 or 0 end), height = "100%", display = S.memo(function() return is_land_mob() and "flex" or "none" end) },
					Box { id = "btn_wait", width = S.memo(function() return is_land_mob() and 32 or 60 end), height = "100%" },
					Box { id = "btn_search", width = S.memo(function() return is_land_mob() and 32 or 60 end), height = "100%" },
					Box { id = "btn_primary", width = S.memo(function() return is_land_mob() and 96 or 106 end), height = "100%" },
				},
			},
			-- Row 2 (Mobile Portrait & Tiny <360px: Tier 2 [Swap][Wait][Search][flex:1 Crimson Primary])
			Row {
				width = "100%",
				height = S.memo(function() return is_tiny() and 28 or 36 end),
				gap = S.memo(function() return is_tiny() and 3 or 5 end),
				alignItems = "center",
				display = S.memo(function() return (is_port() or is_tiny()) and "flex" or "none" end),
				Box { id = "m_swap", width = S.memo(function() return is_tiny() and 30 or 40 end), height = "100%" },
				Box { id = "m_wait", width = S.memo(function() return is_tiny() and 34 or 44 end), height = "100%" },
				Box { id = "m_search", width = S.memo(function() return is_tiny() and 34 or 44 end), height = "100%" },
				Box { id = "m_primary", flex = 1, height = "100%" },
			},
		},
		},
	}

	local ready <const> = S.memo(function()
		return vm().ready and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })

	-- Alias portrait Tier 2 rects cleanly into the same lookup names used by hit_test/draw!
	local raw_rects <const> = tree.rects
	self._rects = setmetatable({}, {
		__index = function(_, k)
			if is_port() or is_tiny() then
				if k == "btn_swap" then return raw_rects.m_swap end
				if k == "btn_wait" then return raw_rects.m_wait end
				if k == "btn_search" then return raw_rects.m_search end
				if k == "btn_primary" then return raw_rects.m_primary end
			end
			return raw_rects[k]
		end,
	})
	return self
end

return mod
