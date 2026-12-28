-- Authoritative NetHack 5.0 role/race/gender/alignment constraint model
-- driven directly by read-only role.c tables from ext.nh.creation_info().
local math_random <const> = math.random
local pcall <const> = pcall
local require <const> = require
local setmetatable <const> = setmetatable
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create
local type <const> = type
local utf8_char <const> = utf8.char
local utf8_codes <const> = utf8.codes
local utf8_len <const> = utf8.len
local utf8_offset <const> = utf8.offset

local lang <const> = require "core.language"
local S <const> = require "ui.signal"

global <const> none

local PL_MAX_BYTES <const> = 28 -- safely inside NetHack PL_NSIZ (32) including NUL
local PL_MAX_CHARS <const> = 12

local NAME_POOLS <const> = {
	schinese = {
		"小虾米", "青云客", "沧海生", "松风子", "白石翁", "竹影客",
		"秋水生", "寒山子", "清风客", "明月生", "浮云客", "听雪生",
		"凌霜客", "孤鸿客", "行云客", "问道人",
	},
	english = {
		"Smallfry", "Rook", "Rowan", "Alden", "Bram", "Wren",
		"Flint", "Briar", "Orin", "Sable", "Tamsin", "Lark",
		"Reed", "Finn", "Ash", "Kestrel",
	},
	japanese = {
		"ひよっこ", "風来坊", "旅人", "朔", "凪", "楓",
		"葵", "蒼", "伊織", "弥生", "小春", "翠",
		"蓮", "湊", "草介", "平太",
	},
}

local DEFAULT_ROLE_CODE <const> = "Wiz"

local function find_index_by_code(list, code)
	for i = 1, #list do
		if list[i].code == code then
			return i
		end
	end
	return 1
end

local function is_race_ok(role, race, race_mask)
	return (role.allow & race.allow & race_mask) ~= 0
end

local function is_gend_ok(role, race, gend, gend_mask)
	return (role.allow & gend.allow & gend_mask) ~= 0
		and (race.allow & gend.allow & gend_mask) ~= 0
end

local function is_align_ok(role, race, align, align_mask)
	return (role.allow & align.allow & align_mask) ~= 0
		and (race.allow & align.allow & align_mask) ~= 0
end

-- Shared character filter for live name typing and launch-time sanitization:
-- rejects control chars, ',', ':', '/', '\', '-' (NetHack plnamesuffix delimiter).
local function is_allowed_name_cp(cp)
	if not cp or cp < 32 or (cp >= 127 and cp <= 159) then
		return false
	end
	if cp == 44 or cp == 58 or cp == 47 or cp == 92 or cp == 45 then
		return false
	end
	return true
end

local function sanitize_name(raw)
	if not raw or raw == "" then
		return ""
	end
	local out <const> = table_create(16, 0)
	local out_n = 0
	local bytes = 0
	local chars = 0
	local ok <const> = pcall(function()
		for _, cp in utf8_codes(raw) do
			if is_allowed_name_cp(cp) then
				local ch <const> = utf8_char(cp)
				if bytes + #ch > PL_MAX_BYTES or chars >= PL_MAX_CHARS then
					break
				end
				out_n = out_n + 1
				out[out_n] = ch
				bytes = bytes + #ch
				chars = chars + 1
			end
		end
	end)
	if not ok then
		return ""
	end
	return table_concat(out, "", 1, out_n)
end

local function pop_utf8_char(s)
	if #s == 0 then
		return ""
	end
	local pos <const> = utf8_offset(s, -1)
	if not pos or pos <= 1 then
		return ""
	end
	return string_sub(s, 1, pos - 1)
end

local function append_codepoint(s, cp)
	if not is_allowed_name_cp(cp) then
		return s
	end
	local ch <const> = utf8_char(cp)
	if #s + #ch > PL_MAX_BYTES then
		return s
	end
	if (utf8_len(s) or #s) >= PL_MAX_CHARS then
		return s
	end
	return s .. ch
end

local Roles <const> = {}
Roles.__index = Roles

function Roles:_rebuild_valid()
	local role <const> = self.roles[self.role_idx]
	local masks <const> = self.masks

	local vr <const> = self.valid_races
	local vr_n = 0
	for i = 1, #self.races do
		if is_race_ok(role, self.races[i], masks.race) then
			vr_n = vr_n + 1
			vr[vr_n] = i
		end
	end
	for i = vr_n + 1, #vr do vr[i] = nil end
	self.valid_race_n = vr_n

	local race_pos = 1
	for i = 1, vr_n do
		if vr[i] == self.race_idx then
			race_pos = i
			break
		end
	end
	self.race_pos = race_pos
	self.race_idx = vr[race_pos] or 1

	local race <const> = self.races[self.race_idx]

	local vg <const> = self.valid_gends
	local vg_n = 0
	local gmask = 0
	for i = 1, #self.gends do
		if is_gend_ok(role, race, self.gends[i], masks.gend) then
			vg_n = vg_n + 1
			vg[vg_n] = i
			gmask = gmask | (1 << (i - 1))
		end
	end
	for i = vg_n + 1, #vg do vg[i] = nil end
	self.valid_gend_n = vg_n
	self._gend_mask = gmask

	local gend_ok = false
	for i = 1, vg_n do
		if vg[i] == self.gend_idx then
			gend_ok = true
			break
		end
	end
	if not gend_ok then
		self.gend_idx = vg[1] or 1
	end

	local va <const> = self.valid_aligns
	local va_n = 0
	for i = 1, #self.aligns do
		if is_align_ok(role, race, self.aligns[i], masks.align) then
			va_n = va_n + 1
			va[va_n] = i
		end
	end
	for i = va_n + 1, #va do va[i] = nil end
	self.valid_align_n = va_n

	local align_pos = 1
	for i = 1, va_n do
		if va[i] == self.align_idx then
			align_pos = i
			break
		end
	end
	self.align_pos = align_pos
	self.align_idx = va[align_pos] or 1
end

function Roles:_publish_selection()
	S.begin_batch()
	self._set_role_idx(self.role_idx)
	self._set_race_idx(self.race_idx)
	self._set_race_pos(self.race_pos)
	self._set_valid_race_n(self.valid_race_n)
	self._set_gend_idx(self.gend_idx)
	self._set_gend_mask(self._gend_mask)
	self._set_align_idx(self.align_idx)
	self._set_align_pos(self.align_pos)
	self._set_valid_align_n(self.valid_align_n)
	S.end_batch()
end

function Roles:role_count()
	return #self.roles
end

function Roles:current_role()
	return self.roles[self.role_idx_sig()]
end

function Roles:current_race()
	return self.races[self.race_idx_sig()]
end

function Roles:current_gend()
	return self.gends[self.gend_idx_sig()]
end

function Roles:current_align()
	return self.aligns[self.align_idx_sig()]
end

function Roles:set_role(idx)
	local n <const> = #self.roles
	local wrapped <const> = ((idx - 1) % n) + 1
	if wrapped == self.role_idx then
		return false
	end
	self.role_idx = wrapped
	self:_rebuild_valid()
	self:_publish_selection()
	return true
end

function Roles:step_role(delta)
	return self:set_role(self.role_idx + delta)
end

function Roles:step_race(delta)
	local n <const> = self.valid_race_n
	if n <= 1 then return false end
	local pos <const> = ((self.race_pos - 1 + delta) % n) + 1
	self.race_pos = pos
	self.race_idx = self.valid_races[pos]
	self:_rebuild_valid()
	self:_publish_selection()
	return true
end

function Roles:step_align(delta)
	local n <const> = self.valid_align_n
	if n <= 1 then return false end
	local pos <const> = ((self.align_pos - 1 + delta) % n) + 1
	self.align_pos = pos
	self.align_idx = self.valid_aligns[pos]
	self:_publish_selection()
	return true
end

function Roles:is_gend_allowed(gend_idx)
	return (self.gend_mask_sig() & (1 << (gend_idx - 1))) ~= 0
end

function Roles:set_gend(gend_idx)
	if not self:is_gend_allowed(gend_idx) then
		return false
	end
	if self.gend_idx == gend_idx then
		return true
	end
	self.gend_idx = gend_idx
	self:_publish_selection()
	return true
end

function Roles:display_name()
	return self._display_name()
end

function Roles:dispose()
	if self._dispose then
		self._dispose()
		self._dispose = nil
	end
end

function Roles:roll_name()
	local cur <const> = self._display_name()
	local pool <const> = NAME_POOLS[lang.current()] or NAME_POOLS.english
	local n <const> = #pool
	if n == 0 then
		return cur
	end
	local idx <const> = math_random(1, n)
	local pick = pool[idx]
	if n > 1 and pick == cur then
		pick = pool[(idx % n) + 1]
	end
	self._set_custom_name(pick)
	return pick
end

function Roles:randomize_all()
	local n <const> = #self.roles
	self.role_idx = math_random(1, n)
	self:_rebuild_valid()
	if self.valid_race_n > 1 then
		self.race_pos = math_random(1, self.valid_race_n)
		self.race_idx = self.valid_races[self.race_pos]
		self:_rebuild_valid()
	end
	if self.valid_gend_n > 1 then
		self.gend_idx = self.valid_gends[math_random(1, self.valid_gend_n)]
	end
	if self.valid_align_n > 1 then
		self.align_pos = math_random(1, self.valid_align_n)
		self.align_idx = self.valid_aligns[self.align_pos]
	end
	S.begin_batch()
	self:_publish_selection()
	self:roll_name()
	S.end_batch()
end

function Roles:backspace_name()
	self._set_custom_name(pop_utf8_char(self._display_name()))
end

function Roles:append_name_cp(val)
	local cur <const> = self._display_name()
	local next_s = cur
	if type(val) == "number" then
		next_s = append_codepoint(next_s, val)
	elseif type(val) == "string" and val ~= "" then
		pcall(function()
			for _, cp in utf8_codes(val) do
				next_s = append_codepoint(next_s, cp)
			end
		end)
	end
	if next_s ~= cur then
		self._set_custom_name(next_s)
		return true
	end
	return false
end

function Roles:effective_name()
	local clean <const> = sanitize_name(self._display_name())
	if clean ~= "" and clean:find("%S") then
		return clean
	end
	local def <const> = sanitize_name(lang.t("cc.default_name"))
	return def ~= "" and def or "Player"
end

function Roles:build_launch_config(tutorial)
	local role <const> = self:current_role()
	local race <const> = self:current_race()
	local gend <const> = self:current_gend()
	local align <const> = self:current_align()
	local player <const> = self:effective_name()
	return {
		player = player,
		role_code = role.code,
		race_code = race.code,
		gend_idx = self.gend_idx,
		align_code = align.code,
		role_nh = role.name_m,
		race_nh = race.noun,
		gend_nh = gend.adj,
		align_nh = align.adj,
		tutorial = tutorial == true,
	}
end

local roles_mod <const> = {
	ROLE_KEY = {
		Arc = "cc.role.Arc", Bar = "cc.role.Bar", Cav = "cc.role.Cav",
		Hea = "cc.role.Hea", Kni = "cc.role.Kni", Mon = "cc.role.Mon",
		Pri = "cc.role.Pri", Rog = "cc.role.Rog", Ran = "cc.role.Ran",
		Sam = "cc.role.Sam", Tou = "cc.role.Tou", Val = "cc.role.Val",
		Wiz = "cc.role.Wiz",
	},
	RACE_KEY = {
		Hum = "cc.race.Hum", Elf = "cc.race.Elf", Dwa = "cc.race.Dwa",
		Gno = "cc.race.Gno", Orc = "cc.race.Orc",
	},
	ALIGN_KEY = {
		Law = "cc.align.Law", Neu = "cc.align.Neu", Cha = "cc.align.Cha",
	},
}

function roles_mod.new(info, initial_player)
	local self <const> = setmetatable(table_create(0, 36), Roles)
	self.roles = info.roles
	self.races = info.races
	self.gends = info.gends
	self.aligns = info.aligns
	self.masks = info.masks

	self.role_idx = find_index_by_code(self.roles, DEFAULT_ROLE_CODE)
	self.race_idx = 1
	self.race_pos = 1
	self.gend_idx = 1
	self.align_idx = 2 -- neutral preferred when legal (matches 炼气士 default!)
	self.align_pos = 1
	self.valid_races = table_create(8, 0)
	self.valid_race_n = 0
	self.valid_gends = table_create(4, 0)
	self.valid_gend_n = 0
	self._gend_mask = 0
	self.valid_aligns = table_create(4, 0)
	self.valid_align_n = 0
	self:_rebuild_valid()

	local init_custom = nil
	local clean_init <const> = initial_player and sanitize_name(initial_player) or ""
	if clean_init ~= "" and clean_init:find("%S") then
		init_custom = clean_init
	end
	local _, dispose <const> = S.root(function()
		local role_idx_sig <const>, set_role_idx <const> = S.signal(self.role_idx)
		local race_idx_sig <const>, set_race_idx <const> = S.signal(self.race_idx)
		local race_pos_sig <const>, set_race_pos <const> = S.signal(self.race_pos)
		local valid_race_n_sig <const>, set_valid_race_n <const> = S.signal(self.valid_race_n)
		local gend_idx_sig <const>, set_gend_idx <const> = S.signal(self.gend_idx)
		local gend_mask_sig <const>, set_gend_mask <const> = S.signal(self._gend_mask)
		local align_idx_sig <const>, set_align_idx <const> = S.signal(self.align_idx)
		local align_pos_sig <const>, set_align_pos <const> = S.signal(self.align_pos)
		local valid_align_n_sig <const>, set_valid_align_n <const> = S.signal(self.valid_align_n)
		local custom_name <const>, set_custom_name <const> = S.signal(init_custom)
		local display_name <const> = S.memo(function()
			local cn <const> = custom_name()
			if cn ~= nil then
				return cn
			end
			return lang.t("cc.default_name")
		end)
		self.role_idx_sig = role_idx_sig
		self._set_role_idx = set_role_idx
		self.race_idx_sig = race_idx_sig
		self._set_race_idx = set_race_idx
		self.race_pos_sig = race_pos_sig
		self._set_race_pos = set_race_pos
		self.valid_race_n_sig = valid_race_n_sig
		self._set_valid_race_n = set_valid_race_n
		self.gend_idx_sig = gend_idx_sig
		self._set_gend_idx = set_gend_idx
		self.gend_mask_sig = gend_mask_sig
		self._set_gend_mask = set_gend_mask
		self.align_idx_sig = align_idx_sig
		self._set_align_idx = set_align_idx
		self.align_pos_sig = align_pos_sig
		self._set_align_pos = set_align_pos
		self.valid_align_n_sig = valid_align_n_sig
		self._set_valid_align_n = set_valid_align_n
		self._set_custom_name = set_custom_name
		self._display_name = display_name
	end)
	self._dispose = dispose
	return self
end

return roles_mod
