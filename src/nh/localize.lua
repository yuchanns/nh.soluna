-- Zero-boot-cost runtime localization layer for NetHack 5.0 engine output.
-- Pure ASCII logic: all ZH/JP dictionaries live strictly inside on-demand
-- localization/{schinese,japanese}.dl under the `nh` section, keeping English
-- cold-boot bundle size and CJK font fetches at zero.
local math_floor <const> = math.floor
local pairs <const> = pairs
local require <const> = require
local string_find <const> = string.find
local string_gmatch <const> = string.gmatch
local string_gsub <const> = string.gsub
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_concat <const> = table.concat
local table_create <const> = table.create
local tonumber <const> = tonumber
local tostring <const> = tostring
local type <const> = type

local lang <const> = require "core.language"

global <const> none

local L <const> = {}

local cache_lang = nil
local cache_item = table_create(0, 128)
local cache_item_n = 0
local cache_msg = table_create(0, 128)
local cache_msg_n = 0
local cache_mon = table_create(0, 64)
local cache_mon_n = 0

local function ensure_cache()
	local cur <const> = lang.current()
	if cur ~= cache_lang then
		cache_lang = cur
		cache_item = table_create(0, 128)
		cache_item_n = 0
		cache_msg = table_create(0, 128)
		cache_msg_n = 0
		cache_mon = table_create(0, 64)
		cache_mon_n = 0
	end
	return cur
end

local function trim(s)
	if not s then return "" end
	return string_match(s, "^%s*(.-)%s*$") or ""
end

local function nh_tbl()
	return lang.section("nh")
end

local function norm_key(s)
	if not s or s == "" then return "" end
	local k = string_gsub(string_lower(trim(s)), "[^a-z0-9]+", "_")
	k = string_gsub(k, "^_+", "")
	k = string_gsub(k, "_+$", "")
	return k
end

-- Helper to look up a normalized key in a dictionary table with singular/plural fallback.
local function dict_lookup(tbl, raw)
	if not tbl or not raw or raw == "" then
		return nil
	end
	local k <const> = norm_key(raw)
	if k == "" then return nil end
	local hit <const> = tbl[k]
	if hit then return hit end
	-- Strip trailing 's' / 'es' / 'ies'
	if #k > 3 and string_sub(k, -3) == "ies" then
		local h2 <const> = tbl[string_sub(k, 1, -4) .. "y"]
		if h2 then return h2 end
	end
	if #k > 2 and string_sub(k, -2) == "es" then
		local h2 <const> = tbl[string_sub(k, 1, -3)]
		if h2 then return h2 end
	end
	if #k > 1 and string_sub(k, -1) == "s" then
		local h2 <const> = tbl[string_sub(k, 1, -2)]
		if h2 then return h2 end
	end
	return nil
end

-- Translate an English monster name (handles articles, possessive 'your', adjectives).
function L.monster(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then
		return raw
	end
	local cached <const> = cache_mon[raw]
	if cached then return cached end
	local nh <const> = nh_tbl()
	if not nh then return raw end
	local mons <const> = nh.mon
	local adj_tbl <const> = nh.mon_adj

	local s = trim(raw)
	local prefix_parts <const> = {}
	local pn = 0

	-- Strip articles / possessives
	local s_low = string_lower(s)
	if string_sub(s_low, 1, 5) == "your " then
		if adj_tbl and adj_tbl["your"] then pn = pn + 1; prefix_parts[pn] = adj_tbl["your"] end
		s = string_sub(s, 6)
	elseif string_sub(s_low, 1, 4) == "the " then
		s = string_sub(s, 5)
	elseif string_sub(s_low, 1, 3) == "an " then
		s = string_sub(s, 4)
	elseif string_sub(s_low, 1, 2) == "a " then
		s = string_sub(s, 3)
	end

	-- Leading adjectives (tame, peaceful, invisible, saddled, giant, baby, etc.)
	local changed = true
	while changed and adj_tbl do
		changed = false
		local w, rest = string_match(s, "^([A-Za-z%-]+)%s+(.+)$")
		if w and rest then
			-- Check if the whole string is already a monster entry (e.g. "giant rat", "little dog")
			if dict_lookup(mons, s) then
				break
			end
			local tr <const> = adj_tbl[norm_key(w)]
			if tr then
				pn = pn + 1
				prefix_parts[pn] = tr
				s = rest
				changed = true
			end
		end
	end

	-- Check named pet "kitten called X" / "little dog named X"
	local base_m, pet_name = string_match(s, "^(.-)%s+called%s+(.+)$")
	if not base_m then
		base_m, pet_name = string_match(s, "^(.-)%s+named%s+(.+)$")
	end
	if base_m then
		s = base_m
	end

	local core = dict_lookup(mons, s)
	if not core then
		-- Try translating last 2 words or last word
		local w1, w2 = string_match(s, "^(.+)%s+(%S+%s+%S+)$")
		if w2 and dict_lookup(mons, w2) then
			core = dict_lookup(mons, w2)
			local a <const> = adj_tbl and adj_tbl[norm_key(w1)]
			if a then pn = pn + 1; prefix_parts[pn] = a end
		else
			local head, tail = string_match(s, "^(.+)%s+(%S+)$")
			if tail and dict_lookup(mons, tail) then
				core = dict_lookup(mons, tail)
				local a <const> = adj_tbl and adj_tbl[norm_key(head)]
				if a then pn = pn + 1; prefix_parts[pn] = a end
			end
		end
	end

	local out = core or s
	if pn > 0 then
		out = table_concat(prefix_parts, "") .. out
	end
	if pet_name and pet_name ~= "" then
		out = out .. " (" .. pet_name .. ")"
	end

	if cache_mon_n >= 256 then
		cache_mon = table_create(0, 64)
		cache_mon_n = 0
	end
	cache_mon[raw] = out
	cache_mon_n = cache_mon_n + 1
	return out
end

-- Translate an item name (including BUC, erosion, +N, charges, parentheticals,
-- appearances, corpses, statues, containers, scroll labels, spellbooks, wands, potions).
function L.item(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then
		return raw
	end
	local cached <const> = cache_item[raw]
	if cached then return cached end
	local nh <const> = nh_tbl()
	if not nh then return raw end

	local items <const> = nh.item
	local adj_tbl <const> = nh.item_adj
	local suf_tbl <const> = nh.item_suf
	local mat_tbl <const> = nh.item_mat

	local s = trim(raw)
	-- Remove leading NetHack slot letter prefix if present ("a - ...")
	local slot_pfx = ""
	local sl, srest = string_match(s, "^([a-zA-Z%$])%s%-%s(.+)$")
	if sl and srest then
		slot_pfx = sl .. " - "
		s = srest
	end

	-- Extract trailing stack quantity suffix " x2" emitted by format_obj_readonly
	local tail_qty = ""
	local b_q, q_n = string_match(s, "^(.-)%s+x(%d+)$")
	if b_q and q_n then
		s = trim(b_q)
		tail_qty = " x" .. q_n
	end

	-- Extract trailing parenthetical notes "(weapon in hand)", "(being worn)", "(0:5)", "(lit)", "(unpaid, 100 zorkmids)", "(locked)"
	local notes <const> = {}
	local nn = 0
	while true do
		local head, paren = string_match(s, "^(.-)%s*(%([^()]*%))$")
		if not paren then break end
		local inner <const> = string_sub(paren, 2, -2)
		local tr = nil
		if suf_tbl then
			tr = suf_tbl[norm_key(inner)]
		end
		if not tr then
			local z = string_match(inner, "^unpaid,%s*(%d+)%s+zorkmid")
			if z then
				tr = lang.t("nh.tag.unpaid_cost", { n = z })
			elseif string_match(inner, "^%d+:%d+$") or string_match(inner, "^%-%d+:%d+$") then
				local _, chg = string_match(inner, "^([%-%d]+):(%d+)$")
				tr = lang.t("nh.tag.charges", { n = chg })
			elseif string_match(inner, "^%d+%s+times?$") then
				tr = paren
			else
				local inner_tr <const> = dict_lookup(suf_tbl, inner)
				tr = inner_tr or paren
			end
		end
		if tr and tr ~= "" then
			nn = nn + 1
			notes[nn] = tr
		end
		s = trim(head)
	end

	-- Leading quantity ("3 ", "a ", "an ", "the ")
	local qty_pfx = ""
	local qnum, qrest = string_match(s, "^(%d+)%s+(.+)$")
	if qnum and qrest then
		qty_pfx = qnum .. " "
		s = qrest
	else
		local low = string_lower(s)
		if string_sub(low, 1, 4) == "the " then
			s = string_sub(s, 5)
		elseif string_sub(low, 1, 3) == "an " then
			s = string_sub(s, 4)
		elseif string_sub(low, 1, 2) == "a " then
			s = string_sub(s, 3)
		end
	end

	-- Leading BUC & erosion & poison & +N / -N enchantment
	local mods <const> = {}
	local mn = 0
	local ench = ""
	local guard = 0
	while guard < 8 do
		guard = guard + 1
		local e_val, e_rest = string_match(s, "^([%+%-]%d+)%s+(.+)$")
		if e_val and e_rest then
			ench = e_val .. " "
			s = e_rest
		else
			-- Check 2-word erosion ("thoroughly rusty", "very rusty", "partly eaten", "half-eaten")
			local w2, r2 = string_match(s, "^([A-Za-z%-]+%s+[A-Za-z%-]+)%s+(.+)$")
			local k2 <const> = w2 and norm_key(w2) or nil
			if w2 and r2 and adj_tbl and k2 and adj_tbl[k2] and not dict_lookup(items, s) then
				mn = mn + 1
				mods[mn] = adj_tbl[k2]
				s = r2
			else
				local w1, r1 = string_match(s, "^([A-Za-z%-]+)%s+(.+)$")
				if w1 and r1 and not dict_lookup(items, s) then
					local k1 <const> = norm_key(w1)
					local tr1 = (adj_tbl and adj_tbl[k1]) or (mat_tbl and mat_tbl[k1])
					if tr1 then
						mn = mn + 1
						mods[mn] = tr1
						s = r1
					else
						break
					end
				else
					break
				end
			end
		end
	end

	-- Handle "named X" / "called X"
	local user_name = nil
	local b_it, nm = string_match(s, "^(.-)%s+named%s+(.+)$")
	if not b_it then
		b_it, nm = string_match(s, "^(.-)%s+called%s+(.+)$")
	end
	if b_it and nm then
		s = trim(b_it)
		user_name = nm
	end

	-- Handle special structured forms:
	local core = dict_lookup(items, s)
	if not core then
		local low <const> = string_lower(s)
		-- "X corpse"
		local mon_c = string_match(s, "^(.+)%s+[Cc]orpse$")
		if mon_c then
			core = lang.t("nh.fmt.corpse", { mon = L.monster(mon_c) })
		end
		-- "statue of X" / "figurine of X"
		if not core then
			local mon_s = string_match(low, "^statue of%s+(.+)$")
			if mon_s then
				core = lang.t("nh.fmt.statue", { mon = L.monster(mon_s) })
			end
		end
		if not core then
			local mon_f = string_match(low, "^figurine of%s+(.+)$")
			if mon_f then
				core = lang.t("nh.fmt.figurine", { mon = L.monster(mon_f) })
			end
		end
		-- "scroll labeled XXX"
		if not core then
			local lbl = string_match(s, "^[Ss]crolls?%s+labeled%s+(.+)$")
			if lbl then
				core = lang.t("nh.fmt.scroll_labeled", { lbl = lbl })
			end
		end
		-- "scroll of X" / "potion of X" / "wand of X" / "ring of X" / "amulet of X" / "spellbook of X"
		if not core then
			local kind_w, of_part = string_match(low, "^([a-z%s]-)%s+of%s+(.+)$")
			if kind_w and of_part then
				local kind_tr <const> = dict_lookup(items, kind_w)
				local of_tr <const> = dict_lookup(nh.of_effect, of_part)
					or dict_lookup(nh.spell, of_part)
					or dict_lookup(items, of_part)
				if kind_tr and of_tr then
					core = lang.t("nh.fmt.of", { kind = kind_tr, effect = of_tr })
				elseif kind_tr then
					core = kind_tr .. " - " .. of_part
				end
			end
		end
		-- "X potion" / "X wand" / "X ring" / "X spellbook" / "X gem" / "X cloak" / "X boots" / "X helm" / "X gloves"
		if not core then
			local lead, noun = string_match(low, "^(.+)%s+(%S+)$")
			if lead and noun then
				local n_tr <const> = dict_lookup(items, noun)
				if n_tr then
					local l_tr <const> = dict_lookup(mat_tbl, lead) or dict_lookup(adj_tbl, lead) or dict_lookup(nh.color, lead)
					if l_tr then
						core = l_tr .. n_tr
					else
						-- Try splitting multi-word color/appearance
						local lw1, lw2 = string_match(lead, "^(%S+)%s+(.+)$")
						local lk1 <const> = lw1 and norm_key(lw1) or nil
						local lk2 <const> = lw2 and norm_key(lw2) or nil
						local t1 = lk1 and ((adj_tbl and adj_tbl[lk1]) or (nh.color and nh.color[lk1]) or (mat_tbl and mat_tbl[lk1]))
						local t2 = lk2 and ((adj_tbl and adj_tbl[lk2]) or (nh.color and nh.color[lk2]) or (mat_tbl and mat_tbl[lk2]))
						if t1 and t2 then
							core = t1 .. t2 .. n_tr
						elseif t2 then
							core = t2 .. n_tr
						elseif t1 then
							core = t1 .. n_tr
						end
					end
				end
			end
		end
	end

	local out = slot_pfx .. qty_pfx .. ench .. table_concat(mods, "") .. (core or s) .. tail_qty
	if user_name then
		out = out .. " (" .. user_name .. ")"
	end
	if nn > 0 then
		-- Notes were extracted right-to-left; emit left-to-right
		local rev <const> = table_create(nn, 0)
		for i = 1, nn do
			rev[i] = notes[nn - i + 1]
		end
		out = out .. " " .. table_concat(rev, " ")
	end

	if cache_item_n >= 512 then
		cache_item = table_create(0, 128)
		cache_item_n = 0
	end
	cache_item[raw] = out
	cache_item_n = cache_item_n + 1
	return out
end

function L.spell(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then return raw end
	local nh <const> = nh_tbl()
	return (nh and dict_lookup(nh.spell, raw)) or raw
end

local SCHOOL_ID_NAME <const> = {
	[28] = "attack",
	[29] = "healing",
	[30] = "divination",
	[31] = "enchantment",
	[32] = "clerical",
	[33] = "escape",
	[34] = "matter",
}

function L.school(raw)
	if not raw or raw == "" then return "" end
	local name <const> = type(raw) == "number" and (SCHOOL_ID_NAME[raw] or "arcane") or raw
	local cur <const> = ensure_cache()
	if cur == "english" then
		return string_sub(name, 1, 1):upper() .. string_sub(name, 2)
	end
	local nh <const> = nh_tbl()
	return (nh and dict_lookup(nh.school, name)) or name
end

function L.dungeon(raw, dlevel)
	if not raw or raw == "" then
		return dlevel and lang.t("sl.dlvl", { n = dlevel }) or ""
	end
	local cur <const> = ensure_cache()
	local nh <const> = nh_tbl()
	local clean <const> = trim(raw)
	local base = (cur ~= "english" and nh and dict_lookup(nh.dungeon, clean)) or clean
	-- Strip trailing ":N" or "Dlvl:N" if present in BL_LEVELDESC
	local bname, bnum = string_match(clean, "^(.-):(%d+)$")
	if bname and bnum then
		local tname = (cur ~= "english" and nh and dict_lookup(nh.dungeon, bname)) or bname
		if bname == "Dlvl" then
			return lang.t("hud.dlvl_short", { n = bnum })
		end
		return tname .. " " .. lang.t("hud.dlvl_short", { n = bnum })
	end
	if dlevel and dlevel > 0 and not string_find(base, tostring(dlevel), 1, true) then
		return base .. " - " .. lang.t("sl.dlvl", { n = dlevel })
	end
	return base
end

function L.extcmd_desc(name, raw_desc)
	local cur <const> = ensure_cache()
	if cur == "english" then return raw_desc or "" end
	local nh <const> = nh_tbl()
	if nh and nh.extcmd and name then
		local k = norm_key(name)
		if name == "#" then k = "sym_hash"
		elseif name == "?" then k = "sym_qmark" end
		local hit <const> = nh.extcmd[k]
		if hit then return hit end
	end
	return raw_desc or ""
end

function L.skill(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then return raw end
	local nh <const> = nh_tbl()
	return (nh and (dict_lookup(nh.skill, raw) or dict_lookup(nh.school, raw) or dict_lookup(nh.item, raw))) or raw
end

function L.skill_level(lv)
	local keys <const> = {
		[0] = "nh.sk.restricted",
		[1] = "nh.sk.unskilled",
		[2] = "nh.sk.basic",
		[3] = "nh.sk.skilled",
		[4] = "nh.sk.expert",
		[5] = "nh.sk.master",
		[6] = "nh.sk.grandmaster",
	}
	return lang.t(keys[lv] or "nh.sk.unskilled")
end

-- Convert NetHack calendar hour (0..23) into localized traditional shichen / time-of-day label + icon key.
local SHICHEN_KEYS <const> = {
	"nh.tod.zi",   -- 23-01
	"nh.tod.chou", -- 01-03
	"nh.tod.yin",  -- 03-05
	"nh.tod.mao",  -- 05-07
	"nh.tod.chen", -- 07-09
	"nh.tod.si",   -- 09-11
	"nh.tod.wu",   -- 11-13
	"nh.tod.wei",  -- 13-15
	"nh.tod.shen", -- 15-17
	"nh.tod.you",  -- 17-19
	"nh.tod.xu",   -- 19-21
	"nh.tod.hai",  -- 21-23
}

function L.shichen(hour)
	local h <const> = math_floor((hour or 14) % 24)
	local idx <const> = ((h + 1) // 2) % 12 + 1
	local ico = "sun"
	if h >= 17 and h < 20 then
		ico = "dusk"
	elseif h >= 20 or h < 6 then
		ico = "moon"
	end
	return lang.t(SHICHEN_KEYS[idx]), ico
end

-- Translate NetHack gameplay message / status feedback / tutorial engraving.
-- `touch_ui`: when true, suppresses keyboard-specific phrases in tutorial hints.
function L.message(raw, touch_ui)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	local key <const> = (touch_ui and "T:" or "D:") .. raw
	if cur ~= "english" then
		local hit <const> = cache_msg[key]
		if hit then return hit end
	end
	local s <const> = trim(raw)
	if cur == "english" then
		-- Even in English, sanitize keyboard-bound tutorial engravings on touch UI
		if touch_ui then
			if string_find(s, "Move around with", 1, true) then
				return "Tap any tile to move around; drag to orbit camera."
			elseif string_find(s, "Move diagonally with", 1, true) then
				return "Tap diagonal tiles to move diagonally."
			elseif string_find(s, "Open the door by moving", 1, true) then
				return "Tap a closed door to open it."
			elseif string_find(s, "Close the door with", 1, true) then
				return "Tap an open door to close it."
			elseif string_find(s, "This door is locked", 1, true) then
				return "This door is locked. Tap it to kick or force it."
			elseif string_find(s, "Look around the map", 1, true) then
				return "Tap the Map button or inspect tiles directly."
			elseif string_find(s, "search for secret doors", 1, true) then
				return "Tap Search on the dock to find secret doors."
			elseif string_find(s, "Pick up items with", 1, true) then
				return "Tap the crimson Pick Up button when standing over items."
			elseif string_find(s, "Wear armor with", 1, true) then
				return "Open Bag and tap armor to wear it."
			elseif string_find(s, "Wield weapons with", 1, true) then
				return "Open Bag and tap a weapon to wield it."
			elseif string_find(s, "Take off armor with", 1, true) then
				return "Open Bag and tap worn armor to take it off."
			elseif string_find(s, "Drop items with", 1, true) then
				return "Open Bag and tap Drop on any item."
			elseif string_find(s, "cast a spell", 1, true) then
				return "Open Spells on the dock to cast known spells."
			end
		end
		return s
	end

	local nh <const> = nh_tbl()
	if not nh then return s end

	-- 1. Exact message lookup
	local exact <const> = nh.msg and nh.msg[norm_key(s)]
	if exact then
		return exact
	end

	-- 2. Tutorial engravings (strip trailing key hints cleanly in ZH/JP)
	local tut <const> = nh.tut
	if tut then
		for i = 1, #tut do
			local entry <const> = tut[i]
			if entry and entry[1] and string_find(s, entry[1], 1, true) then
				local tr <const> = entry[2]
				if cache_msg_n >= 512 then cache_msg = table_create(0, 128); cache_msg_n = 0 end
				cache_msg[key] = tr
				cache_msg_n = cache_msg_n + 1
				return tr
			end
		end
	end

	local out = nil

	-- 3. Structured NetHack gameplay message patterns
	local m1, m2, m3

	-- Engraving read: `You read: "..."`
	m1 = string_match(s, '^You read:%s*"(.+)"%.?$')
	if m1 then
		out = lang.t("nh.msg.you_read", { text = L.message(m1, touch_ui) })
	end
	if not out then
		m1 = string_match(s, '^Something is engraved here on the floor%.%s*You read:%s*"(.+)"%.?$')
		if m1 then
			out = lang.t("nh.msg.floor_engrave", { text = L.message(m1, touch_ui) })
		end
	end
	-- Welcome banner
	if not out and (string_find(s, "Welcome to NetHack", 1, true) or string_find(s, "Welcome back to NetHack", 1, true)) then
		out = lang.t("nh.msg.welcome")
	end
	if not out and string_find(s, "Hello ", 1, true) and string_find(s, "welcome to NetHack", 1, true) then
		out = lang.t("nh.msg.welcome")
	end
	if not out and string_find(s, "chosen you to recover the Amulet of Yendor", 1, true) then
		out = lang.t("nh.msg.chosen_amulet")
	end
	-- Combat hits & misses
	if not out then
		m1 = string_match(s, "^You hit (.+)!$")
		if m1 then out = lang.t("nh.msg.you_hit", { target = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You miss (.+)%.$")
		if m1 then out = lang.t("nh.msg.you_miss", { target = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You kill (.+)!$") or string_match(s, "^You destroy (.+)!$")
		if m1 then out = lang.t("nh.msg.you_kill", { target = L.monster(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) hits you!$")
		if m1 then out = lang.t("nh.msg.mon_hits_you", { mon = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) bites you!$")
		if m1 then out = lang.t("nh.msg.mon_bites_you", { mon = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) scratches you!$")
		if m1 then out = lang.t("nh.msg.mon_hits_you", { mon = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) misses you%.$") or string_match(s, "^(.+) just misses you!$")
		if m1 then out = lang.t("nh.msg.mon_misses_you", { mon = L.monster(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) hits (.+)!$")
		if m1 and m2 then out = lang.t("nh.msg.mon_hits_mon", { a = L.monster(m1), b = L.monster(m2) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) kills (.+)!$")
		if m1 and m2 then out = lang.t("nh.msg.mon_kills_mon", { a = L.monster(m1), b = L.monster(m2) }) end
	end
	-- Items on floor / pickup / drop / wield / wear / eat / drink / read
	if not out then
		m1 = string_match(s, "^You see here (.+)%.$")
		if m1 then out = lang.t("nh.msg.see_here", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^There are several objects here%.$")
		if m1 then out = lang.t("nh.msg.several_here") end
	end
	if not out then
		m1 = string_match(s, "^There are many objects here%.$")
		if m1 then out = lang.t("nh.msg.many_here") end
	end
	if not out then
		m1 = string_match(s, "^[a-zA-Z%$]%s%-%s(.+)%.?$")
		if m1 then out = L.item(m1) end
	end
	if not out then
		m1 = string_match(s, "^You drop (.+)%.$")
		if m1 then out = lang.t("nh.msg.you_drop", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You are now wearing (.+)%.$")
		if m1 then out = lang.t("nh.msg.now_wearing", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You finish taking off (.+)%.$")
		if m1 then out = lang.t("nh.msg.took_off", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You finish eating (.+)%.$")
		if m1 then out = lang.t("nh.msg.finished_eating", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You start eating (.+)%.$")
		if m1 then out = lang.t("nh.msg.start_eating", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You swap (.+) with (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.swapped") end
	end
	-- Gold pickup
	if not out then
		m1 = string_match(s, "^%$%s%-%s(%d+)%s+gold pieces?%.$")
		if m1 then out = lang.t("nh.msg.gold_pickup", { n = m1 }) end
	end
	-- Pet actions / displacement / eating
	if not out then
		m1 = string_match(s, "^You swap places with (.+)%.$")
		if m1 then out = lang.t("nh.msg.swap_pet", { mon = L.monster(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) eats (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.mon_eats", { mon = L.monster(m1), item = L.item(m2) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) mews%!$") or string_match(s, "^(.+) purrs%.$")
		if m1 then out = lang.t("nh.msg.pet_mew", { mon = L.monster(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) barks%!$") or string_match(s, "^(.+) yaps%!$")
		if m1 then out = lang.t("nh.msg.pet_bark", { mon = L.monster(m1) }) end
	end
	-- Shopkeeper / NPC speech (`"Welcome to..."` / `Izchak says, "..."`)
	if not out then
		m1, m2 = string_match(s, '^(.+) says?,?%s*"(.+)"$')
		if m1 and m2 then
			out = lang.t("nh.msg.npc_says", { npc = L.monster(m1), text = L.message(m2, touch_ui) })
		end
	end
	-- Level up / XP
	if not out then
		m1 = string_match(s, "^Welcome to experience level (%d+)%.$")
		if m1 then out = lang.t("nh.msg.level_up", { lv = m1 }) end
	end
	-- Trap found
	if not out then
		m1 = string_match(s, "^You find (.+)%.$")
		if m1 then out = lang.t("nh.msg.you_find", { thing = L.item(m1) }) end
	end
	-- Door / lock
	if not out then
		if string_find(s, "The door opens", 1, true) then
			out = lang.t("nh.msg.door_opens")
		elseif string_find(s, "The door closes", 1, true) then
			out = lang.t("nh.msg.door_closes")
		elseif string_find(s, "The door resists", 1, true) then
			out = lang.t("nh.msg.door_resists")
		elseif string_find(s, "This door is locked", 1, true) then
			out = lang.t("nh.msg.door_locked")
		elseif string_find(s, "WHAMMM", 1, true) then
			out = lang.t("nh.msg.kick_wham")
		elseif string_find(s, "crash!", 1, true) and string_find(s, "door", 1, true) then
			out = lang.t("nh.msg.door_crash")
		elseif string_find(s, "You feel more confident", 1, true) then
			out = lang.t("nh.msg.can_enhance")
		elseif string_find(s, "You are beginning to feel hungry", 1, true) then
			out = lang.t("nh.msg.hungry")
		elseif string_find(s, "You are beginning to feel weak", 1, true) then
			out = lang.t("nh.msg.weak")
		elseif string_find(s, "You faint from lack of food", 1, true) then
			out = lang.t("nh.msg.faint")
		elseif string_find(s, "Your movements are slowed slightly", 1, true) then
			out = lang.t("nh.msg.burdened")
		elseif string_find(s, "Never mind", 1, true) then
			out = lang.t("nh.msg.never_mind")
		elseif string_find(s, "Unknown command", 1, true) then
			out = lang.t("nh.msg.unknown_cmd")
		elseif string_find(s, "You can't move", 1, true) then
			out = lang.t("nh.msg.cant_move")
		elseif string_find(s, "You don't have anything to", 1, true) then
			out = lang.t("nh.msg.nothing_for_action")
		elseif string_find(s, "There is nothing here to pick up", 1, true) then
			out = lang.t("nh.msg.nothing_pickup")
		elseif string_find(s, "You see no door there", 1, true) then
			out = lang.t("nh.msg.no_door")
		elseif string_find(s, "This door is already open", 1, true) then
			out = lang.t("nh.msg.door_already_open")
		elseif string_find(s, "This door is already closed", 1, true) then
			out = lang.t("nh.msg.door_already_closed")
		elseif string_find(s, "Saving...", 1, true) then
			out = lang.t("nh.msg.saving")
		elseif string_find(s, "Be careful!", 1, true) then
			out = lang.t("nh.msg.be_careful")
		elseif string_find(s, "Entering the tutorial", 1, true) then
			out = lang.t("nh.msg.enter_tutorial")
		end
	end

	-- Endgame summary lines (`You quit/died/escaped in X on dungeon level N with P points,`, `and G pieces of gold, after M moves.`, `You were level L with a maximum of H hit points when you ...`)
	if not out then
		local verb, dgn, dlvl, pts = string_match(s, "^You (%a+) in (.-) on dungeon level (%d+) with (%d+) points?,?$")
		if verb and dgn and dlvl and pts then
			out = lang.t("nh.end.line1", { dgn = L.dungeon(dgn), d = dlvl, pts = pts })
		end
	end
	if not out then
		local g, mv = string_match(s, "^and (%d+) pieces? of gold, after (%d+) moves?%.?$")
		if g and mv then
			out = lang.t("nh.end.line2", { g = g, m = mv })
		end
	end
	if not out then
		local lv, mhp = string_match(s, "^You were level (%d+) with a maximum of (%d+) hit points")
		if lv and mhp then
			out = lang.t("nh.end.line3", { lv = lv, hp = mhp })
		end
	end

	-- 4. Substring phrase table fallback
	if not out and nh.msg_sub then
		local sub <const> = nh.msg_sub
		for i = 1, #sub do
			local entry <const> = sub[i]
			if entry and entry[1] and string_find(s, entry[1], 1, true) then
				out = entry[2]
				break
			end
		end
	end

	out = out or s
	if cache_msg_n >= 512 then
		cache_msg = table_create(0, 128)
		cache_msg_n = 0
	end
	cache_msg[key] = out
	cache_msg_n = cache_msg_n + 1
	return out
end

-- Translate NetHack prompt query (`yn`, `getlin`, `menu` title) & strip bracket key noise on touch.
function L.prompt(raw, touch_ui)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	-- Strip trailing `[ynq] (n)` / `[a-z?*]` clutter for cleaner display
	local cleaned = trim(raw)
	cleaned = string_gsub(cleaned, "%s*%[[^%]]+%]%s*%([^%)]+%)%s*$", "")
	cleaned = string_gsub(cleaned, "%s*%[[^%]]+%]%s*$", "")
	if cur == "english" then
		return cleaned ~= "" and cleaned or raw
	end
	local nh <const> = nh_tbl()
	if not nh then return cleaned end

	-- Exact + substring prompt table lookup
	if nh.prompt then
		local pr <const> = nh.prompt
		local raw_t <const> = trim(raw)
		for i = 1, #pr do
			local entry <const> = pr[i]
			if entry and (entry[1] == cleaned or entry[1] == raw_t) then
				return entry[2]
			end
		end
		for i = 1, #pr do
			local entry <const> = pr[i]
			if entry and entry[1] and string_find(cleaned, entry[1], 1, true) then
				return entry[2]
			end
		end
	end

	-- Pattern-based prompts
	local target = string_match(cleaned, "^Really attack (.+)%?$")
	if target then
		return lang.t("nh.prompt.really_attack", { target = L.monster(target) })
	end
	local obj = string_match(cleaned, "^There is (.+) here; eat it%?$")
	if obj then
		return lang.t("nh.prompt.eat_here", { item = L.item(obj) })
	end
	local obj2 = string_match(cleaned, "^Do you want to eat (.+)%?$")
	if obj2 then
		return lang.t("nh.prompt.eat_item", { item = L.item(obj2) })
	end
	local cost = string_match(cleaned, "^Pay (%d+) gold pieces?%?$")
	if cost then
		return lang.t("nh.prompt.pay_gold", { n = cost })
	end

	return L.message(cleaned, touch_ui)
end

-- Translate a menu item or menu section header row cleanly.
function L.menu_row(raw, is_header)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then return raw end
	local nh <const> = nh_tbl()
	if not nh then return raw end
	local s <const> = trim(raw)
	if is_header then
		if nh.menu_hdr and nh.menu_hdr[norm_key(s)] then
			return nh.menu_hdr[norm_key(s)]
		end
		return L.prompt(s, false)
	end
	if nh.menu_row and nh.menu_row[norm_key(s)] then
		return nh.menu_row[norm_key(s)]
	end
	-- Try item translation first if it looks like an item or object class row
	local it <const> = L.item(s)
	if it ~= s then
		return it
	end
	return L.prompt(s, false)
end

-- Translate multi-line parchment text scroll (`display_file` / opening role lore / help / disclosure).
function L.scroll_lines(lines, disp_file, role_code)
	if not lines or #lines == 0 then
		return lines
	end
	local cur <const> = ensure_cache()
	if cur == "english" then
		return lines
	end
	local nh <const> = nh_tbl()
	if not nh then
		return lines
	end

	-- Detect NetHack opening role lore scroll (`It is written in the Book of ...`)
	local first <const> = lines[1] and lines[1].text or ""
	if string_find(first, "It is written in the Book of", 1, true) then
		local role_lbl <const> = lang.t("cc.role." .. (role_code or "Wiz"))
		local lore_raw <const> = lang.t("nh.scroll.opening_lore", { role = role_lbl })
		if lore_raw and lore_raw ~= "nh.scroll.opening_lore" then
			local out <const> = {}
			local n = 0
			for line in string_gmatch(lore_raw .. "\n", "(.-)\n") do
				n = n + 1
				out[n] = { attr = 0, text = line }
			end
			return out
		end
	end

	-- Detect Help / Command Help / History / Tutorial overview files
	if disp_file == "help" or string_find(first, "Welcome to NetHack!", 1, true) then
		local h_raw <const> = lang.t("nh.scroll.help_body")
		if h_raw and h_raw ~= "nh.scroll.help_body" then
			local out <const> = {}
			local n = 0
			for line in string_gmatch(h_raw .. "\n", "(.-)\n") do
				n = n + 1
				out[n] = { attr = 0, text = line }
			end
			return out
		end
	end
	if disp_file == "cmdhelp" or string_find(first, "Long list of NetHack commands", 1, true) then
		local h_raw <const> = lang.t("nh.scroll.cmdhelp_body")
		if h_raw and h_raw ~= "nh.scroll.cmdhelp_body" then
			local out <const> = {}
			local n = 0
			for line in string_gmatch(h_raw .. "\n", "(.-)\n") do
				n = n + 1
				out[n] = { attr = 0, text = line }
			end
			return out
		end
	end

	-- Otherwise translate line-by-line (endgame disclosures, attributes, conducts, vanquished, etc.)
	local out <const> = table_create(#lines, 0)
	for i = 1, #lines do
		local entry <const> = lines[i]
		local txt <const> = entry and entry.text or ""
		if txt == "" then
			out[i] = entry
		else
			out[i] = { attr = entry.attr or 0, text = L.menu_row(txt, false) }
		end
	end
	return out
end

-- Translate death cause string for tombstone stele & endgame header.
function L.death_cause(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then return raw end
	local s <const> = trim(raw)
	local m1 = string_match(s, "^killed by (.+)$")
	if m1 then
		return lang.t("nh.death.killed_by", { killer = L.monster(m1) })
	end
	if string_find(s, "quit", 1, true) then return lang.t("nh.death.quit") end
	if string_find(s, "ascended", 1, true) then return lang.t("nh.death.ascended") end
	if string_find(s, "escaped", 1, true) then return lang.t("nh.death.escaped") end
	if string_find(s, "starvation", 1, true) then return lang.t("nh.death.starved") end
	if string_find(s, "drowned", 1, true) then return lang.t("nh.death.drowned") end
	if string_find(s, "petrified", 1, true) or string_find(s, "turned to stone", 1, true) then
		return lang.t("nh.death.petrified")
	end
	return L.message(s, false)
end

return L
