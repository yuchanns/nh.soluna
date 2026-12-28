-- Customizable Bottom Style C Quickbar (stacked cleanly above ActionDock).
-- Binds high-frequency spells, wands, potions, scrolls, food, tools, and live quivered ammo (f)
-- for 1-tap use or 1-tap targeting compass. Auto-hides whenever ActionDock hides or viewport is ultra-short.
-- NEVER steals NetHack 1..5 count keys; hides ALL keyboard shortcuts on touch_ui.
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local string_sub <const> = string.sub
local table_create <const> = table.create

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

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local ALIGN_RV <const> = draw_mod.ALIGN_RV
local pt_in <const> = draw_mod.pt_in

local MAX_SLOTS <const> = 6
local SLOT_IDS <const> = table_create(MAX_SLOTS, 0)
for i = 1, MAX_SLOTS do SLOT_IDS[i] = "qslot_" .. i end

local function short_name(s, max_bytes)
	if not s then return "" end
	-- Strip common verbose prefixes so slots stay concise and readable
	local t = s
	if string_sub(t, 1, 10) == "potion of " then
		t = string_sub(t, 11)
	elseif string_sub(t, 1, 10) == "scroll of " then
		t = string_sub(t, 11)
	elseif string_sub(t, 1, 8) == "wand of " then
		t = string_sub(t, 9)
	elseif string_sub(t, 1, 15) == "scroll labeled " then
		t = string_sub(t, 16)
	end
	if #t > max_bytes then
		return string_sub(t, 1, max_bytes)
	end
	return t
end

local function clone_pins(src)
	local out <const> = table_create(#src, 0)
	for i = 1, #src do
		out[i] = src[i]
	end
	return out
end

local Quickbar <const> = {}
Quickbar.__index = Quickbar

function Quickbar:reset()
	S.begin_batch()
	self._seeded = false
	self._set_pins({})
	self._set_edit_mode(false)
	S.end_batch()
end

function Quickbar:is_spell_pinned(letter)
	local pins <const> = self._pins_sig()
	for i = 1, #pins do
		if pins[i].kind == "spell" and pins[i].letter == letter then
			return true
		end
	end
	return false
end

function Quickbar:is_item_pinned(item)
	if not item then return false end
	local pins <const> = self._pins_sig()
	for i = 1, #pins do
		local p <const> = pins[i]
		if p.kind == "item" and ((p.o_id ~= nil and p.o_id == item.id) or p.letter == item.letter) then
			return true
		end
	end
	return false
end

function Quickbar:toggle_pin_spell(sp)
	if not sp or not sp.letter then return end
	local cur <const> = self._pins_sig()
	local nxt <const> = {}
	local removed = false
	for i = 1, #cur do
		if cur[i].kind == "spell" and cur[i].letter == sp.letter then
			removed = true
		else
			nxt[#nxt + 1] = cur[i]
		end
	end
	if not removed then
		if #nxt >= MAX_SLOTS then
			nxt[#nxt] = nil
		end
		nxt[#nxt + 1] = {
			kind = "spell",
			letter = sp.letter,
			label = sp.name or sp.letter,
		}
	end
	self._seeded = true
	self._set_pins(nxt)
end

function Quickbar:toggle_pin_item(item)
	if not item or not item.letter or not item.primary or item.primary == "" then return end
	local cur <const> = self._pins_sig()
	local nxt <const> = {}
	local removed = false
	for i = 1, #cur do
		local p <const> = cur[i]
		if p.kind == "item" and ((p.o_id ~= nil and p.o_id == item.id) or p.letter == item.letter) then
			removed = true
		else
			nxt[#nxt + 1] = p
		end
	end
	if not removed then
		if #nxt >= MAX_SLOTS then
			nxt[#nxt] = nil
		end
		nxt[#nxt + 1] = {
			kind = "item",
			o_id = item.id,
			letter = item.letter,
			act = item.primary,
			glyph = item.glyph or "*",
			cat = item.cat or 7,
			label = item.name or item.letter,
		}
	end
	self._seeded = true
	self._set_pins(nxt)
end

function Quickbar:remove_pin_index(pin_idx)
	local cur <const> = self._pins_sig()
	if not pin_idx or pin_idx < 1 or pin_idx > #cur then return end
	local nxt <const> = {}
	for i = 1, #cur do
		if i ~= pin_idx then
			nxt[#nxt + 1] = cur[i]
		end
	end
	self._seeded = true
	self._set_pins(nxt)
	if #nxt == 0 then
		self._set_edit_mode(false)
	end
end

function Quickbar:toggle_edit()
	self._set_edit_mode(not self._edit_mode_sig())
end

function Quickbar:close_edit()
	if self._edit_mode_sig() then
		self._set_edit_mode(false)
	end
end

-- Smart one-time starter auto-seed when a fresh game starts so Quickbar is immediately useful
-- without forcing manual setup (player can freely unpin or pin anything afterward).
function Quickbar:sync_snapshot(snap)
	if self._seeded then
		return
	end
	local w <const> = snap and snap.world or nil
	if not w or not w.ready then
		return
	end
	local inv <const> = S.untrack(self._session.inv_sig)
	local sp <const> = S.untrack(self._session.spells_sig)
	local items <const> = inv and inv.items or nil
	local spells <const> = sp and sp.spells or nil
	if not items and not spells then
		return
	end
	self._seeded = true
	local seed <const> = {}
	-- 1. Up to 2 memorized starter spells
	if spells then
		for i = 1, math_min(2, #spells) do
			seed[#seed + 1] = {
				kind = "spell",
				letter = spells[i].letter,
				label = spells[i].name or spells[i].letter,
			}
		end
	end
	-- 2. Useful consumables/wands (1 wand, 1 potion, 1 food ration) up to 4 total starter slots
	if items then
		local wanted_cats <const> = { 5, 3, 6 } -- wand, potion, food
		for ci = 1, #wanted_cats do
			if #seed >= 4 then break end
			local wc <const> = wanted_cats[ci]
			for i = 1, #items do
				local it <const> = items[i]
				if it.cat == wc and it.qb_ok and it.primary and it.primary ~= "" then
					seed[#seed + 1] = {
						kind = "item",
						o_id = it.id,
						letter = it.letter,
						act = it.primary,
						glyph = it.glyph or "*",
						cat = it.cat,
						label = it.name or it.letter,
					}
					break
				end
			end
		end
	end
	if #seed > 0 then
		self._set_pins(clone_pins(seed))
	end
end

function Quickbar:top_y()
	return self.top_y_sig()
end

function Quickbar:is_over(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return false
	end
	return pt_in(x, y, self._rects.bar)
end

function Quickbar:hit_test(x, y)
	local vm <const> = self._vm()
	if not vm.visible then
		return nil
	end
	local r <const> = self._rects
	if not pt_in(x, y, r.bar) then
		return nil
	end
	if vm.show_edit_btn and pt_in(x, y, r.btn_edit) then
		return { kind = "qb_edit" }
	end
	if vm.show_add_btn and pt_in(x, y, r.btn_add) then
		return { kind = "qb_add" }
	end
	for i = 1, vm.slot_count do
		if pt_in(x, y, r[SLOT_IDS[i]]) then
			local s <const> = vm.slots[i]
			if vm.edit_mode and s.pin_idx then
				return { kind = "qb_unpin", pin_idx = s.pin_idx }
			end
			if not vm.can_cmd or not s.usable then
				return { kind = "consume" }
			end
			if s.kind == "spell" then
				return { kind = "cast_spell", letter = s.letter }
			elseif s.kind == "quiver" then
				return { kind = "inv_act", act = "fire", letter = s.letter, count = 0 }
			else
				return { kind = "inv_act", act = s.act, letter = s.letter, count = 0 }
			end
		end
	end
	return { kind = "consume" }
end

function Quickbar:draw(batch, ctx, hover_x, hover_y, ui_font)
	local vm <const> = self._vm()
	if not vm.visible then
		return
	end
	local r <const> = self._rects
	local rb <const> = r.bar
	if not rb or rb.w <= 0 or rb.h <= 0 then
		return
	end

	pui.fill_rect(batch, rb.x - 1, rb.y - 1, rb.w + 2, rb.h + 2, pui.INK)
	pui.fill_rect(batch, rb.x + 1, rb.y + 1, rb.w - 2, rb.h - 2, 0xe4101630)
	pui.outline_rect(batch, rb.x, rb.y, rb.w, rb.h, vm.edit_mode and pui.GOLD_HI or pui.GOLD_DK)

	local edit <const> = vm.edit_mode
	local can_cmd <const> = vm.can_cmd
	for i = 1, vm.slot_count do
		local s <const> = vm.slots[i]
		local rs <const> = r[SLOT_IDS[i]]
		if rs and rs.w > 0 then
			local en <const> = edit and (s.pin_idx ~= nil) or (can_cmd and s.usable)
			local hov <const> = en and pt_in(hover_x, hover_y, rs)
			local fill <const> = edit and s.pin_idx and (hov and 0xf2561c2a or 0xe4361824)
				or (not en and 0xd8101628 or (hov and 0xf22a3a6c or s.bg))
			local rim <const> = edit and s.pin_idx and (hov and pui.CRIMSON or pui.AMBER_RIM)
				or (not en and 0xa038466a or (hov and pui.GOLD_HI or s.rim))

			pui.fill_rect(batch, rs.x - 1, rs.y - 1, rs.w + 2, rs.h + 2, pui.INK)
			pui.fill_rect(batch, rs.x + 1, rs.y + 1, rs.w - 2, rs.h - 2, fill)
			pui.outline_rect(batch, rs.x, rs.y, rs.w, rs.h, rim)

			-- Left icon / glyph badge
			pui.shadow_text(batch, ctx, ui_font, 11, s.badge, rs.x + 3, rs.y, 14, rs.h, en and s.badge_col or pui.MUTED, pui.INK, ALIGN_CV)

			-- Right meta tag (count / MP / charges / × in edit mode)
			local rmeta <const> = (edit and s.pin_idx) and "×" or s.meta
			local meta_w = 0
			if rmeta and rmeta ~= "" then
				meta_w = ctx:ui_text_width(rmeta, 10) + 5
				local mcol <const> = (edit and s.pin_idx) and pui.CRIMSON or (en and s.meta_col or pui.MUTED)
				pui.shadow_text(batch, ctx, ui_font, 10, rmeta, rs.x + rs.w - meta_w - 2, rs.y, meta_w, rs.h, mcol, pui.INK, ALIGN_RV)
			end

			local tx <const> = rs.x + 18
			local tw <const> = math_max(12, rs.w - 24 - meta_w)
			batch:add(matclip.rect(tw, rs.h), tx, rs.y)
			pui.shadow_text(batch, ctx, ui_font, vm.fs, s.title, tx, rs.y, 260, rs.h, en and pui.TXT or pui.MUTED, pui.INK, ALIGN_LV)
			batch:add(matclip.rect())
		end
	end

	if vm.show_add_btn then
		pui.btn(batch, ctx, r.btn_add, "+", hover_x, hover_y, ui_font, 12, "subtle", true, nil)
	end
	if vm.show_edit_btn then
		local re <const> = r.btn_edit
		pui.btn(batch, ctx, re, edit and "OK" or "", hover_x, hover_y, ui_font, 10, edit and "gold" or "subtle", true, nil)
		if not edit and re and re.w > 0 then
			pui.icon_edit(batch, re.x + (re.w // 2), re.y + (re.h // 2), pt_in(hover_x, hover_y, re) and pui.GOLD_HI or pui.SUB)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, prompt, modal_kind_sig, map_open_sig, dock_top_y_sig)
	local self <const> = setmetatable(table_create(0, 10), Quickbar)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local mobile_portrait <const> = layout.mobile_portrait
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local pins_sig <const>, set_pins <const> = S.signal({})
	local edit_mode_sig <const>, set_edit_mode <const> = S.signal(false)
	self._session = session
	self._seeded = false
	self._pins_sig = pins_sig
	self._set_pins = set_pins
	self._edit_mode_sig = edit_mode_sig
	self._set_edit_mode = set_edit_mode

	local vm <const> = S.memo(function()
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local dock_y <const> = dock_top_y_sig()
		local ps <const> = prompt.state_sig()
		local mk <const> = modal_kind_sig()
		local base_vis <const> = (mk == nil)
			and (not map_open_sig())
			and (dock_y ~= nil)
			and (cur_vh >= 290)
			and (not (ps and (ps.is_inline or ps.targeting or ps.kind == "exited")))

		local mp <const> = mobile_portrait()
		local ch <const> = compact_h()
		local touch <const> = touch_ui()
		local can_cmd <const> = prompt.ui_cmd_sig()
		local edit <const> = edit_mode_sig()

		if not base_vis then
			return {
				visible = false, edit_mode = false, can_cmd = false,
				slot_count = 0, slots = {}, slot_h = 26, fs = 11,
				outer_pad = "0 8 60 8", show_edit_btn = false, show_add_btn = false,
			}
		end

		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local hero <const> = w and w.ready and w.hero or nil
		local inv <const> = session.inv_sig()
		local sp_data <const> = session.spells_sig()
		local items <const> = (inv and inv.items) or {}
		local spells <const> = (sp_data and sp_data.spells) or {}
		local pw <const> = (hero and hero.pw) or 0
		local max_vis_slots <const> = (cur_vw < 440) and 3 or MAX_SLOTS

		-- Index live items and spells for O(1) resolution
		local inv_by_id <const> = {}
		local inv_by_let <const> = {}
		for i = 1, #items do
			local it <const> = items[i]
			inv_by_id[it.id] = it
			inv_by_let[it.letter] = it
		end
		local sp_by_let <const> = {}
		for i = 1, #spells do
			sp_by_let[spells[i].letter] = spells[i]
		end

		local slots <const> = table_create(MAX_SLOTS, 0)
		local sn = 0
		local pins <const> = pins_sig()
		local quiver_let <const> = (hero and hero.quiver_letter and hero.quiver_letter ~= "") and hero.quiver_letter or nil
		local quiver_already_pinned = false

		-- Auto-slot 1: live Quiver / Fire if hero has quivered ammo and it isn't manually pinned
		if quiver_let then
			for i = 1, #pins do
				if pins[i].kind == "item" and pins[i].letter == quiver_let then
					quiver_already_pinned = true
					break
				end
			end
			if not quiver_already_pinned and sn < max_vis_slots then
				local qit <const> = inv_by_let[quiver_let]
				local qcnt <const> = qit and qit.quan or 1
				local qmeta <const> = (not touch and not mp)
					and string_format("×%d f", qcnt)
					or string_format("×%d", qcnt)
				sn = sn + 1
				slots[sn] = {
					kind = "quiver",
					letter = quiver_let,
					act = "fire",
					usable = qit ~= nil,
					badge = "»",
					badge_col = pui.CYAN,
					title = short_name(hero.quiver_label ~= "" and hero.quiver_label or lang.t("inv.act.fire"), mp and 10 or 16),
					meta = qmeta,
					meta_col = pui.GOLD_HI,
					bg = 0xeb172a46,
					rim = pui.CYAN_RIM,
					pin_idx = nil,
				}
			end
		end

		-- Resolve user-pinned slots against live inventory & spells
		for i = 1, #pins do
			if sn >= max_vis_slots then break end
			local p <const> = pins[i]
			if p.kind == "spell" then
				local live <const> = sp_by_let[p.letter]
				if live then
					local afford <const> = (not live.gone) and (pw >= live.cost)
					sn = sn + 1
					slots[sn] = {
						kind = "spell",
						letter = live.letter,
						usable = not live.gone,
						badge = "◆",
						badge_col = pui.VIOLET,
						title = short_name(live.name, mp and 10 or 16),
						meta = live.gone and "0" or string_format("%dMP", live.cost),
						meta_col = afford and pui.CYAN or pui.CRIMSON,
						bg = 0xeb201a48,
						rim = afford and pui.VIOLET_RIM or pui.TRIM,
						pin_idx = i,
					}
				end
			elseif p.kind == "item" then
				local live <const> = (p.o_id and inv_by_id[p.o_id]) or inv_by_let[p.letter]
				if live then
					local meta = ""
					local meta_col = pui.FLANK
					if live.is_charges and live.ench_known then
						meta = string_format("%d", live.ench or 0)
						meta_col = (live.ench or 0) > 0 and pui.CYAN or pui.MUTED
					elseif (live.quan or 1) > 1 then
						meta = string_format("×%d", live.quan)
					end
					local act <const> = (live.primary and live.primary ~= "") and live.primary or p.act
					sn = sn + 1
					slots[sn] = {
						kind = "item",
						letter = live.letter,
						act = act,
						usable = (act ~= nil and act ~= ""),
						badge = live.glyph or p.glyph or "*",
						badge_col = (live.cat == 5) and pui.VIOLET or ((live.cat == 3) and pui.CYAN or ((live.cat == 6) and pui.JADE or pui.GOLD_HI)),
						title = short_name(live.name, mp and 10 or 16),
						meta = meta,
						meta_col = meta_col,
						bg = 0xeb1c264a,
						rim = pui.TRIM,
						pin_idx = i,
					}
				end
			end
		end

		if sn == 0 and not edit then
			return {
				visible = false, edit_mode = false, can_cmd = can_cmd,
				slot_count = 0, slots = {}, slot_h = 26, fs = 11,
				outer_pad = "0 8 60 8", show_edit_btn = false, show_add_btn = false,
			}
		end

		local fs <const> = (mp or ch) and 10 or 11
		local slot_h <const> = ch and 24 or (mp and 28 or 26)
		local show_edit_btn <const> = (#pins > 0) or edit
		local show_add_btn <const> = edit and (sn < max_vis_slots)
		local extra_w <const> = (show_edit_btn and 28 or 0) + (show_add_btn and 28 or 0)
		local avail_w <const> = math_max(200, cur_vw - 24 - 12 - extra_w)
		local gap <const> = 4
		local total_w = 0
		for i = 1, sn do
			local s <const> = slots[i]
			local mw <const> = (s.meta and s.meta ~= "") and (ctx:ui_text_width(s.meta, 10) + 6) or 0
			local sw <const> = math_max(mp and 82 or 86, math_min(mp and 112 or 152, 26 + ctx:ui_text_width(s.title, fs) + mw))
			s.w = sw
			total_w = total_w + sw + (i > 1 and gap or 0)
		end
		if sn > 0 and total_w > avail_w then
			local per <const> = math_max(54, (avail_w - gap * (sn - 1)) // sn)
			for i = 1, sn do
				slots[i].w = per
			end
		end

		local bot_pad <const> = math_max(8, cur_vh - dock_y + 4)
		local outer_pad <const> = string_format("0 8 %d 8", bot_pad)

		return {
			visible = true,
			edit_mode = edit,
			can_cmd = can_cmd,
			slot_count = sn,
			slots = slots,
			slot_h = slot_h,
			fs = fs,
			outer_pad = outer_pad,
			show_edit_btn = show_edit_btn,
			show_add_btn = show_add_btn,
		}
	end)

	local ready <const> = S.memo(function()
		return vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)

	local bar_children <const> = {
		id = "bar",
		padding = "4 5 4 5",
		gap = 4,
		alignItems = "center",
		display = S.memo(function() return vm().visible and "flex" or "none" end),
	}
	for i = 1, MAX_SLOTS do
		local idx <const> = i
		bar_children[i] = Box {
			id = SLOT_IDS[i],
			width = S.memo(function()
				local v <const> = vm()
				return idx <= v.slot_count and v.slots[idx].w or 0
			end),
			height = S.memo(function() return vm().slot_h end),
			display = S.memo(function() return idx <= vm().slot_count and "flex" or "none" end),
		}
	end
	bar_children[#bar_children + 1] = Box {
		id = "btn_add",
		width = 24,
		height = S.memo(function() return vm().slot_h end),
		display = S.memo(function() return (vm().visible and vm().show_add_btn) and "flex" or "none" end),
	}
	bar_children[#bar_children + 1] = Box {
		id = "btn_edit",
		width = 24,
		height = S.memo(function() return vm().slot_h end),
		display = S.memo(function() return (vm().visible and vm().show_edit_btn) and "flex" or "none" end),
	}

	local view <const> = Column {
		width = vw,
		height = vh,
		justify = "flex-end",
		alignItems = "center",
		padding = S.memo(function() return vm().outer_pad end),
		Row(bar_children),
	}

	local tree <const> = V.mount(view, { ready = ready })
	local top_y_sig <const> = S.memo(function()
		local _ <const> = tree.layout_ver()
		local v <const> = vm()
		if not v.visible then
			return nil
		end
		local rb <const> = tree.rects.bar
		return (rb and rb.h > 0) and rb.y or nil
	end)

	self._vm = vm
	self._rects = tree.rects
	self.top_y_sig = top_y_sig
	return self
end

return mod
