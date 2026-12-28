-- Customizable Bottom Style C Quickbar (stacked cleanly above ActionDock).
-- Binds high-frequency spells (strictly by stable sp_id), items (strictly by stable o_id),
-- and live quivered ammo (f) for 1-tap use or targeting compass. Paginates cleanly on narrow
-- mobile portrait viewports so all pinned slots remain reachable and editable.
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

-- Action bit indices matching enum nhrt_inv_action (clibs/nhbridge/nh_runtime.h)
-- for every primary action that pick_primary_item_action() allows on the Quickbar.
local ACT_BIT <const> = {
	apply = 2,
	eat = 7,
	fire = 9,
	quaff = 15,
	read = 17,
	invoke = 23,
	wield = 24,
	swapwep = 26,
	zap = 28,
}

local function short_name(s, max_bytes)
	if not s then return "" end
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

local Quickbar <const> = {}
Quickbar.__index = Quickbar

function Quickbar:reset()
	S.begin_batch()
	self._seeded = false
	self._last_prune_inv_ver = -1
	self._last_prune_sp_ver = -1
	self._set_pins({})
	self._set_edit_mode(false)
	self._set_page(0)
	S.end_batch()
end

function Quickbar:is_full()
	return #self._pins_sig() >= MAX_SLOTS
end

function Quickbar:is_spell_pinned(sp_id)
	if not sp_id then return false end
	local pins <const> = self._pins_sig()
	for i = 1, #pins do
		if pins[i].kind == "spell" and pins[i].sp_id == sp_id then
			return true
		end
	end
	return false
end

function Quickbar:is_item_pinned(item)
	if not item or item.id == nil then return false end
	local pins <const> = self._pins_sig()
	for i = 1, #pins do
		local p <const> = pins[i]
		if p.kind == "item" and p.o_id == item.id then
			return true
		end
	end
	return false
end

local function toggle_pin_entry(self, kind, id_field, id_val, new_entry)
	local cur <const> = self._pins_sig()
	local nxt <const> = table_create(#cur + 1, 0)
	local removed = false
	for i = 1, #cur do
		local p <const> = cur[i]
		if p.kind == kind and p[id_field] == id_val then
			removed = true
		else
			nxt[#nxt + 1] = p
		end
	end
	if not removed then
		if not new_entry or #nxt >= MAX_SLOTS then
			return false
		end
		nxt[#nxt + 1] = new_entry
	end
	self._seeded = true
	S.begin_batch()
	self._set_pins(nxt)
	if not removed then
		-- Clamped to page_count - 1 by vm() once the quickbar is visible again
		self._set_page(MAX_SLOTS)
	end
	S.end_batch()
	return true
end

function Quickbar:toggle_pin_spell(sp)
	if not sp or sp.id == nil then return false end
	return toggle_pin_entry(self, "spell", "sp_id", sp.id, {
		kind = "spell",
		sp_id = sp.id,
	})
end

function Quickbar:toggle_pin_item(item)
	if not item or item.id == nil then return false end
	if self:is_item_pinned(item) then
		return toggle_pin_entry(self, "item", "o_id", item.id, nil)
	end
	if not item.qb_ok or not item.primary or item.primary == "" then return false end
	return toggle_pin_entry(self, "item", "o_id", item.id, {
		kind = "item",
		o_id = item.id,
		act = item.primary,
	})
end

function Quickbar:remove_pin_index(pin_idx)
	local cur <const> = self._pins_sig()
	if not pin_idx or pin_idx < 1 or pin_idx > #cur then return end
	local nxt <const> = table_create(#cur - 1, 0)
	for i = 1, #cur do
		if i ~= pin_idx then
			nxt[#nxt + 1] = cur[i]
		end
	end
	self._seeded = true
	S.begin_batch()
	self._set_pins(nxt)
	if #nxt == 0 then
		self._set_edit_mode(false)
		self._set_page(0)
	end
	S.end_batch()
end

function Quickbar:step_page(delta)
	local vm <const> = self._vm()
	if not vm.visible or vm.page_count <= 1 then
		return
	end
	local nxt <const> = math_max(0, math_min(vm.page_count - 1, vm.page + delta))
	if nxt ~= vm.page then
		self._set_page(nxt)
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

-- Smart one-time starter auto-seed when a fresh game starts, plus automatic pruning of
-- vanished item/spell pins whenever inventory/spellbook versions advance.
function Quickbar:sync_snapshot(snap)
	local w <const> = snap and snap.world or nil
	if not w or not w.ready then
		return
	end
	local inv <const> = S.untrack(self._session.inv_sig)
	local sp <const> = S.untrack(self._session.spells_sig)
	local items <const> = inv and inv.items or nil
	local spells <const> = sp and sp.spells or nil

	if not self._seeded then
		if not items and not spells then
			return
		end
		self._seeded = true
		self._last_prune_inv_ver = inv and inv.ver or -1
		self._last_prune_sp_ver = sp and sp.ver or -1
		local seed <const> = table_create(4, 0)
		-- 1. Up to 2 memorized starter spells (bound strictly by stable sp_id)
		if spells then
			for i = 1, math_min(2, #spells) do
				if spells[i].id ~= nil then
					seed[#seed + 1] = {
						kind = "spell",
						sp_id = spells[i].id,
					}
				end
			end
		end
		-- 2. Useful consumables/wands (1 wand, 1 potion, 1 food ration) up to 4 total starter slots
		if items then
			local wanted_cats <const> = { 5, 3, 6 }
			for ci = 1, #wanted_cats do
				if #seed >= 4 then break end
				local wc <const> = wanted_cats[ci]
				for i = 1, #items do
					local it <const> = items[i]
					if it.cat == wc and it.qb_ok and it.id ~= nil and it.primary and it.primary ~= "" and it.primary ~= "fire" then
						seed[#seed + 1] = {
							kind = "item",
							o_id = it.id,
							act = it.primary,
						}
						break
					end
				end
			end
		end
		if #seed > 0 then
			self._set_pins(seed)
		end
		return
	end

	-- Prune vanished pins strictly by stable o_id / sp_id when inventory or spells change
	local iv <const> = inv and inv.ver or -1
	local sv <const> = sp and sp.ver or -1
	if iv == self._last_prune_inv_ver and sv == self._last_prune_sp_ver then
		return
	end
	self._last_prune_inv_ver = iv
	self._last_prune_sp_ver = sv
	local cur <const> = S.untrack(self._pins_sig)
	if #cur == 0 then
		return
	end
	local inv_idx <const> = S.untrack(self._inv_index_sig)
	local sp_idx <const> = S.untrack(self._sp_index_sig)
	local kept = nil
	for i = 1, #cur do
		local p <const> = cur[i]
		local alive <const> = (p.kind == "spell" and p.sp_id ~= nil and sp_idx.by_id[p.sp_id] ~= nil)
			or (p.kind == "item" and p.o_id ~= nil and inv_idx.by_id[p.o_id] ~= nil)
		if not alive then
			if not kept then
				kept = table_create(#cur - 1, 0)
				for j = 1, i - 1 do kept[j] = cur[j] end
			end
		elseif kept then
			kept[#kept + 1] = p
		end
	end
	if kept then
		S.begin_batch()
		self._set_pins(kept)
		if #kept == 0 then
			self._set_edit_mode(false)
			self._set_page(0)
		end
		S.end_batch()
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
	if vm.show_prev_btn and pt_in(x, y, r.btn_prev) then
		return { kind = "qb_page", delta = -1 }
	end
	if vm.show_next_btn and pt_in(x, y, r.btn_next) then
		return { kind = "qb_page", delta = 1 }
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
			if vm.edit_mode then
				if s.pin_idx then
					return { kind = "qb_unpin", pin_idx = s.pin_idx }
				end
				return { kind = "consume" }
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

	if vm.show_prev_btn then
		pui.btn(batch, ctx, r.btn_prev, "◀", hover_x, hover_y, ui_font, 10, "subtle", vm.page > 0, nil)
	end

	local edit <const> = vm.edit_mode
	local can_cmd <const> = vm.can_cmd
	for i = 1, vm.slot_count do
		local s <const> = vm.slots[i]
		local rs <const> = r[SLOT_IDS[i]]
		if rs and rs.w > 0 then
			local en
			if edit then
				en = (s.pin_idx ~= nil)
			else
				en = (can_cmd and s.usable)
			end
			local hov <const> = en and pt_in(hover_x, hover_y, rs)
			local fill <const> = edit and s.pin_idx and (hov and 0xf2561c2a or 0xe4361824)
				or (not en and 0xd8101628 or (hov and 0xf22a3a6c or s.bg))
			local rim <const> = edit and s.pin_idx and (hov and pui.CRIMSON or pui.AMBER_RIM)
				or (not en and 0xa038466a or (hov and pui.GOLD_HI or s.rim))

			pui.fill_rect(batch, rs.x - 1, rs.y - 1, rs.w + 2, rs.h + 2, pui.INK)
			pui.fill_rect(batch, rs.x + 1, rs.y + 1, rs.w - 2, rs.h - 2, fill)
			pui.outline_rect(batch, rs.x, rs.y, rs.w, rs.h, rim)

			pui.shadow_text(batch, ctx, ui_font, 11, s.badge, rs.x + 3, rs.y, 14, rs.h, en and s.badge_col or pui.MUTED, pui.INK, ALIGN_CV)

			local rmeta <const> = (edit and s.pin_idx) and "×" or s.meta
			local meta_w <const> = (edit and s.pin_idx) and 14 or s.meta_w
			if rmeta and rmeta ~= "" and meta_w > 0 then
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

	if vm.show_next_btn then
		pui.btn(batch, ctx, r.btn_next, "▶", hover_x, hover_y, ui_font, 10, "subtle", vm.page + 1 < vm.page_count, nil)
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

function mod.new(layout, ctx, session, prompt, modal_kind_sig, hide_sig, dock_top_y_sig)
	local self <const> = setmetatable(table_create(0, 14), Quickbar)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local mobile_portrait <const> = layout.mobile_portrait
	local compact_h <const> = layout.compact_h
	local touch_ui <const> = layout.touch_ui

	local pins_sig <const>, set_pins <const> = S.signal({})
	local edit_mode_sig <const>, set_edit_mode <const> = S.signal(false)
	local page_sig <const>, set_page <const> = S.signal(0)

	-- Dedicated index memos decoupled from snap_sig so unrelated turns/pan ticks never rebuild indices.
	local inv_index_sig <const> = S.memo(function()
		local inv <const> = session.inv_sig()
		local items <const> = (inv and inv.items) or nil
		local n <const> = items and #items or 0
		local by_id <const> = table_create(0, n)
		local by_let <const> = table_create(0, n)
		for i = 1, n do
			local it <const> = items[i]
			if it.id ~= nil then
				by_id[it.id] = it
			end
			by_let[it.letter] = it
		end
		return { by_id = by_id, by_let = by_let }
	end)

	local sp_index_sig <const> = S.memo(function()
		local sp_data <const> = session.spells_sig()
		local spells <const> = (sp_data and sp_data.spells) or nil
		local n <const> = spells and #spells or 0
		local by_id <const> = table_create(0, n)
		for i = 1, n do
			local sp <const> = spells[i]
			if sp.id ~= nil then
				by_id[sp.id] = sp
			end
		end
		return { by_id = by_id }
	end)

	self._session = session
	self._seeded = false
	self._last_prune_inv_ver = -1
	self._last_prune_sp_ver = -1
	self._pins_sig = pins_sig
	self._set_pins = set_pins
	self._edit_mode_sig = edit_mode_sig
	self._set_edit_mode = set_edit_mode
	self._set_page = set_page
	self._inv_index_sig = inv_index_sig
	self._sp_index_sig = sp_index_sig

	-- Primitive memos off snap_sig so unrelated turns (walks/searches/waits without MP or quiver changes)
	-- never rebuild the quickbar slot view-model.
	local hero_pw_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		return (w and w.ready and w.hero and w.hero.pw) or 0
	end)
	local quiver_let_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		local ql <const> = w and w.ready and w.hero and w.hero.quiver_letter or nil
		return (ql and ql ~= "") and ql or false
	end)
	local quiver_label_sig <const> = S.memo(function()
		local snap <const> = session.snap_sig()
		local w <const> = snap and snap.world or nil
		return (w and w.ready and w.hero and w.hero.quiver_label) or ""
	end)
	local prompt_blocks_sig <const> = S.memo(function()
		local ps <const> = prompt.state_sig()
		return (ps ~= nil and (ps.is_inline or ps.targeting or ps.kind == "exited")) and true or false
	end)

	local vm <const> = S.memo(function()
		local cur_vw <const> = vw()
		local cur_vh <const> = vh()
		local dock_y <const> = dock_top_y_sig()
		local mk <const> = modal_kind_sig()
		local base_vis <const> = (mk == nil)
			and (not hide_sig())
			and (dock_y ~= nil)
			and (cur_vh >= 290)
			and (not prompt_blocks_sig())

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
				show_prev_btn = false, show_next_btn = false, page = 0, page_count = 1,
			}
		end

		local inv_idx <const> = inv_index_sig()
		local sp_idx <const> = sp_index_sig()
		local pw <const> = hero_pw_sig()
		local pins <const> = pins_sig()
		local all_slots <const> = table_create(MAX_SLOTS + 1, 0)
		local total_sn = 0

		local quiver_let <const> = quiver_let_sig()
		local qit <const> = quiver_let and inv_idx.by_let[quiver_let] or nil

		-- Auto-slot 1: live Quiver / Fire if hero has quivered ammo and that exact o_id isn't manually pinned for fire
		if qit then
			local quiver_already_pinned = false
			for i = 1, #pins do
				if pins[i].kind == "item" and pins[i].o_id == qit.id and pins[i].act == "fire" then
					quiver_already_pinned = true
					break
				end
			end
			if not quiver_already_pinned then
				local qcnt <const> = qit.quan or 1
				local qmeta <const> = (not touch and not mp)
					and string_format("×%d f", qcnt)
					or string_format("×%d", qcnt)
				local qlabel <const> = quiver_label_sig()
				total_sn = total_sn + 1
				all_slots[total_sn] = {
					kind = "quiver",
					letter = qit.letter,
					act = "fire",
					usable = true,
					badge = "»",
					badge_col = pui.CYAN,
					title = short_name(qlabel ~= "" and qlabel or lang.t("inv.act.fire"), mp and 10 or 16),
					meta = qmeta,
					meta_w = ctx:ui_text_width(qmeta, 10) + 5,
					meta_col = pui.GOLD_HI,
					bg = 0xeb172a46,
					rim = pui.CYAN_RIM,
					pin_idx = nil,
				}
			end
		end

		-- Resolve user-pinned slots strictly by stable sp_id / o_id (ZERO stale-letter fallback!)
		for i = 1, #pins do
			local p <const> = pins[i]
			if p.kind == "spell" and p.sp_id ~= nil then
				local live <const> = sp_idx.by_id[p.sp_id]
				if live then
					local afford <const> = (not live.gone) and (pw >= live.cost)
					local m <const> = live.gone and "0" or string_format("%dMP", live.cost)
					total_sn = total_sn + 1
					all_slots[total_sn] = {
						kind = "spell",
						letter = live.letter,
						usable = not live.gone,
						badge = "◆",
						badge_col = pui.VIOLET,
						title = short_name(live.name, mp and 10 or 16),
						meta = m,
						meta_w = ctx:ui_text_width(m, 10) + 5,
						meta_col = afford and pui.CYAN or pui.CRIMSON,
						bg = 0xeb201a48,
						rim = afford and pui.VIOLET_RIM or pui.TRIM,
						pin_idx = i,
					}
				end
			elseif p.kind == "item" and p.o_id ~= nil then
				local live <const> = inv_idx.by_id[p.o_id]
				if live then
					-- Keep pinned action immutable and validate strictly against live.actions_mask so
					-- quiver/wield state changes never silently flip e.g. fire -> quaff/wield/puton.
					local act <const> = p.act
					local bit <const> = act and ACT_BIT[act] or nil
					local usable <const> = (bit ~= nil) and (((live.actions_mask or 0) & (1 << bit)) ~= 0)
					local is_fire <const> = (act == "fire")
					local meta = ""
					local meta_col = pui.FLANK
					if is_fire then
						local qcnt <const> = live.quan or 1
						meta = (not touch and not mp and usable)
							and string_format("×%d f", qcnt)
							or string_format("×%d", qcnt)
						meta_col = usable and pui.GOLD_HI or pui.MUTED
					elseif live.is_charges and live.ench_known then
						meta = string_format("%d", live.ench or 0)
						meta_col = (live.ench or 0) > 0 and pui.CYAN or pui.MUTED
					elseif (live.quan or 1) > 1 then
						meta = string_format("×%d", live.quan)
					end
					total_sn = total_sn + 1
					all_slots[total_sn] = {
						kind = "item",
						letter = live.letter,
						act = act,
						usable = usable,
						badge = is_fire and "»" or (live.glyph or "*"),
						badge_col = is_fire and pui.CYAN
							or ((live.cat == 5) and pui.VIOLET or ((live.cat == 3) and pui.CYAN or ((live.cat == 6) and pui.JADE or pui.GOLD_HI))),
						title = short_name(live.name, mp and 10 or 16),
						meta = meta,
						meta_w = (meta ~= "") and (ctx:ui_text_width(meta, 10) + 5) or 0,
						meta_col = meta_col,
						bg = is_fire and 0xeb172a46 or 0xeb1c264a,
						rim = is_fire and pui.CYAN_RIM or pui.TRIM,
						pin_idx = i,
					}
				end
			end
		end

		if total_sn == 0 and not edit then
			return {
				visible = false, edit_mode = false, can_cmd = can_cmd,
				slot_count = 0, slots = {}, slot_h = 26, fs = 11,
				outer_pad = "0 8 60 8", show_edit_btn = false, show_add_btn = false,
				show_prev_btn = false, show_next_btn = false, page = 0, page_count = 1,
			}
		end

		-- Paginate cleanly on narrow viewports (< 440px) so all 6 pins remain reachable & editable
		local narrow_cap <const> = (cur_vw < 440) and (total_sn > 3 and 2 or 3) or MAX_SLOTS
		local page_count <const> = (total_sn > narrow_cap) and ((total_sn + narrow_cap - 1) // narrow_cap) or 1
		local page <const> = math_max(0, math_min(page_count - 1, page_sig()))
		local start_i <const> = page * narrow_cap + 1
		local end_i <const> = math_min(total_sn, start_i + narrow_cap - 1)
		local sn <const> = math_max(0, end_i - start_i + 1)
		local slots <const> = table_create(sn, 0)
		for i = 1, sn do
			slots[i] = all_slots[start_i + i - 1]
		end

		local fs <const> = (mp or ch) and 10 or 11
		local slot_h <const> = ch and 24 or (mp and 28 or 26)
		local show_prev_btn <const> = page_count > 1
		local show_next_btn <const> = page_count > 1
		local show_edit_btn <const> = (#pins > 0) or edit
		local show_add_btn <const> = edit and (#pins < MAX_SLOTS)
		local extra_w <const> = (show_prev_btn and 24 or 0)
			+ (show_next_btn and 24 or 0)
			+ (show_edit_btn and 28 or 0)
			+ (show_add_btn and 28 or 0)
		local avail_w <const> = math_max(160, cur_vw - 24 - 12 - extra_w)
		local gap <const> = 4
		local total_w = 0
		for i = 1, sn do
			local s <const> = slots[i]
			local mw <const> = s.meta_w > 0 and (s.meta_w + 2) or 0
			local sw <const> = math_max(mp and 88 or 86, math_min(mp and 126 or 152, 26 + ctx:ui_text_width(s.title, fs) + mw))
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
			show_prev_btn = show_prev_btn,
			show_next_btn = show_next_btn,
			show_edit_btn = show_edit_btn,
			show_add_btn = show_add_btn,
			page = page,
			page_count = page_count,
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
	bar_children[#bar_children + 1] = Box {
		id = "btn_prev",
		width = 20,
		height = S.memo(function() return vm().slot_h end),
		display = S.memo(function() return (vm().visible and vm().show_prev_btn) and "flex" or "none" end),
	}
	for i = 1, MAX_SLOTS do
		local idx <const> = i
		bar_children[#bar_children + 1] = Box {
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
		id = "btn_next",
		width = 20,
		height = S.memo(function() return vm().slot_h end),
		display = S.memo(function() return (vm().visible and vm().show_next_btn) and "flex" or "none" end),
	}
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
