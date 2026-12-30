-- Persistent o_id / sp_id Quickbar state manager for ActionDock (5 desktop slots, 4 mobile slots).
-- Auto-seeds helpful starter items/spells on a new run, supports pinning/unpinning from
-- InventoryDrawer & SpellPanel, and dispatches atomic C-bridge actions on activation.
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local table_create <const> = table.create
local tostring <const> = tostring

local S <const> = require "ui.signal"
local icons <const> = require "ui.pixel_icons"
local L <const> = require "nh.localize"
local lang <const> = require "core.language"

global <const> none

local MAX_SLOTS <const> = 5

-- NHRT_IACT_* constants matching clibs/nhbridge/nh_runtime.h
local ACT_WIELD   <const> = 1
local ACT_UNWIELD <const> = 2
local ACT_WEAR    <const> = 3
local ACT_TAKEOFF <const> = 4
local ACT_PUTON   <const> = 5
local ACT_REMOVE  <const> = 6
local ACT_QUAFF   <const> = 7
local ACT_READ    <const> = 8
local ACT_EAT     <const> = 9
local ACT_ZAP     <const> = 10
local ACT_APPLY   <const> = 11
local ACT_THROW   <const> = 12
local ACT_FIRE    <const> = 13
local ACT_RUB     <const> = 18
local ACT_INVOKE  <const> = 19

local FALLBACK_ACTS <const> = {
	ACT_QUAFF, ACT_READ, ACT_EAT, ACT_ZAP, ACT_APPLY, ACT_INVOKE,
	ACT_WEAR, ACT_TAKEOFF, ACT_PUTON, ACT_REMOVE,
	ACT_FIRE, ACT_WIELD, ACT_UNWIELD, ACT_THROW, ACT_RUB,
}

-- Choose the natural 1-tap default action for a pinned inventory item strictly from its legal actions_mask.
local function default_item_action(it)
	local oc <const> = it.oclass
	local mask <const> = it.actions_mask or 0
	if oc == 8 and (mask & (1 << ACT_QUAFF)) ~= 0 then return ACT_QUAFF end
	if (oc == 9 or oc == 10) and (mask & (1 << ACT_READ)) ~= 0 then return ACT_READ end
	if oc == 7 and (mask & (1 << ACT_EAT)) ~= 0 then return ACT_EAT end
	if oc == 11 and (mask & (1 << ACT_ZAP)) ~= 0 then return ACT_ZAP end
	if oc == 3 then
		if (mask & (1 << ACT_TAKEOFF)) ~= 0 then return ACT_TAKEOFF end
		if (mask & (1 << ACT_WEAR)) ~= 0 then return ACT_WEAR end
	end
	if oc == 4 or oc == 5 then
		if (mask & (1 << ACT_REMOVE)) ~= 0 then return ACT_REMOVE end
		if (mask & (1 << ACT_PUTON)) ~= 0 then return ACT_PUTON end
	end
	if oc == 6 then
		if (mask & (1 << ACT_REMOVE)) ~= 0 then return ACT_REMOVE end
		if (mask & (1 << ACT_PUTON)) ~= 0 then return ACT_PUTON end
		if (mask & (1 << ACT_APPLY)) ~= 0 then return ACT_APPLY end
	end
	if oc == 2 then
		if (mask & (1 << ACT_FIRE)) ~= 0 then return ACT_FIRE end
		if (mask & (1 << ACT_THROW)) ~= 0 and (it.quan or 1) > 1 then return ACT_THROW end
		if (mask & (1 << ACT_WIELD)) ~= 0 then return ACT_WIELD end
		if (mask & (1 << ACT_UNWIELD)) ~= 0 then return ACT_UNWIELD end
	end
	for i = 1, #FALLBACK_ACTS do
		local a <const> = FALLBACK_ACTS[i]
		if (mask & (1 << a)) ~= 0 then return a end
	end
	return nil
end

local Quickbar <const> = {}
Quickbar.__index = Quickbar

function Quickbar:reset()
	self._seeded = false
	local empty <const> = table_create(MAX_SLOTS, 0)
	S.begin_batch()
	self._set_pins(empty)
	self._set_edit(false)
	self._set_sel_slot(nil)
	S.end_batch()
end

function Quickbar:toggle_edit()
	local next_e <const> = not self.edit_sig()
	S.begin_batch()
	self._set_edit(next_e)
	if not next_e then
		self._set_sel_slot(nil)
	end
	S.end_batch()
end

function Quickbar:set_edit(on)
	S.begin_batch()
	self._set_edit(on == true)
	if not on then self._set_sel_slot(nil) end
	S.end_batch()
end

function Quickbar:visible_slots()
	return (self._layout and self._layout.compact()) and 4 or MAX_SLOTS
end

function Quickbar:is_pinned(kind, id, visible_slots)
	local limit <const> = (visible_slots and visible_slots >= 1 and visible_slots <= MAX_SLOTS) and visible_slots or self:visible_slots()
	local resolved <const> = self.resolved_sig()
	if not resolved then return nil end
	for i = 1, limit do
		local sl <const> = resolved[i]
		if sl and sl.kind == kind then
			if (kind == "item" and sl.o_id == id) or (kind == "spell" and sl.sp_id == id) then
				return i
			end
		end
	end
	return nil
end

local function find_item(inv, oid)
	if not inv then return nil end
	for i = 1, #inv do
		if inv[i].o_id == oid then return inv[i] end
	end
	return nil
end

local function find_spell(spells, sp_id)
	if not spells then return nil end
	for i = 1, #spells do
		if spells[i].sp_id == sp_id then return spells[i] end
	end
	return nil
end

function Quickbar:prune_stale(inv, spells)
	if not self._seeded or not inv then return false end
	local snap <const> = self._session and self._session.snap
	if snap and not snap.in_game then return false end
	local pins <const> = self.pins_sig()
	-- Zero-allocation read-only check first; only copy immutable pins table when a slot actually goes stale.
	local dirty = false
	for i = 1, MAX_SLOTS do
		local p <const> = pins[i]
		if p then
			if p.kind == "item" then
				if not find_item(inv, p.id) then dirty = true; break end
			elseif p.kind == "spell" and spells then
				if not find_spell(spells, p.id) then dirty = true; break end
			end
		end
	end
	if not dirty then return false end
	local next_p <const> = table_create(MAX_SLOTS, 0)
	local sel <const> = self.sel_slot_sig()
	local next_sel = sel
	for i = 1, MAX_SLOTS do
		local p <const> = pins[i]
		if p then
			local alive <const> = (p.kind == "item" and find_item(inv, p.id) ~= nil)
				or (p.kind == "spell" and (not spells or find_spell(spells, p.id) ~= nil))
			if alive then
				next_p[i] = p
			elseif next_sel == i then
				next_sel = nil
			end
		end
	end
	S.begin_batch()
	self._set_pins(next_p)
	if next_sel ~= sel then self._set_sel_slot(next_sel) end
	S.end_batch()
	return true
end

function Quickbar:pin(kind, id, visible_slots)
	local limit <const> = (visible_slots and visible_slots >= 1 and visible_slots <= MAX_SLOTS) and visible_slots or self:visible_slots()
	local pins <const> = self.pins_sig()
	local next_p <const> = table_create(MAX_SLOTS, 0)
	local empty_idx = nil
	local hidden_idx = nil
	for i = 1, MAX_SLOTS do
		local p <const> = pins[i]
		if p then
			if p.kind == kind and p.id == id then
				if i <= limit then
					return i
				end
				hidden_idx = i
			end
			next_p[i] = p
		elseif not empty_idx and i <= limit then
			empty_idx = i
		end
	end
	local sel <const> = self.sel_slot_sig()
	local target <const> = (sel and sel <= limit and sel) or empty_idx
	if not target then
		return nil -- all visible slots full; user should select/clear a slot in Edit mode rather than silently overwriting!
	end
	if hidden_idx then
		next_p[hidden_idx] = nil -- promote hidden slot into visible slot without creating duplicates
	end
	next_p[target] = { kind = kind, id = id }
	self._seeded = true
	S.begin_batch()
	self._set_pins(next_p)
	self._set_sel_slot(nil)
	S.end_batch()
	return target
end

function Quickbar:unpin(kind, id)
	local pins <const> = self.pins_sig()
	local next_p <const> = table_create(MAX_SLOTS, 0)
	local changed = false
	for i = 1, MAX_SLOTS do
		local p <const> = pins[i]
		if p and p.kind == kind and p.id == id then
			changed = true
		else
			next_p[i] = p
		end
	end
	if changed then
		self._set_pins(next_p)
	end
end

function Quickbar:clear_slot(idx)
	local pins <const> = self.pins_sig()
	if not pins[idx] then return end
	local next_p <const> = table_create(MAX_SLOTS, 0)
	for i = 1, MAX_SLOTS do
		if i ~= idx then next_p[i] = pins[i] end
	end
	self._set_pins(next_p)
end

function Quickbar:swap_slots(a, b)
	if a == b then return end
	local pins <const> = self.pins_sig()
	local next_p <const> = table_create(MAX_SLOTS, 0)
	for i = 1, MAX_SLOTS do next_p[i] = pins[i] end
	next_p[a], next_p[b] = next_p[b], next_p[a]
	S.begin_batch()
	self._set_pins(next_p)
	self._set_sel_slot(nil)
	S.end_batch()
end

-- Seed sensible starter slots once when inventory / spells first arrive on a fresh run.
-- Respects visible dock capacity (4 on compact/touch, 5 on desktop) so hidden slots are never auto-pinned.
function Quickbar:auto_seed_if_empty(inv, spells)
	if self._seeded then return end
	if (not inv or #inv == 0) and (not spells or #spells == 0) then return end
	local limit <const> = self:visible_slots()
	local next_p <const> = table_create(MAX_SLOTS, 0)
	local n = 0
	-- 1. First offensive/healing memorized spell
	if spells and #spells > 0 then
		for i = 1, #spells do
			if n < 2 and n < limit then
				n = n + 1
				next_p[n] = { kind = "spell", id = spells[i].sp_id }
			end
		end
	end
	-- 2. Useful consumables/wands/food from inventory (priority: potion, wand, scroll, food, tool)
	local want_classes <const> = { 8, 11, 9, 7, 6 }
	if inv then
		for ci = 1, #want_classes do
			if n >= limit then break end
			local wc <const> = want_classes[ci]
			for i = 1, #inv do
				local it <const> = inv[i]
				if it.oclass == wc and it.o_id and it.o_id > 0 then
					n = n + 1
					next_p[n] = { kind = "item", id = it.o_id }
					break
				end
			end
		end
	end
	self._seeded = true
	if n > 0 then
		self._set_pins(next_p)
	end
end

function Quickbar:on_slot_click(idx, session)
	local resolved <const> = self.resolved_sig()
	local sl <const> = resolved and resolved[idx]
	if self.edit_sig() then
		local prev <const> = self.sel_slot_sig()
		if not prev then
			if sl then
				self._set_sel_slot(idx)
			else
				-- Tapping a genuinely empty '+' slot targets it and opens Bag/Spells picker
				self._set_sel_slot(idx)
				return "pick_slot"
			end
		elseif prev == idx then
			if sl then
				self:clear_slot(idx)
			end
			self._set_sel_slot(nil)
		else
			self:swap_slots(prev, idx)
		end
		return true
	end
	if not sl or not sl.enabled then return false end
	if sl.kind == "spell" then
		return session:cast_spell(sl.spell_idx)
	elseif sl.kind == "item" then
		return session:do_inv_action(sl.o_id, sl.action, 0)
	end
	return false
end

local mod <const> = {}

function mod.new(session, layout)
	local self <const> = setmetatable(table_create(0, 12), Quickbar)
	self._seeded = false
	self._layout = layout
	self._session = session

	S.root(function()
		local pins_sig <const>, set_pins <const> = S.signal(table_create(MAX_SLOTS, 0))
		local edit_sig <const>, set_edit <const> = S.signal(false)
		local sel_slot_sig <const>, set_sel_slot <const> = S.signal(nil)
		self.pins_sig = pins_sig
		self._set_pins = set_pins
		self.edit_sig = edit_sig
		self._set_edit = set_edit
		self.sel_slot_sig = sel_slot_sig
		self._set_sel_slot = set_sel_slot

		-- Auto-seed once per run and prune consumed/dropped items without subscribing to pins or slot selection.
		S.effect(function()
			local inv <const> = session.inv_sig()
			local sp <const> = session.spells_sig()
			if inv or sp then
				S.untrack(function()
					self:auto_seed_if_empty(inv, sp)
					self:prune_stale(inv, sp)
				end)
			end
		end)

		-- Scalar MP memo so resolved_sig skips recomputation on unrelated snap_sig updates.
		local mp_sig <const> = S.memo(function()
			local snap <const> = session.snap_sig()
			local hero <const> = snap and snap.world and snap.world.hero
			return hero and hero.pw or 0
		end)

		-- Match pinned slots against live inv/spells once per data change (reused across MP/lang updates).
		local matched_sig <const> = S.memo(function()
			local pins <const> = pins_sig()
			local inv <const> = session.inv_sig()
			local spells <const> = session.spells_sig()
			local out <const> = table_create(MAX_SLOTS, 0)
			for i = 1, MAX_SLOTS do
				local p <const> = pins[i]
				if p and p.kind == "item" then
					local it <const> = find_item(inv, p.id)
					if it then out[i] = { kind = "item", data = it } end
				elseif p and p.kind == "spell" then
					local sp <const> = find_spell(spells, p.id)
					if sp then out[i] = { kind = "spell", data = sp } end
				end
			end
			return out
		end)

		self.resolved_sig = S.memo(function()
			local matched <const> = matched_sig()
			local cur_mp <const> = mp_sig()
			local _ <const> = lang.current()
			local out <const> = table_create(MAX_SLOTS, 0)

			for i = 1, MAX_SLOTS do
				local m <const> = matched[i]
				if m and m.kind == "item" then
					local it <const> = m.data
					local tag = nil
					if it.quan and it.quan > 1 then
						tag = "x" .. it.quan
					elseif it.known and (it.oclass == 11 or it.oclass == 6) and it.spe and it.spe >= 0 then
						tag = tostring(it.spe)
					end
					local c_flg <const> = (it.flags and (it.flags & 16) ~= 0) and 4 or 0
					local act <const> = default_item_action(it)
					out[i] = {
						kind = "item",
						o_id = it.o_id,
						action = act,
						icon = icons.oclass_key(it.oclass, c_flg),
						tag = tag,
						label = L.item(it.name),
						enabled = act ~= nil,
						cursed = it.buc == -1,
						blessed = it.buc == 1,
					}
				elseif m and m.kind == "spell" then
					local sp <const> = m.data
					local cost <const> = sp.cost or (sp.level * 5)
					out[i] = {
						kind = "spell",
						sp_id = sp.sp_id,
						spell_idx = sp.idx,
						icon = icons.school_key(sp.school),
						tag = string_format("%d", cost),
						is_mp = true,
						label = L.spell(sp.name),
						enabled = cur_mp >= cost and (sp.know or 0) > 0,
					}
				end
			end
			return out
		end)
	end)
	return self
end

return mod
