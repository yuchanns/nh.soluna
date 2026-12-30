-- Zero-boot-cost runtime localization layer for NetHack 5.0 engine output.
-- Pure ASCII logic: all ZH/JP dictionaries live strictly inside on-demand
-- localization/{schinese,japanese}.dl under the `nh` section, keeping English
-- cold-boot bundle size and CJK font fetches at zero.
local math_floor <const> = math.floor
local math_min <const> = math.min
local pairs <const> = pairs
local require <const> = require
local select <const> = select
local string_byte <const> = string.byte
local string_char <const> = string.char
local string_find <const> = string.find
local string_format <const> = string.format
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

local function localize_color_word(col_s, nh)
	local k <const> = norm_key(col_s)
	return (nh and nh.color and nh.color[k]) or col_s
end

local localize_deity

-- Translate an English monster name (handles articles, possessive 'your', adjectives,
-- compound polymorphed/disguised/imitating/shopkeeper/ghost/deity-aligned forms).
-- Upstream monsters.h M2_PNAME unique proper names + x_monnam pronouns
-- (appear with ARTICLE_NONE in y_monnam/mon_nam sentences and should still translate).
local PROPER_OR_PRONOUN_MONS <const> = {
	cerberus = true, vlad_the_impaler = true, medusa = true, croesus = true,
	charon = true, juiblex = true, yeenoghu = true, orcus = true,
	geryon = true, dispater = true, baalzebub = true, asmodeus = true,
	demogorgon = true, death = true, pestilence = true, famine = true,
	lord_carnarvon = true, pelias = true, shaman_karnov = true, earendil = true,
	elwing = true, hippocrates = true, king_arthur = true, orion = true,
	lord_sato = true, twoflower = true, neferet_the_green = true, thoth_amon = true,
	ixoth = true, master_kaen = true, nalzok = true, scorpius = true,
	ashikaga_takauji = true, lord_surtur = true,
	it = true, something = true, someone = true, nobody = true,
	you = true, yourself = true, himself = true, herself = true, itself = true,
	he = true, she = true, they = true, him = true, her = true, them = true,
	everyone = true, somebody = true, anybody = true,
}

-- Live floor player-given monster names (from nh_runtime.c MGIVENNAME on non-M2_PNAME monsters
-- without same-floor real-unique collision), plus per-message event-time overrides so renaming
-- a pet or switching languages never rewrites past chronicle entries and names like "The Wolf"
-- match verbatim before article stripping while unnamed "the wolf" still translates.
local custom_mon_names = nil
local live_custom_raw = ""
local active_custom_override = nil -- nil: use live; false: explicit empty; table: event-time map
local last_ov_raw = nil
local last_ov_tbl = nil

local function parse_custom_names(raw)
	if not raw or raw == "" then return nil end
	local tbl <const> = table_create(0, 4)
	local count = 0
	for tok in string_gmatch(raw, "[^\n]+") do
		local t <const> = trim(tok)
		if t ~= "" then
			tbl[t] = true
			local b1 <const> = string_byte(t, 1)
			if b1 and b1 >= 97 and b1 <= 122 then
				tbl[string_char(b1 - 32) .. string_sub(t, 2)] = true
			end
			count = count + 1
		end
	end
	return count > 0 and tbl or nil
end

local function resolve_override_tbl(raw)
	if raw == "" then return false end
	if raw == last_ov_raw then return last_ov_tbl end
	local tbl <const> = parse_custom_names(raw) or false
	last_ov_raw = raw
	last_ov_tbl = tbl
	return tbl
end

function L.set_custom_mon_names(raw)
	local next_raw <const> = (raw and raw ~= "") and raw or ""
	if next_raw == live_custom_raw then return end
	live_custom_raw = next_raw
	custom_mon_names = parse_custom_names(next_raw)
	cache_mon = table_create(0, 64)
	cache_mon_n = 0
end

function L.monster(raw, preserve_bare_name, custom_override_raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then
		return raw
	end
	local eff_ov = active_custom_override
	if custom_override_raw ~= nil then
		eff_ov = resolve_override_tbl(custom_override_raw)
	end
	local active_cm = nil
	if eff_ov == nil then
		active_cm = custom_mon_names
	elseif eff_ov then
		active_cm = eff_ov
	end
	local use_cache <const> = (eff_ov == nil)
	local cache_k <const> = use_cache and (preserve_bare_name and ("B:" .. raw) or raw) or nil
	if use_cache then
		local cached <const> = cache_mon[cache_k]
		if cached then return cached end
	end
	local nh <const> = nh_tbl()
	if not nh then return raw end
	local mons <const> = nh.mon
	local adj_tbl <const> = nh.mon_adj

	local s = trim(raw)
	-- Match exact event-time or live custom given names BEFORE stripping articles/adjectives
	-- so a pet named "The Wolf" or "Medusa" stays verbatim while unnamed "the wolf" translates.
	if preserve_bare_name and active_cm and s ~= "" and active_cm[s] then
		if use_cache then
			if cache_mon_n >= 256 then
				cache_mon = table_create(0, 64)
				cache_mon_n = 0
			end
			cache_mon[cache_k] = s
			cache_mon_n = cache_mon_n + 1
		end
		return s
	end
	local prefix_parts <const> = {}
	local pn = 0

	-- Strip articles / possessives (track had_article to follow do_name.c:1009 ARTICLE_NONE:
	-- unnamed common species in y_monnam/mon_nam always carry an article; bare names without
	-- an article on preserve_bare_name paths are player-given names and stay verbatim).
	local s_low = string_lower(s)
	local had_article = false
	if string_sub(s_low, 1, 5) == "your " then
		had_article = true
		if adj_tbl and adj_tbl["your"] then pn = pn + 1; prefix_parts[pn] = adj_tbl["your"] end
		s = string_sub(s, 6)
	elseif string_sub(s_low, 1, 4) == "the " then
		had_article = true
		s = string_sub(s, 5)
	elseif string_sub(s_low, 1, 3) == "an " then
		had_article = true
		s = string_sub(s, 4)
	elseif string_sub(s_low, 1, 2) == "a " then
		had_article = true
		s = string_sub(s, 3)
	end
	local had_poor_bare <const> = (not had_article) and (string_sub(s_low, 1, 5) == "poor ")

	-- Leading adjectives (tame, peaceful, invisible, saddled, poor, giant, baby, etc.)
	local changed = true
	while changed and adj_tbl do
		changed = false
		if active_cm and (preserve_bare_name or had_poor_bare) and active_cm[s] then
			break
		end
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

	-- Preserve player-given ARTICLE_NONE names (e.g. "Wolf", "Dragon", "Fox", "poor Wolf",
	-- and custom-named pets even when colliding with an M2_PNAME like "Medusa") verbatim.
	-- When the C bridge explicitly passed empty custom_names (eff_ov == false), bare species
	-- from m_monnam() (e.g. "Pardon me, kitten.") are unnamed and MUST translate normally.
	if eff_ov ~= false and not had_article and not base_m and (preserve_bare_name or had_poor_bare) and s ~= "" then
		local nk_bare <const> = norm_key(s)
		if not PROPER_OR_PRONOUN_MONS[nk_bare] or (active_cm and active_cm[s]) then
			local out_named <const> = (pn > 0 and table_concat(prefix_parts) or "") .. s
			if use_cache then
				if cache_mon_n >= 256 then
					cache_mon = table_create(0, 64)
					cache_mon_n = 0
				end
				cache_mon[cache_k] = out_named
				cache_mon_n = cache_mon_n + 1
			end
			return out_named
		end
	end

	-- Strip trailing endgame/Amulet parentheticals if present directly on a monster string
	local mon_tail = ""
	if string_sub(s, -18) == " (with the Amulet)" then
		mon_tail = lang.t("nh.death.with_amulet")
		s = trim(string_sub(s, 1, -19))
	elseif string_sub(s, -21) == " (with a fake Amulet)" then
		mon_tail = lang.t("nh.death.fake_amulet")
		s = trim(string_sub(s, 1, -22))
	elseif string_sub(s, -14) == " (in disgrace)" then
		mon_tail = lang.t("nh.death.disgrace")
		s = trim(string_sub(s, 1, -15))
	end

	-- Structured compound monster forms from end.c:226-285 (polymorphed, mimicker, chameleon, shopkeeper, ghost)
	local core = nil
	local fm_base, fm_shape = string_match(s, "^(.-)%s+in%s+(.-)%s+form$")
	if fm_base and fm_shape then
		core = lang.t("nh.mon.in_form", { mon = L.monster(fm_base), form = L.monster(fm_shape) })
	end
	if not core then
		local ds_base, ds_fake = string_match(s, "^(.-)%s+disguised as%s+(.+)$")
		if ds_base and ds_fake then
			core = lang.t("nh.mon.disguised", { mon = L.monster(ds_base), fake = L.monster(ds_fake) })
		end
	end
	if not core then
		local im_base, im_fake = string_match(s, "^(.-)%s+imitating%s+(.+)$")
		if im_base and im_fake then
			core = lang.t("nh.mon.imitating", { mon = L.monster(im_base), fake = L.monster(im_fake) })
		end
	end
	if not core then
		local shk_nm = string_match(s, "^(.-),%s+the shopkeeper$")
		if shk_nm then
			core = lang.t("nh.mon.shk_named", { name = trim(shk_nm) })
		end
	end
	if not core then
		local gh_nm = string_match(s, "^ghost of%s+(.+)$")
		if gh_nm then
			core = lang.t("nh.mon.ghost_of", { name = trim(gh_nm) })
		end
	end
	if not core then
		local hl_rest = string_match(s, "^hallucinogen%-distorted%s+(.+)$")
		if hl_rest then
			core = lang.t("nh.mon.mod_hallu", { mon = L.monster(hl_rest) })
		end
	end
	if not core then
		core = dict_lookup(mons, s)
	end
	if not core then
		local md_base, md_god = string_match(s, "^(.-)%s+of%s+([A-Z].+)$")
		if md_base and md_god then
			local b_tr <const> = dict_lookup(mons, md_base)
			local g_tr <const> = localize_deity and localize_deity(md_god) or md_god
			if b_tr and g_tr ~= md_god then
				core = lang.t("nh.mon.of_deity", { mon = b_tr, god = g_tr })
			end
		end
	end
	if not core and not string_find(string_lower(s), " of ", 1, true) and not string_find(string_lower(s), "labeled ", 1, true) then
		-- Only split compound monster names when the leading qualifier is ALSO recognized,
		-- so unrecognized colors/ranks/species (e.g. orange dragon, Arch Priest) never drop prefixes!
		local w1, w2 = string_match(s, "^(.+)%s+(%S+%s+%S+)$")
		local a1 <const> = w1 and ((adj_tbl and adj_tbl[norm_key(w1)]) or (nh.color and nh.color[norm_key(w1)])) or nil
		if w2 and a1 and dict_lookup(mons, w2) then
			core = dict_lookup(mons, w2)
			pn = pn + 1
			prefix_parts[pn] = a1
		else
			local head, tail = string_match(s, "^(.+)%s+(%S+)$")
			local ah <const> = head and ((adj_tbl and adj_tbl[norm_key(head)]) or (nh.color and nh.color[norm_key(head)])) or nil
			if tail and ah and dict_lookup(mons, tail) then
				core = dict_lookup(mons, tail)
				pn = pn + 1
				prefix_parts[pn] = ah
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
	if mon_tail ~= "" then
		out = out .. mon_tail
	end

	if use_cache then
		if cache_mon_n >= 256 then
			cache_mon = table_create(0, 64)
			cache_mon_n = 0
		end
		cache_mon[cache_k] = out
		cache_mon_n = cache_mon_n + 1
	end
	return out
end

local in_paren_item = false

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
	if string_sub(s, -1) == "." then
		s = string_sub(s, 1, -2)
	end
	-- Preserve leading '* ' discovery marker or NetHack slot letter prefix ("a - ...")
	local slot_pfx = ""
	if string_sub(s, 1, 2) == "* " then
		slot_pfx = "* "
		s = trim(string_sub(s, 3))
	end
	local sl, srest = string_match(s, "^([a-zA-Z%$])%s%-%s(.+)$")
	if sl and srest then
		slot_pfx = slot_pfx .. sl .. " - "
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
			local has_cur <const> = string_find(inner, "zorkmid", 1, true) ~= nil or string_find(inner, "gold piece", 1, true) ~= nil
			local z = has_cur and string_match(inner, "^unpaid,%s*(%d+)%s+")
			if z then
				tr = lang.t("nh.tag.unpaid_cost", { n = z })
			else
				local fs = has_cur and string_match(inner, "^for sale,%s*(%d+)%s+")
				local cc = not fs and has_cur and string_match(inner, "^contents,%s*(%d+)%s+")
				local am = not fs and not cc and string_match(inner, "^attached to%s+(.+)$")
				local cl = not fs and not cc and not am and string_match(inner, "^(%d+)%s+of%s+7%s+candles?,%s*lit$")
				local ca = not fs and not cc and not am and not cl and string_match(inner, "^(%d+)%s+of%s+7%s+candles?%s+attached$")
				if fs then
					tr = lang.t("nh.tag.for_sale_cost", { n = fs })
				elseif cc then
					tr = lang.t("nh.tag.contents_cost", { n = cc })
				elseif am then
					tr = lang.t("nh.tag.attached_to", { mon = L.monster(am) })
				elseif cl then
					tr = lang.t("nh.tag.candles_lit", { n = cl })
				elseif ca then
					tr = lang.t("nh.tag.candles_attached", { n = ca })
				elseif string_match(inner, "^%d+:%d+$") or string_match(inner, "^%-%d+:%d+$") then
					local _, chg = string_match(inner, "^([%-%d]+):(%d+)$")
					tr = lang.t("nh.tag.charges", { n = chg })
				elseif string_match(inner, "^%d+%s+in%s+total$") then
					local tot_n = string_match(inner, "^(%d+)%s+in%s+total$")
					tr = lang.t("nh.tag.in_total", { n = tot_n })
				elseif string_match(inner, "^%d+%s+times?$") then
					tr = paren
				else
					local inner_tr = dict_lookup(suf_tbl, inner)
					if not inner_tr and inner ~= "" and not string_match(inner, "^[A-Z0-9%s%-]+$") then
						local app_tr = dict_lookup(items, inner)
							or dict_lookup(nh.color, inner)
							or dict_lookup(adj_tbl, inner)
							or dict_lookup(mat_tbl, inner)
						if not app_tr and not in_paren_item then
							in_paren_item = true
							local sub_it <const> = L.item(inner)
							in_paren_item = false
							if sub_it ~= inner then
								app_tr = sub_it
							end
						end
						if app_tr then
							inner_tr = "(" .. app_tr .. ")"
						end
					end
					tr = inner_tr or paren
				end
			end
		end
		if tr and tr ~= "" then
			nn = nn + 1
			notes[nn] = tr
		end
		s = trim(head)
	end

	-- Extract container contents phrase ("a sack containing 2 items")
	local c_head, c_cnt = string_match(s, "^(.-)%s+containing%s+(%d+)%s+items?$")
	if c_head and c_cnt then
		nn = nn + 1
		notes[nn] = lang.t("nh.tag.containing", { n = c_cnt })
		s = trim(c_head)
	end

	-- Leading quantity ("3 ", "a pair of ", "a ", "an ", "the ", "your ", "some ")
	local qty_pfx = ""
	local qnum, qrest = string_match(s, "^(%d+)%s+(.+)$")
	if qnum and qrest then
		qty_pfx = qnum .. " "
		s = qrest
	else
		local low = string_lower(s)
		if string_sub(low, 1, 10) == "a pair of " then
			s = string_sub(s, 11)
		elseif string_sub(low, 1, 8) == "pair of " then
			s = string_sub(s, 9)
		elseif string_sub(low, 1, 9) == "pairs of " then
			s = string_sub(s, 10)
		elseif string_sub(low, 1, 5) == "your " then
			s = string_sub(s, 6)
		elseif string_sub(low, 1, 5) == "some " then
			s = string_sub(s, 6)
		elseif string_sub(low, 1, 4) == "the " then
			s = string_sub(s, 5)
		elseif string_sub(low, 1, 3) == "an " then
			s = string_sub(s, 4)
		elseif string_sub(low, 1, 2) == "a " then
			s = string_sub(s, 3)
		end
	end
	if string_sub(string_lower(s), 1, 8) == "pair of " then
		s = string_sub(s, 9)
	elseif string_sub(string_lower(s), 1, 9) == "pairs of " then
		s = string_sub(s, 10)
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
		-- "worthless piece(s) of <color> glass"
		if not core then
			local gcol = string_match(low, "^worthless pieces? of (.+) glass$")
			if gcol then
				core = lang.t("nh.fmt.worthless_glass", { col = localize_color_word(gcol, nh) })
			end
		end
		-- "glob(s) of <pudding/ooze/slime>"
		if not core then
			local gmon = string_match(low, "^globs? of (.+)$")
			if gmon then
				core = lang.t("nh.fmt.glob_of", { mon = L.monster(gmon) })
			end
		end
		-- "splash(es) of [<kind> ]venom"
		if not core then
			local vkind = string_match(low, "^splash[es]* of (.+) venom$")
			if vkind then
				local vk_tr <const> = dict_lookup(nh.of_effect, vkind) or dict_lookup(adj_tbl, vkind) or vkind
				core = lang.t("nh.fmt.splash_venom_kind", { kind = vk_tr })
			elseif string_match(low, "^splash[es]* of venom$") then
				core = dict_lookup(items, "splash of venom")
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
		if not core then
			core = dict_lookup(nh.of_effect, s) or dict_lookup(nh.spell, s)
		end
	end

	if not core and mn == 0 and ench == "" and nn == 0 and not user_name and slot_pfx == "" and qty_pfx == "" then
		if cache_item_n >= 512 then
			cache_item = table_create(0, 128)
			cache_item_n = 0
		end
		cache_item[raw] = raw
		cache_item_n = cache_item_n + 1
		return raw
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

-- Translate a discovery entry (`nh_runtime.c` stores bare OBJ_NAME(*ocl) for known items
-- and `OBJ_DESCR (uname)` for player-called unknown appearances) using oclass context.
local DISC_OF_CLASS <const> = {
	[4] = "ring",
	[8] = "potion",
	[9] = "scroll",
	[10] = "spellbook",
	[11] = "wand",
}

local DISC_NOUN_CLASS <const> = {
	[4] = "ring",
	[5] = "amulet",
	[8] = "potion",
	[9] = "scroll",
	[10] = "spellbook",
	[11] = "wand",
	[13] = "gem",
}

function L.discovery(raw, oclass, known)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	local s <const> = trim(raw)
	local of_kind <const> = DISC_OF_CLASS[oclass]
	if cur == "english" then
		if known and of_kind and not string_find(s, " of ", 1, true)
			and not string_find(s, "Book of", 1, true) and s ~= "novel" then
			return of_kind .. " of " .. s
		end
		return s
	end
	local nh <const> = nh_tbl()
	if not nh then return s end
	if not known then
		local descr, uname = string_match(s, "^(.-)%s*%(([^()]+)%)$")
		if descr and uname then
			local noun <const> = DISC_NOUN_CLASS[oclass]
			local tr_descr = nil
			if oclass == 9 then
				tr_descr = lang.t("nh.fmt.scroll_labeled", { lbl = descr })
			elseif noun then
				tr_descr = L.item(descr .. " " .. noun)
			else
				tr_descr = L.item(descr)
			end
			return tr_descr .. " (" .. uname .. ")"
		end
	end
	if of_kind then
		-- Unique books/items already present directly in nh.item (e.g. Book of the Dead, novel)
		local direct <const> = dict_lookup(nh.item, s)
		if direct then return direct end
		local combined <const> = string_find(s, " of ", 1, true) and s or (of_kind .. " of " .. s)
		return L.item(combined)
	end
	return L.item(s)
end

function L.spell(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then return raw end
	local nh <const> = nh_tbl()
	if not nh then return raw end
	local inner <const> = string_match(raw, '^the%s+"(.+)"%s+spell$')
		or string_match(raw, '^"(.+)"$')
		or raw
	return dict_lookup(nh.spell, inner) or inner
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

local SPECIAL_NO_DLVL <const> = {
	astral_plane = true,
	the_astral_plane = true,
	air = true,
	earth = true,
	fire = true,
	water = true,
	plane_of_air = true,
	plane_of_earth = true,
	plane_of_fire = true,
	plane_of_water = true,
	fort_ludios = true,
}

function L.dungeon(raw, dlevel)
	if not raw or raw == "" then
		return dlevel and dlevel > 0 and lang.t("sl.dlvl", { n = dlevel }) or ""
	end
	local cur <const> = ensure_cache()
	local nh <const> = nh_tbl()
	local clean <const> = trim(raw)
	-- botl.c:453 "Home N" (Quest branch levels)
	local home_n = string_match(clean, "^Home%s+(%d+)$")
	if home_n then
		return lang.t("nh.dungeon.home_lvl", { n = home_n })
	end
	-- botl.c:463 "Dlvl:N" / "Tutorial:N"
	local bname, bnum = string_match(clean, "^(.-):(%d+)$")
	if bname and bnum then
		if bname == "Dlvl" then
			return lang.t("hud.dlvl_short", { n = bnum })
		end
		local tname <const> = (cur ~= "english" and nh and dict_lookup(nh.dungeon, bname)) or bname
		return tname .. " " .. lang.t("hud.dlvl_short", { n = bnum })
	end
	local nk <const> = norm_key(clean)
	local base = (cur ~= "english" and nh and dict_lookup(nh.dungeon, clean)) or clean
	if SPECIAL_NO_DLVL[nk] then
		return base
	end
	if dlevel and dlevel > 0 and not string_find(base, tostring(dlevel), 1, true) then
		return base .. " - " .. lang.t("sl.dlvl", { n = dlevel })
	end
	return base
end

function L.dungeon_short(raw, dlevel)
	local clean <const> = trim(raw or "")
	if clean ~= "" then
		local home_n = string_match(clean, "^Home%s+(%d+)$")
		if home_n then
			return lang.t("nh.dungeon.home_short", { n = home_n })
		end
		if SPECIAL_NO_DLVL[norm_key(clean)] then
			return L.dungeon(clean)
		end
	end
	return lang.t("hud.dlvl_short", { n = (dlevel and dlevel > 0) and dlevel or 1 })
end

local EXTCMD_TOUCH_KEY <const> = {
	suspend = "nh.extcmd_touch.suspend",
	whatdoes = "nh.extcmd_touch.whatdoes",
	swap = "nh.extcmd_touch.swap",
	takeoffall = "nh.extcmd_touch.takeoffall",
}

function L.extcmd_desc(name, raw_desc, touch_ui)
	local cur <const> = ensure_cache()
	if touch_ui and name then
		local tkey <const> = EXTCMD_TOUCH_KEY[norm_key(name)]
		if tkey then
			local tv <const> = lang.t(tkey)
			if tv and tv ~= tkey then
				return tv
			end
		end
	end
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

local HIT_VERBS <const> = {
	hit = true, bash = true, lash = true, smite = true, joust = true, strike = true,
}
local MON_HIT_VERBS <const> = {
	hits = true, claws = true, scratches = true, kicks = true, butts = true,
	stings = true, touches = true, strikes = true, squeezes = true, headbutts = true,
	hugs = true, engulfs = true,
}
local MON_MM_PATTERNS <const> = {
	" hits ", " bites ", " claws ", " scratches ", " kicks ",
	" stings ", " strikes ", " butts ", " touches ", " hugs ",
}
local POIS_PART_KEYS <const> = {
	bite = "nh.msg.pois_bite",
	sting = "nh.msg.pois_sting",
	weapon = "nh.msg.pois_weapon",
	attack = "nh.msg.pois_attack",
	contact = "nh.msg.pois_contact",
	gaze = "nh.msg.pois_gaze",
	claw = "nh.msg.pois_claw",
	claws = "nh.msg.pois_claw",
	kick = "nh.msg.pois_kick",
	butt = "nh.msg.pois_butt",
	touch = "nh.msg.pois_contact",
}
local FALL_TRAP_KEYS <const> = {
	pit = "nh.trap.pit",
	["spiked pit"] = "nh.trap.spiked_pit",
	hole = "nh.trap.hole",
	chasm = "nh.trap.chasm",
	water = "nh.trap.water",
	lava = "nh.trap.lava",
	pool = "nh.trap.pool",
}
local END_VERB_LIST <const> = {
	{ "dissolved in the lava", "nh.end.v_dissolved" },
	{ "turned into slime",     "nh.end.v_slimed" },
	{ "turned to stone",       "nh.end.v_petrified" },
	{ "were genocided",        "nh.end.v_genocided" },
	{ "were poisoned",         "nh.end.v_poisoned" },
	{ "were crushed",          "nh.end.v_crushed" },
	{ "were tricked",          "nh.end.v_tricked" },
	{ "passed away",           "nh.end.v_died" },
	{ "panicked",              "nh.end.v_panicked" },
	{ "ascended",              "nh.end.v_ascended" },
	{ "starved",               "nh.end.v_starved" },
	{ "drowned",               "nh.end.v_drowned" },
	{ "escaped",               "nh.end.v_escaped" },
	{ "choked",                "nh.end.v_choked" },
	{ "burned",                "nh.end.v_burned" },
	{ "died",                  "nh.end.v_died" },
	{ "quit",                  "nh.end.v_quit" },
}
local END_VERB_MAP <const> = {}
for i = 1, #END_VERB_LIST do
	END_VERB_MAP[END_VERB_LIST[i][1]] = END_VERB_LIST[i][2]
end
local HAVE_PAST_VERBS <const> = {
	attempted = true, followed = true, genocided = true, entered = true, completed = true,
	defeated = true, learned = true, consulted = true, read = true, gained = true,
	reached = true, attained = true, disabled = true, encountered = true, hit = true,
	polymorphed = true, changed = true, violated = true, handled = true, obtained = true,
}

local ATTR_KEYS <const> = {
	strength = "sheet.stat.1",
	intelligence = "sheet.stat.2",
	wisdom = "sheet.stat.3",
	dexterity = "sheet.stat.4",
	constitution = "sheet.stat.5",
	charisma = "sheet.stat.6",
}

local ATTRIB_POS <const> = {
	strong = "sheet.stat.1",
	smart = "sheet.stat.2",
	wise = "sheet.stat.3",
	agile = "sheet.stat.4",
	tough = "sheet.stat.5",
	charismatic = "sheet.stat.6",
}
local ATTRIB_NEG <const> = {
	weak = "sheet.stat.1",
	stupid = "sheet.stat.2",
	foolish = "sheet.stat.3",
	clumsy = "sheet.stat.4",
	fragile = "sheet.stat.5",
	repulsive = "sheet.stat.6",
}

local PRINV_PREFIXES <const> = {
	["Splitting"] = "nh.prinv.split",
	["Moving"] = "nh.prinv.move",
	["Swapping"] = "nh.prinv.swap",
	["Merging"] = "nh.prinv.merge",
	["Collecting"] = "nh.prinv.collect",
	["Splitting and merging"] = "nh.prinv.split_merge",
	["You ready"] = "nh.prinv.ready",
	["You find old loot"] = "nh.prinv.old_loot",
	["Endgame prerequisite"] = "nh.prinv.endgame_req",
	["Just picked up"] = "nh.prinv.just_picked",
	["You catch"] = "nh.prinv.catch",
	["You steal"] = "nh.prinv.steal",
}

-- pickup.c:66-70, 1906, 1992, 2803: non-colon encumbrance prinv() prefixes
local PICKUP_LOAD_PREFIXES <const> = {
	{ "You have a little trouble lifting ", 34, "nh.prinv.load1_lift" },
	{ "You have trouble lifting ", 25, "nh.prinv.load2_lift" },
	{ "You have much trouble lifting ", 30, "nh.prinv.load3_lift" },
	{ "You have extreme difficulty lifting ", 36, "nh.prinv.load4_lift" },
	{ "You have a little trouble removing ", 35, "nh.prinv.load1_rem" },
	{ "You have trouble removing ", 26, "nh.prinv.load2_rem" },
	{ "You have much trouble removing ", 31, "nh.prinv.load3_rem" },
	{ "You have extreme difficulty removing ", 37, "nh.prinv.load4_rem" },
}

local ENGRAVE_VERBS <const> = {
	["write in"] = "nh.engr.v_write",
	["add to the writing in"] = "nh.engr.v_add_write",
	["engrave on"] = "nh.engr.v_engrave",
	["add to the epitaph on"] = "nh.engr.v_add_epitaph",
	["engrave in"] = "nh.engr.v_engrave",
	["add to the engraving in"] = "nh.engr.v_add_engrave",
	["burn into"] = "nh.engr.v_burn",
	["melt into"] = "nh.engr.v_melt",
	["add to the text burned into"] = "nh.engr.v_add_burn",
	["add to the text melted into"] = "nh.engr.v_add_melt",
	["scribble on"] = "nh.engr.v_scribble",
	["add to the graffiti on"] = "nh.engr.v_add_scribble",
	["scrawl on"] = "nh.engr.v_scrawl",
	["add to the scrawl on"] = "nh.engr.v_add_scrawl",
	["write strangely on"] = "nh.engr.v_write",
	["add to the weird writing on"] = "nh.engr.v_add_write",
}

local ENGRAVE_LOCS <const> = {
	dust = "nh.engr.loc_dust",
	frost = "nh.engr.loc_frost",
	floor = "nh.engr.loc_floor",
	ground = "nh.engr.loc_ground",
	ice = "nh.engr.loc_ice",
	headstone = "nh.engr.loc_headstone",
	gravestone = "nh.engr.loc_headstone",
	rock = "nh.engr.loc_rock",
	stone = "nh.engr.loc_rock",
	altar = "nh.engr.loc_altar",
	bridge = "nh.engr.loc_bridge",
	drawbridge = "nh.engr.loc_bridge",
	stairs = "nh.engr.loc_stairs",
	wall = "nh.engr.loc_wall",
	doorway = "nh.engr.loc_doorway",
	fountain = "nh.engr.loc_fountain",
	water = "nh.engr.loc_water",
	lava = "nh.engr.loc_lava",
	bottom = "nh.engr.loc_bottom",
	air = "nh.engr.loc_air",
	["air bubble"] = "nh.engr.loc_air",
	cloud = "nh.engr.loc_air",
	maw = "nh.engr.loc_maw",
	husk = "nh.engr.loc_maw",
}

local BODY_PARTS <const> = {
	fingertip = "nh.engr.bp_fingertip",
	finger = "nh.engr.bp_fingertip",
	["ring-finger"] = "nh.engr.bp_fingertip",
	hand = "nh.engr.bp_hand",
	hands = "nh.engr.bp_hands",
	paw = "nh.engr.bp_paw",
	paws = "nh.engr.bp_paw",
	claw = "nh.engr.bp_claw",
	claws = "nh.engr.bp_claw",
	talon = "nh.engr.bp_claw",
	tentacle = "nh.engr.bp_tentacle",
	beak = "nh.engr.bp_beak",
	nose = "nh.engr.bp_nose",
	pseudopod = "nh.engr.bp_pseudopod",
	["pseudopod extension"] = "nh.engr.bp_pseudopod",
	foreclaw = "nh.engr.bp_foreclaw",
	wing = "nh.engr.bp_wing",
	forehoof = "nh.engr.bp_forehoof",
	hypha = "nh.engr.bp_hypha",
	face = "nh.engr.bp_face",
	eyes = "nh.engr.bp_eyes",
	eye = "nh.engr.bp_eyes",
}

local PIOUS_KEYS <const> = {
	piously = "nh.insight.align_pious",
	devoutly = "nh.insight.align_devout",
	fervently = "nh.insight.align_fervent",
	stridently = "nh.insight.align_strident",
	haltingly = "nh.insight.align_halting",
	nominally = "nh.insight.align_nominal",
	insufficiently = "nh.insight.align_insuff",
}

local function localize_surface(loc_s)
	local k <const> = ENGRAVE_LOCS[string_lower(trim(loc_s))]
	return k and lang.t(k) or loc_s
end

local function localize_body_part(bp_s)
	local k <const> = BODY_PARTS[string_lower(trim(bp_s))]
	return k and lang.t(k) or bp_s
end

-- Exact engrave.c:1438-1457 finish messages (never match do_wear.c disrobing/disarming!)
local ENGRAVE_FINISH_MSGS <const> = {
	["You finish writing in the dust."] = true,
	["You finish writing in the frost."] = true,
	["You finish engraving."] = true,
	["You finish melting your message into the ice."] = true,
	["You finish burning your message into the floor."] = true,
	["You finish defacing the dungeon."] = true,
	["You finish scrawling."] = true,
	["You finish your weird engraving."] = true,
}

-- Translate ONLY built-in tutorial engraving text (strictly gated on is_tutorial == true).
-- Returns nil for normal games or player-authored text like "Elbereth", "Never mind.", or "cast a spell".
function L.tutorial_text(raw, touch_ui, is_tutorial)
	if not is_tutorial or not raw or raw == "" then return nil end
	local cur <const> = ensure_cache()
	local s <const> = string_gsub(trim(raw), "%s+", " ")
	if cur == "english" then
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
			elseif string_find(s, "to cast a spell", 1, true) then
				return "Open Spells on the dock to cast known spells."
			end
		end
		return nil
	end
	local nh <const> = nh_tbl()
	local tut <const> = nh and nh.tut
	if tut then
		for i = 1, #tut do
			local entry <const> = tut[i]
			if entry and entry[1] and string_find(s, entry[1], 1, true) then
				return entry[2]
			end
		end
	end
	return nil
end

local function localize_getpos_goal(goal, nh)
	local g <const> = trim(goal)
	if nh and nh.getpos_goal then
		local hit <const> = dict_lookup(nh.getpos_goal, g)
		if hit then return hit end
	end
	return g
end

local function localize_terrain_desc(raw, nh)
	local s <const> = trim(raw)
	if s == "" or not nh or not nh.terrain then return nil end
	local hit <const> = dict_lookup(nh.terrain, s)
	if hit then return hit end
	local no_art = string_match(s, "^[Aa]n?%s+(.+)$") or string_match(s, "^[Tt]he%s+(.+)$")
	if no_art then
		local hit2 <const> = dict_lookup(nh.terrain, no_art)
		if hit2 then return hit2 end
	end
	return nil
end

local function localize_shop_type(st, nh)
	local t <const> = nh and nh.shop_type and dict_lookup(nh.shop_type, st)
	return t or st
end

local function localize_shop_obj(raw_obj)
	local co = string_match(raw_obj, "^the contents of (.+)$")
	if co then return lang.t("nh.bill.contents_of", { item = L.item(co) }) end
	local ac = string_match(raw_obj, "^(.+) and its contents$")
	if ac then return lang.t("nh.bill.and_contents", { item = L.item(ac) }) end
	return L.item(raw_obj)
end

local function localize_shop_offer(s)
	local so_only = true
	local so_shk, so_n, so_obj = string_match(s, "^(.-) offers only (%d+) gold pieces? for (.+)%.%s+Sell [a-z]+%?$")
	if not so_shk then
		so_only = false
		so_shk, so_n, so_obj = string_match(s, "^(.-) offers (%d+) gold pieces? for (.+)%.%s+Sell [a-z]+%?$")
	end
	if so_shk and so_n and so_obj then
		local obj_tr
		local in_cont = string_match(so_obj, "^your items? in (.+)$")
		local and_cont = not in_cont and string_match(so_obj, "^(.+) and its contents$")
		local and_in = not in_cont and not and_cont and string_match(so_obj, "^(.+) and items? inside$")
		if in_cont then
			obj_tr = lang.t("nh.shop.sell_in_cont", { item = localize_shop_obj(in_cont) })
		elseif and_cont then
			obj_tr = lang.t("nh.bill.and_contents", { item = localize_shop_obj(and_cont) })
		elseif and_in then
			obj_tr = lang.t("nh.shop.sell_and_inside", { item = localize_shop_obj(and_in) })
		else
			obj_tr = localize_shop_obj(so_obj)
		end
		local key <const> = so_only and "nh.shop.offer_only" or "nh.shop.offer_sell"
		return lang.t(key, { shk = so_shk, n = so_n, item = obj_tr })
	end
	local cr_n, cr_obj = string_match(s, "^Will you accept (%d+) [a-z ]+ in credit for (.+)%?$")
	if cr_n and cr_obj then
		return lang.t("nh.shop.accept_credit", { n = cr_n, item = localize_shop_obj(cr_obj) })
	end
	return nil
end

-- Translate NetHack gameplay message / status feedback / tutorial engraving.
-- `touch_ui`: when true, suppresses keyboard-specific phrases in tutorial hints, safety guards & slot letters.
-- `is_tutorial`: when true, enables built-in tutorial engraving translation; normal games preserve all player text verbatim.
local ALL_QUEST_SECS <const> = {
	"common", "Wiz", "Val", "Tou", "Ran", "Rog", "Sam",
	"Kni", "Bar", "Mon", "Pri", "Arc", "Hea", "Cav",
}
local QUEST_IDX_CACHE <const> = {}
local QUEST_TERMS_CACHE <const> = {}

local function build_quest_section_index(src_map)
	local out <const> = {}
	if type(src_map) ~= "table" then return out end
	for sec, list in pairs(src_map) do
		if type(list) == "table" then
			local by_pfx <const> = {}
			local wild <const> = {}
			local wn = 0
			for i = 1, #list do
				local entry <const> = list[i]
				local pfx <const> = entry and entry[1] or ""
				if pfx ~= "" then
					local b = by_pfx[pfx]
					if not b then
						b = {}
						by_pfx[pfx] = b
					end
					b[#b + 1] = entry
				else
					wn = wn + 1
					wild[wn] = entry
				end
			end
			out[sec] = { by_pfx = by_pfx, wild = wild }
		end
	end
	return out
end

local function ensure_quest_index(cur)
	if cur == "english" then return nil end
	local cached <const> = QUEST_IDX_CACHE[cur]
	if cached ~= nil then
		return cached or nil
	end
	local qdata <const> = lang.quest and lang.quest(cur) or nil
	if not qdata then
		QUEST_IDX_CACHE[cur] = false
		return nil
	end
	local qidx <const> = {
		terms = qdata.terms or {},
		scrolls = build_quest_section_index(qdata.scrolls),
		lines = build_quest_section_index(qdata.lines),
	}
	qdata.scrolls = nil
	qdata.lines = nil
	QUEST_IDX_CACHE[cur] = qidx
	QUEST_TERMS_CACHE[cur] = qidx.terms
	return qidx
end

local function ensure_quest_terms(cur)
	if cur == "english" then return nil end
	local cached <const> = QUEST_TERMS_CACHE[cur]
	if cached ~= nil then
		return cached or nil
	end
	local qidx <const> = QUEST_IDX_CACHE[cur]
	if qidx then
		QUEST_TERMS_CACHE[cur] = qidx.terms
		return qidx.terms
	end
	local qdata <const> = lang.quest and lang.quest(cur) or nil
	if not qdata or type(qdata.terms) ~= "table" then
		QUEST_TERMS_CACHE[cur] = false
		return nil
	end
	local terms <const> = qdata.terms
	qdata.scrolls = nil
	qdata.lines = nil
	QUEST_TERMS_CACHE[cur] = terms
	return terms
end

local HILITE_ENUM_FLDS <const> = {
	hunger = true,
	alignment = true,
	["carrying-capacity"] = true,
	title = true,
}

local function localize_status_hilite_val(nh, raw_s, keep_orig_title)
	local k <const> = norm_key(raw_s)
	local tr <const> = (nh.opt_sub and nh.opt_sub[k])
		or (nh.align and nh.align[k])
		or (nh.encumb and nh.encumb[k])
	if tr then
		return tr
	end
	if string_byte(raw_s, 1) == 34 then
		local qterms <const> = ensure_quest_terms(lang.current())
		if qterms then
			local t1 <const>, t2 <const> = string_match(raw_s, '^"([^"]+)" or "([^"]+)"$')
			if t1 and t2 then
				local r1 <const> = qterms[norm_key(t1)]
				local r2 <const> = qterms[norm_key(t2)]
				if r1 or r2 then
					local joined <const> = lang.t("nh.hl.or_join", { a = r1 or t1, b = r2 or t2 })
					return keep_orig_title and (raw_s .. "  " .. joined) or joined
				end
			else
				local t0 <const> = string_match(raw_s, '^"([^"]+)"$')
				if t0 then
					local r0 <const> = qterms[norm_key(t0)]
					if r0 then
						return keep_orig_title and (raw_s .. "  " .. r0) or r0
					end
				end
			end
		end
	end
	return raw_s
end

local function localize_hl_conditions(nh, cnd_s)
	local opt_sub <const> = nh.opt_sub
	if not opt_sub then return cnd_s end
	local direct <const> = opt_sub["cond_" .. norm_key(cnd_s)]
	if direct then return direct end
	if not string_find(cnd_s, "+", 1, true) then
		return cnd_s
	end
	local parts <const> = {}
	local n = 0
	for part in string_gmatch(cnd_s, "[^+]+") do
		n = n + 1
		parts[n] = opt_sub["cond_" .. norm_key(part)] or part
	end
	return table_concat(parts, "+")
end

local function localize_hl_is_cond(nh, fld, cond_s)
	local v = string_match(cond_s, "^less than (.+)$")
	if v then return lang.t("nh.hl.less_than", { v = v }) end
	v = string_match(cond_s, "^more than (.+)$")
	if v then return lang.t("nh.hl.more_than", { v = v }) end
	v = string_match(cond_s, "^(.+) or less$")
	if v then return lang.t("nh.hl.or_less", { v = v }) end
	v = string_match(cond_s, "^(.+) or more$")
	if v then return lang.t("nh.hl.or_more", { v = v }) end
	if HILITE_ENUM_FLDS[fld] then
		local inner <const> = string_match(cond_s, "^'(.+)'$")
		if inner then
			return localize_status_hilite_val(nh, inner, false)
		end
	end
	return cond_s
end

local function localize_quest_capture(code, raw_val, qterms, hero_name)
	local base <const> = string_sub(code, 1, 1)
	local suf <const> = string_sub(code, 2, 2)
	if base == "p" then
		local pv <const> = trim(raw_val or "")
		if hero_name and hero_name ~= "" then
			local low_p <const> = string_lower(pv)
			if low_p == "wizard" or low_p == "wizard's" then
				return hero_name
			end
		end
		return raw_val
	end
	local v = trim(raw_val or "")
	if v == "" then return "" end
	if suf == "h" or suf == "H" or suf == "i" or suf == "I" or suf == "j" or suf == "J" then
		return (qterms and qterms[norm_key(v)]) or v
	end
	if suf == "s" or suf == "S" then
		v = string_gsub(v, "'s?$", "")
	elseif suf == "a" or suf == "A" then
		v = string_gsub(v, "^[Aa]n?%s+", "")
	end
	local hit = qterms and qterms[norm_key(v)] or nil
	if hit then return hit end
	if (suf == "p" or suf == "P") and qterms then
		local nk <const> = norm_key(v)
		if string_sub(nk, -3) == "ies" then
			hit = qterms[string_sub(nk, 1, -4) .. "y"]
		elseif string_sub(nk, -3) == "ves" then
			hit = qterms[string_sub(nk, 1, -4) .. "f"]
		elseif string_sub(nk, -2) == "es" then
			hit = qterms[string_sub(nk, 1, -3)]
		end
		if not hit and string_sub(nk, -1) == "s" then
			hit = qterms[string_sub(nk, 1, -2)]
		end
		if hit then return hit end
	end
	if base == "o" or base == "O" then
		local it <const> = L.item(v)
		if it ~= v then return it end
		local mt <const> = L.monster(v)
		return (mt ~= v) and mt or v
	end
	local mt <const> = L.monster(v)
	if mt ~= v then return mt end
	local it <const> = L.item(v)
	return (it ~= v) and it or v
end

local function apply_quest_captures(entry, qterms, hero_name, c1, ...)
	if c1 == nil then
		return nil
	end
	local toks_csv <const> = entry[3]
	if toks_csv == "" then
		return string_gsub(entry[4], "%%%%", "%%")
	end
	local vals <const> = {}
	local extra_n <const> = select("#", ...)
	local ci = 0
	for code in string_gmatch(toks_csv .. ",", "([^,]+),") do
		ci = ci + 1
		local rv <const> = (ci == 1) and c1 or (ci - 1 <= extra_n and select(ci - 1, ...) or nil)
		if rv ~= nil then
			local tr <const> = localize_quest_capture(code, rv, qterms, hero_name)
			vals[code] = tr
			local base <const> = string_sub(code, 1, 1)
			local suf <const> = string_sub(code, 2, 2)
			local is_pron <const> = (suf == "h" or suf == "H" or suf == "i" or suf == "I" or suf == "j" or suf == "J")
			if not is_pron or vals[base] == nil then
				vals[base] = tr
			end
		end
	end
	return string_gsub(entry[4], "%%([A-Za-z%%])", function(ch)
		if ch == "%" then return "%" end
		return vals[ch] or ("%" .. ch)
	end)
end

local function match_quest_entry(norm_s, entry, qterms, hero_name)
	return apply_quest_captures(entry, qterms, hero_name, string_match(norm_s, entry[2]))
end

local function check_quest_sec(sec_map, sec, norm_s, pfx4, qterms, hero_name)
	local sb <const> = sec_map[sec]
	if not sb then return nil end
	local bucket <const> = sb.by_pfx[pfx4]
	if bucket then
		for i = 1, #bucket do
			local hit <const> = match_quest_entry(norm_s, bucket[i], qterms, hero_name)
			if hit then return hit end
		end
	end
	local wild <const> = sb.wild
	for i = 1, #wild do
		local hit <const> = match_quest_entry(norm_s, wild[i], qterms, hero_name)
		if hit then return hit end
	end
	return nil
end

local function match_quest_bucketed(sec_map, norm_s, pfx4, role_code, qterms, hero_name)
	if role_code and role_code ~= "" then
		local h <const> = check_quest_sec(sec_map, role_code, norm_s, pfx4, qterms, hero_name)
		if h then return h end
		return check_quest_sec(sec_map, "common", norm_s, pfx4, qterms, hero_name)
	end
	for si = 1, #ALL_QUEST_SECS do
		local h <const> = check_quest_sec(sec_map, ALL_QUEST_SECS[si], norm_s, pfx4, qterms, hero_name)
		if h then return h end
	end
	return nil
end

local function match_quest_scroll(joined_s, role_code, hero_name)
	local cur <const> = ensure_cache()
	local qidx <const> = ensure_quest_index(cur)
	if not qidx then return nil end
	local norm_s <const> = trim(string_gsub(joined_s, "%s+", " "))
	if norm_s == "" then return nil end
	local pfx4 <const> = string_lower(string_sub(norm_s, 1, 4))
	return match_quest_bucketed(qidx.scrolls, norm_s, pfx4, role_code, qidx.terms, hero_name)
end

local function match_quest_line(norm_s, role_code, hero_name)
	local cur <const> = ensure_cache()
	local qidx <const> = ensure_quest_index(cur)
	if not qidx or norm_s == "" then return nil end
	local pfx4 <const> = string_lower(string_sub(norm_s, 1, 4))
	local hit <const> = match_quest_bucketed(qidx.lines, norm_s, pfx4, role_code, qidx.terms, hero_name)
	if hit then return hit end
	if string_sub(norm_s, 1, 1) == "[" and string_sub(norm_s, -1) == "]" then
		local inner <const> = trim(string_sub(norm_s, 2, -2))
		if inner ~= "" then
			local ipfx4 <const> = string_lower(string_sub(inner, 1, 4))
			local hs <const> = match_quest_bucketed(qidx.scrolls, inner, ipfx4, role_code, qidx.terms, hero_name)
			if hs then
				return "[" .. string_gsub(hs, "%s*\n+%s*", " ") .. "]"
			end
		end
	end
	return nil
end

-- On-demand gameplay message catalog (localization/messages_{lang}.dl):
-- O(1) exact literal hash table + 4-char prefix-indexed / substring-anchored templates.
local MSG_IDX_CACHE <const> = {}
local MSG_CAP_VALS <const> = {}

local function escape_msg_lit(s)
	return (string_gsub(s, "([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"))
end

-- Upstream set_occupation() labels (allmain.c, spell.c, engrave.c, dig.c, apply.c, eat.c, do.c, do_wear.c, lock.c, cmd.c)
local OCC_EXACT <const> = {
	waiting = "nh.occ.waiting",
	searching = "nh.occ.searching",
	studying = "nh.occ.studying",
	engraving = "nh.occ.engraving",
	digging = "nh.occ.digging",
	chopping = "nh.occ.chopping",
	["setting the trap"] = "nh.occ.setting_the_trap",
	["opening the tin"] = "nh.occ.opening_the_tin",
	["eating non-food"] = "nh.occ.eating_non_food",
	disrobing = "nh.occ.disrobing",
	disarming = "nh.occ.disarming",
	["unlocking the door"] = "nh.occ.unlocking_the_door",
	["locking the door"] = "nh.occ.locking_the_door",
	["unlocking the chest"] = "nh.occ.unlocking_the_chest",
	["locking the chest"] = "nh.occ.locking_the_chest",
	["unlocking the box"] = "nh.occ.unlocking_the_box",
	["locking the box"] = "nh.occ.locking_the_box",
	["picking the lock"] = "nh.occ.picking_the_lock",
	["forcing the lock"] = "nh.occ.forcing_the_lock",
}

local function match_occ_text(s)
	if not s or s == "" then return nil end
	local k <const> = OCC_EXACT[s]
	if k then return lang.t(k) end
	if string_sub(s, 1, 7) == "eating " then
		local item_s <const> = string_sub(s, 8)
		if item_s ~= "" then
			return lang.t("nh.occ.eating_item", { item = L.item(item_s) })
		end
	elseif string_sub(s, 1, 16) == "wiping off your " then
		local bp_s <const> = string_sub(s, 17)
		if bp_s ~= "" then
			return lang.t("nh.occ.wiping_off", { part = localize_body_part(bp_s) })
		end
	end
	return nil
end

function L.occ_text(raw)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	local s <const> = trim(raw)
	if cur == "english" then return s end
	return match_occ_text(s) or s
end

-- Templates in messages_*.dl where %m is preceded by an external article/quantifier/modifier
-- expect a bare species name rather than a Monnam()/mon_nam() phrase.
local BARE_MON_PRE_SUFFIXES <const> = {
	"the ", "The ", "a ", "A ", "an ", "An ", "this ", "This ", "enormous ", "stream of ",
	"made from ", "fried ", "new ", "awake ", "blind ", "trapped ",
	"Vault's ", "rather ", "all ",
}

local function is_bare_species_slot(en_tpl, p)
	if p <= 1 then return false end
	local pre <const> = string_sub(en_tpl, 1, p - 1)
	local pre_len <const> = #pre
	for i = 1, #BARE_MON_PRE_SUFFIXES do
		local sfx <const> = BARE_MON_PRE_SUFFIXES[i]
		local slen <const> = #sfx
		if pre_len >= slen and string_sub(pre, pre_len - slen + 1) == sfx then
			return true
		end
	end
	if pre_len >= 5 and string_sub(pre, -5) == "with " and string_sub(en_tpl, p + 2, p + 5) == " egg" then
		return true
	end
	return false
end

local function compile_msg_pattern(en_tpl, out_tpl)
	local n <const> = #en_tpl
	local parts <const> = {}
	local pn = 0
	local types <const> = {}
	local tn = 0
	local longest_lit = ""
	local post_lit = ""
	local first_slot_pos = nil
	local i = 1
	while i <= n do
		local p = string_find(en_tpl, "%", i, true)
		if p and p < n then
			local code <const> = string_sub(en_tpl, p + 1, p + 1)
			if code == "o" or code == "m" or code == "t" or code == "s" or code == "n" or code == "w" then
				local seen_slot <const> = first_slot_pos ~= nil
				if not seen_slot then first_slot_pos = p end
				if p > i then
					local lit <const> = string_sub(en_tpl, i, p - 1)
					if #lit > #longest_lit then longest_lit = lit end
					if seen_slot and #lit > #post_lit then post_lit = lit end
					pn = pn + 1
					parts[pn] = escape_msg_lit(lit)
				end
				tn = tn + 1
				if code == "m" and not is_bare_species_slot(en_tpl, p) then
					types[tn] = "M"
				else
					types[tn] = code
				end
				local has_more <const> = string_find(en_tpl, "%%[omtsnw]", p + 2) ~= nil
				pn = pn + 1
				if code == "n" then
					parts[pn] = "(%d+)"
				elseif has_more then
					parts[pn] = "(.-)"
				else
					parts[pn] = "(.+)"
				end
				i = p + 2
			else
				local lit <const> = string_sub(en_tpl, i, p)
				pn = pn + 1
				parts[pn] = escape_msg_lit(lit)
				i = p + 1
			end
		else
			local lit <const> = string_sub(en_tpl, i, n)
			if #lit > #longest_lit then longest_lit = lit end
			if first_slot_pos and #lit > #post_lit then post_lit = lit end
			pn = pn + 1
			parts[pn] = escape_msg_lit(lit)
			break
		end
	end
	if tn == 0 then return nil end
	local pat <const> = "^" .. table_concat(parts) .. "$"
	local types_s <const> = table_concat(types)
	if first_slot_pos and first_slot_pos > 8 then
		local anc <const> = (#post_lit >= 2) and post_lit or ""
		return { pat, out_tpl, types_s, anc }, string_sub(en_tpl, 1, 8), nil
	elseif first_slot_pos and first_slot_pos > 4 then
		local anc <const> = (#post_lit >= 2) and post_lit or ""
		return { pat, out_tpl, types_s, anc }, nil, string_sub(en_tpl, 1, 4)
	end
	return { pat, out_tpl, types_s, longest_lit }, nil, nil
end

local function ensure_msg_catalog(cur)
	if cur == "english" then return nil end
	local cached <const> = MSG_IDX_CACHE[cur]
	if cached ~= nil then
		return cached or nil
	end
	local raw <const> = lang.messages and lang.messages(cur) or nil
	if not raw then
		MSG_IDX_CACHE[cur] = false
		return nil
	end
	local raw_exact <const> = raw.exact
	local exact_n <const> = raw_exact and #raw_exact or 0
	local exact <const> = table_create(0, exact_n + 16)
	for i = 1, exact_n do
		local pair <const> = raw_exact[i]
		exact[pair[1]] = pair[2]
	end
	local terms <const> = raw.terms or {}
	local by_pfx8 <const> = table_create(0, 384)
	local by_pfx4 <const> = table_create(0, 24)
	local var_list <const> = {}
	local vn = 0
	local raw_pats <const> = raw.patterns
	local pat_n <const> = raw_pats and #raw_pats or 0
	for i = 1, pat_n do
		local pair <const> = raw_pats[i]
		local entry <const>, pfx8 <const>, pfx4 <const> = compile_msg_pattern(pair[1], pair[2])
		if entry then
			if pfx8 then
				local b = by_pfx8[pfx8]
				if not b then
					b = {}
					by_pfx8[pfx8] = b
				end
				b[#b + 1] = entry
			elseif pfx4 then
				local b = by_pfx4[pfx4]
				if not b then
					b = {}
					by_pfx4[pfx4] = b
				end
				b[#b + 1] = entry
			else
				vn = vn + 1
				var_list[vn] = entry
			end
		end
	end
	raw.exact = nil
	raw.patterns = nil
	local cat <const> = { exact = exact, terms = terms, by_pfx8 = by_pfx8, by_pfx4 = by_pfx4, var_list = var_list }
	MSG_IDX_CACHE[cur] = cat
	return cat
end

local function lookup_exact_msg(s, cur)
	local cat <const> = ensure_msg_catalog(cur)
	if not cat then return nil end
	return cat.exact[s]
end

local function localize_msg_term(raw_val, nh, cat)
	local v <const> = trim(raw_val or "")
	if v == "" then return "" end
	local lo <const> = string_lower(v)
	local nk <const> = norm_key(v)
	local terms <const> = cat.terms
	local hit = terms[lo] or terms[nk]
	if hit then return hit end
	local stripped = string_gsub(lo, "^the%s+", "")
	if stripped == lo then
		stripped = string_gsub(lo, "^an?%s+", "")
	end
	if stripped ~= lo then
		hit = terms[stripped] or terms[norm_key(stripped)]
		if hit then return hit end
	end
	if nh.terrain then
		hit = nh.terrain[nk] or (stripped ~= lo and nh.terrain[norm_key(stripped)] or nil)
		if hit then return hit end
	end
	if nh.color then
		hit = nh.color[nk] or nh.color[lo]
		if hit then return hit end
	end
	local it <const> = L.item(v)
	if it ~= v then return it end
	local mt <const> = L.monster(v)
	if mt ~= v then return mt end
	return v
end

local function convert_msg_slot(code, raw_val, nh, cat)
	if code == "n" or code == "w" then
		return raw_val
	elseif code == "o" then
		return L.item(raw_val)
	elseif code == "m" then
		return L.monster(raw_val)
	elseif code == "M" then
		return L.monster(raw_val, true)
	elseif code == "s" then
		return L.spell(raw_val)
	elseif code == "t" then
		return localize_msg_term(raw_val, nh, cat)
	end
	return raw_val
end

local function apply_msg_captures(out_tpl, types_s, nh, cat, c1, c2, c3)
	if c1 == nil then return nil end
	local tn <const> = #types_s
	local v1 <const> = convert_msg_slot(string_sub(types_s, 1, 1), c1, nh, cat)
	local v2 = nil
	local v3 = nil
	if tn >= 2 and c2 ~= nil then
		v2 = convert_msg_slot(string_sub(types_s, 2, 2), c2, nh, cat)
	end
	if tn >= 3 and c3 ~= nil then
		v3 = convert_msg_slot(string_sub(types_s, 3, 3), c3, nh, cat)
	end
	MSG_CAP_VALS["1"] = v1
	MSG_CAP_VALS["2"] = v2
	MSG_CAP_VALS["3"] = v3
	return (string_gsub(out_tpl, "%${(%d)}", MSG_CAP_VALS))
end

local function match_msg_bucket(list, s, nh, cat)
	for i = 1, #list do
		local e <const> = list[i]
		local anc <const> = e[4]
		if anc == "" or string_find(s, anc, 1, true) then
			local res <const> = apply_msg_captures(e[2], e[3], nh, cat, string_match(s, e[1]))
			if res then return res end
		end
	end
	return nil
end

local function match_msg_pattern(s, cur, nh)
	local cat <const> = ensure_msg_catalog(cur)
	if not cat then return nil end
	local slen <const> = #s
	if slen >= 8 then
		local b8 <const> = cat.by_pfx8[string_sub(s, 1, 8)]
		if b8 then
			local res <const> = match_msg_bucket(b8, s, nh, cat)
			if res then return res end
		end
	end
	if slen >= 4 then
		local b4 <const> = cat.by_pfx4[string_sub(s, 1, 4)]
		if b4 then
			local res <const> = match_msg_bucket(b4, s, nh, cat)
			if res then return res end
		end
	end
	return match_msg_bucket(cat.var_list, s, nh, cat)
end

function localize_deity(name)
	local clean <const> = trim(name or "")
	if clean == "" then return "" end
	local qidx <const> = ensure_quest_index(ensure_cache())
	if qidx and qidx.terms then
		local tr <const> = qidx.terms[norm_key(clean)]
		if tr then return tr end
	end
	return clean
end

local function is_dir_particle(w)
	return string_find(w, "^out%f[%A]") ~= nil
		or string_find(w, "^up%f[%A]") ~= nil
		or string_find(w, "^down%f[%A]") ~= nil
end

local function format_prinv_body(pkey, raw_body, touch_ui)
	local body_clean = string_gsub(raw_body, "%.$", "")
	local tot_n = nil
	local b_main, b_tot = string_match(body_clean, "^(.+)%s+%((%d+) in total%)$")
	if b_main and b_tot then
		body_clean = b_main
		tot_n = b_tot
	end
	local plet, pitem = string_match(body_clean, "^([a-zA-Z%$#])%s%-%s(.+)$")
	local item_tr <const> = L.item(pitem or body_clean)
	local out
	if not touch_ui and plet then
		out = lang.t(pkey .. "_slot", { slot = plet, item = item_tr })
	else
		out = lang.t(pkey, { item = item_tr })
	end
	if tot_n then
		out = out .. lang.t("nh.prinv.in_total", { n = tot_n })
	end
	return out
end

-- Upstream zap.c:73-87 flash_types[] + beam/stream ray names
local ZAP_FLASH_KEY <const> = {
	["magic missile"] = "nh.ray.magic_missile",
	["bolt of fire"] = "nh.ray.bolt_fire",
	["bolt of cold"] = "nh.ray.bolt_cold",
	["sleep ray"] = "nh.ray.sleep_ray",
	["death ray"] = "nh.ray.death_ray",
	["bolt of lightning"] = "nh.ray.bolt_lightning",
	["fireball"] = "nh.ray.fireball",
	["cone of cold"] = "nh.ray.cone_cold",
	["finger of death"] = "nh.ray.finger_death",
	["blast of missiles"] = "nh.ray.blast_missiles",
	["blast of fire"] = "nh.ray.blast_fire",
	["blast of frost"] = "nh.ray.blast_frost",
	["blast of sleep gas"] = "nh.ray.blast_sleep",
	["blast of disintegration"] = "nh.ray.blast_disint",
	["blast of lightning"] = "nh.ray.blast_lightning",
	["blast of poison gas"] = "nh.ray.blast_poison",
	["blast of acid"] = "nh.ray.blast_acid",
	["beam of disintegration"] = "nh.ray.beam_disint",
	["stream of acid"] = "nh.ray.stream_acid",
}

local function localize_ray(raw)
	local clean <const> = string_lower(string_gsub(trim(raw or ""), "^[Tt]he%s+", ""))
	local clean2 <const> = string_gsub(clean, "^[Aa]n?%s+", "")
	local k <const> = ZAP_FLASH_KEY[clean2]
	if k then return lang.t(k) end
	return nil
end

local function localize_actor_or_proj(raw)
	local ray <const> = localize_ray(raw)
	if ray then return ray, true end
	local raw_s <const> = raw or ""
	local lo <const> = string_lower(raw_s)
	local has_art <const> = (string_sub(lo, 1, 4) == "the ")
		or (string_sub(lo, 1, 2) == "a ")
		or (string_sub(lo, 1, 3) == "an ")
		or (string_sub(lo, 1, 5) == "your ")
	local stripped <const> = trim(string_gsub(raw_s, "^[Tt]he%s+", ""))
	local mon <const> = L.monster(raw_s, true)
	if mon ~= raw_s and mon ~= stripped then return mon, false end
	if has_art then
		local it <const> = L.item(raw_s)
		if it ~= raw_s and it ~= stripped then return it, true end
	end
	return mon, false
end

local GOD_VOICE_VERBS <const> = {
	["booms out"] = true,
	["thunders"] = true,
	["rings out"] = true,
	["booms"] = true,
}

local GOD_MOOD_KEY <const> = {
	["well-pleased"] = "nh.pray.mood_well_pleased",
	["pleased"] = "nh.pray.mood_pleased",
	["satisfied"] = "nh.pray.mood_satisfied",
	["displeased"] = "nh.pray.mood_displeased",
	["bummed"] = "nh.pray.mood_bummed",
	["pleased as punch"] = "nh.pray.mood_punch",
	["ticklish"] = "nh.pray.mood_ticklish",
	["full"] = "nh.pray.mood_full",
}

local GOD_QUOTES <const> = {
	["Thou hast angered me."] = "nh.pray.quote_angered",
	["Thou art arrogant, mortal."] = "nh.pray.quote_arrogant_mortal",
	["Thou art arrogant, creature."] = "nh.pray.quote_arrogant_creature",
	["Thou hast strayed from the path, mortal."] = "nh.pray.quote_strayed_mortal",
	["Thou hast strayed from the path, creature."] = "nh.pray.quote_strayed_creature",
	["Thou must relearn thy lessons!"] = "nh.pray.quote_relearn",
	["Thou durst call upon me?"] = "nh.pray.quote_durst_call",
	["Thou durst scorn me?"] = "nh.pray.quote_durst_scorn",
	["Then die, mortal!"] = "nh.pray.quote_then_die_mortal",
	["Then die, creature!"] = "nh.pray.quote_then_die_creature",
	["I believe it not!"] = "nh.pray.quote_believe_not",
	["Thou cannot escape my wrath, mortal!"] = "nh.pray.quote_escape_wrath",
	["Destroy him, my servants!"] = "nh.pray.quote_destroy_servants",
	["Destroy her, my servants!"] = "nh.pray.quote_destroy_servants",
	["Destroy it, my servants!"] = "nh.pray.quote_destroy_servants",
	["Vile creature, thou durst call upon me?"] = "nh.pray.quote_vile_creature",
	["Walk no more, perversion of nature!"] = "nh.pray.quote_walk_no_more",
	["Hark, mortal!"] = "nh.pray.quote_hark_mortal",
	["Hark, creature!"] = "nh.pray.quote_hark_creature",
	["To enter the castle, thou must play the right tune!"] = "nh.pray.quote_castle_tune",
	["Thou hast pleased me with thy progress,"] = "nh.pray.quote_pleased_progress",
	["Use it wisely in my name!"] = "nh.pray.quote_use_wisely_name",
	["Use my gift wisely!"] = "nh.pray.quote_use_gift_wisely",
	["I crown thee... The Hand of Elbereth!"] = "nh.pray.quote_crown_lawful",
	["Thou shalt be my Envoy of Balance!"] = "nh.pray.quote_crown_neutral",
	["Thou art chosen to take lives for My Glory!"] = "nh.pray.quote_crown_chaotic_lives",
	["Thou art chosen to steal souls for My Glory!"] = "nh.pray.quote_crown_chaotic_souls",
	["So, mortal! You dare desecrate my High Temple!"] = "nh.pray.quote_desecrate_temple",
	["So, mortal! You dare desecrate my altar!"] = "nh.pray.quote_desecrate_altar",
	["Mortal, thou hast done well!"] = "nh.pray.quote_done_well",
	["In return for thy service, I grant thee the gift of Immortality!"] = "nh.pray.quote_grant_immortality",
	["Suffer, infidel!"] = "nh.pray.quote_suffer_infidel",
	["How darest thou desecrate my altar!"] = "nh.pray.quote_how_darest",
	["Thou shalt pay, infidel!"] = "nh.pray.quote_shalt_pay",
}

local GOD_GIFT_KEY <const> = {
	["Telepathy"] = "nh.pray.gift_telepathy",
	["Speed"] = "nh.pray.gift_speed",
	["Stealth"] = "nh.pray.gift_stealth",
	["my protection"] = "nh.pray.gift_protection",
}

local function localize_god_quote(q)
	local k <const> = GOD_QUOTES[q]
	if k then return lang.t(k) end
	local gift = string_match(q, "^and thus I grant thee the gift of (.+)!$")
	if gift and GOD_GIFT_KEY[gift] then
		return lang.t("nh.pray.quote_grant_gift", { gift = lang.t(GOD_GIFT_KEY[gift]) })
	end
	return nil
end

local PRAY_EXACT <const> = {
	["You finish your prayer."] = "nh.pray.finish",
	["You are surrounded by a shimmering light."] = "nh.pray.shimmer",
	["Nothing else happens."] = "nh.pray.nothing_else",
	["You feel like you are falling apart."] = "nh.pray.falling_apart",
	["You feel a malignant aura surround you."] = "nh.pray.malignant_you",
	["You hear diabolical laughter all around you..."] = "nh.pray.laughter",
	["You intuit diabolical laughter all around you..."] = "nh.pray.laughter",
	["Suddenly, a bolt of lightning strikes you!"] = "nh.pray.bolt_strikes_you",
	["Suddenly a bolt of lightning comes down at you from the heavens!"] = "nh.pray.bolt_from_heavens",
	["A wide-angle disintegration beam hits you!"] = "nh.pray.disint_hits_you",
	["You fry to a crisp!"] = "nh.pray.fry_you",
	["You disintegrate into a pile of dust!"] = "nh.pray.disint_you",
	["You feel the air around you grow charged..."] = "nh.pray.air_charged",
	["You feel more limber."] = "nh.pray.feel_limber",
	["The slime disappears."] = "nh.pray.slime_gone",
	["You can breathe again."] = "nh.pray.breathe_again",
	["Your chain disappears."] = "nh.pray.chain_gone",
	["Your surroundings change."] = "nh.pray.surroundings_change",
	["You feel much slimmer."] = "nh.pray.much_slimmer",
	["Your shape becomes uncertain."] = "nh.pray.shape_uncertain",
	["You feel in good health again."] = "nh.pray.good_health",
	["You feel stronger."] = "nh.pray.feel_stronger",
	["You feel much stronger."] = "nh.pray.feel_much_stronger",
	["Looks like you are back in Kansas."] = "nh.pray.back_in_kansas",
	["There's a tiger in your tank."] = "nh.pray.tiger_in_tank",
	["You can hear again."] = "nh.pray.hear_again",
	["You hear a divine music..."] = "nh.pray.divine_music",
	["You are not on an altar."] = "nh.pray.not_on_altar",
	["You are not over an altar."] = "nh.pray.not_on_altar",
	["You are too impaired to perform the rite."] = "nh.pray.too_impaired",
	["Your sacrifice is consumed in a flash of light!"] = "nh.pray.sac_flash",
	["Your sacrifice is consumed in a plume of smoke!"] = "nh.pray.sac_smoke",
	["Your sacrifice is consumed in a burst of flame!"] = "nh.pray.sac_flame",
	["Your sacrifice disappears!"] = "nh.pray.sac_disappear",
	["An invisible choir sings, and you are bathed in radiance..."] = "nh.pray.choir_radiance",
	["An invisible choir chants, and you are bathed in darkness..."] = "nh.pray.choir_darkness",
	["You ascend to the status of Demigod..."] = "nh.pray.ascend_demigod",
	["You ascend to the status of Demigoddess..."] = "nh.pray.ascend_demigod",
	["You have a feeling of inadequacy."] = "nh.pray.inadequacy",
	["You feel partially absolved."] = "nh.pray.partially_absolved",
	["You have a hopeful feeling."] = "nh.pray.hopeful",
	["You have a feeling of reconciliation."] = "nh.pray.reconciliation",
	["You feel an urge to return to the surface."] = "nh.pray.urge_surface",
	["You feel ashamed."] = "nh.pray.ashamed",
	["You feel homesick."] = "nh.pray.homesick",
	["You feel you are thoroughly on the right path."] = "nh.pray.right_path",
	["You hear a nearby thunderclap."] = "nh.pray.thunderclap",
	["You realize you have made a mistake."] = "nh.pray.made_mistake",
	["You realize you have made a boo-boo."] = "nh.pray.made_mistake",
	["So this is how you repay loyalty?"] = "nh.pray.repay_loyalty",
	["You don't know how to turn undead!"] = "nh.pray.turn_dont_know",
	["Unfortunately, your voice falters."] = "nh.pray.voice_falters",
	["The missiles bounce off!"] = "nh.msg.missiles_bounce_off",
	["The missiles bounce!"] = "nh.msg.missiles_bounce",
	["It is missed."] = "nh.msg.it_is_missed",
	["Crash!"] = "nh.msg.crash_sound",
	["The water evaporates."] = "nh.msg.water_evaporates",
	["Some water evaporates."] = "nh.msg.some_water_evaporates",
	["Some water boils."] = "nh.msg.some_water_boils",
	["The mixture evaporates."] = "nh.msg.mixture_evaporates",
	["The mixture glows brightly and evaporates."] = "nh.msg.mixture_evaporates",
	["It suddenly gets dark."] = "nh.msg.gets_dark",
	["This burns!"] = "nh.msg.acid_burns",
	["This burns a little!"] = "nh.msg.acid_burns_little",
	["This burns a lot!"] = "nh.msg.acid_burns_lot",
	["You don't feel hot!"] = "nh.msg.no_feel_hot",
	["You don't feel cold."] = "nh.msg.no_feel_cold",
	["You don't feel sleepy."] = "nh.msg.no_feel_sleepy",
	["You are not disintegrated."] = "nh.msg.not_disintegrated",
	["You aren't affected."] = "nh.msg.not_affected",
	["You seem unaffected."] = "nh.msg.not_affected",
	["It seems not to affect you."] = "nh.msg.not_affected",
	["For some reason you're unaffected."] = "nh.msg.not_affected",
	["You aren't hurt!"] = "nh.msg.not_hurt",
	["You turn to stone."] = "nh.msg.turn_to_stone",
	["You turn to stone..."] = "nh.msg.turn_to_stone",
	["You turn to stone!"] = "nh.msg.turn_to_stone",
	["You detect the presence of objects."] = "nh.msg.detect_objects",
	["You sense the presence of objects."] = "nh.msg.detect_objects",
	["You sense the presence of monsters."] = "nh.msg.detect_monsters",
	["You detect the presence of monsters."] = "nh.msg.detect_monsters",
	["You sense the presence of food."] = "nh.msg.detect_food",
	["You detect the presence of gold."] = "nh.msg.detect_gold",
	["You sense the presence of gold."] = "nh.msg.detect_gold",
	["You sense the presence of traps."] = "nh.msg.detect_traps",
	["Monsters sense the presence of you."] = "nh.msg.monsters_sense_you",
}

local ERODE_VERB_KEY <const> = {
	smoulder = "nh.msg.erode_smoulder", smoulders = "nh.msg.erode_smoulder",
	rust = "nh.msg.erode_rust", rusts = "nh.msg.erode_rust",
	rot = "nh.msg.erode_rot", rots = "nh.msg.erode_rot",
	corrode = "nh.msg.erode_corrode", corrodes = "nh.msg.erode_corrode",
	crack = "nh.msg.erode_crack", cracks = "nh.msg.erode_crack",
}
local ERODE_AWAY_VERBS <const> = {
	smoulders = true, smoulder = true, cracks = true, crack = true,
	melts = true, melt = true, burns = true, burn = true,
	rots = true, rot = true, rusts = true, rust = true,
	corrodes = true, corrode = true, dissolves = true, dissolve = true,
	washes = true, wash = true, crumbles = true, crumble = true,
	evaporates = true, evaporate = true, wears = true, wear = true,
	disintegrates = true, disintegrate = true,
}

local TASTE_KEY <const> = {
	okay = "nh.msg.taste_okay",
	stringy = "nh.msg.taste_stringy",
	gamey = "nh.msg.taste_gamey",
	fatty = "nh.msg.taste_fatty",
	tough = "nh.msg.taste_tough",
	delicious = "nh.msg.taste_delicious",
	terrible = "nh.msg.taste_terrible",
	["gr-r-reat"] = "nh.msg.taste_delicious",
	gnarly = "nh.msg.taste_delicious",
	copacetic = "nh.msg.taste_okay",
	grody = "nh.msg.taste_terrible",
}

local BOTTLE_NOUNS <const> = {
	jar = true, flask = true, bottle = true, vial = true, jug = true,
	flagon = true, pitcher = true, amphora = true, beaker = true,
	carafe = true, decanter = true, cruet = true, phial = true,
}

local ZAP_VERB_KEY <const> = {
	bolt = "nh.ray.zap_bolt",
	ray = "nh.ray.zap_ray",
	beam = "nh.ray.zap_beam",
	blast = "nh.ray.zap_blast",
	spell = "nh.ray.zap_spell",
	fireball = "nh.ray.fireball",
	cone = "nh.ray.cone_cold",
	stream = "nh.ray.stream_acid",
	breath = "nh.ray.zap_breath",
	["magic missile"] = "nh.ray.magic_missile",
}

local function localize_zap_verb(v)
	local k <const> = ZAP_VERB_KEY[string_lower(trim(v or ""))]
	if k then return lang.t(k) end
	return localize_ray(v) or v
end

-- Shared owned-item subject parser (zap.c:5830, 5954-5960, shk.c:5909-5969, trap.c:178-315):
-- separates optional stack quantifier ("", "One of ", "Some of ", "Both of ", "All of "),
-- ownership ("your", "the", "my", "<monster/shopkeeper>'s"), and item noun.
local QTY_PREFIXES <const> = {
	{ "One of ",  7, "one" },
	{ "Some of ", 8, "some" },
	{ "Both of ", 8, "both" },
	{ "All of ",  7, "all" },
}

local QTY_KEY_YOUR <const> = {
	[""] = "nh.qty.your", one = "nh.qty.one", some = "nh.qty.some", both = "nh.qty.both", all = "nh.qty.all",
}
local QTY_KEY_THE <const> = {
	[""] = "nh.qty.the", one = "nh.qty.the_one", some = "nh.qty.the_some", both = "nh.qty.the_both", all = "nh.qty.the_all",
}
local QTY_KEY_OWN <const> = {
	[""] = "nh.qty.own", one = "nh.qty.own_one", some = "nh.qty.own_some", both = "nh.qty.own_both", all = "nh.qty.own_all",
}

local function parse_owned_item_subject(raw, allow_qty)
	local qty = ""
	local rem = raw
	if allow_qty then
		for i = 1, #QTY_PREFIXES do
			local e <const> = QTY_PREFIXES[i]
			if string_sub(rem, 1, e[2]) == e[1] then
				qty = e[3]
				rem = string_sub(rem, e[2] + 1)
				break
			end
		end
	end
	local lo <const> = string_lower(string_sub(rem, 1, 5))
	if lo == "your " then
		return lang.t(QTY_KEY_YOUR[qty], { item = L.item(string_sub(rem, 6)) })
	end
	if string_sub(lo, 1, 3) == "my " then
		return lang.t(QTY_KEY_OWN[qty], { owner = lang.t("nh.qty.my_owner"), item = L.item(string_sub(rem, 4)) })
	end
	if string_find(rem, "'", 2, true) then
		local ow, it = string_match(rem, "^(.-)'s (.+)$")
		if not ow then
			ow, it = string_match(rem, "^(.-s)' (.+)$")
		end
		if ow and it and #ow <= 48 and not string_find(ow, " and ", 1, true) then
			return lang.t(QTY_KEY_OWN[qty], { owner = L.monster(ow, true), item = L.item(it) })
		end
	end
	if string_sub(lo, 1, 4) == "the " then
		return lang.t(QTY_KEY_THE[qty], { item = L.item(string_sub(rem, 5)) })
	end
	return nil
end

local COMPOUND_DESTROY_VERBS <const> = {
	{ "^(.+) freezes? and shatters?!$",       "nh.msg.item_freeze_shatter" },
	{ "^(.+) boils? and explodes?!$",         "nh.msg.item_boil_explode" },
	{ "^(.+) ignites? and explodes?!$",       "nh.msg.item_ignite_explode" },
	{ "^(.+) catche?s? fire and burns?!$",    "nh.msg.item_catch_burn" },
	{ "^(.+) turns? to dust and vanishe?s?!$", "nh.msg.item_dust_vanish" },
	{ "^(.+) breaks? apart and explodes?!$",  "nh.msg.item_break_explode" },
}

local function localize_compound_destroy(s)
	if not string_find(s, " and ", 4, true) then return nil end
	for i = 1, #COMPOUND_DESTROY_VERBS do
		local vp <const> = COMPOUND_DESTROY_VERBS[i]
		local subj_raw <const> = string_match(s, vp[1])
		if subj_raw then
			local subj <const> = parse_owned_item_subject(subj_raw, true)
			if subj then
				return lang.t(vp[2], { item = subj })
			end
		end
	end
	return nil
end

local ERODE_BYTHE <const> = {
	heat = true, oxidation = true, decay = true, corrosion = true, impact = true,
}

-- Shared erode_obj parser (trap.c:178-315): handles Your / The (ground) / <Monster>'s items.
local function localize_erode_obj(s)
	local last <const> = string_byte(s, #s)
	if last == 33 then -- '!'
		local subj_raw, er_aw = string_match(s, "^(.+) (%a+) away!$")
		if subj_raw and er_aw and ERODE_AWAY_VERBS[er_aw] then
			local subj <const> = parse_owned_item_subject(subj_raw, false)
			if subj then return lang.t("nh.msg.erode_destroy", { item = subj }) end
		end
		subj_raw = string_match(s, "^(.+) shatters!$")
		if subj_raw then
			local subj <const> = parse_owned_item_subject(subj_raw, false)
			if subj then return lang.t("nh.msg.erode_destroy", { item = subj }) end
		end
		local er_o, er_v = string_match(s, "^(.+) (%a+) further!$")
		local er_adv = "_further"
		if not er_o then
			er_o, er_v = string_match(s, "^(.+) (%a+) completely!$")
			er_adv = "_completely"
		end
		if not er_o then
			er_o, er_v = string_match(s, "^(.+) (%a+)!$")
			er_adv = ""
		end
		if er_o and er_v and ERODE_VERB_KEY[er_v] then
			local subj <const> = parse_owned_item_subject(er_o, false)
			if subj then return lang.t(ERODE_VERB_KEY[er_v] .. er_adv, { item = subj }) end
		end
	elseif last == 46 then -- '.'
		if string_sub(s, 1, 9) == "Somehow, " then
			local safe_o, safe_by = string_match(s, "^Somehow, (.+) is not affected by the ([a-z]+)%.$")
			if not safe_o then safe_o, safe_by = string_match(s, "^Somehow, (.+) are not affected by the ([a-z]+)%.$") end
			if safe_o and safe_by and ERODE_BYTHE[safe_by] then
				local subj <const> = parse_owned_item_subject(safe_o, false)
				if subj then return lang.t("nh.msg.erode_safe", { item = subj }) end
			end
		elseif string_find(s, " not affected by ", 5, true) then
			local na_o, na_by = string_match(s, "^(.+) is not affected by ([a-z]+)%.$")
			if not na_o then na_o, na_by = string_match(s, "^(.+) are not affected by ([a-z]+)%.$") end
			if na_o and na_by and ERODE_BYTHE[na_by] then
				local subj <const> = parse_owned_item_subject(na_o, false)
				if subj then return lang.t("nh.msg.erode_not_affected", { item = subj }) end
			end
		end
	end
	return nil
end

-- trap.c:4996-5072 back_on_ground() & rescued_from_terrain() (must precede generic "You find %s.")
local function localize_back_on_ground(s, nh, cur)
	local pfx_key, surf
	if string_sub(s, 1, 18) == "You find yourself " then
		local tail <const> = string_sub(s, 19)
		if string_sub(tail, 1, 16) == "in the midst of " then
			pfx_key, surf = "nh.msg.back_midst", string_match(tail, "^in the midst of (.+)%.$")
		elseif string_sub(tail, 1, 10) == "on top of " then
			pfx_key, surf = "nh.msg.back_top", string_match(tail, "^on top of (.+)%.$")
		elseif string_sub(tail, 1, 3) == "on " then
			pfx_key, surf = "nh.msg.back_on", string_match(tail, "^on (.+)%.$")
		elseif string_sub(tail, 1, 5) == "over " then
			pfx_key, surf = "nh.msg.back_over", string_match(tail, "^over (.+)%.$")
		elseif string_sub(tail, 1, 3) == "in " then
			pfx_key, surf = "nh.msg.back_in", string_match(tail, "^in (.+)%.$")
		end
	elseif string_sub(s, 1, 13) == "You are back " then
		local tail <const> = string_sub(s, 14)
		if string_sub(tail, 1, 3) == "on " then
			pfx_key, surf = "nh.msg.return_on", string_match(tail, "^on (.+)%.$")
		elseif string_sub(tail, 1, 5) == "over " then
			pfx_key, surf = "nh.msg.return_over", string_match(tail, "^over (.+)%.$")
		elseif string_sub(tail, 1, 3) == "in " then
			pfx_key, surf = "nh.msg.return_in", string_match(tail, "^in (.+)%.$")
		end
	elseif string_sub(s, 1, 5) == "Back " then
		local tail <const> = string_sub(s, 6)
		if string_sub(tail, 1, 3) == "on " then
			pfx_key, surf = "nh.msg.return_on", string_match(tail, "^on (.+)%.$")
		elseif string_sub(tail, 1, 5) == "over " then
			pfx_key, surf = "nh.msg.return_over", string_match(tail, "^over (.+)%.$")
		elseif string_sub(tail, 1, 3) == "in " then
			pfx_key, surf = "nh.msg.return_in", string_match(tail, "^in (.+)%.$")
		end
	end
	if not pfx_key or not surf or surf == "" then return nil end
	local cat <const> = ensure_msg_catalog(cur)
	local s_tr = cat and localize_msg_term(surf, nh, cat) or surf
	return lang.t(pfx_key, { surf = s_tr })
end

local function localize_pray_and_env_msg(s, nh, cur)
	local ex <const> = PRAY_EXACT[s]
	if ex then return lang.t(ex) end
	local b1 <const> = string_byte(s, 1)
	-- Standalone quoted divine speech (pray.c verbalize / pline "\"...\"")
	if b1 == 34 and string_sub(s, -1) == '"' then
		local q_tr <const> = localize_god_quote(string_sub(s, 2, -2))
		if q_tr then
			return lang.t("nh.quote_wrap", { text = q_tr })
		end
		return nil
	end
	local cd_tr <const> = localize_compound_destroy(s)
	if cd_tr then return cd_tr end
	local er_tr <const> = localize_erode_obj(s)
	if er_tr then return er_tr end
	local bg_tr <const> = localize_back_on_ground(s, nh, cur)
	if bg_tr then return bg_tr end
	local p4 <const> = string_sub(s, 1, 4)
	if p4 == "The " then
		if string_sub(s, 1, 13) == "The voice of " then
			local vg, vv, vq = string_match(s, '^The voice of (.-) ([a-z ]+):%s*"(.+)"$')
			if vg and vv and vq and GOD_VOICE_VERBS[vv] then
				local q_tr <const> = localize_god_quote(vq) or vq
				return lang.t("nh.pray.voice_quote", { god = localize_deity(vg), words = q_tr })
			end
			vg, vv = string_match(s, "^The voice of (.-) ([a-z ]+):$")
			if vg and vv and GOD_VOICE_VERBS[vv] then
				return lang.t("nh.pray.voice_hdr", { god = localize_deity(vg) })
			end
		elseif string_sub(s, 1, 17) == "The door absorbs " then
			local dp, dv = string_match(s, "^The door absorbs (your) (.+)!$")
			if not dp then dp, dv = string_match(s, "^The door absorbs (the) (.+)!$") end
			if dp and dv then
				return lang.t(dp == "your" and "nh.msg.door_absorbs_your" or "nh.msg.door_absorbs_the", { ray = localize_zap_verb(dv) })
			end
		elseif string_find(s, " whizzes by ", 5, true) then
			local wr = string_match(s, "^The (.+) whizzes by you!$")
			if wr then
				local rtr <const> = localize_ray(wr)
				if rtr then return lang.t("nh.msg.ray_whizzes_you", { ray = rtr }) end
			end
			local wr2, wt2 = string_match(s, "^The (.+) whizzes by (.+)!$")
			if wr2 and wt2 then
				local rtr <const> = localize_ray(wr2)
				if rtr then return lang.t("nh.msg.ray_whizzes_mon", { ray = rtr, mon = L.monster(wt2, true) }) end
			end
		elseif string_sub(s, -9) == " bounces!" then
			local br_r = string_match(s, "^The (.+) bounces!$")
			if br_r then
				local rtr <const> = localize_ray(br_r)
				if rtr then return lang.t("nh.msg.ray_bounces", { ray = rtr }) end
			end
		elseif string_sub(s, -26) == " vanishes into the aether!" then
			local vr = string_match(s, "^The (.+) vanishes into the aether!$")
			if vr then
				local rtr <const> = localize_ray(vr)
				if rtr then return lang.t("nh.msg.ray_vanishes_aether", { ray = rtr }) end
			end
		elseif string_sub(s, -23) == " reveals a secret door." then
			local rv = string_match(s, "^The (.+) reveals a secret door%.$")
			if rv then return lang.t("nh.msg.ray_reveals_sdoor", { ray = localize_zap_verb(rv) }) end
		elseif string_sub(s, 1, 16) == "The altar glows " then
			local ag_c = string_match(s, "^The altar glows ([a-z ]+)%.$")
			if ag_c then return lang.t("nh.pray.altar_glows", { color = localize_color_word(ag_c, nh) }) end
		elseif string_sub(s, 1, 18) == "The very idea of p" then
			local rep_a = string_match(s, "^The very idea of praying to a (%a+) god is repugnant to you%.$")
			if rep_a then
				local ac <const> = rep_a == "lawful" and "Law" or (rep_a == "neutral" and "Neu" or "Cha")
				return lang.t("nh.pray.repugnant", { align = lang.t("cc.align." .. ac) })
			end
		elseif string_find(s, " crashes on ", 5, true) then
			local bot_n, crash_tgt = string_match(s, "^The (%a+) crashes on (.+) and breaks into shards%.$")
			if bot_n and BOTTLE_NOUNS[bot_n] and crash_tgt then
				if string_sub(crash_tgt, 1, 5) == "your " then
					return lang.t("nh.msg.jar_crashes_you")
				end
				return lang.t("nh.msg.jar_crashes_mon", { target = L.monster(crash_tgt, true) })
			end
		elseif string_find(s, " evaporates", 5, true) or string_find(s, " evaporate.", 5, true) then
			local ev_item = string_match(s, "^The (.+) evaporates?%.$")
			if ev_item then
				local it <const> = L.item(ev_item)
				if it ~= ev_item then
					return lang.t("nh.msg.item_evaporates", { item = it })
				end
			end
		elseif string_find(s, "potions? on the altar", 5) then
			local ap_c = string_match(s, "potions? on the altar glows? ([a-z ]+) for a moment%.$")
			if ap_c then return lang.t("nh.pray.altar_potions_glow", { color = localize_color_word(ap_c, nh) }) end
		else
			local ct_o, ct_adj = string_match(s, "^The (.+) is ([a-z%-]+)[!%.]$")
			if not ct_o then ct_o, ct_adj = string_match(s, "^The (.+) tastes ([a-z%-]+)[!%.]$") end
			if ct_o and ct_adj and TASTE_KEY[ct_adj] then
				local it <const> = L.item(ct_o)
				if it ~= ct_o then
					return lang.t("nh.msg.corpse_taste", { item = it, taste = lang.t(TASTE_KEY[ct_adj]) })
				end
			end
		end
	elseif p4 == "You " then
		if string_sub(s, 1, 18) == "You begin praying " then
			local pg = string_match(s, "^You begin praying to (.+)%.$")
			if pg then return lang.t("nh.pray.begin", { god = localize_deity(pg) }) end
		elseif string_sub(s, 1, 14) == "You feel that " then
			local fg, fm = string_match(s, "^You feel that (.+) is ([a-z%-%s]+)%.$")
			if fg and fm and GOD_MOOD_KEY[fm] then
				return lang.t("nh.pray.feel_god", { god = localize_deity(fg), mood = lang.t(GOD_MOOD_KEY[fm]) })
			end
		elseif string_sub(s, 1, 20) == "You feel a malignant" then
			local mal_o = string_match(s, "^You feel a malignant aura surround (.+)%.$")
			if mal_o then return lang.t("nh.pray.malignant_obj", { item = L.item(mal_o) }) end
		elseif string_sub(s, 1, 23) == "You are surrounded by a" then
			local sg_col = string_match(s, "^You are surrounded by an? ([a-z ]+) glow%.$")
				or string_match(s, "^You are surrounded by an? ([a-z ]+) aura%.$")
			if sg_col then return lang.t("nh.pray.surrounded_glow", { color = localize_color_word(sg_col, nh) }) end
		elseif string_sub(s, 1, 13) == "You feel the " then
			local pi_g = string_match(s, "^You feel the power of (.+) increase%.$")
			if pi_g then return lang.t("nh.pray.power_inc", { god = localize_deity(pi_g) }) end
			local pw_g, pw_o = string_match(s, "^You feel the power of (.-) over (.+)%.$")
			if not pw_g then pw_g, pw_o = string_match(s, "^You feel the blessing of (.-) over (.+)%.$") end
			if pw_g and pw_o then
				return lang.t("nh.pray.power_over", { god = localize_deity(pw_g), item = L.item(pw_o) })
			end
			local pw_g1 = string_match(s, "^You feel the power of (.+)%.$")
			if pw_g1 then return lang.t("nh.pray.power_of", { god = localize_deity(pw_g1) }) end
		elseif string_sub(s, 1, 16) == "You bask in its " then
			if string_match(s, "^You bask in its .+ glow for a minute%.%.%.$") then
				return lang.t("nh.pray.bask_glow")
			end
		elseif string_sub(s, 1, 14) == "You offer the " then
			local oa_g = string_match(s, "^You offer the Amulet of Yendor to (.+)%.%.%.$")
			if oa_g then return lang.t("nh.pray.offer_amulet", { god = localize_deity(oa_g) }) end
		elseif string_sub(s, 1, 18) == "You glimpse a four" then
			if string_match(s, "^You glimpse a four%-leaf clover at your ") then
				return lang.t("nh.pray.clover")
			end
		elseif string_sub(s, 1, 20) == "You have a strong fe" then
			local ang_g = string_match(s, "^You have a strong feeling that (.+) is angry%.%.%.$")
			if ang_g then return lang.t("nh.pray.god_is_angry", { god = localize_deity(ang_g) }) end
		elseif string_sub(s, 1, 20) == "You sense a conflict" then
			local c1, c2 = string_match(s, "^You sense a conflict between (.-) and (.+)%.$")
			if c1 and c2 then return lang.t("nh.pray.sense_conflict", { g1 = localize_deity(c1), g2 = localize_deity(c2) }) end
		elseif string_sub(s, 1, 17) == "You hear someone " then
			local inc_w = string_match(s, "^You hear someone attempting to incant (.+)%.$")
			if inc_w then return lang.t("nh.msg.hear_attempt_incant", { words = inc_w }) end
			inc_w = string_match(s, "^You hear someone incant (.+)%.$")
			if inc_w then return lang.t("nh.msg.hear_incant", { words = inc_w }) end
			if s == "You hear someone muttering an incantation." then
				return lang.t("nh.msg.hear_mutter_incant")
			end
		end
		return nil
	elseif p4 == "Your" then
		if string_sub(s, -23) == " reveals a secret door." then
			local rv = string_match(s, "^Your (.+) reveals a secret door%.$")
			if rv then return lang.t("nh.msg.your_ray_reveals_sdoor", { ray = localize_zap_verb(rv) }) end
		elseif string_find(s, " softly glow", 5, true) then
			local ig_o, ig_c = string_match(s, "^Your (.-) softly glows? with an? ([a-z ]+) aura and [ia][sr]e? now as good as new%.$")
			if not ig_o then ig_o, ig_c = string_match(s, "^Your (.-) softly glows? ([a-z ]+) and [ia][sr]e? now as good as new%.$") end
			if ig_o and ig_c then
				return lang.t("nh.pray.item_glow_new", { item = L.item(ig_o), color = localize_color_word(ig_c, nh) })
			end
			ig_o, ig_c = string_match(s, "^Your (.-) softly glows? with an? ([a-z ]+) aura%.$")
			if not ig_o then ig_o, ig_c = string_match(s, "^Your (.-) softly glows? ([a-z ]+)%.$") end
			if ig_o and ig_c then
				return lang.t("nh.pray.item_glow", { item = L.item(ig_o), color = localize_color_word(ig_c, nh) })
			end
		elseif string_sub(s, -16) == " as good as new!" then
			local anew_o = string_match(s, "^Your (.+) looks? as good as new!$")
				or string_match(s, "^Your (.+) feels? as good as new!$")
			if anew_o then return lang.t("nh.pray.item_as_new", { item = L.item(anew_o) }) end
		elseif string_sub(s, 1, 21) == "Your knowledge of spe" then
			local ks_sp, ks_st = string_match(s, "^Your knowledge of spell '.' %- (.-) is (%a+)%.$")
			if ks_sp and (ks_st == "restored" or ks_st == "refreshed") then
				return lang.t(ks_st == "restored" and "nh.pray.spell_restored" or "nh.pray.spell_refreshed", { spell = L.spell(ks_sp) })
			end
		elseif string_match(s, "^Your stomach feels content%.$")
			or string_match(s, "^Your belly feels content%.$")
			or string_match(s, "^Your gut feels content%.$") then
			return lang.t("nh.pray.stomach_content")
		elseif string_match(s, "^Your eyes? feels? better and you can hear again%.$")
			or string_match(s, "^Your eyestalks? feels? better and you can hear again%.$") then
			return lang.t("nh.pray.eyes_hear_better")
		elseif string_match(s, "^Your eyes? feels? better%.$")
			or string_match(s, "^Your eyestalks? feels? better%.$") then
			return lang.t("nh.pray.eyes_better")
		else
			local wm_o = string_match(s, "^Your (.+) feels? warm%.$")
			if wm_o then return lang.t("nh.msg.item_feels_warm", { item = L.item(wm_o) }) end
			local cl_o = string_match(s, "^Your (.+) catche?s? light!$")
			if cl_o then return lang.t("nh.msg.item_catches_light", { item = L.item(cl_o) }) end
			local bf_o = string_match(s, "^Your (.+) bursts? into flame!$")
			if bf_o then return lang.t("nh.msg.item_burst_flame", { item = L.item(bf_o) }) end
		end
	elseif p4 == "This" then
		local ct_o, ct_adj = string_match(s, "^This (.+) is ([a-z%-]+)[!%.]$")
		if not ct_o then ct_o, ct_adj = string_match(s, "^This (.+) tastes ([a-z%-]+)[!%.]$") end
		if ct_o and ct_adj and TASTE_KEY[ct_adj] then
			local it <const> = L.item(ct_o)
			if it ~= ct_o then
				return lang.t("nh.msg.corpse_taste", { item = it, taste = lang.t(TASTE_KEY[ct_adj]) })
			end
		end
		return nil
	elseif p4 == "Oops" then
		local wm_i = string_match(s, "^Oops! The (.+) drops? to the floor!$")
			or string_match(s, "^Oops! The (.+) slips? to the floor!$")
		if wm_i then return lang.t("nh.msg.wish_drop_floor", { item = L.item(wm_i) }) end
		wm_i = string_match(s, "^Oops! The (.+) drops? away from you!$")
			or string_match(s, "^Oops! The (.+) slips? away from you!$")
		if wm_i then return lang.t("nh.msg.wish_drop_away", { item = L.item(wm_i) }) end
		wm_i = string_match(s, "^Oops! The (.+) drops? out of your reach!$")
			or string_match(s, "^Oops! The (.+) slips? out of your reach!$")
		if wm_i then return lang.t("nh.msg.wish_drop_reach", { item = L.item(wm_i) }) end
		return nil
	elseif p4 == "Care" then
		local wm_i = string_match(s, "^Careful! The (.+) materializes? on the floor!$")
		if wm_i then return lang.t("nh.msg.wish_materialize", { item = L.item(wm_i) }) end
		return nil
	elseif p4 == "Touc" then
		local tf_o = string_match(s, "^Touching (.+) is a fatal mistake%.$")
		if tf_o then return lang.t("nh.msg.touch_fatal", { item = L.item(tf_o) }) end
		return nil
	elseif p4 == "Sinc" then
		local geh_g = string_match(s, "^Since you are in Gehennom, (.+) can't help you%.$")
			or string_match(s, "^Since you are in Gehennom, (.+) won't help you%.$")
		if geh_g then return lang.t("nh.pray.gehennom", { god = localize_deity(geh_g) }) end
		return nil
	elseif p4 == "Sudd" then
		local gn_g = string_match(s, "^Suddenly, you realize that (.+) has noticed you%.%.%.$")
		if gn_g then return lang.t("nh.pray.god_noticed", { god = localize_deity(gn_g) }) end
		return nil
	elseif p4 == "It s" then
		local tune_s = string_match(s, '^It sounds like:%s*"([^"]+)"%.$')
		if tune_s then return lang.t("nh.pray.tune_sounds", { tune = tune_s }) end
		return nil
	elseif p4 == "Divi" then
		local ds_sp = string_match(s, "^Divine knowledge of (.-) fills your mind!")
		if ds_sp then return lang.t("nh.pray.divine_spell", { spell = L.spell(ds_sp) }) end
		return nil
	elseif p4 == "Unlu" then
		local pd_g = string_match(s, "^Unluckily, you feel the power of (.+) decrease%.$")
		if pd_g then return lang.t("nh.pray.power_dec", { god = localize_deity(pd_g) }) end
		return nil
	elseif p4 == "Call" then
		local tc_g = string_match(s, "^Calling upon (.-), you chant an arcane formula%.$")
		if tc_g then return lang.t("nh.pray.turn_chant", { god = localize_deity(tc_g) }) end
		return nil
	elseif p4 == "For " then
		local ti_g = string_match(s, "^For some reason, (.-) seems to ignore you%.$")
		if ti_g then return lang.t("nh.pray.turn_ignore", { god = localize_deity(ti_g) }) end
		return nil
	elseif p4 == "Desp" then
		local wh_g = string_match(s, "^Despite your deafness, you seem to hear (.+) say:$")
		if wh_g then return lang.t("nh.pray.whisper_voice", { god = localize_deity(wh_g) }) end
		return nil
	elseif b1 == 65 then -- "A ..." / "An ..."
		local gs_col = string_match(s, "^An? ([a-z ]+) glow surrounds you%.$")
		if gs_col then return lang.t("nh.pray.glow_surrounds", { color = localize_color_word(gs_col, nh) }) end
		local dm_m = string_match(s, "^A wide%-angle disintegration beam aimed at you hits (.+)!$")
		if dm_m then return lang.t("nh.pray.disint_hits_mon", { mon = L.monster(dm_m, true) }) end
		local wh_g = string_match(s, "^A voice %(could it be (.+)%?%) whispers:$")
		if wh_g then return lang.t("nh.pray.whisper_voice", { god = localize_deity(wh_g) }) end
	end
	-- Fast-anchored monster/deity trailing patterns (skipped on non-matching lines via C-level string_find)
	if string_find(s, " moving ", 2, true) then
		local sm_m = string_match(s, "^(.+) is suddenly moving much faster%.$")
		if sm_m then return lang.t("nh.msg.mon_moving_much_faster", { mon = L.monster(sm_m, true) }) end
		sm_m = string_match(s, "^(.+) is suddenly moving faster%.$")
		if sm_m then return lang.t("nh.msg.mon_moving_faster", { mon = L.monster(sm_m, true) }) end
		sm_m = string_match(s, "^(.+) seems to be moving much slower%.$")
		if sm_m then return lang.t("nh.msg.mon_moving_much_slower", { mon = L.monster(sm_m, true) }) end
		sm_m = string_match(s, "^(.+) seems to be moving slower%.$")
		if sm_m then return lang.t("nh.msg.mon_moving_slower", { mon = L.monster(sm_m, true) }) end
	elseif string_find(s, " slowing down.", 2, true) then
		local sm_m = string_match(s, "^(.+) is slowing down%.$")
		if sm_m then return lang.t("nh.msg.mon_slowing_down", { mon = L.monster(sm_m, true) }) end
	elseif string_find(s, " throws ", 2, true) then
		local tm_m, tm_o, tm_t = string_match(s, "^(.+) throws (.-) at (.+)!$")
		if tm_m and tm_o and tm_t and not is_dir_particle(tm_o) then
			if tm_t == "you" then
				return lang.t("nh.msg.mon_throws_you", { mon = L.monster(tm_m, true), item = L.item(tm_o) })
			end
			return lang.t("nh.msg.mon_throws_at", { mon = L.monster(tm_m, true), item = L.item(tm_o), target = L.monster(tm_t, true) })
		end
		tm_m, tm_o = string_match(s, "^(.+) throws (.+)!$")
		if tm_m and tm_o and not is_dir_particle(tm_o) then
			return lang.t("nh.msg.mon_throws", { mon = L.monster(tm_m, true), item = L.item(tm_o) })
		end
	elseif string_find(s, " shoots ", 2, true) then
		local tm_m, tm_o, tm_t = string_match(s, "^(.+) shoots (.-) at (.+)!$")
		if tm_m and tm_o and tm_t and not is_dir_particle(tm_o) then
			if tm_t == "you" then
				return lang.t("nh.msg.mon_shoots_you", { mon = L.monster(tm_m, true), item = L.item(tm_o) })
			end
			return lang.t("nh.msg.mon_shoots_at", { mon = L.monster(tm_m, true), item = L.item(tm_o), target = L.monster(tm_t, true) })
		end
		tm_m, tm_o = string_match(s, "^(.+) shoots (.+)!$")
		if tm_m and tm_o and not is_dir_particle(tm_o) then
			return lang.t("nh.msg.mon_shoots", { mon = L.monster(tm_m, true), item = L.item(tm_o) })
		end
	elseif string_find(s, " looks ", 2, true) then
		local hl_m = string_match(s, "^(.+) looks completely healed%.$")
		if hl_m then return lang.t("nh.msg.mon_healed_full", { mon = L.monster(hl_m, true) }) end
		hl_m = string_match(s, "^(.+) looks much better[%.!]$")
		if hl_m then return lang.t("nh.msg.mon_looks_much_better", { mon = L.monster(hl_m, true) }) end
		hl_m = string_match(s, "^(.+) looks better[%.!]$")
		if hl_m then return lang.t("nh.msg.mon_looks_better", { mon = L.monster(hl_m, true) }) end
	elseif string_find(s, " seems ", 2, true) then
		local un_m = string_match(s, "^(.+) seems unaffected%.$")
		if un_m then return lang.t("nh.msg.mon_unaffected", { mon = L.monster(un_m, true) }) end
		local mol_g = string_match(s, "^(.+) seems slightly mollified%.$")
		if mol_g then return lang.t("nh.pray.slightly_mollified", { god = localize_deity(mol_g) }) end
		mol_g = string_match(s, "^(.+) seems mollified%.$")
		if mol_g then return lang.t("nh.pray.mollified", { god = localize_deity(mol_g) }) end
	elseif string_find(s, " fries to a crisp!", 2, true) then
		local fr_m = string_match(s, "^(.+) fries to a crisp!$")
		if fr_m then return lang.t("nh.msg.mon_fries", { mon = L.monster(fr_m, true) }) end
	elseif string_find(s, " disintegrates into ", 2, true) then
		local di_m = string_match(s, "^(.+) disintegrates into a pile of dust!$")
		if di_m then return lang.t("nh.msg.mon_disintegrates", { mon = L.monster(di_m, true) }) end
	elseif string_find(s, " accepts your allegiance.", 2, true) then
		local acc_g = string_match(s, "^(.+) accepts your allegiance%.$")
		if acc_g then return lang.t("nh.pray.accepts_allegiance", { god = localize_deity(acc_g) }) end
	elseif string_find(s, " rejects your sacrifice!", 2, true) then
		local rej_g = string_match(s, "^(.+) rejects your sacrifice!$")
		if rej_g then return lang.t("nh.pray.rejects_sacrifice", { god = localize_deity(rej_g) }) end
	elseif string_find(s, " is not deterred...", 2, true) then
		local nd_g = string_match(s, "^(.+) is not deterred%.%.%.$")
		if nd_g then return lang.t("nh.pray.god_not_deterred", { god = localize_deity(nd_g) }) end
	end
	return nil
end

-- Shared touch-UI tips & polyself.c:1094-1131 #monster/#sit ability hints (single path for EN/ZH/JA)
local POLY_ABIL_KEYS <const> = {
	["use your breath weapon"] = "nh.poly_abil.use_your_breath_weapon",
	["spit venom"] = "nh.poly_abil.spit_venom",
	["remove an iron ball"] = "nh.poly_abil.remove_an_iron_ball",
	["gaze at monsters"] = "nh.poly_abil.gaze_at_monsters",
	["hide or to spin a web"] = "nh.poly_abil.hide_or_to_spin_a_web",
	["hide"] = "nh.poly_abil.hide",
	["spin a web"] = "nh.poly_abil.spin_a_web",
	["summon help"] = "nh.poly_abil.summon_help",
	["multiply in a fountain"] = "nh.poly_abil.multiply_in_a_fountain",
	["use your horn"] = "nh.poly_abil.use_your_horn",
	["emit a mental blast"] = "nh.poly_abil.emit_a_mental_blast",
	["shriek"] = "nh.poly_abil.shriek",
	["change shape"] = "nh.poly_abil.change_shape",
	["spawn in the water"] = "nh.poly_abil.spawn_in_the_water",
	["lay an egg"] = "nh.poly_abil.lay_an_egg",
}

local function localize_ui_tip_msg(s, cur, touch_ui)
	if touch_ui and string_sub(s, 1, 6) == "(Tip: " then
		if string_match(s, "^%(Tip: use '[^']+' prefix to step in if you really want to%.%)$") then
			return lang.t("nh.msg.tip_swim_touch")
		elseif s == "(Tip: perhaps #untrap would help?)" then
			return lang.t("nh.msg.tip_untrap_touch")
		elseif s == "(Tip: use the #enhance command to advance them.)" then
			return lang.t("nh.msg.tip_enhance_touch")
		end
	elseif string_sub(s, 1, 17) == "Use the command #" then
		local pcmd, pabil = string_match(s, "^Use the command #(%a+) to (.+)%.$")
		if (pcmd == "monster" or pcmd == "sit") and pabil and POLY_ABIL_KEYS[pabil] then
			if cur == "english" then
				if not touch_ui then return nil end
				return lang.t(pcmd == "sit" and "nh.msg.poly_cmd_sit_touch" or "nh.msg.poly_cmd_monster_touch", { ability = pabil })
			end
			local abil_tr <const> = lang.t(POLY_ABIL_KEYS[pabil])
			if pcmd == "sit" then
				return lang.t(touch_ui and "nh.msg.poly_cmd_sit_touch" or "nh.msg.poly_cmd_sit", { ability = abil_tr })
			end
			return lang.t(touch_ui and "nh.msg.poly_cmd_monster_touch" or "nh.msg.poly_cmd_monster", { ability = abil_tr })
		end
	end
	return nil
end

local LOOK_DIR_KEYS <const> = {
	north = "nh.msg.look_dir_n",
	south = "nh.msg.look_dir_s",
	east = "nh.msg.look_dir_e",
	west = "nh.msg.look_dir_w",
	northeast = "nh.msg.look_dir_ne",
	northwest = "nh.msg.look_dir_nw",
	southeast = "nh.msg.look_dir_se",
	southwest = "nh.msg.look_dir_sw",
	here = "nh.msg.look_dir_here",
}
local LOOK_ROOM_KEYS <const> = {
	["are in"] = "nh.msg.look_room_in",
	["remember this as"] = "nh.msg.look_room_rem_this",
	["remember that as"] = "nh.msg.look_room_rem_that",
	["guess this to be"] = "nh.msg.look_room_guess_this",
	["guess that to be"] = "nh.msg.look_room_guess_that",
}
local LOOK_SHAPE_KEYS <const> = {
	rectangular = "nh.msg.look_shape_rect",
	square = "nh.msg.look_shape_sq",
	["irregularly shaped"] = "nh.msg.look_shape_irr",
}
local MON_SIMPLE_ACTION_KEYS <const> = {
	["vanishes!"] = "nh.msg.mon_vanishes",
	["awakens."] = "nh.msg.mon_awakens",
	["stirs."] = "nh.msg.mon_stirs",
	["resists!"] = "nh.msg.mon_resists",
	["resists."] = "nh.msg.mon_resists",
	["drowns."] = "nh.msg.mon_drowns",
	["rusts."] = "nh.msg.mon_rusts",
	["concentrates."] = "nh.msg.mon_concentrates",
	["shudders!"] = "nh.msg.mon_shudders",
	["interferes."] = "nh.msg.mon_interferes",
	["unfolds!"] = "nh.msg.mon_unfolds",
	["solidifies..."] = "nh.msg.mon_solidifies",
	["reconstitutes!"] = "nh.msg.mon_reconstitutes",
	["disintegrates."] = "nh.msg.mon_disintegrates",
	["resurrects!"] = "nh.msg.mon_resurrects",
	["glistens."] = "nh.msg.mon_glistens",
	["coughs."] = "nh.msg.mon_coughs",
	["coughs!"] = "nh.msg.mon_coughs",
	["shrieks."] = "nh.msg.mon_shrieks",
	["chuckles."] = "nh.msg.mon_chuckles",
	["waves."] = "nh.msg.mon_waves",
	["speaks."] = "nh.msg.mon_speaks_plain",
	["gallops!"] = "nh.msg.mon_gallops",
	["misfires!"] = "nh.msg.mon_misfires",
	["yells:"] = "nh.msg.mon_yells",
}
local extcmd_desc_rev = nil
local extcmd_desc_rev_lang = nil

local function lookup_whatdoes_desc(desc, cur, nh)
	local k <const> = norm_key(desc)
	if nh and nh.menu_row and nh.menu_row[k] then
		return nh.menu_row[k]
	end
	if nh and nh.extcmd then
		if extcmd_desc_rev_lang ~= cur then
			extcmd_desc_rev_lang = cur
			extcmd_desc_rev = table_create(0, 32)
		end
		local cached <const> = extcmd_desc_rev[k]
		if cached ~= nil then
			return cached or nil
		end
	end
	return nil
end

local function localize_lookaround_msg(s, nh, touch_ui, is_tutorial, role_code, hero_name)
	-- cmd.c:1300-1311 room/area size descriptions
	if string_sub(s, 1, 4) == "You " then
		if s == "You can't guess the size of this area." then
			return lang.t("nh.msg.look_room_cant_this")
		elseif s == "You can't guess the size of that area." then
			return lang.t("nh.msg.look_room_cant_that")
		end
		local lead, shape, w, h, kind = string_match(s, "^You ([a-z ]+) an? ([a-z ]+) (%d+) by (%d+) (%a+)%.$")
		if lead and LOOK_ROOM_KEYS[lead] and LOOK_SHAPE_KEYS[shape] and (kind == "room" or kind == "area") then
			return lang.t(LOOK_ROOM_KEYS[lead], {
				shape = lang.t(LOOK_SHAPE_KEYS[shape]),
				w = w,
				h = h,
				kind = lang.t(kind == "room" and "nh.msg.look_kind_room" or "nh.msg.look_kind_area"),
			})
		end
	end
	-- pline.c:180 accessiblemsg directional prefix "(3north): doorway.", "(1north,4west): some gold pieces."
	if string_byte(s, 1) == 40 then -- '('
		local dir_raw, desc_raw = string_match(s, "^%(([%d%a,]+)%):%s*(.+)$")
		if dir_raw and desc_raw then
			local dparts <const> = {}
			local dn = 0
			local valid = true
			for tok in string_gmatch(dir_raw, "[^,]+") do
				local cnt, dword = string_match(tok, "^(%d*)([a-z]+)$")
				local dk <const> = dword and LOOK_DIR_KEYS[dword]
				if not dk then
					valid = false
					break
				end
				dn = dn + 1
				if cnt ~= "" then
					dparts[dn] = lang.t("nh.msg.look_dir_steps", { dir = lang.t(dk), n = cnt })
				else
					dparts[dn] = lang.t(dk)
				end
			end
			if valid and dn > 0 then
				local body = trim(desc_raw)
				local has_dot <const> = string_sub(body, -1) == "."
				if has_dot then body = string_sub(body, 1, -2) end
				local tr_desc = localize_terrain_desc(body, nh)
				if not tr_desc then
					local mi <const> = L.monster(body, false)
					if mi ~= body then
						tr_desc = mi
					else
						local it <const> = L.item(body)
						tr_desc = (it ~= body) and it or L.message(desc_raw, touch_ui, is_tutorial, role_code, hero_name, true)
					end
				end
				return lang.t("nh.msg.look_dir_prefix", {
					dir = table_concat(dparts, lang.t("nh.msg.look_dir_sep")),
					desc = tr_desc,
				})
			end
		end
	end
	return nil
end

local translate_message_body

function L.message(raw, touch_ui, is_tutorial, role_code, hero_name, no_item_fallback, custom_names)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	if cur == "english" then
		local raw_trim <const> = trim(raw)
		local s <const> = string_gsub(raw_trim, "%s+", " ")
		-- Even in English, sanitize keyboard-bound tutorial engravings, 'm' prefix safety hints & raw slot letters on touch UI
		if touch_ui then
			local epfx, ebody = string_match(s, "^([A-Za-z][A-Za-z%s]+):%s*([a-zA-Z%$#]%s%-%s.+)$")
			if epfx and ebody and PRINV_PREFIXES[epfx] then
				local stripped <const> = string_match(ebody, "^[a-zA-Z%$#]%s%-%s(.+)$")
				if stripped then return epfx .. ": " .. stripped end
			end
			if string_sub(s, 1, 9) == "You have " then
				for i = 1, #PICKUP_LOAD_PREFIXES do
					local entry <const> = PICKUP_LOAD_PREFIXES[i]
					local plen <const> = entry[2]
					if string_sub(s, 1, plen) == entry[1] then
						local rest <const> = string_sub(s, plen + 1)
						local stripped <const> = string_match(rest, "^[a-zA-Z%$#]%s%-%s(.+)$")
						if stripped then return entry[1] .. stripped end
						break
					end
				end
			end
			local rep_sp <const> = string_match(s, "^You add (.+) to your repertoire, as '[a-zA-Z]'%.$")
			if rep_sp then
				return "You add " .. rep_sp .. " to your repertoire."
			end
			local tip_en <const> = localize_ui_tip_msg(s, cur, true)
			if tip_en then return tip_en end
			local plain_it <const> = string_match(s, "^[a-zA-Z%$#]%s%-%s(.+)$")
			if plain_it then return plain_it end
			if string_find(s, "waiting to get hit", 1, true) then
				return "A monster is nearby - rest cancelled."
			elseif string_find(s, "already found a monster", 1, true) then
				return "A monster is already nearby."
			elseif string_find(s, "Use 'm' prefix", 1, true) then
				local cleaned_m <const> = trim(string_gsub(s, "%s+Use 'm' prefix.*$", ""))
				if cleaned_m ~= "" then return cleaned_m end
			elseif string_match(s, "^%(For instructions type a '[^']+'%)$") then
				return lang.t("nh.msg.getpos_instr_touch")
			end
			if is_tutorial then
				local tut_en <const> = L.tutorial_text(s, true, true)
				if tut_en then return tut_en end
			end
		end
		return s
	end
	local cn_key <const> = (custom_names == nil) and live_custom_raw or ("=" .. custom_names)
	local key <const> = (touch_ui and "T" or "D")
		.. (is_tutorial and "1" or "0")
		.. (no_item_fallback and "N:" or "I:")
		.. (role_code or "") .. "|" .. (hero_name or "") .. "|" .. cn_key .. "|" .. raw
	local hit <const> = cache_msg[key]
	if hit then return hit end

	local raw_trim <const> = trim(raw)
	local s <const> = string_gsub(raw_trim, "%s+", " ")

	local nh <const> = nh_tbl()
	if not nh then return s end

	-- 1. Exact message lookup
	local exact <const> = nh.msg and nh.msg[norm_key(s)]
	if exact then
		return exact
	end

	local prev_ov <const> = active_custom_override
	if custom_names ~= nil then
		active_custom_override = resolve_override_tbl(custom_names)
	end
	local out <const> = translate_message_body(raw, raw_trim, s, cur, nh, touch_ui, is_tutorial, role_code, hero_name, no_item_fallback) or raw
	active_custom_override = prev_ov

	if cache_msg_n >= 512 then
		cache_msg = table_create(0, 128)
		cache_msg_n = 0
	end
	cache_msg[key] = out
	cache_msg_n = cache_msg_n + 1
	return out
end

translate_message_body = function(raw, raw_trim, s, cur, nh, touch_ui, is_tutorial, role_code, hero_name, no_item_fallback)
	local out = nil

	-- pline.c:451-474 You_hear / You_see asleep & underwater prefixes
	if string_sub(s, 1, 24) == "You dream that you hear " then
		local sub_raw <const> = "You hear " .. string_sub(s, 25)
		local sub_tr <const> = L.message(sub_raw, touch_ui, is_tutorial, role_code, hero_name, true)
		if sub_tr ~= sub_raw then
			return lang.t("nh.msg.dream_hear", { msg = sub_tr })
		end
	elseif string_sub(s, 1, 16) == "You barely hear " then
		local sub_raw <const> = "You hear " .. string_sub(s, 17)
		local sub_tr <const> = L.message(sub_raw, touch_ui, is_tutorial, role_code, hero_name, true)
		if sub_tr ~= sub_raw then
			return lang.t("nh.msg.barely_hear", { msg = sub_tr })
		end
	elseif string_sub(s, 1, 23) == "You dream that you see " then
		local sub_raw <const> = "You see " .. string_sub(s, 24)
		local sub_tr <const> = L.message(sub_raw, touch_ui, is_tutorial, role_code, hero_name, true)
		if sub_tr ~= sub_raw then
			return lang.t("nh.msg.dream_see", { msg = sub_tr })
		end
	end

	-- cmd.c:3724,3732 prefix rejection messages
	if string_sub(s, 1, 4) == "The " then
		local pcmd, ppfx = string_match(s, "^The ([A-Za-z0-9_%-]+) command does not accept '([^']+)' prefix%.$")
		if pcmd and ppfx then
			return lang.t("nh.msg.cmd_no_prefix", { cmd = pcmd, pfx = ppfx })
		end
		local mpfx = string_match(s, "^The '([^']+)' prefix should be followed by a movement command other than up or down%.$")
		if mpfx then
			return lang.t("nh.msg.prefix_needs_move_noud", { pfx = mpfx })
		end
		mpfx = string_match(s, "^The '([^']+)' prefix should be followed by a movement command%.$")
		if mpfx then
			return lang.t("nh.msg.prefix_needs_move", { pfx = mpfx })
		end
	end

	-- mdlib.c:334 #versionshort single-line banner
	if string_find(s, "NetHack Version ", 1, true) then
		local plat, ver, dt = string_match(s, "^([A-Za-z0-9_%-]+)%s+NetHack Version%s+(%S+)%s+Work%-in%-progress%s*%-%s*last build%s+(.+)%.$")
		local is_wip = plat ~= nil
		if not plat then
			plat, ver, dt = string_match(s, "^([A-Za-z0-9_%-]+)%s+NetHack Version%s+(%S+)%s*%-%s*last build%s+(.+)%.$")
		end
		if plat and ver and dt then
			return lang.t("nh.msg.version_short", {
				plat = plat, ver = ver,
				wip = is_wip and lang.t("nh.msg.version_wip") or "",
				date = dt,
			})
		end
	end

	-- #lookaround room/area & directional prefix descriptions
	local la_tr <const> = localize_lookaround_msg(s, nh, touch_ui, is_tutorial, role_code, hero_name)
	if la_tr then return la_tr end

	-- pager.c:2601 #whatdoes single-line "<key>   <desc>." (strict key-token guard: never match prose!)
	local wd_key, wd_desc = string_match(s, "^(%S+)%s+(.+)%.$")
	if wd_key and wd_desc and #wd_key <= 10 then
		local klen <const> = #wd_key
		local b1 <const> = string_byte(wd_key, 1)
		local is_key_tok <const> = (b1 == 60 and string_byte(wd_key, klen) == 62) -- <esc>, <space>...
			or (b1 == 94 and klen == 2) -- ^A..^Z
			or (string_sub(wd_key, 1, 2) == "M-" and klen <= 4) -- M-a, M-^A
			or (klen == 1 and string_find(raw_trim, "  ", 2, true) ~= nil)
		if is_key_tok then
			local wd_tr <const> = lookup_whatdoes_desc(wd_desc, cur, nh)
			if wd_tr then
				return lang.t("nh.msg.whatdoes_row", { key = wd_key, desc = wd_tr })
			end
		end
	end

	-- 2. Structured NetHack gameplay message patterns
	local m1, m2, m3

	-- Engraving read / feel / dynamic engrave.c messages (preserve player-written text verbatim!)
	m1 = string_match(s, '^You read:%s*"(.+)"%.?$')
	if m1 then
		out = lang.t("nh.msg.you_read", { text = (is_tutorial and L.tutorial_text(m1, touch_ui, true)) or m1 })
	end
	if not out then
		m1 = string_match(s, '^You feel the words:%s*"(.+)"%.?$')
		if m1 then out = lang.t("nh.engr.feel_words", { text = m1 }) end
	end
	if not out then
		m1 = string_match(s, '^The engraving now reads:%s*"(.+)"%.?$')
		if m1 then out = lang.t("nh.engr.now_reads", { text = m1 }) end
	end
	if not out then
		m1 = string_match(s, '^You are only able to write%s*"(.+)"%.?$')
		if m1 then out = lang.t("nh.engr.only_wrote", { text = m1 }) end
	end
	if not out then
		local sloc, stxt = string_match(s, '^Something is engraved here on the ([a-z ]+)%.%s*You read:%s*"(.+)"%.?$')
		if not sloc then
			sloc, stxt = string_match(s, '^Something is written here in the ([a-z ]+)%.%s*You read:%s*"(.+)"%.?$')
		end
		if sloc and stxt then
			out = lang.t("nh.msg.surface_engrave", {
				loc = localize_surface(sloc),
				text = (is_tutorial and L.tutorial_text(stxt, touch_ui, true)) or stxt,
			})
		end
	end
	-- Tutorial-only bare floor engravings (never run in normal games or over You read: "..."!)
	if not out and is_tutorial then
		local tut_tr <const> = L.tutorial_text(s, touch_ui, true)
		if tut_tr then
			out = tut_tr
		end
	end
	-- Touch-UI keyboard-tip & spell-repertoire key sanitization (spell.c:444, hack.c:1864-1871)
	if not out and string_sub(s, 1, 8) == "You add " then
		local rep_sp, rep_key = string_match(s, "^You add (.+) to your repertoire, as '([a-zA-Z])'%.$")
		if rep_sp and rep_key then
			if touch_ui then
				out = lang.t("nh.msg.spell_repertoire_touch", { spell = L.spell(rep_sp) })
			else
				out = lang.t("nh.msg.spell_repertoire", { spell = L.spell(rep_sp), key = rep_key })
			end
		end
	end
	if not out then
		out = localize_ui_tip_msg(s, cur, touch_ui)
	end
	if not out then
		out = match_occ_text(s)
	end
	-- O(1) exact gameplay literal catalog (lazy messages_{lang}.dl)
	if not out then
		out = lookup_exact_msg(s, cur)
	end
	if not out then
		local ev, eloc, ebp = string_match(s, "^You ([a-z ]+) the ([a-z ]+) with your ([a-z ]+)%.$")
		if ev and eloc and ebp and ENGRAVE_VERBS[ev] and BODY_PARTS[string_lower(trim(ebp))] then
			out = lang.t("nh.engr.with_self", {
				act = lang.t(ENGRAVE_VERBS[ev]),
				loc = localize_surface(eloc),
				tool = localize_body_part(ebp),
			})
		end
	end
	if not out then
		local ev, eloc, eitem = string_match(s, "^You ([a-z ]+) the ([a-z ]+) with 1 of (.+)%.$")
		if not ev then
			ev, eloc, eitem = string_match(s, "^You ([a-z ]+) the ([a-z ]+) with (.+)%.$")
		end
		if ev and eloc and eitem and ENGRAVE_VERBS[ev] then
			out = lang.t("nh.engr.with_item", {
				act = lang.t(ENGRAVE_VERBS[ev]),
				loc = localize_surface(eloc),
				item = L.item(eitem),
			})
		end
	end
	if not out then
		m1 = string_match(s, "^Something is written here in the ([a-z]+)%.$")
		if m1 then out = lang.t("nh.engr.written_here", { loc = localize_surface(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^Something is engraved here on the ([a-z ]+)%.$")
		if m1 then out = lang.t("nh.engr.engraved_here", { loc = localize_surface(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^Some text has been ([a-z]+) into the ([a-z ]+) here%.$")
		if m1 and m2 then
			out = lang.t(m1 == "melted" and "nh.engr.melted_here" or "nh.engr.burned_here", { loc = localize_surface(m2) })
		end
	end
	if not out then
		m1 = string_match(s, "^There's some graffiti on the ([a-z ]+) here%.$")
		if m1 then out = lang.t("nh.engr.graffiti_here", { loc = localize_surface(m1) }) end
	end
	if not out then
		if s == "You see a message scrawled in blood here." then
			out = lang.t("nh.engr.blood_here")
		elseif string_find(s, "You wipe out the message", 1, true) then
			out = lang.t("nh.engr.wiped_out")
		elseif string_find(s, "You cannot wipe out the message", 1, true) then
			out = lang.t("nh.engr.cant_wipe")
		elseif s == "You will overwrite the current message." then
			out = lang.t("nh.engr.overwrite")
		elseif s == "There is no room to add anything else here." or s == "You run out of room to write." then
			out = lang.t("nh.engr.no_room")
		elseif s == "You cannot write any more." or s == "You are unable to continue engraving." then
			out = lang.t("nh.engr.cant_continue")
		elseif s == "You disturb the undead!" then
			out = lang.t("nh.engr.disturb_undead")
		elseif s == "Your message dissolves..." then
			out = lang.t("nh.engr.dissolves")
		elseif s == "You are blinded by the flash!" then
			out = lang.t("nh.engr.blind_flash")
		elseif ENGRAVE_FINISH_MSGS[s] then
			out = lang.t("nh.engr.finish")
		elseif s == "You finish disrobing." then
			out = lang.t("nh.msg.finish_disrobing")
		elseif s == "You finish disarming." then
			out = lang.t("nh.msg.finish_disarming")
		elseif s == "You continue disrobing." then
			out = lang.t("nh.msg.continue_disrobing")
		elseif s == "You continue disarming." then
			out = lang.t("nh.msg.continue_disarming")
		elseif s == "You finish dressing." then
			out = lang.t("nh.msg.finish_dressing")
		elseif s == "You are not wearing anything." then
			out = lang.t("nh.msg.not_wearing_any")
		elseif s == "There is nothing else you can remove or unwield." then
			out = lang.t("nh.msg.nothing_else_remove")
		elseif s == "Your load is too heavy to climb the stairs." or s == "Your load is too heavy to climb the ladder." then
			out = lang.t("nh.msg.too_heavy_stairs")
		elseif s == "You are held back by your pet!" then
			out = lang.t("nh.msg.held_by_pet")
		elseif s == "Done." then
			out = lang.t("nh.msg.done")
		elseif string_match(s, "^You have no free [a-z]+ to write with!$") then
			out = lang.t("nh.engr.no_free_hand")
		end
	end
	-- getpos.c / pager.c farlook & cursor guidance messages
	if not out then
		m1 = string_match(s, "^%(For instructions type a '([^']+)'%)$")
		if m1 then
			out = touch_ui and lang.t("nh.msg.getpos_instr_touch") or lang.t("nh.msg.getpos_instr", { key = m1 })
		end
	end
	if not out then
		m1 = string_match(s, "^Please move the cursor to (.-)%.$")
		if m1 then out = lang.t("nh.msg.getpos_move", { goal = localize_getpos_goal(m1, nh) }) end
	end
	if not out then
		m1 = string_match(s, "^Pick (.-)%.$")
		if m1 then out = lang.t("nh.msg.getpos_pick", { goal = localize_getpos_goal(m1, nh) }) end
	end
	if not out then
		m1 = string_match(s, "^Move cursor to (.-):$")
		if m1 then out = lang.t("nh.msg.getpos_goal", { goal = localize_getpos_goal(m1, nh) }) end
	end
	if not out then
		m1 = string_match(s, "^One of (.+) gets dull%.$") or string_match(s, "^(.+) gets dull%.$")
		if m1 then out = lang.t("nh.engr.gets_dull", { item = L.item(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^This (.+) is a wand of ([a-z ]+)!$")
		if m1 and m2 then
			out = lang.t("nh.engr.wand_id", { item = L.item(m1), wand = L.item("wand of " .. m2) })
		end
	end
	-- Welcome & restore welcome-back banner (all role greetings: Hello / Salutations / Konnichi wa / Aloha / Velkommen)
	if not out then
		local low_s <const> = string_lower(s)
		if string_find(low_s, "welcome back to nethack", 1, true) then
			out = lang.t("nh.msg.welcome_back")
		elseif string_find(low_s, "welcome to nethack", 1, true) then
			out = lang.t("nh.msg.welcome")
		end
	end
	-- Wield / welded / strangulation / chest traps / speed / visibility / shop dialogue & receipts
	if not out then
		m1 = string_match(s, "^You now wield (.+)%.$")
		if m1 then out = lang.t("nh.msg.now_wield", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) welds? itself to your [a-z ]+!$")
			or string_match(s, "^(.+) is welded to your [a-z ]+!$")
			or string_match(s, "^(.+) are welded to your [a-z ]+!$")
		if m1 then out = lang.t("nh.msg.welded_item", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^Since your weapon is welded to your [a-z ]+, you cannot [a-z]+ th[a-z]+ (.+)%.$")
		if m1 then out = lang.t("nh.msg.welded_cant", { item = L.item(m1) }) end
	end
	if not out then
		if string_match(s, "^Your [a-z]+ is becoming constricted%.$") then
			out = lang.t("nh.msg.strangle_constricting")
		elseif string_match(s, "^The pressure on your [a-z]+ increases%.$") then
			out = lang.t("nh.msg.strangle_pressure")
		elseif string_match(s, "^Your [a-z]+ is no longer constricted!$") then
			out = lang.t("nh.msg.strangle_relieved")
		elseif string_match(s, "^You feel a needle prick your [a-z]+%.$") then
			out = lang.t("nh.msg.chest_needle")
		elseif string_match(s, "^Your [a-z]+ get new energy%.$") then
			out = lang.t("nh.msg.new_energy")
		elseif string_match(s, "^Your body rematerializes") then
			out = lang.t("nh.msg.rematerialize")
		end
	end
	if not out then
		m1 = string_match(s, "^Suddenly you cannot see (.+)%.$")
		if m1 and m1 ~= "yourself" then
			out = lang.t("nh.msg.cant_see_mon", { mon = L.monster(m1, true) })
		end
	end
	if not out then
		m1 = string_match(s, "^You're turning ([a-z ]+)%.$")
		if m1 then out = lang.t("nh.msg.turning_color", { col = localize_color_word(m1, nh) }) end
	end
	if not out then
		m1 = string_match(s, "^A cloud of noxious gas billows from (.+)%.$")
		if m1 then
			out = lang.t("nh.msg.chest_gas", { item = L.item(m1) })
		else
			local gc, gsrc = string_match(s, "^A cloud of ([a-z ]+) gas billows from (.+)%.$")
			if gc and gsrc then
				out = lang.t("nh.msg.chest_color_gas", { col = localize_color_word(gc, nh), item = L.item(gsrc) })
			end
		end
	end
	if not out then
		m1 = string_match(s, "^A tower of flame [a-z]+ from (.+)!$")
		if m1 then out = lang.t("nh.msg.firetrap_burst", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^A cascade of steamy bubbles erupts from (.+)!$")
		if m1 then out = lang.t("nh.msg.steam_erupt", { item = L.item(m1) }) end
	end
	if not out and not string_find(s, " and ", 4, true) then
		m1 = string_match(s, "^The (.+) explodes!$")
		if m1 then out = lang.t("nh.msg.chest_explode", { item = L.item(m1) }) end
	end
	-- Shopkeeper welcome, thank-you, unit price quotes, receipts, credit & insufficient funds (shk.c)
	if not out then
		out = localize_shop_offer(s)
	end
	if not out then
		local wn, wshk, wshop = string_match(s, '^"[^,]+,%s*(.-)!%s+Welcome%s+again%s+to%s+(.-)\'s?%s+([a-z%-%s]+)!"$')
		if wn and wshk and wshop then
			local guest <const> = (hero_name and hero_name ~= "" and string_lower(wn) == "wizard") and hero_name or wn
			out = lang.t("nh.shop.welcome_again", { name = guest, shk = wshk, shop = localize_shop_type(wshop, nh) })
		else
			wn, wshk, wshop = string_match(s, '^"[^,]+,%s*(.-)!%s+Welcome%s+to%s+(.-)\'s?%s+([a-z%-%s]+)!"$')
			if wn and wshk and wshop then
				local guest <const> = (hero_name and hero_name ~= "" and string_lower(wn) == "wizard") and hero_name or wn
				out = lang.t("nh.shop.welcome", { name = guest, shk = wshk, shop = localize_shop_type(wshop, nh) })
			end
		end
		if not out then
			local eshk, eshop = string_match(s, "^You enter (.-)'s? ([a-z%-%s]+) again!$")
			if eshk and eshop then
				out = lang.t("nh.shop.enter_again", { shk = eshk, shop = localize_shop_type(eshop, nh) })
			else
				eshk, eshop = string_match(s, "^You enter (.-)'s? ([a-z%-%s]+)!$")
				if eshk and eshop then
					out = lang.t("nh.shop.enter", { shk = eshk, shop = localize_shop_type(eshop, nh) })
				end
			end
		end
		if not out then
			local tshk, tshop = string_match(s, '^"Thank you for shopping in (.-)\'s? ([a-z%-%s]+)[!%.]"$')
			if tshk and tshop then
				out = lang.t("nh.shop.thanks", { shk = tshk, shop = localize_shop_type(tshop, nh) })
			else
				tshk, tshop = string_match(s, "^(.+) nods.- at you for shopping in [a-z]+ ([a-z%-%s]+)[!%.]$")
				if tshk and tshop then
					out = lang.t("nh.shop.thanks_nod", { shk = tshk, shop = localize_shop_type(tshop, nh) })
				end
			end
		end
		if not out then
			local qn, qrest = string_match(s, '^"For you,.-(%d+)%s+zorkmids?%s+(.+)%."$')
			if not qn then qn, qrest = string_match(s, '^"For you,.-(%d+)%s+gold pieces?%s+(.+)%."$') end
			if qn and qrest then
				local qp = string_match(qrest, "^per%s+(.+)$")
				if qp then
					out = lang.t("nh.shop.quote_per", { n = qn, item = localize_shop_obj(qp) })
				else
					local qc = string_match(qrest, "^for the contents of this%s+(.+)$")
					if qc then
						out = lang.t("nh.shop.quote_contents", { n = qn, item = L.item(qc) })
					else
						local qt = string_match(qrest, "^for this%s+(.+)$")
						if qt then
							out = lang.t("nh.shop.quote_this", { n = qn, item = localize_shop_obj(qt) })
						end
					end
				end
			end
		end
		if not out then
			local ci, cn = string_match(s, "^The (.+) will cost you (%d+) [a-z ]+ each%.$")
			if ci and cn then
				out = lang.t("nh.shop.cost_each", { item = L.item(ci), n = cn })
			else
				ci, cn = string_match(s, "^The (.+) will cost you (%d+) [a-z ]+%.$")
				if ci and cn then
					out = lang.t("nh.shop.cost_one", { item = L.item(ci), n = cn })
				end
			end
		end
		if not out then
			local li, ln = string_match(s, "^The list price of (.+) is (%d+) [a-z ]+ each%.$")
			if li and ln then
				out = lang.t("nh.shop.list_each", { item = localize_shop_obj(li), n = ln })
			else
				li, ln = string_match(s, "^The list price of (.+) is (%d+) [a-z ]+%.$")
				if li and ln then
					out = lang.t("nh.shop.list_one", { item = localize_shop_obj(li), n = ln })
				end
			end
		end
		if not out then
			local nshk, nobj = string_match(s, "^(.+) has no interest in (.+)%.$")
			if nshk and nobj then
				out = lang.t("nh.shop.no_interest", { shk = nshk, item = L.item(nobj) })
			else
				local dshk = string_match(s, "^(.+) does not notice%.$")
				if dshk then out = lang.t("nh.shop.not_notice", { shk = dshk }) end
			end
		end
		if not out then
			local bi, bn = string_match(s, "^You bought (.+) for (%d+) gold pieces?%.")
			if not bi then bi, bn = string_match(s, "^(.+); you bought [a-z]+ for (%d+) gold pieces?%.") end
			if bi and bn then
				out = lang.t("nh.msg.bought_for", { item = localize_shop_obj(bi), n = bn })
			else
				local pi, pn = string_match(s, "^You paid for (.+) at a cost of (%d+) gold pieces?%.")
				if not pi then pi, pn = string_match(s, "^(.+); you paid for [a-z]+ at a cost of (%d+) gold pieces?%.") end
				if pi and pn then
					out = lang.t("nh.msg.paid_for", { item = localize_shop_obj(pi), n = pn })
				else
					local si, sn = string_match(s, "^You sold some items inside (.+) for (%d+) gold pieces?%.")
					if si and sn then
						out = lang.t("nh.shop.sold_inside", { item = localize_shop_obj(si), n = sn })
					else
						si, sn = string_match(s, "^You sold (.+) for (%d+) gold pieces?%.")
						if not si then si, sn = string_match(s, "^(.+); you sold [a-z]+ for (%d+) gold pieces?%.") end
						if si and sn then
							out = lang.t("nh.msg.sold_for", { item = localize_shop_obj(si), n = sn })
						end
					end
					if not out then
						local ti, tn = string_match(s, "^You traded (.+) for (%d+) zorkmids? in [a-z ]*credit%.")
						if not ti then ti, tn = string_match(s, "^(.+); you traded [a-z]+ for (%d+) zorkmids? in [a-z ]*credit%.") end
						if ti and tn then
							out = lang.t("nh.shop.traded_credit", { item = localize_shop_obj(ti), n = tn })
						else
							local ri, rn = string_match(s, "^You relinquish (.+) and acquire (%d+) zorkmids? in [a-z ]*credit%.")
							if ri and rn then
								out = lang.t("nh.shop.relinquish_credit", { item = localize_shop_obj(ri), n = rn })
							else
								ri, rn = string_match(s, "^You relinquish (.+) and receive (%d+) gold pieces? in compensation%.")
								if ri and rn then
									out = lang.t("nh.shop.relinquish_gold", { item = localize_shop_obj(ri), n = rn })
								end
							end
						end
					end
					if not out then
						local un_shk = string_match(s, "^(.+) seems uninterested in the rest%.$")
						if un_shk then
							out = lang.t("nh.shop.uninterested_rest", { shk = un_shk })
						else
							un_shk = string_match(s, "^(.+) seems uninterested%.$")
							if un_shk then
								out = lang.t("nh.shop.uninterested", { shk = un_shk })
							else
								local cp_shk = string_match(s, "^(.+) cannot pay you at present%.$")
								if cp_shk then
									out = lang.t("nh.shop.cannot_pay", { shk = cp_shk })
								else
									local ec_n = string_match(s, "^You have [a-z%-]*established (%d+) [a-z ]+ credit%.$")
									if ec_n then
										out = lang.t("nh.shop.established_credit", { n = ec_n })
									else
										local ac_n, ac_tot = string_match(s, "^(%d+) [a-z ]+ added[a-z ]* to your credit; total is now (%d+) [a-z ]+%.$")
										if ac_n and ac_tot then
											out = lang.t("nh.shop.added_credit", { n = ac_n, total = ac_tot })
										else
											local gi_it, gi_n = string_match(s, "^The (.+) established (%d+) [a-z ]+ credit%.$")
											if gi_it and gi_n then
												out = lang.t("nh.shop.established_credit", { n = gi_n })
											else
												local ga_it, ga_n, ga_tot = string_match(s, "^The (.+) added (%d+) [a-z ]+ to your credit; total is now (%d+) [a-z ]+%.$")
												if ga_it and ga_n and ga_tot then
													out = lang.t("nh.shop.added_credit", { n = ga_n, total = ga_tot })
												else
													local enc_shk, enc_n = string_match(s, "^(.+) encourages you to use your (%d+) [a-z ]+ of credit%.$")
													if enc_shk and enc_n then
														out = lang.t("nh.shop.encourage_credit", { shk = enc_shk, n = enc_n })
													else
														local hc_n, hc_shk, hc_shop = string_match(s, "^You have (%d+) [a-z ]+ credit at (.-)'s? ([a-z%-%s]+)%.$")
														if hc_n and hc_shk and hc_shop then
															out = lang.t("nh.shop.have_credit_at", { n = hc_n, shk = hc_shk, shop = localize_shop_type(hc_shop, nh) })
														else
															local cr_n = string_match(s, "^Your credit is reduced by (%d+) [a-z ]+%.$")
															if cr_n then
																out = lang.t("nh.shop.credit_reduced", { n = cr_n })
															else
																local cu_n = string_match(s, "^Your credit of (%d+) [a-z ]+ is used to cover your shopping bill%.$")
																if cu_n then
																	out = lang.t("nh.shop.credit_covers_bill", { n = cu_n })
																elseif s == "Your credit is erased." then
																	out = lang.t("nh.shop.credit_erased")
																elseif s == "Your debt is paid off." then
																	out = lang.t("nh.shop.debt_paid")
																elseif s == "Your debt is partially paid off." then
																	out = lang.t("nh.shop.debt_partial")
																elseif s == "Your debt is covered by your credit." then
																	out = lang.t("nh.shop.debt_by_credit")
																elseif s == "That debt is partially offset by your credit." then
																	out = lang.t("nh.shop.debt_offset_credit")
																elseif s == "You pay that debt." then
																	out = lang.t("nh.shop.pay_debt")
																elseif s == "You pay the remainder." then
																	out = lang.t("nh.shop.pay_remainder")
																elseif string_match(s, "^But you don't[a-z ]* have enough gold") then
																	out = lang.t("nh.shop.not_enough_debt")
																elseif s == "You have no credit or debt in here." or s == "You have no credit in here." then
																	out = lang.t("nh.shop.no_credit_here")
																else
																	local di_n = string_match(s, "^Your debt increases by (%d+) [a-z ]+%.$")
																	if di_n then
																		out = lang.t("nh.shop.debt_increases", { n = di_n })
																	end
																end
															end
														end
													end
												end
											end
										end
									end
								end
							end
						end
					end
					if not out then
						local nei = string_match(s, "^You don't[ a-z]* have gold[ a-z]* enough to pay for (.+)%.$")
						if nei then
							out = lang.t("nh.shop.not_enough_for", { item = localize_shop_obj(nei) })
						elseif string_match(s, "^You don't have enough gold to buy") then
							out = lang.t("nh.shop.not_enough_any")
						elseif string_match(s, "^You [a-z ]*have no gold or credit") then
							out = lang.t("nh.shop.no_gold_credit")
						else
							local dn = string_match(s, "^You owe (%d+) [a-z ]+ for objects destroyed%.$")
							if dn then
								out = lang.t("nh.shop.owe_destroyed", { n = dn })
							else
								local dmg_n = string_match(s, "^You caused (%d+) [a-z ]+ worth of damage!$")
								if dmg_n then
									out = lang.t("nh.shop.caused_damage", { n = dmg_n })
								else
									local oshk, on = string_match(s, "^You owe (.-) (%d+) [a-z ]+[%.,!]")
									if oshk and on then
										out = lang.t("nh.msg.owe_shk", { shk = oshk, n = on })
									else
										local tn = string_match(s, "^You owe (%d+) [a-z ]+%.$")
										if tn then out = lang.t("nh.msg.owe_total", { n = tn }) end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	-- Potions / Scrolls / Spells dynamic feedback (potion.c, read.c)
	if not out then
		local gbp, gcol = string_match(s, "^Your ([a-z]+) begin to glow ([a-z ]+)%.$")
		if gbp and gcol then
			out = lang.t("nh.msg.hands_glow", { col = localize_color_word(gcol, nh) })
		end
	end
	if not out then
		local gcol = string_match(s, "^The ([a-z ]+) glow of your [a-z]+ intensifies%.$")
		if gcol then
			out = lang.t("nh.msg.hands_glow_more", { col = localize_color_word(gcol, nh) })
		end
	end
	if not out then
		local gcol = string_match(s, "^Your [a-z]+ glow an? .-brilliant ([a-z ]+)%.$")
		if gcol then
			out = lang.t("nh.msg.hands_glow_bright", { col = localize_color_word(gcol, nh) })
		end
	end
	if not out then
		if string_match(s, "^Your [a-z]+ begin to tingle%.$") or string_match(s, "^Your [a-z]+ tingle") then
			out = lang.t("nh.msg.hands_tingle")
		elseif string_match(s, "^A [a-z ]+ glow surrounds your [a-z]+%.$") or string_match(s, "^A faint buzz surrounds your [a-z]+%.$") then
			out = lang.t("nh.msg.head_glow")
		elseif s == "Wow! This makes you feel good!" or s == "Wow! This makes you feel better!" or s == "Wow! This makes you feel great!" then
			out = lang.t("nh.msg.feel_good")
		elseif s == "Ulch! This makes you feel mediocre!" then
			out = lang.t("nh.msg.feel_mediocre")
		elseif string_match(s, "^Ooph! This tastes like ") then
			out = lang.t("nh.msg.taste_fire")
		elseif string_match(s, "^This tastes like ") then
			out = lang.t("nh.msg.taste_water")
		elseif string_match(s, "^This burns like ") then
			out = lang.t("nh.msg.burn_acid")
		elseif s == "You feel full of awe." then
			out = lang.t("nh.msg.feel_awe")
		elseif s == "You feel full of dread." then
			out = lang.t("nh.msg.feel_dread")
		elseif s == "You feel quite proud of yourself." then
			out = lang.t("nh.msg.feel_proud")
		elseif s == "You perceive yourself..." then
			out = lang.t("nh.msg.perceive_self")
		elseif s == "Your awareness re-normalizes." then
			out = lang.t("nh.msg.awareness_norm")
		elseif s == "You have an uneasy feeling..." then
			out = lang.t("nh.msg.uneasy")
		elseif s == "You pass out." then
			out = lang.t("nh.msg.pass_out")
		elseif s == "You awake with a headache." then
			out = lang.t("nh.msg.awake_headache")
		elseif s == "As you read the scroll, it disappears." then
			out = lang.t("nh.msg.scroll_vanish")
		end
	end
	if not out then
		local it_g, col_g = string_match(s, "^Your (.+) glows? ([a-z ]+) for a moment%.$")
		if it_g and col_g then
			out = lang.t("nh.msg.item_glow", { item = L.item(it_g), col = localize_color_word(col_g, nh) })
		end
	end
	if not out then
		local it_sh = string_match(s, "^Your (.+) shudders? for a moment%.$")
		if it_sh then
			out = lang.t("nh.msg.item_shudder", { item = L.item(it_sh) })
		end
	end
	-- invent.c adjust/split & pickup.c:66-70, 1906, 1992, 2803 prinv() prefixed messages
	if not out then
		local pkey, pbody = nil, nil
		if string_sub(s, 1, 9) == "You have " then
			for i = 1, #PICKUP_LOAD_PREFIXES do
				local entry <const> = PICKUP_LOAD_PREFIXES[i]
				local plen <const> = entry[2]
				if string_sub(s, 1, plen) == entry[1] then
					pkey = entry[3]
					pbody = string_sub(s, plen + 1)
					break
				end
			end
		end
		if not pkey then
			local ppfx, cbody = string_match(s, "^([A-Za-z][A-Za-z%s]+):%s*(.+)%.?$")
			pkey = ppfx and PRINV_PREFIXES[ppfx] or nil
			pbody = cbody
		end
		if pkey and pbody then
			out = format_prinv_body(pkey, pbody, touch_ui)
		end
	end
	-- decl.c:43, invent.c:2144: "That is a silly thing to <verb>."
	if not out and string_sub(s, 1, 25) == "That is a silly thing to " and string_sub(s, -1) == "." then
		local verb <const> = string_sub(s, 26, -2)
		local vt <const> = nh.silly_verb and nh.silly_verb[norm_key(verb)]
		if vt then
			out = lang.t("nh.msg.silly_thing_to", { verb = vt })
		end
	end
	if not out then
		if s == "Amount to split from current stack must be at least 1." then
			out = lang.t("nh.msg.split_min")
		else
			local max_s = string_match(s, "^Amount to split from current stack must be less than (%d+)%.$")
			if max_s then
				out = lang.t("nh.msg.split_max", { n = max_s })
			elseif s == "Your pack is too full." then
				out = lang.t("nh.msg.pack_full")
			elseif s == "Select an inventory slot letter." then
				out = lang.t("nh.msg.select_slot")
			elseif string_find(s, "Only gold coins may be moved into", 1, true) then
				out = lang.t("nh.msg.gold_slot_only")
			end
		end
	end
	-- Command safety prevention (do.c:2345, detect.c:2099)
	if not out and (string_find(s, "waiting to get hit", 1, true) or string_find(s, "force a no-op", 1, true)) then
		out = lang.t("nh.msg.safety_rest")
	end
	if not out and (string_find(s, "already found a monster", 1, true) or string_find(s, "force another search", 1, true)) then
		out = lang.t("nh.msg.safety_search")
	end
	-- Prayer/environment rules, 13-role quest lines, and prefix-indexed gameplay templates
	-- MUST precede broad generic combat catch-alls (`dies`, `explodes`, `hits`, `misses`, `zaps`, `You find`).
	if not out then
		out = localize_pray_and_env_msg(s, nh, cur)
	end
	if not out then
		local q_hit <const> = match_quest_line(s, role_code, hero_name)
		if q_hit then
			out = q_hit
		end
	end
	if not out then
		out = match_msg_pattern(s, cur, nh)
	end
	-- Combat hits, misses & kills (uhitm.c, mhitu.c, mhitm.c, mon.c - pure Lua patterns, both '.' and '!', with or without 'you')
	if not out then
		local v, tgt = string_match(s, "^You (%a+) (.+)[!%.]$")
		if v and tgt and HIT_VERBS[v] then
			out = lang.t("nh.msg.you_hit", { target = L.monster(tgt, true) })
		end
	end
	if not out then
		m1 = string_match(s, "^You just miss (.+)[!%.]$")
			or string_match(s, "^You barely miss (.+)[!%.]$")
			or string_match(s, "^You miss (.+)[!%.]$")
		if m1 then out = lang.t("nh.msg.you_miss", { target = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^You kill (.+)[!%.]$")
			or string_match(s, "^You destroy (.+)[!%.]$")
			or string_match(s, "^You slay (.+)[!%.]$")
		if m1 then out = lang.t("nh.msg.you_kill", { target = L.monster(m1, true) }) end
	end
	if not out then
		local mk_t, mk_c = string_match(s, "^(.+) is killed by (.+)[!%.]$")
		if mk_t and mk_c then
			local c_tr <const> = L.item(mk_c)
			out = lang.t("nh.msg.mon_killed_by", { target = L.monster(mk_t, true), cause = (c_tr ~= mk_c) and c_tr or L.monster(mk_c, true) })
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) is killed[!%.]$")
			or string_match(s, "^(.+) is destroyed[!%.]$")
			or string_match(s, "^(.+) dies[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_killed", { target = L.monster(m1, true) }) end
	end
	if not out then
		if s == "You are hit by a shower of missiles!" or s == "You are hit by a shower of missiles." then
			out = lang.t("nh.msg.hit_by_missiles")
		else
			local hb <const> = string_match(s, "^You are hit by (.+)[%.!]$")
			if hb then
				out = lang.t("nh.msg.hit_by_item", { item = L.item(hb) })
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) just misses you[!%.]$")
			or string_match(s, "^(.+) misses you[!%.]$")
			or string_match(s, "^(.+) just misses[!%.]$")
			or string_match(s, "^(.+) misses[!%.]$")
		if m1 then
			local tr_a <const>, is_p <const> = localize_actor_or_proj(m1)
			out = is_p and lang.t("nh.msg.proj_misses_you", { proj = tr_a })
				or lang.t("nh.msg.mon_misses_you", { mon = tr_a })
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) bites you again[!%.]$") or string_match(s, "^(.+) bites again[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_bites_again", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) bites you[!%.]$") or string_match(s, "^(.+) bites[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_bites_you", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) touches you again[!%.]$")
		if m1 then
			out = lang.t("nh.msg.mon_touches_again", { mon = L.monster(m1, true) })
		else
			m1 = string_match(s, "^(.+) touches you[!%.]$")
			if m1 then out = lang.t("nh.msg.mon_touches_you", { mon = L.monster(m1, true) }) end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+)'s? tentacles suck your brain again[!%.]$")
		if m1 then
			out = lang.t("nh.msg.mon_tentacles_again", { mon = L.monster(m1, true) })
		else
			m1 = string_match(s, "^(.+)'s? tentacles suck your brain[!%.]$")
			if m1 then out = lang.t("nh.msg.mon_tentacles", { mon = L.monster(m1, true) }) end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) explodes[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_explodes", { mon = L.monster(m1, true) }) end
	end
	if not out then
		local a1, v1 = string_match(s, "^(.+) (%a+) you again[!%.]$")
		if not (a1 and v1 and MON_HIT_VERBS[v1]) then
			a1, v1 = string_match(s, "^(.+) (%a+) again[!%.]$")
		end
		if a1 and v1 and MON_HIT_VERBS[v1] then
			out = lang.t("nh.msg.mon_hits_again", { mon = L.monster(a1, true) })
		end
	end
	if not out then
		local a1, v1 = string_match(s, "^(.+) (%a+) you[!%.]$")
		if not (a1 and v1 and MON_HIT_VERBS[v1]) then
			a1, v1 = string_match(s, "^(.+) (%a+)[!%.]$")
		end
		if a1 and v1 and MON_HIT_VERBS[v1] then
			local tr_a <const>, is_p <const> = localize_actor_or_proj(a1)
			out = is_p and lang.t("nh.msg.proj_hits_you", { proj = tr_a })
				or lang.t("nh.msg.mon_hits_you", { mon = tr_a })
		end
	end
	-- Monster weapon swings / thrusts / lashes / bashes (mhitu.c:136, mhitm.c:1295)
	if not out then
		local m_s, v_s, rest_s = string_match(s, "^(.+) (thrusts) (.+)%.$")
		if not m_s then m_s, v_s, rest_s = string_match(s, "^(.+) (swings) (.+)%.$") end
		if not m_s then m_s, v_s, rest_s = string_match(s, "^(.+) (lashes) (.+)%.$") end
		if not m_s then m_s, v_s, rest_s = string_match(s, "^(.+) (bashes with) (.+)%.$") end
		if m_s and v_s and rest_s then
			local stripped <const> = string_gsub(rest_s, "^one of ", "")
			local poss_obj <const> = string_match(stripped, "^his (.+)$")
				or string_match(stripped, "^her (.+)$")
				or string_match(stripped, "^its (.+)$")
				or string_match(stripped, "^their (.+)$")
			if poss_obj then
				local obj_p, tgt_p = string_match(poss_obj, "^(.-) at (.+)$")
				if obj_p and tgt_p then
					out = lang.t("nh.msg.mon_swings_wep_at", {
						mon = L.monster(m_s, true),
						item = L.item(obj_p),
						target = L.monster(tgt_p, true),
					})
				else
					local wk <const> = (v_s == "thrusts") and "nh.msg.mon_thrusts_wep"
						or (v_s == "lashes") and "nh.msg.mon_lashes_wep"
						or (v_s == "bashes with") and "nh.msg.mon_bashes_wep"
						or "nh.msg.mon_swings_wep"
					out = lang.t(wk, { mon = L.monster(m_s, true), item = L.item(poss_obj) })
				end
			end
		end
	end
	-- Monster drinks / reads / zaps / levels up / doors / traps / poison attacks (muse.c, monmove.c, trap.c, attrib.c)
	if not out then
		local dm, di = string_match(s, "^(.+) drinks (.+)[!%.]$")
		if dm and di then
			out = lang.t("nh.msg.mon_drinks", { mon = L.monster(dm, true), item = L.item(di) })
		else
			dm, di = string_match(s, "^(.+) reads (.+)[!%.]$")
			if dm and di then
				out = lang.t("nh.msg.mon_reads", { mon = L.monster(dm, true), item = L.item(di) })
			else
				dm, di = string_match(s, "^(.+) zaps (.+)[!%.]$")
				if dm and di then
					out = lang.t("nh.msg.mon_zaps", { mon = L.monster(dm, true), item = L.item(di) })
				end
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) seems more experienced%.$")
		if m1 then
			out = lang.t("nh.msg.mon_more_exp", { mon = L.monster(m1, true) })
		elseif string_match(s, "^(.+) looks healthier%.$") or string_match(s, "^(.+) feels healthier%.$")
			or string_match(s, "^(.+) looks much better%.$") or string_match(s, "^(.+) feels much better%.$") then
			m1 = string_match(s, "^(.+) [lf][oe][oe][kl]s ")
			if m1 then out = lang.t("nh.msg.mon_healthier", { mon = L.monster(m1, true) }) end
		elseif string_match(s, "^(.+) speeds up[!%.]$") then
			m1 = string_match(s, "^(.+) speeds up[!%.]$")
			if m1 then out = lang.t("nh.msg.mon_speeds_up", { mon = L.monster(m1, true) }) end
		elseif string_match(s, "^(.+) slows down[!%.]$") then
			m1 = string_match(s, "^(.+) slows down[!%.]$")
			if m1 then out = lang.t("nh.msg.mon_slows_down", { mon = L.monster(m1, true) }) end
		end
	end
	if not out then
		local dm = string_match(s, "^(.+) unlocks and opens [at]h?e? door[!%.]$")
		if dm then
			out = lang.t("nh.msg.mon_unlocks_door", { mon = L.monster(dm, true) })
		else
			dm = string_match(s, "^(.+) opens [at]h?e? door[!%.]$")
			if dm then
				out = lang.t("nh.msg.mon_opens_door", { mon = L.monster(dm, true) })
			else
				dm = string_match(s, "^(.+) closes [at]h?e? door[!%.]$")
				if dm then
					out = lang.t("nh.msg.mon_closes_door", { mon = L.monster(dm, true) })
				else
					dm = string_match(s, "^(.+) kicks open [at]h?e? door[!%.]$")
						or string_match(s, "^(.+) breaks down [at]h?e? door[!%.]$")
					if dm then
						out = lang.t("nh.msg.mon_breaks_door", { mon = L.monster(dm, true) })
					else
						dm = string_match(s, "^(.+) kicks at [at]h?e? door[!%.]$")
						if dm then
							out = lang.t("nh.msg.mon_kicks_door", { mon = L.monster(dm, true) })
						end
					end
				end
			end
		end
	end
	if not out then
		local fm, ftrap = string_match(s, "^Suddenly,%s+(.+) falls into [at]h?e? ([a-z ]+)[!%.]$")
		if not fm then
			fm, ftrap = string_match(s, "^(.+) falls into [at]h?e? ([a-z ]+)[!%.]$")
		end
		if fm and ftrap and FALL_TRAP_KEYS[ftrap] then
			out = lang.t("nh.msg.mon_falls_into", { mon = L.monster(fm, true), trap = lang.t(FALL_TRAP_KEYS[ftrap]) })
		else
			fm = string_match(s, "^Suddenly,%s+(.+) falls through a trap door[!%.]$")
				or string_match(s, "^(.+) falls through a trap door[!%.]$")
			if fm then
				out = lang.t("nh.msg.mon_falls_trapdoor", { mon = L.monster(fm, true) })
			else
				fm = string_match(s, "^Suddenly,%s+(.+) disappears out of sight%.$")
				if fm then
					out = lang.t("nh.msg.mon_vanishes", { mon = L.monster(fm, true) })
				else
					fm = string_match(s, "^(.+) is caught in a bear trap[!%.]$")
					if fm then
						out = lang.t("nh.msg.mon_bear_trap", { mon = L.monster(fm, true) })
					else
						fm = string_match(s, "^(.+) gets stuck in a web[!%.]$")
							or string_match(s, "^(.+) is caught in a web[!%.]$")
						if fm then
							out = lang.t("nh.msg.mon_web", { mon = L.monster(fm, true) })
						end
					end
				end
			end
		end
	end
	if not out then
		local pm, ppart = string_match(s, "^(.+)'s? (%a+) w[ae][sr]e? poisoned!$")
		if pm and ppart and POIS_PART_KEYS[ppart] then
			out = lang.t("nh.msg.mon_attack_poisoned", { mon = L.monster(pm, true), part = lang.t(POIS_PART_KEYS[ppart]) })
		else
			local pobj = string_match(s, "^(.+) w[ae][sr]e? poisoned!$")
			if pobj then
				out = lang.t("nh.msg.obj_poisoned", { item = L.item(pobj) })
			end
		end
	end
	if not out then
		if string_match(s, "^You %a+ under your heavy load%.%s+Movement is very hard%.$") then
			out = lang.t("nh.msg.enc_heavy_load")
		elseif string_match(s, "^You %a+ under your load%.%s+Movement is still very hard%.$") then
			out = lang.t("nh.msg.enc_still_heavy")
		end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) just misses (.+)[!%.]$")
		if not m1 then m1, m2 = string_match(s, "^(.+) misses (.+)[!%.]$") end
		if m1 and m2 then
			local tr_a <const>, is_p <const> = localize_actor_or_proj(m1)
			local tr_b <const> = L.monster(m2, true)
			out = is_p and lang.t("nh.msg.proj_misses_mon", { proj = tr_a, b = tr_b })
				or lang.t("nh.msg.mon_misses_mon", { a = tr_a, b = tr_b })
		end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) kills (.+)[!%.]$")
		if not m1 then m1, m2 = string_match(s, "^(.+) destroys (.+)[!%.]$") end
		if m1 and m2 then
			local tr_a <const> = localize_actor_or_proj(m1)
			out = lang.t("nh.msg.mon_kills_mon", { a = tr_a, b = L.monster(m2, true) })
		end
	end
	if not out then
		local last_ch <const> = string_sub(s, -1)
		if last_ch == "!" or last_ch == "." then
			local body_s <const> = string_sub(s, 1, -2)
			for i = 1, #MON_MM_PATTERNS do
				local pat <const> = MON_MM_PATTERNS[i]
				local p1, p2 = string_find(body_s, pat, 2, true)
				if p1 and p2 and p2 < #body_s then
					local a1 <const> = string_sub(body_s, 1, p1 - 1)
					local b1 <const> = string_sub(body_s, p2 + 1)
					if a1 ~= "You" and b1 ~= "you" and b1 ~= "again" then
						local tr_a <const>, is_p <const> = localize_actor_or_proj(a1)
						local tr_b <const> = L.monster(b1, true)
						out = is_p and lang.t("nh.msg.proj_hits_mon", { proj = tr_a, b = tr_b })
							or lang.t("nh.msg.mon_hits_mon", { a = tr_a, b = tr_b })
						break
					end
				end
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) turns to flee[!%.]$") or string_match(s, "^(.+) flees[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_flees", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) wakes up[!%.]$")
		if m1 then out = lang.t("nh.msg.mon_wakes", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^You stop%.%s+(.+) is in the way[!%.]$")
		if m1 then out = lang.t("nh.msg.pet_in_way", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^A board beneath (.+) squeaks")
		if m1 then out = lang.t("nh.msg.mon_squeak", { mon = L.monster(m1, true) }) end
	end
	-- teleport.c:1710-1731 appear/suddenly appear/arrive, steal.c:603, apply.c:601-682, dogmove.c:355, flow16 1-word verbs
	if not out then
		m1 = string_match(s, "^(.+) suddenly appears next to you[!%.]$")
			or string_match(s, "^(.+) suddenly arrives next to you[!%.]$")
		if m1 then
			out = lang.t("nh.msg.mon_suddenly_appears_next", { mon = L.monster(m1, true) })
		else
			m1 = string_match(s, "^(.+) suddenly appears near you[!%.]$")
				or string_match(s, "^(.+) suddenly arrives near you[!%.]$")
				or string_match(s, "^(.+) suddenly appears close by[!%.]$")
				or string_match(s, "^(.+) suddenly arrives close by[!%.]$")
			if m1 then
				out = lang.t("nh.msg.mon_suddenly_appears_near", { mon = L.monster(m1, true) })
			else
				m1 = string_match(s, "^(.+) suddenly appears[!%.]$")
					or string_match(s, "^(.+) suddenly arrives[!%.]$")
				if m1 then
					out = lang.t("nh.msg.mon_suddenly_appears", { mon = L.monster(m1, true) })
				end
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) appears next to you[!%.]$")
			or string_match(s, "^(.+) arrives next to you[!%.]$")
		if m1 then
			out = lang.t("nh.msg.mon_appears", { mon = L.monster(m1, true) })
		else
			m1 = string_match(s, "^(.+) appears near you[!%.]$")
				or string_match(s, "^(.+) arrives near you[!%.]$")
				or string_match(s, "^(.+) appears close by[!%.]$")
				or string_match(s, "^(.+) arrives close by[!%.]$")
			if m1 then
				out = lang.t("nh.msg.mon_appears_near", { mon = L.monster(m1, true) })
			else
				m1 = string_match(s, "^(.+) appears before you[!%.]$")
				if m1 then
					out = lang.t("nh.msg.mon_appears_before", { mon = L.monster(m1, true) })
				end
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) appears[!%.]$") or string_match(s, "^(.+) arrives[!%.]$")
		if m1 then
			out = lang.t("nh.msg.mon_appears_plain", { mon = L.monster(m1, true) })
		else
			m1 = string_match(s, "^(.+) disappears[!%.]$")
			if m1 then
				out = lang.t("nh.msg.mon_disappears", { mon = L.monster(m1, true) })
			else
				m1 = string_match(s, "^(.+) starves[!%.]$")
				if m1 then
					out = lang.t("nh.msg.mon_starves", { mon = L.monster(m1, true) })
				end
			end
		end
	end
	if not out then
		local sm, si = string_match(s, "^(.+) stole (.+)[!%.]$")
		if not sm then sm, si = string_match(s, "^(.+) steals (.+)[!%.]$") end
		if sm and si and sm ~= "You" then
			out = lang.t("nh.msg.mon_stole", { mon = L.monster(sm, true), item = L.item(si) })
		else
			local cm, ci = string_match(s, "^(.+) catches (.+)%.$")
			if cm and ci and cm ~= "You" then
				out = lang.t("nh.msg.mon_catches", { mon = L.monster(cm, true), item = L.item(ci) })
			else
				local um, ui = string_match(s, "^(.+) uses (.+)!$")
				if um and ui and um ~= "You" then
					out = lang.t("nh.msg.mon_uses_item", { mon = L.monster(um, true), item = L.item(ui) })
				else
					local pm, pi = string_match(s, "^(.+) plays (.+)!$")
					if pm and pi and pm ~= "You" then
						out = lang.t("nh.msg.mon_plays_item", { mon = L.monster(pm, true), item = L.item(pi) })
					end
				end
			end
		end
	end
	-- Attribute exercise / cap messages (attrib.c)
	if not out then
		local adj = string_match(s, "^You're already as ([a-z]+) as you can get[!%.]$")
			or string_match(s, "^You're currently as ([a-z]+) as you can get[!%.]$")
		if adj then
			if ATTRIB_POS[adj] then
				out = lang.t("nh.msg.attr_max", { stat = lang.t(ATTRIB_POS[adj]) })
			elseif ATTRIB_NEG[adj] then
				out = lang.t("nh.msg.attr_min", { stat = lang.t(ATTRIB_NEG[adj]) })
			end
		end
	end
	if not out then
		local is_less = false
		local adj = string_match(s, "^You feel less ([a-z]+)[!%.]$")
		if adj then
			is_less = true
		else
			adj = string_match(s, "^You feel very ([a-z]+)[!%.]$") or string_match(s, "^You feel ([a-z]+)[!%.]$")
		end
		if adj then
			if ATTRIB_POS[adj] then
				out = lang.t(is_less and "nh.msg.attr_down" or "nh.msg.attr_up", { stat = lang.t(ATTRIB_POS[adj]) })
			elseif ATTRIB_NEG[adj] then
				out = lang.t(is_less and "nh.msg.attr_up" or "nh.msg.attr_down", { stat = lang.t(ATTRIB_NEG[adj]) })
			end
		end
	end
	if not out then
		local anm = string_match(s, "^Your innate ([A-Za-z]+) has improved[!%.]$")
		local dir = anm and "improved" or nil
		if not anm then
			anm = string_match(s, "^Your innate ([A-Za-z]+) has declined[!%.]$")
			dir = anm and "declined" or nil
		end
		if anm and dir then
			local sk <const> = ATTR_KEYS[string_lower(anm)]
			if sk then
				out = lang.t(dir == "improved" and "nh.msg.attr_up" or "nh.msg.attr_down", { stat = lang.t(sk) })
			end
		end
	end
	-- Items on floor / pickup / drop / wield / wear / eat / drink / read / spells
	if not out then
		m1 = string_match(s, "^You see here (.+)%.$")
			or string_match(s, "^You see (.+) here%.$")
			or string_match(s, "^There is (.+) here%.$")
			or string_match(s, "^You feel here (.+)%.$")
		if m1 then out = lang.t("nh.msg.see_here", { item = L.item(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^You cannot take off (.+) while wearing (.+)%.$")
		if m1 and m2 then
			out = lang.t("nh.msg.blocked_takeoff", { item = L.item(m1), outer = L.item(m2) })
		end
	end
	if not out then
		m1 = string_match(s, "^You are now wielding (.+)%.$")
			or string_match(s, "^You are wielding (.+)%.$")
			or string_match(s, "^You wield (.+)%.$")
		if m1 then out = lang.t("nh.msg.now_wielding", { item = L.item(m1) }) end
	end
	if not out then
		if string_match(s, "^You are now [eb][ma][pr][te][y]?%-handed%.$") or s == "You now have no weapon." then
			out = lang.t("nh.msg.now_unarmed")
		end
	end
	if not out then
		m1 = string_match(s, "^You already wield (.+)%.$")
		if m1 then out = lang.t("nh.msg.already_wield", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You pick up (.+)%.$")
		if m1 then out = lang.t("nh.msg.you_pickup", { item = L.item(m1) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^You put (.+) into (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.put_in", { item = L.item(m1), cont = L.item(m2) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^You take (.+) out of (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.take_out", { item = L.item(m1), cont = L.item(m2) }) end
	end
	if not out then
		m1 = string_match(s, "^You learn (.+)%.$") or string_match(s, "^You add (.+) to your repertoire%.$")
		if m1 then out = lang.t("nh.msg.spell_learn", { spell = L.spell(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^Your knowledge of (.+) is restored%.$")
		if m1 then out = lang.t("nh.msg.spell_refresh", { spell = L.spell(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You bump into (.+)%.$")
		if m1 then out = lang.t("nh.msg.bump_mon", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) picks up (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.mon_picks_up", { mon = L.monster(m1, true), item = L.item(m2) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) drops (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.mon_drops", { mon = L.monster(m1, true), item = L.item(m2) }) end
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
		m1 = string_match(s, "^[a-zA-Z%$]%s%-%s(.+)$")
		if m1 then
			out = L.item(string_gsub(m1, "%.$", ""))
		end
	end
	if not out then
		m1 = string_match(s, "^You drop (.+)%.$")
		if m1 then out = lang.t("nh.msg.you_drop", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You are now wearing (.+) around your [a-z]+%.$")
			or string_match(s, "^You are now wearing (.+)%.$")
		if m1 then out = lang.t("nh.msg.now_wearing", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You were wearing (.+)%.$")
		if m1 then out = lang.t("nh.msg.were_wearing", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You are no longer wearing (.+)%.$")
		if m1 then out = lang.t("nh.msg.took_off", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You finish putting on (.+)%.$")
		if m1 then out = lang.t("nh.msg.now_wearing", { item = L.item(m1) }) end
	end
	if not out then
		m1 = string_match(s, "^You finish taking off (.+)%.$") or string_match(s, "^You finish removing (.+)%.$")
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
	-- Pet displacement MUST precede weapon swap so "You swap places with your kitten." never matches weapon swap!
	if not out then
		m1 = string_match(s, "^You swap places with (.+)%.$")
		if m1 then out = lang.t("nh.msg.swap_pet", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^You swap (.+) with (.+)%.$")
		if m1 and m2 and m1 ~= "places" then out = lang.t("nh.msg.swapped") end
	end
	-- Gold pickup
	if not out then
		m1 = string_match(s, "^%$%s%-%s(%d+)%s+gold pieces?%.$")
		if m1 then out = lang.t("nh.msg.gold_pickup", { n = m1 }) end
	end
	-- Pet actions / eating / monster wielding / taunts
	if not out then
		m1, m2 = string_match(s, "^(.+) eats (.+)%.$")
		if m1 and m2 then out = lang.t("nh.msg.mon_eats", { mon = L.monster(m1, true), item = L.item(m2) }) end
	end
	if not out then
		m1, m2 = string_match(s, "^(.+) wields (.+)[!%.]$")
		if m1 and m2 then out = lang.t("nh.msg.mon_wields", { mon = L.monster(m1, true), item = L.item(m2) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) casts aspersions on your ancestry%.$")
		if m1 then out = lang.t("nh.msg.mon_aspersions", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) speaks:$")
		if m1 then out = lang.t("nh.msg.mon_speaks", { mon = L.monster(m1, true) }) end
	end
	-- Special branch / Elemental Plane / Astral Plane / Quest barrier messages (do.c, astral/air/earth/water.lua)
	if not out then
		if s == "A mysterious force prevents you from descending." then
			out = lang.t("nh.msg.force_descend")
		elseif s == "You arrive on the Astral Plane!" then
			out = lang.t("nh.msg.arrive_astral")
		elseif s == "You sense alarm, hostility, and excitement in the air!" then
			out = lang.t("nh.msg.astral_air")
		elseif s == "You enter what seems to be an older, more primitive world." then
			out = lang.t("nh.msg.primitive_world")
		elseif s == "What a strange feeling!" then
			out = lang.t("nh.msg.air_feeling")
		elseif s == "You notice that there is no gravity here." then
			out = lang.t("nh.msg.air_nograv")
		elseif s == "Well done, mortal!" then
			out = lang.t("nh.msg.earth_well_done")
		elseif s == "But now thou must face the final Test..." then
			out = lang.t("nh.msg.earth_final_test")
		elseif s == "Prove thyself worthy or perish!" then
			out = lang.t("nh.msg.earth_prove")
		elseif s == "You find yourself suspended in an air bubble surrounded by water." then
			out = lang.t("nh.msg.water_bubble")
		elseif s == '"I shall return."' or s == '"I\'ll be back."' then
			out = lang.t("nh.msg.wiz_return")
		else
			local ht_god = string_match(s, "^Here the High Temple of (.+) is located%.$")
			if ht_god then
				out = lang.t("nh.msg.high_temple", { god = localize_deity(ht_god) })
			end
		end
	end
	if not out then
		m1 = string_match(s, "^(.+) mews%!$") or string_match(s, "^(.+) purrs%.$")
		if m1 then out = lang.t("nh.msg.pet_mew", { mon = L.monster(m1, true) }) end
	end
	if not out then
		m1 = string_match(s, "^(.+) barks%!$") or string_match(s, "^(.+) yaps%!$")
		if m1 then out = lang.t("nh.msg.pet_bark", { mon = L.monster(m1, true) }) end
	end
	-- Shopkeeper / NPC speech (`"Welcome to..."` / `Izchak says, "..."`)
	if not out then
		m1, m2 = string_match(s, '^(.+) says?,?%s*"(.+)"$')
		if m1 and m2 then
			out = lang.t("nh.msg.npc_says", { npc = L.monster(m1, true), text = L.message(m2, touch_ui, is_tutorial, role_code, hero_name) })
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
	-- Door / lock (lock.c dynamic feedback)
	if not out then
		local lb, lstate = string_match(s, "^There is (.+) here, but its lock is already (%a+)%.$")
		if lb and (lstate == "unlocked" or lstate == "broken") then
			out = lang.t(lstate == "broken" and "nh.lock.already_broken" or "nh.lock.already_unlocked", { item = L.item(lb) })
		end
	end
	if not out then
		local lw = string_match(s, "^You force (.+) into a crack and pry%.$")
		if lw then out = lang.t("nh.lock.force_pry", { item = L.item(lw) }) end
	end
	if not out then
		local lw = string_match(s, "^You start bashing it with (.+)%.$")
		if lw then out = lang.t("nh.lock.force_bash", { item = L.item(lw) }) end
	end
	if not out then
		local lk = string_match(s, "^You can't fix its broken lock with (.+)%.$")
		if lk then out = lang.t("nh.lock.cant_fix", { item = L.item(lk) }) end
	end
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
		elseif string_find(s, "You are beginning to feel hungry", 1, true)
			or string_find(s, "You feel hungry", 1, true)
			or string_find(s, "You only feel hungry", 1, true) then
			out = lang.t("nh.msg.hungry")
		elseif string_find(s, "You are beginning to feel weak", 1, true)
			or string_find(s, "You feel weak", 1, true)
			or string_find(s, "You only feel weak", 1, true) then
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

	-- Touchstone/graystone rub feedback, wand glow/fade, and Count history lines
	if not out then
		local cnt_rest = string_match(s, "^Count:%s*(.*)$")
		if cnt_rest then
			local cnum = string_match(cnt_rest, "^(%d+)")
			out = cnum and lang.t("nh.prompt.count", { n = cnum }) or lang.t("nh.prompt.count_empty")
		end
	end
	if not out then
		local wf = string_match(s, "^The (.+) glows and fades%.$")
		if wf then
			out = lang.t("nh.msg.glows_fades", { item = L.item(wf) })
		end
	end
	if not out then
		local rs = string_match(s, "^You can't rub (.+) on itself%.$")
		if rs then
			out = lang.t("nh.msg.cant_rub_self", { item = L.item(rs) })
		else
			local sh = string_match(s, "^A sharp crack shatters (.+)%.$")
			if sh then
				out = lang.t("nh.msg.stone_shatter", { item = L.item(sh) })
			else
				local sc_col = string_match(s, "^You make ([a-z ]-)scratch marks on the stones?%.$")
				if sc_col then
					local ct <const> = trim(sc_col)
					out = (ct ~= "") and lang.t("nh.msg.stone_scratch_col", { col = localize_color_word(ct, nh) }) or lang.t("nh.msg.stone_scratch")
				else
					local st_col = string_match(s, "^You see ([a-z ]+) streaks on the stones?%.$")
					if st_col then
						out = lang.t("nh.msg.stone_streaks", { col = localize_color_word(trim(st_col), nh) })
					else
						local pol = string_match(s, "^(.+) looks? a little more polished now%.$")
						if pol then
							out = lang.t("nh.msg.stone_polished", { item = L.item(pol) })
						else
							local wet = string_match(s, "^(.+) [ia][sr]e? a little wetter now%.$")
							if wet then
								out = lang.t("nh.msg.stone_wetter", { item = L.item(wet) })
							end
						end
					end
				end
			end
		end
	end
	if not out then
		local hr_race, hr_role, hr_name = string_match(s, "^([a-z]+)%s+([a-z]+)%s+called%s+(.+)$")
		if hr_race and hr_role and hr_name and nh.mon and nh.mon[hr_role] then
			local r_tr <const> = (nh.mon_adj and nh.mon_adj[hr_race]) or nh.mon[hr_race]
			if r_tr then
				out = r_tr .. nh.mon[hr_role] .. " (" .. hr_name .. ")"
			end
		end
	end

	-- Endgame summary lines (end.c:52-61, 1526-1553; match all 16 ends[] + "passed away" BEFORE "in <where>")
	if not out then
		local ev_b, pts_b = string_match(s, "^You (.-) beyond the confines of the dungeon with (%d+) points?,?$")
		if ev_b and pts_b then
			local vk <const> = END_VERB_MAP[ev_b] or "nh.end.v_died"
			out = lang.t("nh.end.line1_beyond", { verb = lang.t(vk), pts = pts_b })
		end
	end
	if not out then
		local rest_e, pts_e = string_match(s, "^You (.+) with (%d+) points?,?$")
		if rest_e and pts_e then
			for i = 1, #END_VERB_LIST do
				local entry <const> = END_VERB_LIST[i]
				local v_en <const> = entry[1]
				local pfx <const> = v_en .. " in "
				if string_sub(rest_e, 1, #pfx) == pfx then
					local loc_part <const> = string_sub(rest_e, #pfx + 1)
					local v_tr <const> = lang.t(entry[2])
					local dgn, dlvl = string_match(loc_part, "^(.-) on dungeon level (%d+)$")
					if dgn and dlvl then
						out = lang.t("nh.end.line1", { verb = v_tr, dgn = L.dungeon(dgn), d = dlvl, pts = pts_e })
					else
						out = lang.t("nh.end.line1_nodlvl", { verb = v_tr, dgn = L.dungeon(loc_part), pts = pts_e })
					end
					break
				end
			end
		end
	end
	if not out then
		local g, mv = string_match(s, "^and (%d+) pieces? of gold, after (%d+) moves?%.?$")
		if g and mv then
			out = lang.t("nh.end.line2", { g = g, m = mv })
		end
	end
	if not out then
		local lv, mhp, when_v = string_match(s, "^You were level (%d+) with a maximum of (%d+) hit points? when you (.-)%.?$")
		if lv and mhp and when_v then
			local vk <const> = END_VERB_MAP[when_v] or "nh.end.v_died"
			out = lang.t("nh.end.line3", { lv = lv, hp = mhp, verb = lang.t(vk) })
		end
	end

	-- Option change feedback messages (options.c:4016, 4528, handler_autounlock, handler_menustyle)
	if not out then
		local oc_opt, oc_vch, oc_vdesc = string_match(s, "^'([A-Za-z0-9_]+)' changed to \"([tdaACcnz]): ([^\"]+)\"%.?$")
		if oc_opt and oc_vch and oc_vdesc then
			local tr <const> = (nh.opt_val and nh.opt_val[norm_key(oc_vdesc)]) or oc_vdesc
			out = lang.t("nh.msg.opt_changed", { opt = oc_opt, val = '"' .. oc_vch .. ': ' .. tr .. '"' })
		end
	end
	if not out then
		local oc_opt, oc_vch, oc_vdesc = string_match(s, "^'([A-Za-z0-9_]+)' not changed, still \"([tdaACcnz]): ([^\"]+)\"%.?$")
		if oc_opt and oc_vch and oc_vdesc then
			local tr <const> = (nh.opt_val and nh.opt_val[norm_key(oc_vdesc)]) or oc_vdesc
			out = lang.t("nh.msg.opt_not_changed", { opt = oc_opt, val = '"' .. oc_vch .. ': ' .. tr .. '"' })
		end
	end
	if not out then
		local oc_opt, oc_val = string_match(s, "^'([A-Za-z0-9_]+)' changed to (.+)%.$")
		if oc_opt and oc_val then
			out = lang.t("nh.msg.opt_changed", { opt = oc_opt, val = oc_val })
		end
	end
	if not out then
		local oc_opt, oc_val = string_match(s, "^'([A-Za-z0-9_]+)' not changed, still (.+)%.$")
		if oc_opt and oc_val then
			out = lang.t("nh.msg.opt_not_changed", { opt = oc_opt, val = oc_val })
		end
	end
	if not out then
		local oc_opt, oc_val = string_match(s, "^'([A-Za-z0-9_]+)' is still (.+)%.$")
		if oc_opt and oc_val then
			out = lang.t("nh.msg.opt_is_still", { opt = oc_opt, val = oc_val })
		end
	end
	-- Menu color / message type / status hilite / key bind feedback (options.c, botl.c, cmd.c)
	if not out then
		if s == "Error adding the menu color." then
			out = lang.t("nh.msg.err_add_menucolor")
		elseif s == "Error adding the message type." then
			out = lang.t("nh.msg.err_add_msgtype")
		elseif s == "Key binding failed?!" then
			out = lang.t("nh.msg.bind_failed")
		elseif s == "That's enough tries." then
			out = lang.t("nh.msg.hl_enough_tries")
		elseif s == "Not expecting a percentage." then
			out = lang.t("nh.msg.hl_no_percent")
		elseif s == "Is that an invisible number?" then
			out = lang.t("nh.msg.hl_invis_num")
		else
			local hl_rule = string_match(s, "^Added hilite (.+)$")
			if hl_rule then
				out = lang.t("nh.msg.hl_added", { rule = hl_rule })
			else
				local bk, bo, bn = string_match(s, '^Changed key \'(.-)\' from "([^"]+)" to "([^"]+)"%.$')
				if bk and bo and bn then
					out = lang.t("nh.msg.bind_changed", { key = bk, old = bo, cmd = bn })
				else
					local bk2, bn2 = string_match(s, '^Bound key \'(.-)\' to "([^"]+)"%.$')
					if bk2 and bn2 then
						out = lang.t("nh.msg.bind_bound", { key = bk2, cmd = bn2 })
					else
						local bad_n = string_match(s, '^"(.+)" is not a recognized number%.$')
						if bad_n then
							out = lang.t("nh.msg.hl_bad_num", { val = bad_n })
						else
							local np_fld = string_match(s, "^Field '([^']+)' does not support percentage values%.$")
							if np_fld then
								local ftr <const> = (nh.opt_status_fld and nh.opt_status_fld[norm_key(np_fld)]) or np_fld
								out = lang.t("nh.msg.hl_no_pct_fld", { fld = ftr })
							else
								local bad_p = string_match(s, "^'([^']+)' is not a valid percent value%.$")
								if bad_p then
									out = lang.t("nh.msg.hl_bad_pct", { val = bad_p })
								else
									local oor_v = string_match(s, "^Threshold value '([^']+)' is out of range%.$")
									if oor_v then
										out = lang.t("nh.msg.hl_out_range", { val = oor_v })
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- Simple 1-verb monster/object actions (placed AFTER messages_*.dl exact/pattern catalog so
	-- exact entries like "The door resists!" or "The drawbridge disintegrates!" are never shadowed)
	if not out then
		local m_sub, m_verb = string_match(s, "^(.+) (%a+[%.!:]%.?%.?)$")
		if m_sub and m_verb and m_sub ~= "You" then
			if m_verb == "settles..." then
				out = lang.t("nh.msg.obj_settles", { item = L.item(m_sub) })
			else
				local mv_key <const> = MON_SIMPLE_ACTION_KEYS[m_verb]
				if mv_key then
					out = lang.t(mv_key, { mon = L.monster(m_sub, true) })
				end
			end
		end
	end

	-- 4. Farlook / auto_describe terrain & do_screen_description (`<sym>  <desc>` or `<terrain> [(invalid target)]`)
	if not out then
		local base = s
		local gp_suf = ""
		if string_sub(base, -17) == " (no travel path)" then
			base = trim(string_sub(base, 1, -18))
			gp_suf = lang.t("nh.msg.no_travel_path") .. gp_suf
		end
		if string_sub(base, -17) == " (invalid target)" then
			base = trim(string_sub(base, 1, -18))
			gp_suf = lang.t("nh.msg.invalid_target") .. gp_suf
		end
		local coord_suf = ""
		local b_c, c_tag = string_match(base, "^(.-)%s+(<%d+,%d+>)$")
		if not b_c then b_c, c_tag = string_match(base, "^(.-)%s+(%[%d+,%d+%])$") end
		if b_c and c_tag then
			base = trim(b_c)
			coord_suf = " " .. c_tag
		end
		local terr_tr <const> = localize_terrain_desc(base, nh)
		if terr_tr then
			out = terr_tr .. coord_suf .. gp_suf
		else
			local gsym, gdesc = string_match(raw_trim, "^([%g])%s%s+(.+)$")
			if gsym and gdesc then
				local gd <const> = string_gsub(trim(gdesc), "%s+", " ")
				local td <const> = localize_terrain_desc(gd, nh)
				if td then
					out = gsym .. "  " .. td
				else
					local it_d <const> = L.item(gd)
					if it_d ~= gd then
						out = gsym .. "  " .. it_d
					else
						local mn_d <const> = L.monster(gd)
						if mn_d ~= gd then
							out = gsym .. "  " .. mn_d
						end
					end
				end
			elseif not no_item_fallback and (gp_suf ~= "" or coord_suf ~= "" or not string_find(base, "[%.%!%?%:]")) then
				local it_b <const> = L.item(base)
				if it_b ~= base then
					out = it_b .. coord_suf .. gp_suf
				else
					local mn_b <const> = L.monster(base)
					if mn_b ~= base then
						out = mn_b .. coord_suf .. gp_suf
					end
				end
			end
		end
	end

	-- 5. Substring phrase table fallback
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

	return out
end

-- Translate NetHack prompt query (`yn`, `getlin`, `menu` title) & strip bracket key noise on question prompts.
function L.prompt(raw, touch_ui)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	-- Only strip trailing `[ynq] (n)` / `[a-z?*]` clutter on actual '?' / ':' prompt queries,
	-- never stripping option values like `[0=off]`, `[X]`, `[slime mold]` or bracketed notices.
	local cleaned = trim(raw)
	if string_find(cleaned, "?", 1, true) or string_find(cleaned, ":", 1, true) then
		cleaned = string_gsub(cleaned, "%s*%[[^%]]+%]%s*%([^%)]+%)%s*$", "")
		cleaned = string_gsub(cleaned, "%s*%[[^%]]+%]%s*$", "")
	end
	if cur == "english" then
		return cleaned ~= "" and cleaned or raw
	end
	local nh <const> = nh_tbl()
	if not nh then return cleaned end

	-- 1. Exact prompt table lookup (strictly before patterns & substring fallback!)
	if nh.prompt then
		local pr <const> = nh.prompt
		local raw_t <const> = trim(raw)
		for i = 1, #pr do
			local entry <const> = pr[i]
			if entry and (entry[1] == cleaned or entry[1] == raw_t) then
				return entry[2]
			end
		end
	end

	-- 2. Structured dynamic prompts (must run BEFORE fallback substring rules so specific objects/targets are preserved!)
	if string_match(cleaned, "^Beware, there will be no return!%s+Still climb%?$") then
		return lang.t("nh.prompt.no_return_climb")
	end
	local dip_into_one = string_match(cleaned, "^What do you want to dip into one of (.+)%?$")
	if dip_into_one then
		return lang.t("nh.prompt.dip_into_one", { item = L.item(dip_into_one) })
	end
	local dip_into = string_match(cleaned, "^What do you want to dip into (.+)%?$")
	if dip_into then
		return lang.t("nh.prompt.dip_into_target", { item = L.item(dip_into) })
	end
	local dip_obj = string_match(cleaned, "^What do you want to dip (.+) into%?$")
	if dip_obj then
		return lang.t("nh.prompt.dip_obj_into", { item = L.item(dip_obj) })
	end
	local name_this = string_match(cleaned, "^What do you want to name this (.+)%?$")
	if name_this then
		return lang.t("nh.prompt.name_this", { item = L.item(name_this) })
	end
	local name_these = string_match(cleaned, "^What do you want to name these (.+)%?$")
	if name_these then
		return lang.t("nh.prompt.name_these", { item = L.item(name_these) })
	end
	local name_obj = string_match(cleaned, "^What do you want to name (.+)%?$")
	if name_obj then
		return lang.t("nh.prompt.name_obj", { item = L.item(name_obj) })
	end
	if cleaned == "What do you want to call this dungeon level?" then
		return lang.t("nh.prompt.name_level")
	end
	local enh_slots = string_match(cleaned, "^Current skills:%s*%((%d+) slots? available%)$")
	if enh_slots then
		return lang.t("nh.enhance.slots_cur", { n = enh_slots })
	end
	enh_slots = string_match(cleaned, "^Pick a skill to advance:%s*%((%d+) slots? available%)$")
	if enh_slots then
		return lang.t("nh.enhance.slots_pick", { n = enh_slots })
	end
	local call_mon = string_match(cleaned, "^What do you want to call (.+)%?$")
	if call_mon then
		local tm <const> = L.monster(call_mon, true)
		local target_tr <const> = (tm ~= call_mon) and tm or L.item(call_mon)
		return lang.t("nh.prompt.call_mon", { target = target_tr })
	end
	local rep_ann = string_match(cleaned, '^Replace annotation "(.+)" with%?$')
	if rep_ann then
		return lang.t("nh.prompt.replace_annot", { text = rep_ann })
	end
	local call_fl = string_match(cleaned, "^Call a stream of (.-) fluid:?$")
	if call_fl then
		return lang.t("nh.prompt.call_fluid", { item = L.item(call_fl) })
	end
	local split_n = string_match(cleaned, "^Split (%d+) to what")
	if split_n then
		return lang.t("nh.prompt.split_to", { n = split_n })
	end
	local cnt_n = string_match(cleaned, "^Count:%s*(%d*)$")
	if cnt_n then
		if cnt_n == "" then
			return lang.t("nh.prompt.count_empty")
		end
		return lang.t("nh.prompt.count", { n = cnt_n })
	end
	local pev, peloc = string_match(cleaned, "^What do you want to ([a-z ]+) the ([a-z ]+) here%?$")
	if pev and peloc and ENGRAVE_VERBS[pev] then
		return lang.t("nh.prompt.engrave_what", {
			act = lang.t(ENGRAVE_VERBS[pev]),
			loc = localize_surface(peloc),
		})
	end
	local target = string_match(cleaned, "^Really attack (.+)%?$")
	if target then
		return lang.t("nh.prompt.really_attack", { target = L.monster(target, true) })
	end
	local rf_part = string_match(cleaned, "^Which ring%-([a-z%- ]+), Right or Left%?$")
	if rf_part then
		if rf_part == "finger" then
			return lang.t("nh.prompt.ring_finger")
		end
		return lang.t("nh.prompt.ring_part", { part = localize_body_part(rf_part) })
	end
	rf_part = string_match(cleaned, "^Which ([a-z%- ]+), Right or Left%?$")
	if rf_part then
		return lang.t("nh.prompt.ring_part", { part = localize_body_part(rf_part) })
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
	local shop_q <const> = localize_shop_offer(cleaned)
	if shop_q then
		return shop_q
	end
	-- apply.c:2712 graystone/touchstone rub prompt ("What do you want to rub on the stone(s)?")
	if string_match(cleaned, "^What do you want to rub on the stones?%?$") then
		return lang.t("nh.prompt.rub_on_stone")
	end
	local call_o = string_match(cleaned, "^Call (.-):?$")
	if call_o then
		return lang.t("nh.prompt.call_item", { item = L.item(call_o) })
	end
	local c_put_t = string_match(cleaned, "^Put what type of objects into (.+)%?$")
	if c_put_t then
		return lang.t("nh.prompt.put_types_into", { item = L.item(c_put_t) })
	end
	local c_put = string_match(cleaned, "^Put what into (.+)%?$")
	if c_put then
		return lang.t("nh.prompt.put_into", { item = L.item(c_put) })
	end
	local c_take_t = string_match(cleaned, "^Take out what type of objects from (.+)%?$")
		or string_match(cleaned, "^Take what type of objects out of (.+)%?$")
	if c_take_t then
		return lang.t("nh.prompt.take_types_from", { item = L.item(c_take_t) })
	end
	local c_take = string_match(cleaned, "^Take out what from (.+)%?$")
		or string_match(cleaned, "^Take what out of (.+)%?$")
	if c_take then
		return lang.t("nh.prompt.take_from", { item = L.item(c_take) })
	end
	local c_yn_put = string_match(cleaned, "^Do you want to put something into (.+)%?$")
	if c_yn_put then
		return lang.t("nh.prompt.yn_put_into", { item = L.item(c_yn_put) })
	end
	local c_yn_take = string_match(cleaned, "^Do you want to take something out of (.+)%?$")
	if c_yn_take then
		return lang.t("nh.prompt.yn_take_from", { item = L.item(c_yn_take) })
	end
	local c_act = string_match(cleaned, "^What do you want to do with (.+)%?$")
		or string_match(cleaned, "^Do what with (.+)%?$")
	if c_act then
		return lang.t("nh.prompt.do_with", { item = L.item(c_act) })
	end
	local c_emp = string_match(cleaned, "^(.+) is empty%.%s+Do what with it%?$")
	if c_emp then
		return lang.t("nh.prompt.empty_do_with", { item = L.item(c_emp) })
	end
	local c_look = string_match(cleaned, "^Look inside (.+)$")
	if c_look then
		return lang.t("nh.prompt.look_inside_item", { item = L.item(c_look) })
	end
	local c_stash = string_match(cleaned, "^stash one item into (.+)$")
	if c_stash then
		return lang.t("nh.prompt.stash_one_into", { item = L.item(c_stash) })
	end
	-- lock.c:503 & :749 ("There is <a box> here; <unlock|lock|pick|fix|force> <it|its lock>?")
	local lk_box, lk_verb = string_match(cleaned, "^There is (.+) here;%s+(%a+)%s+its?%s*l?o?c?k?%?$")
	if lk_box and lk_verb then
		local lk_key = "nh.lock.ask_" .. lk_verb
		local lk_tr = lang.t(lk_key, { item = L.item(lk_box) })
		if lk_tr ~= lk_key then return lk_tr end
	end
	local lk_chk = string_match(cleaned, "^Check (.+) for a trap%?$")
	if lk_chk then
		return lang.t("nh.lock.ask_trap", { item = L.item(lk_chk) })
	end
	local lk_with = string_match(cleaned, "^Unlock it with (.+)%?$")
	if lk_with then
		return lang.t("nh.lock.ask_with", { item = L.item(lk_with) })
	end

	local set_opt = string_match(cleaned, "^Set ([A-Za-z0-9_]+) to what%?$")
	if set_opt then
		return lang.t("nh.prompt.set_opt_what", { opt = set_opt })
	end
	local disc_cat = string_match(cleaned, "^Disclosure options for ([a-z]+):?$")
	if disc_cat then
		local cat_tr <const> = (nh.opt_sub and nh.opt_sub["disc_" .. norm_key(disc_cat)]) or disc_cat
		return lang.t("nh.prompt.disclose_for", { cat = cat_tr })
	end
	local bk_q = string_match(cleaned, "^Bind '(.+)' to what command%?$")
	if bk_q then
		return lang.t("nh.prompt.bind_key_cmd", { key = bk_q })
	end
	local bp_cmd = string_match(cleaned, "^Command ([A-Za-z0-9_%-#%?]+) requires a parameter:?$")
	if bp_cmd then
		return lang.t("nh.prompt.bind_param", { cmd = bp_cmd })
	end
	local b1 <const> = string_byte(cleaned, 1)
	if b1 == 67 or b1 == 83 or b1 == 69 then
		local stem <const> = (string_byte(cleaned, #cleaned) == 58) and string_sub(cleaned, 1, #cleaned - 1) or cleaned
		local sf <const> = nh.opt_status_fld
		if b1 == 83 then
			local hl_beh <const> = string_match(stem, "^Select (.+) field hilite behavior$")
			if hl_beh then
				return lang.t("nh.prompt.hl_behavior", { fld = (sf and sf[norm_key(hl_beh)]) or hl_beh })
			end
			local hl_val <const> = string_match(stem, "^Select field (.+) value$")
			if hl_val then
				return lang.t("nh.prompt.hl_value", { fld = (sf and sf[norm_key(hl_val)]) or hl_val })
			end
		elseif b1 == 69 then
			local hl_ep <const> = string_match(stem, "^Enter percentage value for (.+) threshold$")
			if hl_ep then
				return lang.t("nh.prompt.hl_enter_pct", { fld = (sf and sf[norm_key(hl_ep)]) or hl_ep })
			end
			local hl_ev <const> = string_match(stem, "^Enter value for (.+) threshold$")
			if hl_ev then
				return lang.t("nh.prompt.hl_enter_val", { fld = (sf and sf[norm_key(hl_ev)]) or hl_ev })
			end
			local hl_et <const> = string_match(stem, "^Enter (.+) text value to match$")
			if hl_et then
				return lang.t("nh.prompt.hl_enter_txt", { fld = (sf and sf[norm_key(hl_et)]) or hl_et })
			end
		else
			local hl_cur <const> = string_match(stem, "^Current (.+) hilites$")
			if hl_cur then
				return lang.t("nh.prompt.hl_current", { fld = (sf and sf[norm_key(hl_cur)]) or hl_cur })
			end
			local hl_ct <const> = string_match(stem, "^Choose (.+) text value to match$")
			if hl_ct then
				return lang.t("nh.prompt.hl_choose_txt", { fld = (sf and sf[norm_key(hl_ct)]) or hl_ct })
			end
			local rest, pfx
			if string_sub(stem, 1, 15) == "Choose a color " then
				rest, pfx = string_sub(stem, 16), "nh.prompt.hl_clr_"
			elseif string_sub(stem, 1, 17) == "Choose attribute " then
				rest, pfx = string_sub(stem, 18), "nh.prompt.hl_atr_"
			end
			if rest then
				local hl_alw <const> = string_match(rest, "^to always hilite (.+)$")
				if hl_alw then
					return lang.t(pfx .. "always", { fld = (sf and sf[norm_key(hl_alw)]) or hl_alw })
				end
				local hl_is_f <const>, hl_is_c <const> = string_match(rest, "^for when (.+) is (.+)$")
				if hl_is_f and hl_is_c then
					return lang.t(pfx .. "is", {
						fld = (sf and sf[norm_key(hl_is_f)]) or hl_is_f,
						cond = localize_hl_is_cond(nh, hl_is_f, hl_is_c),
					})
				end
				local hl_ch_f <const>, hl_ch_d <const> = string_match(rest, "^for when (.+) ([a-z]+)$")
				if hl_ch_f and (hl_ch_d == "changes" or hl_ch_d == "decreases" or hl_ch_d == "increases") then
					return lang.t(pfx .. "chg", {
						fld = (sf and sf[norm_key(hl_ch_f)]) or hl_ch_f,
						dir = lang.t("nh.hl.dir_" .. hl_ch_d),
					})
				end
				local hl_cnd <const> = string_match(rest, "^for conditions (.+)$")
				if hl_cnd then
					return lang.t(pfx .. "cond", { cond = localize_hl_conditions(nh, hl_cnd) })
				end
			end
		end
	end

	-- 3. Fallback substring prompt table lookup
	if nh.prompt then
		local pr <const> = nh.prompt
		for i = 1, #pr do
			local entry <const> = pr[i]
			if entry and entry[1] and string_find(cleaned, entry[1], 1, true) then
				return entry[2]
			end
		end
	end

	return L.message(cleaned, touch_ui)
end

local ROLE_NAME_TO_CODE <const> = {
	archeologist = "Arc",
	barbarian = "Bar",
	caveman = "Cav",
	cavewoman = "Cav",
	healer = "Hea",
	knight = "Kni",
	monk = "Mon",
	priest = "Pri",
	priestess = "Pri",
	ranger = "Ran",
	rogue = "Rog",
	samurai = "Sam",
	tourist = "Tou",
	valkyrie = "Val",
	wizard = "Wiz",
	demigod = "Demigod",
	demigoddess = "Demigod",
}

local function localize_role_title(role_str)
	local code <const> = ROLE_NAME_TO_CODE[string_lower(trim(role_str))]
	if not code then return role_str end
	if code == "Demigod" then return lang.t("nh.insight.demigod") end
	return lang.t("cc.role." .. code)
end

local SKILL_LVL_NAME <const> = {
	restricted = "nh.sk.restricted",
	unskilled = "nh.sk.unskilled",
	basic = "nh.sk.basic",
	skilled = "nh.sk.skilled",
	expert = "nh.sk.expert",
	master = "nh.sk.master",
	["grand master"] = "nh.sk.grandmaster",
}

local function localize_topten_outcome(desc)
	local clean = trim(desc)
	local hp_part = ""
	local before_hp, hp_cur = string_match(clean, "^(.-)%s+(%-?%d+%s*%[%d+%])%s*$")
	if before_hp and hp_cur then
		clean = trim(before_hp)
		hp_part = "  HP " .. trim(hp_cur)
	else
		local b2, h2 = string_match(clean, "^(.-)%s%s+(%-?%d+)%s*$")
		if b2 and h2 then
			clean = trim(b2)
			hp_part = "  HP " .. h2
		end
	end
	-- Strip trailing period for matching
	local body = string_gsub(clean, "%.$", "")
	local action, dgn, lvl = string_match(body, "^(.-)%s+in%s+(.-)%s+on%s+level%s+(%d+)")
	if action and dgn and lvl then
		local cause_tr = L.death_cause(action, nil)
		return cause_tr .. " - " .. L.dungeon(dgn, tonumber(lvl)) .. hp_part
	end
	if string_find(body, "ascended", 1, true) then
		return lang.t("nh.death.ascended") .. hp_part
	elseif string_find(body, "escaped", 1, true) then
		return lang.t("nh.death.escaped") .. hp_part
	elseif string_find(body, "quit", 1, true) then
		return lang.t("nh.death.quit") .. hp_part
	end
	return L.death_cause(body, nil) .. hp_part
end

local GEND_CODE_MAP <const> = { male = "Mal", female = "Fem" }
local RACE_CODE_MAP <const> = { human = "Hum", elf = "Elf", elven = "Elf", dwarf = "Dwa", dwarven = "Dwa", gnome = "Gno", gnomish = "Gno", orc = "Orc", orcish = "Orc" }
local ALIGN_CODE_MAP <const> = { lawful = "Law", neutral = "Neu", chaotic = "Cha" }

-- Canonicalize all insight.c present/past tense variants (6 macros + enl_msg pairs) to a single
-- canonical form so live (#conduct / ^X) and endgame disclosure (E3/E5) share 100% identical matches.
local function canon_insight(s)
	local c = string_gsub(s, "%s*%([%-%d]+%)%.?$", ".")
	c = string_gsub(c, "%s*<[%-%d]+>%.?$", ".")
	c = string_gsub(c, "^You have been ", "You are ")
	c = string_gsub(c, "^You weren't ", "You are not ")
	c = string_gsub(c, "^You aren't ", "You are not ")
	c = string_gsub(c, "^You were ", "You are ")
	c = string_gsub(c, "^You had ", "You have ")
	c = string_gsub(c, "^You could have ", "You can ")
	c = string_gsub(c, "^You could ", "You can ")
	c = string_gsub(c, "^You never ", "You have never ")
	c = string_gsub(c, "^You went ", "You have gone ")
	c = string_gsub(c, "^You didn't encounter ", "You haven't encountered ")
	c = string_gsub(c, "^You did not encounter ", "You haven't encountered ")
	c = string_gsub(c, "^You did not wish ", "You have not wished ")
	c = string_gsub(c, "^You did not violate ", "You have not violated ")
	c = string_gsub(c, "^You did not ", "You have not ")
	c = string_gsub(c, "^You didn't ", "You haven't ")
	c = string_gsub(c, "^You took ", "You take ")
	c = string_gsub(c, "^You saw ", "You see ")
	c = string_gsub(c, "^You fumbled", "You fumble")
	c = string_gsub(c, "^You fell ", "You fall ")
	c = string_gsub(c, "^You hungered ", "You hunger ")
	c = string_gsub(c, "^You aggravated ", "You aggravate ")
	c = string_gsub(c, "^You caused ", "You cause ")
	c = string_gsub(c, "^You regenerated", "You regenerate")
	c = string_gsub(c, "^You resisted ", "You resist ")
	c = string_gsub(c, "^You explored ", "You are exploring ")
	c = string_gsub(c, "^You started out ", "You are ")
	c = string_gsub(c, "^You started ", "You are ")
	local hv, hrest = string_match(c, "^You have ([a-z]+)%s+(.+)$")
	if hv and HAVE_PAST_VERBS[hv] then
		c = "You " .. hv .. " " .. hrest
	end
	c = string_gsub(c, "^You delivered ", "You obtained ")
	c = string_gsub(c, "^It was ", "It is ")
	c = string_gsub(c, "^There was ", "There is ")
	c = string_gsub(c, "^Your ([A-Za-z%s]+) was ", "Your %1 is ")
	c = string_gsub(c, "^Your ([A-Za-z%s]+) were ", "Your %1 are ")
	c = string_gsub(c, "^Your life would have been ", "Your life will be ")
	c = string_gsub(c, "^([A-Za-z%s]+) did not ", "%1 does not ")
	return c
end

local function localize_char_paren(val_str)
	local out = string_gsub(val_str, "%.$", "")
	out = string_gsub(out, "current;", lang.t("nh.insight.attr_cur") .. ";")
	out = string_gsub(out, "innate limit:", lang.t("nh.insight.attr_innate_lim") .. ":")
	out = string_gsub(out, "base:", lang.t("nh.insight.attr_base") .. ":")
	out = string_gsub(out, "peak:", lang.t("nh.insight.attr_peak") .. ":")
	out = string_gsub(out, "limit:", lang.t("nh.insight.attr_lim") .. ":")
	return out
end

local function localize_elapsed_time(raw_t)
	local t = string_gsub(trim(raw_t), "%.$", "")
	t = string_gsub(t, "%s*days?", lang.t("nh.unit.day"))
	t = string_gsub(t, "%s*hours?", lang.t("nh.unit.hour"))
	t = string_gsub(t, "%s*minutes?", lang.t("nh.unit.min"))
	t = string_gsub(t, "%s*seconds?", lang.t("nh.unit.sec"))
	t = string_gsub(t, "less than a", "<1")
	return t
end

-- Translate NetHack insight.c / disclosure / overview / vanquished / topten / enhance / help line patterns.
-- `allow_vanq` must be true ONLY on vanquished-creatures lists so items like "a scroll of scare monster"
-- are never misclassified as monster kill rows.
local BRANCH_KIND_KEY <const> = {
	["portal"] = "nh.insight.br_portal",
	["sealed portal"] = "nh.insight.br_sealed_portal",
	["connection"] = "nh.insight.br_conn",
	["one way stair"] = "nh.insight.br_oneway",
	["one way stairs up"] = "nh.insight.br_oneway_up",
	["one way stairs down"] = "nh.insight.br_oneway_down",
	["stair"] = "nh.insight.br_stair",
	["stairs up"] = "nh.insight.br_stair_up",
	["stairs down"] = "nh.insight.br_stair_down",
}

local OV_NOUN_NUM <const> = {
	shops = "nh.insight.ov_shop_n", shop = "nh.insight.ov_shop_n",
	temples = "nh.insight.ov_temple_n", temple = "nh.insight.ov_temple_n",
	altars = "nh.insight.ov_altar_n", altar = "nh.insight.ov_altar_n",
	thrones = "nh.insight.ov_throne_n", throne = "nh.insight.ov_throne_n",
	fountains = "nh.insight.ov_fountain_n", fountain = "nh.insight.ov_fountain_n",
	sinks = "nh.insight.ov_sink_n", sink = "nh.insight.ov_sink_n",
	graves = "nh.insight.ov_grave_n", grave = "nh.insight.ov_grave_n",
	trees = "nh.insight.ov_tree_n", tree = "nh.insight.ov_tree_n",
}

local OV_NOUN_UNIT <const> = {
	shops = "nh.insight.ov_u_shop", shop = "nh.insight.ov_u_shop",
	temples = "nh.insight.ov_u_temple", temple = "nh.insight.ov_u_temple",
	altars = "nh.insight.ov_u_altar", altar = "nh.insight.ov_u_altar",
	thrones = "nh.insight.ov_u_throne", throne = "nh.insight.ov_u_throne",
	fountains = "nh.insight.ov_u_fountain", fountain = "nh.insight.ov_u_fountain",
	sinks = "nh.insight.ov_u_sink", sink = "nh.insight.ov_u_sink",
	graves = "nh.insight.ov_u_grave", grave = "nh.insight.ov_u_grave",
	trees = "nh.insight.ov_u_tree", tree = "nh.insight.ov_u_tree",
}

local function localize_overview_feat_item(seg, nh)
	local t <const> = trim(seg)
	if t == "" then return nil end
	local base_f, god_nm = string_match(t, "^(.-)%s+to%s+([A-Z].+)$")
	if base_f and god_nm then
		local tr_f <const> = localize_overview_feat_item(base_f, nh)
		if not tr_f then return nil end
		return lang.t("nh.insight.ov_to_god", { god = localize_deity(god_nm), feat = tr_f })
	end
	local low <const> = string_lower(t)
	local lhs, rhs = string_match(low, "^(.-)%s+and%s+(.+)$")
	if lhs and rhs then
		local tr_l <const> = localize_overview_feat_item(lhs, nh)
		local tr_r <const> = localize_overview_feat_item(rhs, nh)
		if tr_l and tr_r then
			return lang.t("nh.insight.ov_and", { a = tr_l, b = tr_r })
		end
	end
	local cnt, noun = string_match(low, "^(%d+)%s+([a-z]+)$")
	if cnt and noun and OV_NOUN_NUM[noun] then
		return lang.t(OV_NOUN_NUM[noun], { n = cnt })
	end
	local quant, qnoun = string_match(low, "^([a-z]+)%s+([a-z]+)$")
	if quant and qnoun and OV_NOUN_UNIT[qnoun] then
		local uk <const> = OV_NOUN_UNIT[qnoun]
		if quant == "some" then
			return lang.t("nh.insight.ov_some", { noun = lang.t(uk) })
		elseif quant == "many" then
			return lang.t("nh.insight.ov_many", { noun = lang.t(uk) })
		elseif quant == "a" or quant == "an" then
			return lang.t("nh.insight.ov_one", { noun = lang.t(uk) })
		end
	end
	local clean <const> = string_gsub(low, "^an?%s+", "")
	local shop_tr <const> = nh and nh.shop_type and dict_lookup(nh.shop_type, clean) or nil
	if shop_tr then return shop_tr end
	if nh and nh.terrain and dict_lookup(nh.terrain, clean) then
		return dict_lookup(nh.terrain, clean)
	end
	if OV_NOUN_UNIT[clean] then
		return lang.t("nh.insight.ov_one", { noun = lang.t(OV_NOUN_UNIT[clean]) })
	end
	return nil
end

local function localize_overview_tail(ov_rest)
	if not ov_rest or ov_rest == "" then return "" end
	local r = trim(ov_rest)
	local proto, r2 = string_match(r, "^(%[[^%]]+%])%s*(.*)$")
	local parts <const> = {}
	local n = 0
	if proto then
		n = n + 1; parts[n] = proto
		r = trim(r2 or "")
	end
	local cust, r3 = string_match(r, '^(".-")%s*(.*)$')
	if cust then
		n = n + 1; parts[n] = cust
		r = trim(r3 or "")
	end
	if r ~= "" then
		if string_find(r, "You are here", 1, true) then
			n = n + 1; parts[n] = lang.t("nh.insight.you_are_here")
		elseif string_find(r, "You were here", 1, true) then
			n = n + 1; parts[n] = lang.t("nh.insight.you_were_here")
		elseif string_find(r, "You left from here", 1, true) then
			n = n + 1; parts[n] = lang.t("nh.insight.you_left_here")
		else
			n = n + 1; parts[n] = L.message(r, false)
		end
	end
	return table_concat(parts, " ")
end

local function localize_branch_entrance(tail)
	if not tail or tail == "" then return "" end
	if string_find(tail, "entrance from below", 1, true) then
		return lang.t("nh.insight.entrance_below")
	end
	local en = string_match(tail, "entrance on%s+(%-?%d+)")
	if en then
		return lang.t("nh.insight.entrance_on", { n = en })
	end
	return tail
end

local function translate_insight_line(s, nh, allow_vanq, hero_name)
	-- Hall of Fame (topten.c) header & entries (rank number optional when unranked / score 0)
	if string_match(s, "^No%s+Points%s+Name") then
		return lang.t("nh.topten.hdr")
	end
	local tt_no, tt_pts, tt_name, tt_role, tt_race, tt_gend, tt_aln, tt_rest =
		string_match(s, "^(%d+)%s+(%d+)%s+([^%s%-]+)%-(%a+)%-(%a+)%-(%a+)%-(%a+)%s+(.+)$")
	if not tt_pts then
		tt_pts, tt_name, tt_role, tt_race, tt_gend, tt_aln, tt_rest =
			string_match(s, "^(%d+)%s+([^%s%-]+)%-(%a+)%-(%a+)%-(%a+)%-(%a+)%s+(.+)$")
		tt_no = "-"
	end
	if tt_pts and tt_name and tt_role then
		local rlbl <const> = lang.t("cc.role." .. tt_role)
		local role_out <const> = (rlbl ~= "cc.role." .. tt_role) and rlbl or tt_role
		local rank_lbl <const> = (tt_no and tt_no ~= "-") and ("#" .. tt_no) or "-"
		return lang.t("nh.topten.row", {
			no = rank_lbl,
			pts = tt_pts,
			name = tt_name,
			role = role_out,
			outcome = localize_topten_outcome(tt_rest),
		})
	end
	local tt_killed, tt_hp = string_match(s, "^[Kk]illed by (.-)%s+(%-?%d*%s*%[%d+%])$")
	if tt_killed then
		tt_killed = string_gsub(tt_killed, "%.$", "")
		return lang.t("nh.death.killed_by", { killer = L.monster(tt_killed) }) .. "  HP " .. trim(tt_hp)
	end
	local tt_killed2 = string_match(s, "^[Kk]illed by (.+)%.?$")
	if tt_killed2 then
		tt_killed2 = string_gsub(tt_killed2, "%.$", "")
		return lang.t("nh.death.killed_by", { killer = L.monster(tt_killed2) })
	end
	-- insight.c Background lines ("You are/were an Evoker, a level 1 male human Wizard.", "You were neutral, on a mission for Thoth", "who was opposed by ...", "You were in the Dungeons of Doom, on level 1.", "You entered the dungeon 15 turns ago.")
	local bg_lv, bg_g, bg_r, bg_role = string_match(s, "^You [aw]e?re .-, a level (%d+) (%a+) (%a+) ([A-Za-z]+)%.?$")
	if bg_lv and bg_role then
		local gc <const> = GEND_CODE_MAP[string_lower(bg_g)]
		local rc <const> = RACE_CODE_MAP[string_lower(bg_r)]
		return lang.t("nh.insight.bio_line", {
			lv = bg_lv,
			gend = gc and lang.t("cc.gender." .. gc) or bg_g,
			race = rc and lang.t("cc.race." .. rc) or bg_r,
			role = localize_role_title(bg_role),
		})
	end
	local m_aln, m_god = string_match(s, "^You [aw]e?re (%a+), on a mission for (.+)$")
	if m_aln and m_god then
		local ac <const> = ALIGN_CODE_MAP[string_lower(m_aln)]
		return lang.t("nh.insight.mission_for", {
			align = ac and lang.t("cc.align." .. ac) or m_aln,
			deity = localize_deity(m_god),
		})
	end
	local o_g1, o_a1, o_g2, o_a2 = string_match(s, "^who [iw]a?s opposed by (.-) %((%a+)%) and (.-) %((%a+)%)%.?$")
	if o_g1 and o_g2 then
		local ac1 <const> = ALIGN_CODE_MAP[string_lower(o_a1)]
		local ac2 <const> = ALIGN_CODE_MAP[string_lower(o_a2)]
		return lang.t("nh.insight.opposed_by", {
			g1 = localize_deity(o_g1),
			a1 = ac1 and lang.t("cc.align." .. ac1) or o_a1,
			g2 = localize_deity(o_g2),
			a2 = ac2 and lang.t("cc.align." .. ac2) or o_a2,
		})
	end
	local eg_plane = string_match(s, "^You [aw]e?re in the endgame, on the Elemental (Plane of [A-Za-z]+)%.?$")
		or string_match(s, "^You [aw]e?re in the endgame, on the (Astral Plane)%.?$")
		or string_match(s, "^You [aw]e?re in the endgame, on the (Plane of [A-Za-z]+)%.?$")
	if eg_plane then
		return lang.t("nh.insight.endgame_plane", { plane = L.dungeon(eg_plane) })
	end
	local on_single = string_match(s, "^You [aw]e?re on the (.-) level%.?$")
	if on_single then
		return lang.t("nh.insight.on_single_level", { dgn = L.dungeon(on_single) })
	end
	local in_dgn_p, in_lv_p = string_match(s, "^You [aw]e?re in (.-), on level (%d+), a primitive area%.?$")
	if in_dgn_p and in_lv_p then
		return lang.t("nh.insight.on_level_prim", { dgn = L.dungeon(in_dgn_p), d = in_lv_p })
	end
	local in_dgn_b, in_lv_b = string_match(s, "^You [aw]e?re in (.-), on level (%d+), a very big room%.?$")
	if in_dgn_b and in_lv_b then
		return lang.t("nh.insight.on_level_big", { dgn = L.dungeon(in_dgn_b), d = in_lv_b })
	end
	local in_dgn, in_lv = string_match(s, "^You [aw]e?re in (.-), on level (%d+)%.?$")
	if in_dgn and in_lv then
		return lang.t("nh.insight.on_level", { dgn = L.dungeon(in_dgn), d = in_lv })
	end
	local ent_t = string_match(s, "^You entered the dungeon (%d+) turns? ago%.?$")
	if ent_t then
		return lang.t("nh.insight.entered_turns", { n = ent_t })
	end
	if string_find(s, "midnight hour", 1, true) then
		return lang.t("nh.insight.midnight_hour")
	end
	-- #enhance skill legends (weapon.c:1364-1375)
	if string_match(s, '^%(Skills? flagged by "%*" may be enhanced when you\'re more experienced%.%)$') then
		return lang.t("nh.enhance.flag_star_exp")
	end
	if string_match(s, '^%(Skills? flagged by "%*" may be enhanced if skill slots become available%.%)$') then
		return lang.t("nh.enhance.flag_star_slot")
	end
	if string_match(s, '^%(Skills? flagged by "#" cannot be enhanced any further%.%)$') then
		return lang.t("nh.enhance.flag_hash")
	end
	-- #enhance skill row (normal "[Level]" or wizard "Level adv(need)", with optional leading * / # prefix)
	local sk_pfx, sk_nm, sk_lv, sk_tail = string_match(s, "^([%*#]?)%s*([A-Za-z][A-Za-z%s%-/]-)%s+%[([A-Za-z%s]+)%]%s*(.*)$")
	if sk_nm and sk_lv then
		local lv_key <const> = SKILL_LVL_NAME[string_lower(trim(sk_lv))]
		if lv_key then
			local pfx_out <const> = (sk_pfx and sk_pfx ~= "") and (sk_pfx .. " ") or ""
			local out <const> = pfx_out .. L.skill(trim(sk_nm)) .. "  [" .. lang.t(lv_key) .. "]"
			return (sk_tail and sk_tail ~= "") and (out .. " " .. sk_tail) or out
		end
	end
	local wz_pfx, wz_body, wz_adv, wz_need = string_match(s, "^([%*#]?)%s*(.-)%s+(%d+)%(%s*(%d+)%)$")
	if wz_body and wz_adv and wz_need then
		local w_nm, w_lv = string_match(wz_body, "^(.-)%s+(Grand Master)$")
		if not w_nm then
			w_nm, w_lv = string_match(wz_body, "^(.-)%s+([A-Za-z]+)$")
		end
		if w_nm and w_lv then
			local lv_key <const> = SKILL_LVL_NAME[string_lower(trim(w_lv))]
			if lv_key then
				local pfx_out <const> = (wz_pfx and wz_pfx ~= "") and (wz_pfx .. " ") or ""
				return pfx_out .. L.skill(trim(w_nm)) .. "  [" .. lang.t(lv_key) .. "]  " .. wz_adv .. "(" .. wz_need .. ")"
			end
		end
	end
	-- Dungeon overview & Level Teleport branch headers (dungeon.c:2349-2364, 3577-3586)
	local br_nm, br_lo, br_hi, br_tail = string_match(s, "^(.-):%s*levels?%s+(%-?%d+)%s+up to%s+(%-?%d+)(.*)$")
	if br_nm and br_lo and br_hi then
		return lang.t("nh.insight.branch_up", { dgn = L.dungeon(br_nm), lo = br_lo, hi = br_hi }) .. localize_branch_entrance(br_tail)
	end
	br_nm, br_lo, br_hi, br_tail = string_match(s, "^(.-):%s*levels?%s+(%-?%d+)%s+to%s+(%-?%d+)(.*)$")
	if br_nm and br_lo and br_hi then
		return lang.t("nh.insight.branch_range", { dgn = L.dungeon(br_nm), lo = br_lo, hi = br_hi }) .. localize_branch_entrance(br_tail)
	end
	br_nm, br_lo, br_hi, br_tail = string_match(s, "^(.-):%s*depths?%s+(%-?%d+)%s+to%s+(%-?%d+)(.*)$")
	if br_nm and br_lo and br_hi then
		return lang.t("nh.insight.branch_depths", { dgn = L.dungeon(br_nm), lo = br_lo, hi = br_hi }) .. localize_branch_entrance(br_tail)
	end
	local br_dnm, br_dn, br_dtail = string_match(s, "^(.-):%s*depth%s+(%-?%d+)(.*)$")
	if br_dnm and br_dn then
		return lang.t("nh.insight.branch_depth", { dgn = L.dungeon(br_dnm), lo = br_dn }) .. localize_branch_entrance(br_dtail)
	end
	local br_nm1, br_l1, br_t1 = string_match(s, "^(.-):%s*level%s+(%-?%d+)(.*)$")
	if br_nm1 and br_l1 then
		return L.dungeon(br_nm1, tonumber(br_l1)) .. localize_branch_entrance(br_t1)
	end
	-- print_branch & dooverview branch rows: "[* ]Portal/Stair/Stairs up/down/Connection to <Dungeon>: <N>" or "to <Dungeon>[, level <N>]."
	local bm_star, bm_kind, bm_dgn, bm_n = string_match(s, "^(%*?)%s*([A-Za-z][A-Za-z ]-)%s+to%s+(.-):%s*(%-?%d+)$")
	if bm_kind and bm_dgn and bm_n then
		local bk <const> = BRANCH_KIND_KEY[string_lower(trim(bm_kind))]
		if bk then
			local pfx <const> = (bm_star == "*") and "* " or ""
			return pfx .. lang.t("nh.insight.br_to_lvl", { kind = lang.t(bk), dgn = L.dungeon(bm_dgn), n = bm_n })
		end
	end
	local bo_kind, bo_dgn, bo_n = string_match(s, "^([A-Za-z][A-Za-z ]-)%s+to%s+(.-),%s*level%s+(%-?%d+)%.?$")
	if bo_kind and bo_dgn and bo_n then
		local bk <const> = BRANCH_KIND_KEY[string_lower(trim(bo_kind))]
		if bk then
			return lang.t("nh.insight.br_to_lvl", { kind = lang.t(bk), dgn = L.dungeon(bo_dgn), n = bo_n })
		end
	end
	local bo_kind2, bo_dgn2 = string_match(s, "^([A-Za-z][A-Za-z ]-)%s+to%s+([^%.]+)%.$")
	if bo_kind2 and bo_dgn2 then
		local bk <const> = BRANCH_KIND_KEY[string_lower(trim(bo_kind2))]
		if bk then
			return lang.t("nh.insight.br_to_plain", { kind = lang.t(bk), dgn = L.dungeon(bo_dgn2) })
		end
	end
	-- "<name> the <Role>'s attributes:" or "Goodbye <name> the <Role>..."
	local pname, rname = string_match(s, "^(.+) the ([A-Za-z]+)'s attributes:?$")
	if pname and rname then
		local pn <const> = (hero_name and hero_name ~= "" and string_lower(pname) == "wizard") and hero_name or pname
		return lang.t("nh.insight.attr_title", { name = pn, role = localize_role_title(rname) })
	end
	local gb_name, gb_role = string_match(s, "^[A-Za-z]+%s+(.+)%s+the%s+([A-Za-z]+)%.%.%.$")
	if gb_name and gb_role then
		local gn <const> = (hero_name and hero_name ~= "" and string_lower(gb_name) == "wizard") and hero_name or gb_name
		return lang.t("nh.insight.goodbye", { name = gn, role = localize_role_title(gb_role) })
	end
	-- Help menu dynamic rows ("Using the '...' command to set options." / "X-specific help and commands.")
	local opt_cmd = string_match(s, "^Using the (.+) command to set options%.$")
	if opt_cmd then
		return lang.t("nh.help.optmenu_row", { cmd = opt_cmd })
	end
	local port_nm = string_match(s, "^(.+)%-specific help and commands%.$")
	if port_nm then
		return lang.t("nh.help.port_row", { port = port_nm })
	end
	-- "Contents of <container>:"
	local cont_nm = string_match(s, "^Contents of (.+):$")
	if cont_nm then
		return lang.t("nh.insight.contents_of", { item = L.item(cont_nm) })
	end
	-- "Your Strength/Intelligence/... is/was <val> (current; base:..., peak:..., limit:...)."
	local aname, aval = string_match(s, "^Your ([A-Za-z]+) [iw]a?s (.+)%.?$")
	if aname and aval then
		local skey <const> = ATTR_KEYS[string_lower(aname)]
		if skey then
			return lang.t("nh.insight.stat_val", { stat = lang.t(skey), val = localize_char_paren(aval) })
		end
	end
	-- "You have/had N out of M hit points." / "all M hit points."
	local hp1, hp2 = string_match(s, "^You ha[vd]e? (%d+) out of (%d+) hit points?%.?$")
	if hp1 and hp2 then
		return lang.t("nh.insight.hp_line", { cur = hp1, max = hp2 })
	end
	local hp_all = string_match(s, "^You ha[vd]e? all (%d+) hit points?%.?$")
	if hp_all then
		return lang.t("nh.insight.hp_line", { cur = hp_all, max = hp_all })
	end
	-- "You have/had N out of M energy points (spell power)." / "all M ..." / "both ..." / "no ..."
	local pw1, pw2 = string_match(s, "^You ha[vd]e? (%d+) out of (%d+) energy points")
	if not pw1 then pw1, pw2 = string_match(s, "^You ha[vd]e? (%d+) out of (%d+) [Pp]ower") end
	if pw1 and pw2 then
		return lang.t("nh.insight.pw_line", { cur = pw1, max = pw2 })
	end
	local pw_all = string_match(s, "^You ha[vd]e? all (%d+) energy points")
		or string_match(s, "^You ha[vd]e? all (%d+) [Pp]ower")
	if pw_all then
		return lang.t("nh.insight.pw_line", { cur = pw_all, max = pw_all })
	end
	if string_match(s, "^You ha[vd]e? both energy points") then
		return lang.t("nh.insight.pw_line", { cur = 2, max = 2 })
	end
	if string_match(s, "^You ha[vd]e? no energy points") or string_match(s, "^You ha[vd]e? no [Pp]ower") then
		return lang.t("nh.insight.pw_line", { cur = 0, max = 0 })
	end
	-- "You have/had N experience points[, M more needed to attain level L]."
	local xp_n = string_match(s, "^You ha[vd]e? (%d+) experience points?")
	if xp_n then
		local need_n, need_lv = string_match(s, ",%s*(%d+)%s+.-level%s+(%d+)")
		if need_n and need_lv then
			return lang.t("nh.insight.xp_next_line", { n = xp_n, need = need_n, lv = need_lv })
		end
		return lang.t("nh.insight.xp_line", { n = xp_n })
	end
	-- "Your score is/was N..."
	local sc_n = string_match(s, "^Your score [iw]a?s (%d+)")
	if sc_n then
		return lang.t("nh.insight.score_line", { n = sc_n })
	end
	-- "Your armor class is/was N"
	local ac_n = string_match(s, "^Your armor class [iw]a?s ([%-%d]+)")
	if ac_n then
		return lang.t("nh.insight.ac_line", { n = ac_n })
	end
	-- "Your wallet contains/contained N zorkmids/gold pieces" / "is empty" / "you have/had N more stashed away"
	local w_gold = string_match(s, "^Your wallet containe?d?s? (%d+)")
	if w_gold then
		return lang.t("nh.insight.wallet_gold", { n = w_gold })
	end
	local pack_gold = string_match(s, "^you ha[vd]e? (%d+) .+ stashed away in your pack")
	if pack_gold then
		return lang.t("nh.insight.pack_gold", { n = pack_gold })
	end
	if string_find(s, "Your wallet is empty", 1, true) or string_find(s, "Your wallet was empty", 1, true) then
		return lang.t("nh.insight.wallet_empty")
	end
	-- "Autopickup is/was off / on ..."
	if string_match(s, "^Autopickup [iw]a?s off%.?$") then
		return lang.t("nh.insight.autopickup_off")
	end
	local ap_on = string_match(s, "^Autopickup [iw]a?s on(.*)$")
	if ap_on then
		return lang.t("nh.insight.autopickup_on", { detail = string_gsub(ap_on, "%.$", "") })
	end
	-- weapon_insight: "You are/were wielding <item>." & weapon skill lines
	local wld = string_match(s, "^You [aw]e?re wielding (.+)%.$")
	if wld and wld ~= "two weapons at once" then
		return lang.t("nh.insight.wielding", { item = L.item(wld) })
	end
	local sk_lv_w, sk_nm_w = string_match(s, "^You ha[vd]e? ([a-z%-%s]+) skill with (.+)%.$")
	if not sk_lv_w then
		local w_in, nm_in = string_match(s, "^You [aw]e?re ([a-z]+) in (.+)%.$")
		if w_in == "unskilled" or w_in == "skilled" then
			sk_lv_w, sk_nm_w = w_in, nm_in
		end
	end
	if sk_lv_w and sk_nm_w then
		local enh_flag = false
		local clean_sk = string_gsub(sk_nm_w, "%s+and c[ao][nu]l?d? ?h?a?v?e? enhanced? that$", function()
			enh_flag = true
			return ""
		end)
		local lvk = (sk_lv_w == "no") and "nh.sk.restricted" or SKILL_LVL_NAME[string_gsub(trim(sk_lv_w), "%-", " ")]
		if lvk then
			local out_sk <const> = lang.t("nh.insight.skill_have", { lv = lang.t(lvk), sk = L.skill(clean_sk) })
			return enh_flag and (out_sk .. " " .. lang.t("nh.insight.skill_can_enh")) or out_sk
		end
	end
	-- Miscellaneous & Conduct numeric lines (insight.c)
	local elap = string_match(s, "^Total elapsed playing time [iw]a?s (.+)%.?$")
	if elap then
		return lang.t("nh.insight.elapsed_time", { t = localize_elapsed_time(elap) })
	end
	local rer_n = string_match(s, "^Your character was rerolled (.+)%.?$")
	if rer_n then
		return lang.t("nh.insight.rerolled_n", { n = rer_n })
	end
	local bones_n = string_match(s, "^You h?a?v?e? ?encountered (%d+) bones levels?%.?$")
	if bones_n then
		return lang.t("nh.insight.bones_cnt", { n = bones_n })
	end
	if string_find(s, "any bones levels", 1, true) then
		return lang.t("nh.insight.no_bones")
	end
	if string_find(s, "disabled loading", 1, true) and string_find(s, "bones levels", 1, true) then
		return lang.t("nh.insight.bones_disabled")
	end
	-- Piousness / alignment record & wizard numeric alignment / timed conditions (insight.c:1028, 1062, 1510, 1518)
	local al_num = string_match(s, "^Your alignment [iw]a?s (%-?%d+)%.?$")
	if al_num then
		return lang.t("nh.insight.align_num", { n = al_num })
	end
	local bt_n = string_match(s, "^You [aw]e?re temporarily blind %((%d+)%)%.?$")
	if bt_n then
		return lang.t("nh.insight.blind_temp_n", { n = bt_n })
	end
	local st_n = string_match(s, "^You [aw]e?re being strangled %((%d+)%)%.?$")
	if st_n then
		return lang.t("nh.insight.strangled_n", { n = st_n })
	end
	local s_can_al <const> = canon_insight(s)
	local pio_w = string_match(s_can_al, "^You are ([a-z]+) aligned%.?$")
	if pio_w and PIOUS_KEYS[pio_w] then
		return lang.t(PIOUS_KEYS[pio_w])
	elseif s_can_al == "You are aligned." then
		return lang.t("nh.insight.align_plain")
	elseif s_can_al == "You have strayed." or s == "You strayed." then
		return lang.t("nh.insight.align_strayed")
	elseif s_can_al == "You have sinned." or s == "You sinned." then
		return lang.t("nh.insight.align_sinned")
	elseif s_can_al == "You have transgressed." or s == "You transgressed." then
		return lang.t("nh.insight.align_transgressed")
	end
	-- Hunger & encumbrance status (insight.c:1198-1245)
	if s_can_al == "You are not hungry." then
		return lang.t("nh.insight.not_hungry")
	elseif s_can_al == "You are satiated." then
		return lang.t("nh.insight.satiated")
	elseif s_can_al == "You are hungry." then
		return lang.t("nh.insight.hungry")
	elseif string_find(s_can_al, "weak from severe hunger", 1, true) then
		return lang.t("nh.insight.weak_hunger")
	elseif string_find(s_can_al, "due to starvation", 1, true) then
		return lang.t("nh.insight.faint_hunger")
	elseif s_can_al == "You are unencumbered." then
		return lang.t("nh.insight.unencumbered")
	elseif string_find(s_can_al, "^You are burdened") then
		return lang.t("nh.insight.enc_burdened")
	elseif string_find(s_can_al, "^You are stressed") then
		return lang.t("nh.insight.enc_stressed")
	elseif string_find(s_can_al, "^You are strained") then
		return lang.t("nh.insight.enc_strained")
	elseif string_find(s_can_al, "^You are overtaxed") then
		return lang.t("nh.insight.enc_overtaxed")
	elseif string_find(s_can_al, "^You are overloaded") then
		return lang.t("nh.insight.enc_overloaded")
	end
	local wish_n = string_match(s, "^You h?a?v?e? ?attempted (%d+) wish")
	if wish_n then
		return lang.t("nh.insight.wishes_n", { n = wish_n })
	end
	local geno_n = string_match(s, "^You h?a?v?e? ?genocided (%d+) types? of monster")
	if geno_n then
		return lang.t("nh.insight.geno_n", { n = geno_n })
	end
	local weap_n = string_match(s, "^You h?a?v?e? ?hit with a wielded weapon (%d+) times?")
	if weap_n then
		return lang.t("nh.insight.weaphit_n", { n = weap_n })
	end
	local lit_n = string_match(s, "^You h?a?v?e? ?read items or engraved (%d+) times?")
	if lit_n then
		return lang.t("nh.insight.lit_n", { n = lit_n })
	end
	local poly_n = string_match(s, "^You h?a?v?e? ?polymorphed (%d+) items?")
	if poly_n then
		return lang.t("nh.insight.polypile_n", { n = poly_n })
	end
	local ps_n = string_match(s, "^You h?a?v?e? ?changed form (%d+) times?")
	if ps_n then
		return lang.t("nh.insight.polyself_n", { n = ps_n })
	end
	local rnk_nm = string_match(s, "^You h?a?v?e? ?attained the rank of (.+)%.?$")
	if rnk_nm then
		return lang.t("nh.insight.attained_rank", { rank = rnk_nm })
	end
	local tt_rk, tt_mx = string_match(s, "^You reached the (%d+)[a-z]+ place on the top (%d+) list")
	if tt_rk and tt_mx then
		return lang.t("nh.topten.reached_rank", { r = tt_rk, max = tt_mx })
	end
	local prev_sc = string_match(s, "^You didn't beat your previous score of (%d+) points?")
	if prev_sc then
		return lang.t("nh.topten.not_beat", { pts = prev_sc })
	end
	-- "You are/were on level N in <Dungeon>." / "on dungeon level N"
	local d_num, d_dgn = string_match(s, "^You a?w?e?re on level (%d+) in ([^%.]+)")
	if d_num and d_dgn then
		return lang.t("nh.insight.on_level", { dgn = L.dungeon(d_dgn), d = d_num })
	end
	-- "Level N: ..." & Endgame plane overview ("Astral Plane: [astral] <- You were here.")
	local ov_lvl, ov_rest = string_match(s, "^Level (%d+):%s*(.*)$")
	if ov_lvl then
		return lang.t("nh.insight.overview_lvl", { d = ov_lvl, desc = localize_overview_tail(ov_rest) })
	end
	local eg_nm, eg_rest = string_match(s, "^(Astral Plane):%s*(.*)$")
	if not eg_nm then
		eg_nm, eg_rest = string_match(s, "^(Plane of [A-Za-z]+):%s*(.*)$")
	end
	if eg_nm then
		local tail_tr <const> = localize_overview_tail(eg_rest)
		if tail_tr ~= "" then
			return L.dungeon(eg_nm) .. ": " .. tail_tr
		end
		return L.dungeon(eg_nm) .. ":"
	end
	-- Dungeon overview special level annotations & Final resting place (dungeon.c:3675-3760)
	if s == "Final resting place for" then
		return lang.t("nh.insight.final_resting")
	end
	local fr_you = string_match(s, "^you,%s*(.+)[,%.]$")
	if fr_you then
		return lang.t("nh.insight.you_resting", { cause = L.death_cause(fr_you, nil) })
	end
	if s == "A primitive area." then return lang.t("nh.insight.primitive_area") end
	if s == "A very big room." then return lang.t("nh.insight.big_room") end
	if s == "Oracle of Delphi." then return lang.t("nh.insight.oracle_delphi") end
	if s == "Fort Ludios." then return lang.t("nh.insight.fort_ludios") end
	if s == "Valley of the Dead." then return lang.t("nh.insight.valley_dead") end
	if s == "Gateway to Moloch's Sanctum." then return lang.t("nh.insight.gateway_sanctum") end
	if s == "Moloch's Sanctum." then return lang.t("nh.insight.moloch_sanctum") end
	if s == "Home (no way back...)." then return lang.t("nh.insight.home_no_return") end
	if s == "Home." then return lang.t("nh.insight.home_plain") end
	if s == "Solved." then return lang.t("nh.insight.soko_solved") end
	if s == "Unsolved." then return lang.t("nh.insight.soko_unsolved") end
	if string_match(s, "^The castle") then return lang.t("nh.insight.the_castle") end
	local sum_ldr = string_match(s, "^Summoned by (.+)%.$")
	if sum_ldr then return lang.t("nh.insight.summoned_by", { ldr = L.monster(sum_ldr) }) end
	local gq_ldr = string_match(s, "^Given quest by (.+)%.$")
	if gq_ldr then return lang.t("nh.insight.given_quest", { ldr = L.monster(gq_ldr) }) end
	local cq_ldr = string_match(s, "^Completed quest for (.+)%.$")
	if cq_ldr then return lang.t("nh.insight.completed_quest", { ldr = L.monster(cq_ldr) }) end
	-- Overview interest line: "A general store.", "An altar to Thoth, 2 fountains."
	local feat_body = string_match(s, "^([A-Z0-9].+)%.$")
	if feat_body and (string_find(s, "store", 1, true) or string_find(s, "shop", 1, true)
		or string_find(s, "altar", 1, true) or string_find(s, "temple", 1, true)
		or string_find(s, "fountain", 1, true) or string_find(s, "throne", 1, true)
		or string_find(s, "sink", 1, true) or string_find(s, "grave", 1, true)
		or string_find(s, "tree", 1, true)) then
		local fparts <const> = {}
		local fn, all_ok = 0, true
		for seg in string_gmatch(feat_body .. ",", "([^,]+),") do
			local tr <const> = localize_overview_feat_item(seg, nh)
			if tr then
				fn = fn + 1; fparts[fn] = tr
			else
				all_ok = false; break
			end
		end
		if all_ok and fn > 0 then
			return table_concat(fparts, lang.t("nh.insight.ov_sep"))
		end
	end
	-- "N creatures vanquished." / "1 creature vanquished."
	local vtot = string_match(s, "^(%d+) creatures? vanquished%.?$")
	if vtot then
		return lang.t("sheet.vanq_total", { n = vtot })
	end
	if allow_vanq then
		-- Vanquished row: "   3 grid bugs" / "   a newt" (strictly scoped to vanquished lists!)
		local vcnt, vmon = string_match(s, "^(%d+)%s+([A-Za-z][A-Za-z%s%-']+)$")
		if vcnt and vmon then
			local tm <const> = L.monster(vmon)
			if tm ~= vmon then
				return tm .. " x" .. vcnt
			end
		end
		local amon = string_match(s, "^an?%s+([A-Za-z][A-Za-z%s%-']+)$")
		if amon then
			local tm <const> = L.monster(amon)
			if tm ~= amon then
				return tm .. " x1"
			end
		end
	end
	-- Endgame ascension/escape points line: "You went to your reward with N points," / "You escaped from the dungeon with N points,"
	local asc_pts = string_match(s, "went to your reward with (%d+) points?")
	if asc_pts then
		return lang.t("nh.end.asc_pts", { pts = asc_pts })
	end
	local esc_pts = string_match(s, "escaped from the dungeon with (%d+) points?")
	if esc_pts then
		return lang.t("nh.end.esc_pts", { pts = esc_pts })
	end
	-- Insight phrase lookup (canonicalizes all 6 insight.c tense macros + custom past-tense verbs)
	if nh.insight_sub then
		local list <const> = nh.insight_sub
		local s_canon <const> = canon_insight(s)
		for i = 1, #list do
			local entry <const> = list[i]
			if entry and entry[1] and (string_find(s, entry[1], 1, true) or string_find(s_canon, entry[1], 1, true)) then
				return entry[2]
			end
		end
	end
	return nil
end

local function translate_dbg_id_row(s, touch_ui)
	if s == "Debug Identify" then
		return lang.t("nh.dbg_id.title")
	end
	if string_match(s, "^Debug Identify %-%- unidentified or partially identified items?$") then
		return lang.t("nh.dbg_id.header")
	end
	if s == "(all items are permanently identified already)" then
		return lang.t("nh.dbg_id.all_done")
	end
	local sel_part, tail = string_match(s, "^select (.-) to permanently identify%s*(.*)$")
	if sel_part then
		local all_key = tail and string_match(tail, "^%((.-)%s+for all%)$")
		if all_key then
			if touch_ui then
				return lang.t("nh.dbg_id.select_all_touch")
			end
			return lang.t("nh.dbg_id.select_all", { key = all_key })
		end
		return lang.t("nh.dbg_id.select_one")
	end
	return nil
end

local SPELL_MENU_CATS <const> = {
	attack = true,
	healing = true,
	divination = true,
	enchantment = true,
	clerical = true,
	escape = true,
	matter = true,
}

-- Translate spell.c:2085 dospellmenu() header, sort button, and rows (works for #cast and + in ZH/JA).
local function translate_spell_menu_row(s, is_header)
	if s == "[sort spells]" then
		return lang.t("nh.spell_menu.sort")
	end
	if is_header and string_find(s, "Name", 1, true) and string_find(s, "Level", 1, true)
		and string_find(s, "Category", 1, true) and string_find(s, "Fail", 1, true) then
		local has_turns <const> = string_find(s, "turns", 1, true) ~= nil
		return lang.t(has_turns and "nh.spell_menu.hdr_wiz" or "nh.spell_menu.hdr")
	end
	-- Row format: "<spellname>  <lv>  <category>  <fail>%  <retention>  [turns]" (spaces or tabs)
	local sp_nm, sp_lv, sp_cat, sp_fail, sp_ret, sp_turns =
		string_match(s, "^(.-)%s+(%d+)%s+([a-z]+)%s+(%d+%%)%s+([^%s]+)%s*(%d*)$")
	if sp_nm and sp_cat and SPELL_MENU_CATS[sp_cat] then
		local nm_tr <const> = L.spell(trim(sp_nm))
		local cat_tr <const> = L.school(sp_cat)
		local ret_tr <const> = (sp_ret == "(gone)") and lang.t("nh.spell_menu.gone") or sp_ret
		if sp_turns and sp_turns ~= "" then
			return string_format("%s  Lv%s  %s  %s  %s  %s", nm_tr, sp_lv, cat_tr, sp_fail, ret_tr, sp_turns)
		end
		return string_format("%s  Lv%s  %s  %s  %s", nm_tr, sp_lv, cat_tr, sp_fail, ret_tr)
	end
	return nil
end

-- Format a structured shop bill row (item text + bill_price already parsed once in nhbridge).
function L.bill_row(item_text, bill_price)
	local cur <const> = ensure_cache()
	local clean <const> = trim(item_text or "")
	local amt <const> = bill_price or 0
	local qty <const> = tonumber(string_match(clean, "^(%d+)%s+"))
	local item_tr
	if cur == "english" then
		item_tr = clean
	else
		local cont_of = string_match(clean, "^the contents of (.+)$")
		local and_cont = not cont_of and string_match(clean, "^(.+) and its contents$")
		if cont_of then
			item_tr = lang.t("nh.bill.contents_of", { item = L.item(cont_of) })
		elseif and_cont then
			item_tr = lang.t("nh.bill.and_contents", { item = L.item(and_cont) })
		else
			item_tr = L.item(clean)
		end
	end
	if amt > 0 and qty and qty > 1 and amt % qty == 0 then
		return lang.t("nh.bill.row_each", { cost = tostring(amt), item = item_tr, unit = amt // qty })
	end
	return lang.t("nh.bill.row", { cost = tostring(amt), item = item_tr })
end

-- Exact options.c allowlists for fixed engine placeholder values (never touch user-entered fruit names).
local OPT_ALLOW_TBD <const> = {
	dungeon = true,
	effects = true,
	glyph = true,
	map_mode = true,
	objects = true,
	traps = true,
	video = true,
}
local OPT_ALLOW_NONE <const> = {
	alignment = true,
	catname = true,
	dogname = true,
	gender = true,
	hilite_status = true,
	horsename = true,
	race = true,
	role = true,
	suppress_alert = true,
}

-- Touch-friendly replacements for paranoid_confirmation rows mentioning keyboard keys ('y'/'m'/(a)pply).
local PARANOID_TOUCH_KEY <const> = {
	yes_vs_y_to_quit_or_to_enter_explore_mode = "nh.opt_touch.paranoid_quit",
	yes_vs_y_to_die_explore_mode_or_debug_mode = "nh.opt_touch.paranoid_die",
	yes_vs_y_to_attack_a_peaceful_monster = "nh.opt_touch.paranoid_attack",
	yes_vs_y_to_break_a_wand_via_a_pply = "nh.opt_touch.paranoid_wand",
	yes_vs_y_to_continue_eating_after_first_bite_when_satiated = "nh.opt_touch.paranoid_eat",
	yes_vs_y_to_change_form_when_lycanthropy_is_controllable = "nh.opt_touch.paranoid_were",
	y_required_to_pray_supersedes_old_prayconfirm_option = "nh.opt_touch.paranoid_pray",
	y_required_to_enter_known_trap_unless_considered_harmless = "nh.opt_touch.paranoid_trap",
	y_required_to_pick_filter_choice_a_for_menustyle_full = "nh.opt_touch.paranoid_all",
	m_prefix_necessary_to_deliberately_walk_into_lava_or_water = "nh.opt_touch.paranoid_water",
}

local OPT_SUB_CTXS <const> = {
	pickup_types = true,
	opt_color = true,
	opt_attr = true,
	autounlock = true,
	disclose = true,
	paranoid = true,
	symset = true,
	runmode = true,
	sortloot = true,
	autocomplete = true,
	bind_cmd = true,
	cond_toggle = true,
	status_hilite = true,
	status_hilite_val = true,
	opt_rule_list = true,
	opt_sub = true,
}

-- Translate #options / #optionsfull rows while strictly preserving engine option keys and user [values].
local function localize_option_menu_row(raw, s, cur, touch_ui, menu_ctx)
	if s == "Use command '#optionsfull' to get the complete options list." then
		if touch_ui then return lang.t("nh.menu.opt_use_full_touch") end
		return cur ~= "english" and lang.t("nh.menu.opt_use_full_cmd") or raw
	elseif s == "For a brief explanation of how this works, type '?' to select" then
		if touch_ui then return lang.t("nh.menu.optfull_help_1_touch") end
		return cur ~= "english" and lang.t("nh.menu.optfull_help_1") or raw
	elseif s == "the next menu choice, then press <enter> or <return>." then
		if touch_ui then return lang.t("nh.menu.optfull_help_2_touch") end
		return cur ~= "english" and lang.t("nh.menu.optfull_help_2") or raw
	elseif s == "[To suppress this menu help, toggle off the 'cmdassist' option.]" then
		return cur ~= "english" and lang.t("nh.menu.optfull_suppress") or raw
	end
	local is_opts <const> = (menu_ctx == "options" or menu_ctx == true)
	if menu_ctx ~= nil and not is_opts then
		return nil
	end
	if is_opts and cur ~= "english" then
		if s == "Status" then
			return lang.t("nh.menu.opt_hdr_status")
		end
		local nh <const> = nh_tbl()
		if nh and nh.opt_help then
			local htr <const> = nh.opt_help[norm_key(s)]
			if htr then return htr end
		end
	end
	-- Preserve option name + [value] (options.c:8655, 8924): e.g. "number_pad              [0=off]",
	-- "fruit                   [slime mold]", "status condition fields [(16 currently set)]", "autoopen [X]".
	local lead, opt_name, sp, val_raw, tail = string_match(raw, "^(%s*)([A-Za-z0-9_ %-]-)(%s+)(%[[^%]]*%])(.*)$")
	if opt_name and opt_name ~= "" and val_raw and not string_find(opt_name, "[%?:]", 1) then
		local t_trim <const> = trim(tail or "")
		-- Real options rows have empty tail or "(for autopickup)"; never match "#?" lines like "adjust [A] adjust ..."
		if t_trim ~= "" and t_trim ~= "(for autopickup)" then
			return nil
		end
		local val_inner <const> = string_sub(val_raw, 2, -2)
		-- Guard standalone callers (menu_ctx == nil) from intercepting #enhance skill rows ("[Basic]", "[Unskilled]", etc.)
		if menu_ctx == nil and SKILL_LVL_NAME[string_lower(trim(val_inner))] then
			return nil
		end
		if cur == "english" then return raw end
		local nh <const> = nh_tbl()
		local val_out = val_raw
		local cur_n = string_match(val_inner, "^%((%d+) currently set%)$")
		if cur_n then
			val_out = "[" .. lang.t("nh.menu.opt_cur_set", { n = cur_n }) .. "]"
		elseif val_inner == "excluded from build" then
			val_out = "[" .. lang.t("nh.menu.opt_excluded") .. "]"
		elseif val_inner == "(to be done)" and OPT_ALLOW_TBD[opt_name] then
			val_out = "[" .. lang.t("nh.menu.opt_tbd") .. "]"
		elseif val_inner == "(none)" and OPT_ALLOW_NONE[opt_name] then
			val_out = "[" .. lang.t("nh.menu.opt_none") .. "]"
		elseif opt_name == "sortdiscoveries" then
			local tr <const> = nh and nh.opt_val and nh.opt_val[norm_key(val_inner)]
			if tr then val_out = "[" .. tr .. "]" end
		elseif opt_name == "sortvanquished" then
			local vch, vdesc = string_match(val_inner, "^([tdaACcnz]):%s*(.+)$")
			if vch and vdesc then
				local tr <const> = nh and nh.opt_val and nh.opt_val[norm_key(vdesc)]
				if tr then val_out = "[" .. vch .. ": " .. tr .. "]" end
			end
		elseif opt_name == "statushilites" then
			if val_inner == "0 (off: don't highlight status fields)" then
				val_out = "[" .. lang.t("nh.menu.opt_hilite_off") .. "]"
			else
				local hn = string_match(val_inner, "^(%d+) %(on: highlight status for %d+ turns?%)$")
				if hn then
					val_out = "[" .. lang.t("nh.menu.opt_hilite_on", { n = hn }) .. "]"
				end
			end
		elseif opt_name == "versinfo" then
			local vnum, vtags, vparen = string_match(val_inner, "^(%d+):%s*([a-z%+]+)%s*(%([^%)]+%))$")
			if vnum and vtags and vparen then
				local tparts <const> = {}
				local tn = 0
				for tok in string_gmatch(vtags, "[^%+]+") do
					tn = tn + 1
					if tok == "name" then tparts[tn] = lang.t("nh.menu.opt_vers_name")
					elseif tok == "branch" then tparts[tn] = lang.t("nh.menu.opt_vers_branch")
					elseif tok == "number" then tparts[tn] = lang.t("nh.menu.opt_vers_number")
					else tparts[tn] = tok end
				end
				val_out = "[" .. vnum .. ": " .. table_concat(tparts, "+") .. " " .. vparen .. "]"
			end
		end
		local tail_out = (t_trim == "(for autopickup)") and (" " .. lang.t("nh.menu.opt_for_autopickup")) or ""
		return lead .. opt_name .. sp .. val_out .. tail_out
	end
	return nil
end

-- Translate #? Extended Commands List (cmd.c:585-696) reusing nh.extcmd while keeping keywords & [m]/[A] flags.
-- Bare "token  desc" without [m]/[A] is strictly gated on menu_ctx == "extlist" so pickup_types (?  scroll),
-- autounlock (untrap  (might fail)), and disclose (inventory  [ni]) can never be intercepted.
local function localize_extlist_row(s, cur, nh, menu_ctx, touch_ui)
	if menu_ctx ~= nil and menu_ctx ~= "extlist" then
		return nil
	end
	if cur == "english" and not touch_ui then return nil end
	if cur ~= "english" then
		if s == "[A] Command autocompletes" then
			return (nh and nh.menu_row and nh.menu_row.a_command_autocompletes) or nil
		end
		local sq = string_match(s, '^Switch back from search %("(.+)"%)$')
		if sq then
			return lang.t("nh.menu.extlist_back_q", { q = sq })
		end
		local mp = string_match(s, "^%[m%] Command accepts '([^']+)' prefix$")
		if mp then
			return lang.t("nh.menu.extlist_m_pfx", { key = mp })
		end
	end
	local cname, cflags, cdesc = string_match(s, "^([#%?a-zA-Z0-9_%-]+)%s+(%[[mA]+%])%s+(.+)$")
	if cname and cflags and cdesc then
		local tr <const> = L.extcmd_desc(cname, cdesc, touch_ui)
		if tr ~= cdesc then
			return string_format("%-14s %4s %s", cname, cflags, tr)
		end
	end
	if menu_ctx == "extlist" then
		local cname2, cdesc2 = string_match(s, "^([#%?a-zA-Z0-9_%-]+)%s%s+(.+)$")
		if cname2 and cdesc2 then
			local tr <const> = L.extcmd_desc(cname2, cdesc2, touch_ui)
			if tr ~= cdesc2 then
				return string_format("%-14s      %s", cname2, tr)
			end
		end
	end
	return nil
end

-- Dedicated option sub-menu translator (strictly blocks L.item and extlist fallbacks).
local function localize_opt_submenu_row(raw, s, cur, nh, touch_ui, menu_ctx)
	if menu_ctx == "paranoid" then
		if touch_ui then
			local tkey <const> = PARANOID_TOUCH_KEY[norm_key(s)]
			if tkey then
				local tv <const> = lang.t(tkey)
				if tv and tv ~= tkey then return tv end
			end
		end
		if cur == "english" then return raw end
		local tr <const> = nh and nh.opt_sub and nh.opt_sub[norm_key(s)]
		return tr or raw
	end
	if menu_ctx == "autocomplete" or menu_ctx == "bind_cmd" then
		if menu_ctx == "bind_cmd" then
			if cur ~= "english" then
				if s == "nothing: unbind the key" then
					return lang.t("nh.menu.bind_nothing")
				end
				local bk, bc = string_match(s, '^Key \'(.-)\' is currently bound to "([^"]+)"%.$')
				if bk and bc then
					return lang.t("nh.menu.bind_cur", { key = bk, cmd = bc })
				end
				local bk2 = string_match(s, "^Key '(.-)' is not bound to anything%.$")
				if bk2 then
					return lang.t("nh.menu.bind_none", { key = bk2 })
				end
			end
		end
		local cmd, desc = string_match(s, "^([#%?a-zA-Z0-9_%-]+):%s+(.+)$")
		if cmd and desc then
			local tr <const> = L.extcmd_desc(cmd, desc, touch_ui)
			if tr ~= desc then
				return cmd .. ": " .. tr
			end
		end
		return raw
	end
	if cur == "english" then
		return raw
	end
	if not nh then
		return raw
	end
	if menu_ctx == "opt_rule_list" then
		if s == "Always pickup '<'; never pickup '>'" then
			return (nh.opt_sub and nh.opt_sub.always_pickup_never_pickup) or raw
		end
		return raw
	elseif menu_ctx == "pickup_types" then
		local sym, desc = string_match(s, "^([%$%\"%)%[%%%?%+!=/%(%*`0_])%s+(.+)$")
		if sym and desc then
			local tr <const> = nh.opt_sub and nh.opt_sub["pick_" .. norm_key(desc)]
			if tr then
				return sym .. "  " .. tr
			end
			return raw
		end
		local tr <const> = nh.opt_sub and nh.opt_sub[norm_key(s)]
		return tr or raw
	elseif menu_ctx == "opt_color" then
		local k <const> = norm_key(s)
		local tr <const> = (nh.opt_color and nh.opt_color[k]) or (nh.opt_sub and nh.opt_sub["attr_" .. k])
		return tr or raw
	elseif menu_ctx == "opt_attr" then
		local tr <const> = nh.opt_sub and nh.opt_sub["attr_" .. norm_key(s)]
		return tr or raw
	elseif menu_ctx == "autounlock" then
		local tr <const> = nh.opt_sub and nh.opt_sub["autounlock_" .. norm_key(s)]
		return tr or raw
	elseif menu_ctx == "disclose" then
		local cat, code = string_match(s, "^([a-z]+)%s+(%[[^%]]+%])$")
		if cat and code then
			local tr <const> = nh.opt_sub and nh.opt_sub["disc_" .. norm_key(cat)]
			if tr then
				return tr .. "  " .. code
			end
		end
		return raw
	elseif menu_ctx == "symset" then
		if s == "Default Symbols" then
			return (nh.opt_sub and nh.opt_sub.default_symbols) or raw
		end
		local sname, sdesc = string_match(s, "^([A-Za-z0-9_]+)%s%s+(.+)$")
		if sname and sdesc then
			local tr <const> = nh.opt_sub and nh.opt_sub[norm_key(sdesc)]
			if tr then
				return sname .. "  " .. tr
			end
		end
		return s
	elseif menu_ctx == "runmode" then
		local tr <const> = nh.opt_sub and nh.opt_sub["runmode_" .. norm_key(s)]
		return tr or raw
	elseif menu_ctx == "sortloot" then
		local tr <const> = nh.opt_sub and nh.opt_sub["sortloot_" .. norm_key(s)]
		return tr or raw
	elseif menu_ctx == "cond_toggle" then
		local k <const> = norm_key(s)
		local tr <const> = nh.opt_sub and nh.opt_sub[k]
		if tr then return tr end
		local ctr <const> = nh.opt_sub and nh.opt_sub["cond_" .. k]
		if ctr then return s .. "  " .. ctr end
		return s
	elseif menu_ctx == "status_hilite" then
		local tr <const> = nh.opt_sub and nh.opt_sub[norm_key(s)]
		if tr then return tr end
		local fn, fcnt = string_match(s, "^([A-Za-z0-9_%-]+)%s+%((%d+) defined%)$")
		if fn and fcnt then
			local ftr <const> = nh.opt_status_fld and nh.opt_status_fld[norm_key(fn)]
			local dtr <const> = lang.t("nh.hl.n_defined", { n = fcnt })
			if ftr then return fn .. "  " .. ftr .. "  " .. dtr end
			return fn .. "  " .. dtr
		end
		local ftr <const> = nh.opt_status_fld and nh.opt_status_fld[norm_key(s)]
		if ftr then return s .. "  " .. ftr end
		local function sf(raw_f)
			return (nh.opt_status_fld and nh.opt_status_fld[norm_key(raw_f)]) or raw_f
		end
		local m = string_match(s, "^Always highlight (.+)$")
		if m then return lang.t("nh.hl.always", { fld = sf(m) }) end
		m = string_match(s, "^(.+) value changes$")
		if m then return lang.t("nh.hl.changes_row", { fld = sf(m) }) end
		m = string_match(s, "^Highlight critically low (.+)$")
		if m then return lang.t("nh.hl.crit_low", { fld = sf(m) }) end
		m = string_match(s, "^(.+) text match$")
		if m then return lang.t("nh.hl.text_match", { fld = sf(m) }) end
		m = string_match(s, "^No current hilites for (.+)$")
		if m then return lang.t("nh.hl.no_cur", { fld = sf(m) }) end
		m = string_match(s, "^Better %(lower%) than (.+)$")
		if m then return lang.t("nh.hl.better_than", { v = m }) end
		m = string_match(s, "^Less than (.+)$")
		if m then return lang.t("nh.hl.less_than", { v = m }) end
		m = string_match(s, "^(.+) or better %(lower%)$")
		if m then return lang.t("nh.hl.or_better", { v = m }) end
		m = string_match(s, "^(.+) or less$")
		if m then return lang.t("nh.hl.or_less", { v = m }) end
		m = string_match(s, "^Exactly (.+)$")
		if m then return lang.t("nh.hl.exactly", { v = m }) end
		m = string_match(s, "^(.+) or worse %(higher%)$")
		if m then return lang.t("nh.hl.or_worse", { v = m }) end
		m = string_match(s, "^(.+) or more$")
		if m then return lang.t("nh.hl.or_more", { v = m }) end
		m = string_match(s, "^Worse %(higher%) than (.+)$")
		if m then return lang.t("nh.hl.worse_than", { v = m }) end
		m = string_match(s, "^More than (.+)$")
		if m then return lang.t("nh.hl.more_than", { v = m }) end
		return s
	elseif menu_ctx == "status_hilite_val" then
		return localize_status_hilite_val(nh, s, true)
	end
	-- Generic opt_sub: number_pad, menuobjsyms, menustyle, pickup_burden, sortdiscoveries,
	-- sortvanquished, versinfo, whatis_coord, whatis_filter, Do what?, Disclosure options for ...
	local k <const> = norm_key(s)
	local hit <const> = (nh.opt_sub and nh.opt_sub[k])
		or (nh.opt_val and nh.opt_val[k])
		or (nh.menu_row and nh.menu_row[k])
		or (nh.encumb and nh.encumb[k])
	if hit then
		return hit
	end
	-- handle_add_list_remove dynamic rows ("add new X", "list Xs", "remove existing X")
	local add_x = string_match(s, "^add new (.+)$")
	if add_x then
		local xt <const> = (nh.opt_sub and nh.opt_sub["alr_" .. norm_key(add_x)]) or add_x
		return lang.t("nh.menu.alr_add", { kind = xt })
	end
	local rem_x = string_match(s, "^remove existing (.+)$")
	if rem_x then
		local xt <const> = (nh.opt_sub and nh.opt_sub["alr_" .. norm_key(rem_x)]) or rem_x
		return lang.t("nh.menu.alr_rem", { kind = xt })
	end
	local lst_x = string_match(s, "^list (.+)$")
	if lst_x then
		local xt <const> = (nh.opt_sub and nh.opt_sub["alr_" .. norm_key(lst_x)]) or lst_x
		return lang.t("nh.menu.alr_list", { kind = xt })
	end
	return raw
end

-- Translate a menu item or menu section header row cleanly.
-- menu_ctx: optional source classification from MenuDialog ("options", "extlist", "skills",
-- "pickup_types", "opt_color", "opt_attr", "autounlock", "disclose", "paranoid", "symset",
-- "runmode", "sortloot", "autocomplete", "cond_toggle", "status_hilite", "opt_sub", or nil).
function L.menu_row(raw, is_header, is_vanq, touch_ui, no_item_fallback, role_code, hero_name, menu_ctx)
	if not raw or raw == "" then return "" end
	local cur <const> = ensure_cache()
	local s <const> = trim(raw)
	-- Touch-safe number_pad -1 choice (options.c:5932): omit 'z'/'y' keybind prose on touch, keep full hint on desktop.
	if touch_ui and s == "-1 (off, 'z' to move upper-left, 'y' to zap wands)" then
		return lang.t("nh.menu.numpad_m1_touch")
	end
	-- pager.c:2853 "Using the '#optionsfull' or 'm O' command to set options."
	local opt_cmd = string_match(s, "^Using the (.-) command to set options%.?$")
	if opt_cmd then
		if touch_ui then
			return lang.t("nh.menu.optmenu_touch")
		end
		if cur ~= "english" then
			return lang.t("nh.menu.optmenu_cmd", { cmd = opt_cmd })
		end
		return raw
	end
	if menu_ctx and OPT_SUB_CTXS[menu_ctx] then
		return localize_opt_submenu_row(raw, s, cur, nh_tbl(), touch_ui == true, menu_ctx)
	end
	local opt_row <const> = localize_option_menu_row(raw, s, cur, touch_ui == true, menu_ctx)
	if opt_row then
		return opt_row
	end
	local dbg_id <const> = translate_dbg_id_row(s, touch_ui == true)
	if dbg_id then
		if cur == "english" and not touch_ui then
			return raw
		end
		return dbg_id
	end
	if cur == "english" then
		local ext_en <const> = (touch_ui and menu_ctx == "extlist") and localize_extlist_row(s, cur, nil, menu_ctx, true) or nil
		if ext_en then return ext_en end
		local sp_en <const> = translate_spell_menu_row(s, is_header)
		return sp_en or raw
	end
	local nh <const> = nh_tbl()
	if not nh then return raw end
	local sp_row <const> = translate_spell_menu_row(s, is_header)
	if sp_row then return sp_row end
	local ext_row <const> = localize_extlist_row(s, cur, nh, menu_ctx, touch_ui == true)
	if ext_row then return ext_row end
	-- #chronicle turn-indexed rows ("1: Smallfry the neutral male human Wizard entered the dungeon")
	local ch_turn, ch_body = string_match(s, "^(%d+):%s+(.+)$")
	if ch_turn and ch_body then
		local ch_hero, ch_al, ch_gn, ch_rc, ch_rl = string_match(ch_body, "^(.+) the (%a+) (%a+) (%a+) ([A-Za-z]+) entered the dungeon$")
		if ch_hero and ch_al and ch_gn and ch_rc and ch_rl then
			local al_tr <const> = (nh.align and nh.align[norm_key(ch_al)]) or ch_al
			local gn_tr <const> = (nh.gender and nh.gender[norm_key(ch_gn)]) or ch_gn
			local rc_tr <const> = (nh.race and nh.race[norm_key(ch_rc)]) or ch_rc
			local rl_tr <const> = (nh.role and nh.role[norm_key(ch_rl)]) or ch_rl
			return lang.t("nh.msg.chronicle_enter", {
				turn = ch_turn, hero = ch_hero, align = al_tr, gend = gn_tr, race = rc_tr, role = rl_tr,
			})
		end
		local ch_tr <const> = L.message(ch_body, touch_ui == true, false, role_code, hero_name, true)
		return lang.t("nh.msg.chronicle_turn", { turn = ch_turn, text = ch_tr })
	end
	if is_header then
		if nh.menu_hdr and nh.menu_hdr[norm_key(s)] then
			return nh.menu_hdr[norm_key(s)]
		end
		local ins_h <const> = translate_insight_line(s, nh, is_vanq == true, hero_name)
		if ins_h then return ins_h end
		-- Dungeon branch header ending with ':' ("The Dungeons of Doom:")
		local dgn_hdr = string_match(s, "^(.-):$")
		if dgn_hdr and nh.dungeon and dict_lookup(nh.dungeon, dgn_hdr) then
			return dict_lookup(nh.dungeon, dgn_hdr) .. ":"
		end
		if menu_ctx == "options" or menu_ctx == "skills" then
			return raw
		end
		return L.prompt(s, touch_ui == true)
	end
	if nh.menu_row and nh.menu_row[norm_key(s)] then
		return nh.menu_row[norm_key(s)]
	end
	if nh.menu_hdr and nh.menu_hdr[norm_key(s)] then
		return nh.menu_hdr[norm_key(s)]
	end
	local ins <const> = translate_insight_line(s, nh, is_vanq == true, hero_name)
	if ins then
		return ins
	end
	-- Skills, options, and extlist menus must NEVER fall through to L.item (prevents partial item mangling).
	if no_item_fallback or menu_ctx == "skills" or menu_ctx == "options" or menu_ctx == "extlist" then
		local ms <const> = L.message(s, touch_ui == true, false, role_code, hero_name, true)
		if ms ~= s then
			return ms
		end
		return raw
	end
	local it <const> = L.item(s)
	if it ~= s then
		return it
	end
	return L.prompt(s, touch_ui == true)
end

local function split_scroll_body(key, args)
	local body <const> = lang.t(key, args)
	if not body or body == key then return nil end
	local out <const> = {}
	local n = 0
	for line in string_gmatch(body .. "\n", "(.-)\n") do
		n = n + 1
		out[n] = { attr = 0, text = line }
	end
	return out
end

local DISP_FILE_SCROLL_KEY <const> = {
	help = "nh.scroll.help_body",
	hh = "nh.scroll.cmdhelp_body",
	cmdhelp = "nh.scroll.cmdhelp_body",
	history = "nh.scroll.history_body",
	opthelp = "nh.scroll.opthelp_body",
	optmenu = "nh.scroll.optmenu_body",
	license = "nh.scroll.license_body",
	wizhelp = "nh.scroll.wizhelp_body",
	usagehlp = "nh.scroll.usage_body",
}

-- Reference / legal documents where the unabridged original text stays accessible
-- beneath the localized overview header on desktop; keyboard-heavy help files omit
-- raw keyboard docs on touch devices so touch players never see key-press prompts.
local APPEND_ORIGINAL_ALWAYS <const> = {
	["nh.scroll.license_body"] = true,
	["nh.scroll.history_body"] = true,
	["nh.scroll.contact_body"] = true,
	["nh.scroll.version_body"] = true,
}

local APPEND_ORIGINAL_DESKTOP <const> = {
	["nh.scroll.opthelp_body"] = true,
	["nh.scroll.wizhelp_body"] = true,
	["nh.scroll.usage_body"] = true,
}

-- Detect genl_outrip() ASCII tombstone block in a TextDialog disclosure window.
local function find_outrip_block(lines)
	local start_i, end_i = nil, nil
	local saw_rest, saw_peace = false, false
	for i = 1, #lines do
		local t <const> = lines[i] and lines[i].text or ""
		if not start_i and string_find(t, "----------", 1, true) then
			start_i = i
		end
		if start_i then
			if string_match(t, "/%s+REST%s+\\") then saw_rest = true end
			if string_match(t, "/%s+PEACE%s+\\") then saw_peace = true end
			if saw_rest and saw_peace and (string_find(t, "____", 1, true) or string_find(t, "^^^^", 1, true) or string_find(t, "----", 1, true)) then
				end_i = i
			end
		end
	end
	if start_i and saw_rest and saw_peace then
		return start_i, end_i or #lines
	end
	return nil, nil
end

local function build_localized_rip_scroll(lines, start_i, end_i, rip_ctx, nh)
	local out <const> = {}
	local n = 0
	local rip <const> = rip_ctx and rip_ctx.rip or nil
	local hero_nm <const> = (rip_ctx and rip_ctx.hero_name and rip_ctx.hero_name ~= "") and rip_ctx.hero_name or nil
	n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.header") }
	n = n + 1; out[n] = { attr = 0, text = "" }
	if hero_nm then
		n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.name", { name = hero_nm }) }
	end
	if rip then
		local cause <const> = L.death_cause(rip.killer or "", rip.how)
		if cause ~= "" then
			n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.cause", { cause = cause }) }
		end
		local loc <const> = L.dungeon(rip.level_desc or "", rip.dlevel)
		if loc ~= "" then
			n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.loc", { loc = loc }) }
		end
		n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.gold", { g = rip.gold or 0, s = rip.score or 0 }) }
		if rip.year and rip.year > 0 then
			n = n + 1; out[n] = { attr = 0, text = lang.t("nh.rip.year", { y = rip.year }) }
		end
	end
	-- Preserve and localize any trailing disclosure lines (end.c:1495-1554 summary & valuables)
	local has_tail = false
	for i = end_i + 1, #lines do
		local entry <const> = lines[i]
		local txt <const> = entry and entry.text or ""
		if txt ~= "" then
			if not has_tail then
				n = n + 1; out[n] = { attr = 0, text = "" }
				has_tail = true
			end
			local clean_txt = txt
			if hero_nm and string_sub(clean_txt, 1, 19) == "Goodbye wizard the " then
				clean_txt = "Goodbye " .. hero_nm .. " the " .. string_sub(clean_txt, 20)
			end
			n = n + 1; out[n] = { attr = entry.attr or 0, text = L.menu_row(clean_txt, false, false, false, true, nil, hero_nm) }
		end
	end
	return out
end

local function append_original_lines(out, orig_lines)
	local n = #out
	n = n + 1; out[n] = { attr = 0, text = "" }
	n = n + 1; out[n] = { attr = 0, text = lang.t("nh.scroll.orig_divider") }
	n = n + 1; out[n] = { attr = 0, text = "" }
	for i = 1, #orig_lines do
		n = n + 1
		out[n] = orig_lines[i]
	end
	return out
end

-- Translate PICK_NONE document/tip windows (e.g. nhcore.lua nh.text() Farlooking tip)
-- when rendered through MenuDialog instead of TextDialog. Returns nil for ordinary menus.
function L.menu_doc_lines(items, touch_ui)
	if not items or #items == 0 then return nil end
	local first <const> = items[1] and items[1].text or ""
	local second <const> = items[2] and items[2].text or ""
	local head_blob <const> = first .. "\n" .. second
	if string_find(head_blob, "Tip: Farlooking or selecting a map location", 1, true) then
		local out <const> = L.scroll_lines(items, nil, nil, touch_ui)
		if out and out ~= items then
			return out
		end
	end
	return nil
end

local function enc_hash(lines)
	if not lines or #lines == 0 then return nil end
	local h = 2166136261
	local had = false
	for i = 1, #lines do
		local raw <const> = lines[i] and lines[i].text
		if raw and raw ~= "" then
			local t <const> = trim(raw)
			if t ~= "" then
				if had then
					h = ((h ~ 10) * 16777619) & 0xffffffff
				end
				had = true
				for j = 1, #t do
					h = ((h ~ string_byte(t, j)) * 16777619) & 0xffffffff
				end
			end
		end
	end
	if not had then return nil end
	return string_format("e_%08x", h)
end

local function has_citation_line(lines)
	-- NetHack data.base citations appear after the entry body and carry attribution markers
	-- (e.g. "[ Title, by Author ]"), never line-1 deity notices like "[Thoth has chosen you...]".
	if #lines < 2 then return false end
	for i = 2, #lines do
		local t <const> = lines[i] and lines[i].text
		if t and (string_match(t, "^%s*%[.+%]%s*$") or string_match(t, "^%s*%[%s*[^%]]+,%s*$")) then
			if string_find(t, ",", 2, true) or string_find(t, " -- ", 2, true) or string_find(t, " by ", 2, true) then
				return true
			end
		end
	end
	return false
end

-- Detect NetHack data.base encyclopedia entries (all 515 entries via lazy on-demand
-- encyclopedia catalog hash, with `[ Title, by Author ]` citation fallback for EN).
function L.is_encyclopedia_scroll(lines)
	if not lines or #lines == 0 then return false end
	local cur <const> = ensure_cache()
	if cur ~= "english" and lang.encyclopedia then
		local enc_tbl <const> = lang.encyclopedia(cur)
		if enc_tbl then
			local eh <const> = enc_hash(lines)
			if eh and enc_tbl[eh] ~= nil then
				return true
			end
		end
	end
	return has_citation_line(lines)
end

-- Translate multi-line parchment text scroll (`display_file` / opening role lore / help / disclosure).
function L.scroll_lines(lines, disp_file, role_code, touch_ui, rip_ctx, hero_name)
	if not lines or #lines == 0 then
		return lines
	end
	local cur <const> = ensure_cache()
	local hname <const> = (hero_name and hero_name ~= "") and hero_name
		or (rip_ctx and rip_ctx.hero_name and rip_ctx.hero_name ~= "" and rip_ctx.hero_name) or nil

	local first <const> = lines[1] and lines[1].text or ""
	local second <const> = lines[2] and lines[2].text or ""
	local head_blob <const> = first .. "\n" .. second

	-- Detect all NetHack display_file help/docs & Lua tips by filename or signature line
	local file_key = disp_file and DISP_FILE_SCROLL_KEY[disp_file] or nil
	if not file_key then
		if string_find(head_blob, "Tip: Farlooking or selecting a map location", 1, true) then
			file_key = "nh.scroll.getpos_tip"
		elseif string_find(head_blob, "Welcome to NetHack!", 1, true) then
			file_key = "nh.scroll.help_body"
		elseif string_find(head_blob, "Long list of NetHack commands", 1, true)
			or string_find(head_blob, "Summary of NetHack commands", 1, true)
			or string_find(head_blob, "Keyboard commands", 1, true) then
			file_key = "nh.scroll.cmdhelp_body"
		elseif string_find(head_blob, "NetHack, Copyright", 1, true) then
			file_key = "nh.scroll.version_body"
		elseif string_find(head_blob, "menu control", 1, true)
			or string_find(head_blob, "Menu control", 1, true)
			or string_find(head_blob, "select all", 1, true) then
			file_key = "nh.scroll.menucontrols_body"
		elseif string_find(head_blob, "NETHACK GENERAL PUBLIC LICENSE", 1, true) then
			file_key = "nh.scroll.license_body"
		elseif string_find(head_blob, "support", 1, true) and string_find(head_blob, "nethack.org", 1, true) then
			file_key = "nh.scroll.contact_body"
		elseif string_find(head_blob, "How dynamically setting options works", 1, true) then
			file_key = "nh.scroll.optmenu_body"
		elseif string_find(head_blob, "Current options", 1, true)
			or string_find(head_blob, "Game options", 1, true)
			or string_find(head_blob, "Explanation of NetHack options", 1, true) then
			file_key = "nh.scroll.opthelp_body"
		elseif string_find(head_blob, "Wizard mode commands", 1, true)
			or string_find(head_blob, "Debug mode commands", 1, true) then
			file_key = "nh.scroll.wizhelp_body"
		end
	end

	-- English mode: adapt keyboard-only help/tip scrolls for touch devices; leave desktop verbatim
	if cur == "english" then
		if touch_ui and file_key then
			local touch_en <const> = split_scroll_body(file_key .. "_touch")
			if touch_en then return touch_en, false end
		end
		local is_enc_en <const> = (not file_key) and has_citation_line(lines) or false
		return lines, is_enc_en
	end

	local nh <const> = nh_tbl()
	if not nh then
		return lines, false
	end

	-- Detect genl_outrip() ASCII tombstone disclosure window and render cleanly from structured rip data
	local rip_s, rip_e = find_outrip_block(lines)
	if rip_s then
		return build_localized_rip_scroll(lines, rip_s, rip_e, rip_ctx, nh), false
	end

	if file_key then
		local out = touch_ui and split_scroll_body(file_key .. "_touch") or nil
		if not out then
			out = split_scroll_body(file_key)
		end
		if out then
			if APPEND_ORIGINAL_ALWAYS[file_key] or (not touch_ui and APPEND_ORIGINAL_DESKTOP[file_key]) then
				return append_original_lines(out, lines), false
			end
			return out, false
		end
	end

	-- Translate NetHack data.base encyclopedia entries (all 515 entries via lazy on-demand
	-- localization/encyclopedia_{schinese,japanese}.dl) and preserve original quote & attribution.
	if not file_key then
		local enc_tbl <const> = lang.encyclopedia and lang.encyclopedia(cur) or nil
		local eh <const> = enc_tbl and enc_hash(lines) or nil
		local enc_body <const> = eh and enc_tbl[eh] or nil
		if type(enc_body) == "string" and enc_body ~= "" then
			local out <const> = {}
			local n = 0
			for line in string_gmatch(enc_body .. "\n", "(.-)\n") do
				n = n + 1
				out[n] = { attr = 0, text = line }
			end
			return append_original_lines(out, lines), true
		end
		if has_citation_line(lines) then
			local out <const> = table_create(#lines + 2, 0)
			out[1] = { attr = 0, text = lang.t("nh.scroll.encyclopedia_hdr") }
			out[2] = { attr = 0, text = "" }
			for i = 1, #lines do
				out[i + 2] = lines[i]
			end
			return out, true
		end
		-- Translate all 13-role + common NetHack quest scrolls (incl. common/legacy & common/pauper_legacy)
		local join_buf <const> = table_create(#lines, 0)
		local jn = 0
		for i = 1, #lines do
			local lt <const> = lines[i] and lines[i].text
			if lt and lt ~= "" then
				jn = jn + 1
				join_buf[jn] = lt
			end
		end
		if jn > 0 then
			local q_hit <const> = match_quest_scroll(table_concat(join_buf, " "), role_code, hname)
			if q_hit then
				local out <const> = {}
				local n = 0
				for line in string_gmatch(q_hit .. "\n", "(.-)\n") do
					n = n + 1
					out[n] = { attr = 0, text = line }
				end
				return out, false
			end
		end
	end

	-- Pre-join wrapped continuation lines for Hall of Fame (topten.c) scrolls before translating!
	local work_lines = lines
	local is_topten = false
	local is_vanq_scroll = false
	local is_item_list = false
	for hi = 1, math_min(4, #lines) do
		local ht <const> = lines[hi] and lines[hi].text or ""
		if string_match(ht, "No%s+Points%s+Name") then
			is_topten = true
		elseif string_find(ht, "Vanquished creatures", 1, true) or string_find(ht, "creatures vanquished", 1, true) then
			is_vanq_scroll = true
		elseif string_find(ht, "Things that are here", 1, true)
			or string_find(ht, "Contents of ", 1, true)
			or string_find(ht, "Your inventory", 1, true)
			or string_find(ht, "Your possessions", 1, true)
			or string_find(ht, "Used up item", 1, true)
			or string_find(ht, "Unpaid item", 1, true)
			or string_find(ht, "Discoveries", 1, true) then
			is_item_list = true
		end
	end
	if not is_vanq_scroll then
		local lt <const> = lines[#lines] and lines[#lines].text or ""
		if string_find(lt, "creatures vanquished", 1, true) or string_find(lt, "creature vanquished", 1, true) then
			is_vanq_scroll = true
		end
	end
	if is_topten then
		local merged <const> = table_create(#lines, 0)
		local mn = 0
		local saw_hdr = false
		for i = 1, #lines do
			local entry <const> = lines[i]
			local txt <const> = entry and entry.text or ""
			if string_match(txt, "No%s+Points%s+Name") then
				saw_hdr = true
				mn = mn + 1
				merged[mn] = entry
			elseif saw_hdr and mn >= 1 and txt ~= ""
				and not string_match(txt, "^%s*%d*%s*%d+%s+[^%s%-]+%-%a+%-%a+")
				and not string_match(merged[mn].text, "No%s+Points%s+Name")
				and merged[mn].text ~= "" then
				merged[mn] = { attr = merged[mn].attr, text = merged[mn].text .. " " .. trim(txt) }
			else
				mn = mn + 1
				merged[mn] = entry
			end
		end
		work_lines = merged
	end

	-- Localize #version compiled-features wrapped paragraph (mdlib.c:708-837) across platforms while
	-- preserving build identifiers, version numbers, and the verbatim Lua MIT copyright notice.
	local is_version_doc = false
	for vi = 1, math_min(6, #work_lines) do
		local vt <const> = work_lines[vi] and work_lines[vi].text or ""
		if trim(vt) == "Options compiled into this edition:" then
			is_version_doc = true
			break
		end
	end
	if is_version_doc then
		local nh <const> = nh_tbl()
		local vo <const> = nh and nh.ver_opt or nil
		local out <const> = table_create(#work_lines, 0)
		local on = 0
		local i = 1
		local wn <const> = #work_lines
		while i <= wn do
			local entry <const> = work_lines[i]
			local txt <const> = entry and entry.text or ""
			local tr_t <const> = trim(txt)
			if tr_t == "Options compiled into this edition:" then
				on = on + 1
				out[on] = { attr = entry.attr or 0, text = L.menu_row(txt, false, false, touch_ui == true, true, role_code, hname, false) }
				i = i + 1
				local parts <const> = {}
				local pn = 0
				while i <= wn do
					local ct <const> = work_lines[i] and work_lines[i].text or ""
					if ct == "" or not string_match(ct, "^%s%s+") then break end
					pn = pn + 1
					parts[pn] = trim(ct)
					i = i + 1
				end
				if pn > 0 then
					local joined <const> = string_gsub(table_concat(parts, " "), "%.$", "")
					local fparts <const> = {}
					local fn = 0
					for item in string_gmatch(joined .. ", ", "(.-),%s+") do
						local f <const> = trim(item)
						if f ~= "" then
							local ftr = nil
							local dm = string_match(f, "^([A-Z0-9]+) data model$")
							if dm then
								ftr = lang.t("nh.ver.data_model", { dm = dm })
							else
								local pm = string_match(f, "^pattern matching via (.+)$")
								if pm then
									ftr = lang.t("nh.ver.patmatch", { m = pm })
								else
									local ps = string_match(f, "^strong PRNG seed from (.+)$")
									if ps then
										ftr = lang.t("nh.ver.prng_seed", { s = ps })
									else
										local va, vb = string_match(f, "^save and bones files accepted from versions ([0-9%.]+) through ([0-9%.]+)$")
										if va and vb then
											ftr = lang.t("nh.ver.compat_range", { a = va, b = vb })
										else
											local vo1 = string_match(f, "^save and bones files accepted from version ([0-9%.]+) only$")
											if vo1 then
												ftr = lang.t("nh.ver.compat_only", { a = vo1 })
											elseif vo then
												ftr = vo[norm_key(f)]
											end
										end
									end
								end
							end
							fn = fn + 1
							fparts[fn] = ftr or f
						end
					end
					on = on + 1
					out[on] = { attr = 0, text = "    " .. table_concat(fparts, lang.t("nh.ver.sep")) .. lang.t("nh.ver.end") }
				end
			elseif tr_t == '"shim" (NetHack Library Windowing Shim).' then
				on = on + 1
				out[on] = { attr = entry.attr or 0, text = lang.t("nh.ver.shim_win") }
				i = i + 1
			else
				local luav = string_match(tr_t, "^NetHack ([0-9%.%*]+) uses the 'Lua' interpreter to process some data:$")
				if luav then
					on = on + 1
					out[on] = { attr = entry.attr or 0, text = lang.t("nh.ver.lua_uses", { v = luav }) }
				elseif tr_t == "" or string_find(txt, "Copyright (C)", 1, true)
					or string_find(txt, "Permission is hereby", 1, true)
					or string_find(txt, "Software", 1, true)
					or string_find(txt, "without limitation", 1, true)
					or string_find(txt, "distribute, sublicense", 1, true)
					or string_find(txt, "permit persons", 1, true)
					or string_find(txt, "the following conditions", 1, true)
					or string_find(txt, "The above copyright", 1, true)
					or string_find(txt, "included in all copies", 1, true)
					or string_find(txt, "a copy of this software", 1, true) then
					on = on + 1
					out[on] = entry
				else
					on = on + 1
					out[on] = { attr = entry.attr or 0, text = L.menu_row(txt, false, false, touch_ui == true, true, role_code, hname, false) }
				end
				i = i + 1
			end
		end
		return out, false
	end

	-- Otherwise translate line-by-line (endgame disclosures, attributes, conducts, vanquished, topten, etc.).
	-- Pass no_item_fallback=true on narrative prose scrolls so unrecognized prose stays verbatim,
	-- while keeping no_item_fallback=false on item-list scrolls ("Things that are here", "Contents of ...").
	local out <const> = table_create(#work_lines, 0)
	for i = 1, #work_lines do
		local entry <const> = work_lines[i]
		local txt <const> = entry and entry.text or ""
		if txt == "" then
			out[i] = entry
		else
			out[i] = { attr = entry.attr or 0, text = L.menu_row(txt, false, is_vanq_scroll, touch_ui == true, not is_item_list, role_code, hname, false) }
		end
	end
	return out, false
end

-- Map upstream 3rd/nh/include/hack.h enum game_end_types (0..15) to localization keys.
local HOW_DEATH_KEY <const> = {
	[0]  = "nh.death.died",
	[1]  = "nh.death.choked",
	[2]  = "nh.death.poisoned",
	[3]  = "nh.death.starved",
	[4]  = "nh.death.drowned",
	[5]  = "nh.death.burned",
	[6]  = "nh.death.dissolved",
	[7]  = "nh.death.crushed",
	[8]  = "nh.death.petrified",
	[9]  = "nh.death.slimed",
	[10] = "nh.death.genocided",
	[11] = "nh.death.panicked",
	[12] = "nh.death.tricked",
	[13] = "nh.death.quit",
	[14] = "nh.death.escaped",
	[15] = "nh.death.ascended",
}

-- Killer-bearing non-zero death modes that pair cause + killer across all 3 languages (EN/ZH/JA).
local HOW_KILLER_KEY <const> = {
	[1] = "nh.death.choked_on",
	[2] = "nh.death.poisoned_by",
	[4] = "nh.death.drowned_by",
	[5] = "nh.death.burned_by",
	[7] = "nh.death.crushed_by",
	[8] = "nh.death.petrified_by",
}

local GENERIC_HOW_KILLER <const> = {
	died = true, choked = true, poisoned = true, starvation = true, drowning = true,
	burning = true, water = true, fire = true, lava = true, crushed = true,
	petrification = true, ["turned to stone"] = true, ["turned into slime"] = true,
	["turned into green slime"] = true, genocided = true, panic = true, trickery = true,
	quit = true, escaped = true, ascended = true,
}

local WATER_PLACE_KEY <const> = {
	["deep water"] = "deep_water",
	["limitless water"] = "limitless_water",
	["pool of water"] = "pool_of_water",
	["moat"] = "moat",
	["water"] = "water",
	["boiling water"] = "boiling_water",
}

local BURN_PLACE_KEY <const> = {
	["molten lava"] = "molten_lava",
	["boiling lava"] = "boiling_lava",
	["lava"] = "lava",
	["boiling water"] = "boiling_water",
}

local CRUSH_THING_KEY <const> = {
	["falling drawbridge"] = "falling_drawbridge",
	["closing drawbridge"] = "closing_drawbridge",
	["exploding drawbridge"] = "exploding_drawbridge",
	["collapsing drawbridge"] = "collapsing_drawbridge",
	["falling rock"] = "falling_rock",
	["boulder"] = "boulder",
	["collapsing ceiling"] = "collapsing_ceiling",
}

local CHOKING_MEAL_KEY <const> = {
	["very rich meal"] = "very_rich_meal",
	["quick snack"] = "quick_snack",
}

local POISON_ITEM_KEY <const> = {
	["rotten lump of royal jelly"] = "rotten_lump_of_royal_jelly",
	["poisoned dart"] = "poisoned_dart",
	["poisoned arrow"] = "poisoned_arrow",
}

local DIRECT_DEATH_CAUSE_KEY <const> = {
	["fell from a drawbridge"] = "fell_from_a_drawbridge",
	["crushed to death underneath a drawbridge"] = "crushed_to_death_underneath_a_drawbridge",
	["residual undead turning effect"] = "residual_undead_turning_effect",
	["committed suicide"] = "committed_suicide",
	["went to heaven prematurely"] = "went_to_heaven_prematurely",
	["self-genocide"] = "self_genocide",
	["unsuccessful polymorph"] = "unsuccessful_polymorph",
	["killed while stuck in creature form"] = "killed_while_stuck_in_creature_form",
	["system shock"] = "system_shock",
	["brainlessness"] = "brainlessness",
	["suffocation"] = "suffocation",
	["strangulation"] = "strangulation",
	["exhaustion"] = "exhaustion",
	["slimicide"] = "slimicide",
	["quit while already on charon's boat"] = "quit_while_already_on_charon_s_boat",
	["genocidal confusion"] = "genocidal_confusion",
	["imperious order"] = "imperious_order",
	["sitting on an iron spike"] = "sitting_on_an_iron_spike",
	["sitting on lava"] = "sitting_on_lava",
	["sipping boiling water"] = "sipping_boiling_water",
	["cursed throne"] = "cursed_throne",
	["alchemic blast"] = "alchemic_blast",
	["psychic blast"] = "psychic_blast",
	["unrefrigerated sip of juice"] = "unrefrigerated_sip_of_juice",
	["mildly contaminated potion"] = "mildly_contaminated_potion",
	["thrown potion"] = "thrown_potion",
	["propelled potion"] = "propelled_potion",
	["boiling potion"] = "boiling_potion",
	["shattered potion"] = "shattered_potion",
	["exploding potion"] = "exploding_potion",
	["burning scroll"] = "burning_scroll",
	["burning book"] = "burning_book",
	["exploding wand"] = "exploding_wand",
	["exploding glob of slime"] = "exploding_glob_of_slime",
	["falling down a flight of stairs"] = "falling_down_a_flight_of_stairs",
	["falling into a pit"] = "falling_into_a_pit",
	["falling onto iron spikes"] = "falling_onto_iron_spikes",
	["land mine"] = "land_mine",
	["bear trap"] = "bear_trap",
	["rolling boulder trap"] = "rolling_boulder_trap",
	["dart trap"] = "dart_trap",
	["arrow trap"] = "arrow_trap",
	["fire trap"] = "fire_trap",
	["magic trap"] = "magic_trap",
}

local function death_noun(key, en_fallback, cur, nh)
	if cur == "english" then return en_fallback end
	if nh and nh.death_noun and nh.death_noun[key] then
		return nh.death_noun[key]
	end
	return en_fallback
end

local function localize_killer_entity(k_raw, cur)
	local k = trim(k_raw or "")
	if k == "" then return "" end
	if cur == "english" then return k end
	local ray <const> = localize_ray(k)
	if ray then return ray end
	local stripped <const> = trim(string_gsub(string_gsub(k, "^[Tt]he%s+", ""), "^[Aa]n?%s+", ""))
	local ktr <const> = L.monster(k)
	if ktr ~= k and ktr ~= stripped then return ktr end
	local itr <const> = L.item(k)
	if itr ~= k and itr ~= stripped then return itr end
	return ktr
end

local function strip_killer_verb_prefix(s)
	return string_match(s, "^killed by (.+)$")
		or string_match(s, "^poisoned by (.+)$")
		or string_match(s, "^choked on (.+)$")
		or string_match(s, "^petrified by (.+)$")
		or string_match(s, "^burned by (.+)$")
		or string_match(s, "^crushed by (.+)$")
		or string_match(s, "^drowned in (.+)$")
		or string_match(s, "^drowned by (.+)$")
		or s
end

-- Upstream-grammar formatter for killer/cause strings across how=0..8 (and how=nil).
-- Distinguishes terrain, actions, objects, deities, and monsters so ordinary terrain/actions
-- never invent a fictional attacker.
local function format_structured_cause(how, k_raw, cur, nh)
	local k <const> = trim(k_raw or "")
	if k == "" then return nil end
	local low <const> = string_lower(k)
	local low_noart <const> = string_gsub(string_gsub(low, "^the%s+", ""), "^an?%s+", "")

	-- Shared action / deity / event patterns (valid under how=0 or how=nil, and specific how modes)
	local wr_god = string_match(k, "^the wrath of (.+)$") or string_match(k, "^wrath of (.+)$")
	if wr_god then
		return lang.t("nh.death.wrath_of", { god = (cur == "english") and wr_god or localize_deity(wr_god) })
	end
	local ind_god = string_match(k, "^(.+)'s? indifference$")
	if ind_god then
		return lang.t("nh.death.indifference_of", { god = (cur == "english") and ind_god or localize_deity(ind_god) })
	end
	local taste_m = string_match(k, "^tasting (.+) meat$")
	if taste_m then
		return lang.t("nh.death.petrified_taste", { mon = (cur == "english") and taste_m or L.monster(taste_m) })
	end
	local kick_o = string_match(k, "^kicking (.+) barefoot$")
	if kick_o then
		return lang.t("nh.death.petrified_kick", { item = (cur == "english") and kick_o or L.item(kick_o) })
	end
	local throw_o = string_match(k, "^throwing (.+) bare%-handed$")
	if throw_o then
		return lang.t("nh.death.petrified_throw", { item = (cur == "english") and throw_o or L.item(throw_o) })
	end
	local bump_o = string_match(k, "^bumping into (.+)$")
	if bump_o then
		return lang.t("nh.death.petrified_bump", { item = (cur == "english") and bump_o or L.item(bump_o) })
	end
	local hit_o = string_match(k, "^being hit by (.+)$")
	if hit_o then
		return lang.t("nh.death.petrified_hit", { item = (cur == "english") and hit_o or L.item(hit_o) })
	end
	if low == "deliberately meeting medusa's gaze" then
		return lang.t("nh.death.petrified_medusa")
	end
	if low == "elementary physics" then
		return lang.t("nh.death.petrified_physics")
	end
	local exp_m = string_match(k, "^(.+)'s? explosion$")
	if exp_m then
		return lang.t("nh.death.explosion_of", { src = localize_killer_entity(exp_m, cur) })
	end
	local caught_s = string_match(k, "^caught [a-z]+self in [a-z]+ own (.+)$")
		or string_match(k, "^caught [a-z]+self in an? (.+)$")
	if caught_s then
		return lang.t("nh.death.caught_in", { src = localize_killer_entity(caught_s, cur) })
	end
	local brain_m = string_match(k, "^unwisely ate the brain of (.+)$")
	if brain_m then
		return lang.t("nh.death.ate_brain", { mon = (cur == "english") and brain_m or L.monster(brain_m) })
	end
	local body_m = string_match(k, "^unwisely ate the body of (.+)$")
		or string_match(k, "^unwisely tried to eat (.+)$")
	if body_m then
		return lang.t("nh.death.ate_body", { mon = (cur == "english") and body_m or L.monster(body_m) })
	end
	local trip_m = string_match(k, "^tripping over (.+)'s? corpse$")
	if trip_m then
		return lang.t("nh.death.tripped_corpse", { mon = (cur == "english") and trip_m or L.monster(trip_m) })
	end
	local rev_m = string_match(k, "^reverting to unhealthy (.+) form$")
	if rev_m then
		return lang.t("nh.death.reverted_form", { mon = (cur == "english") and rev_m or L.monster(rev_m) })
	end
	if string_match(low, "^teleported out of the dungeon and fell to ") then
		return lang.t("nh.death.cause_plain", { cause = death_noun("teleported_out", k, cur, nh) })
	end
	if string_match(low, "^shot [a-z]+self with a death ray$") then
		return lang.t("nh.death.cause_plain", { cause = death_noun("shot_death_ray", k, cur, nh) })
	end

	-- Mode-specific terrain/item/action handling
	if how == 4 then -- DROWNING
		local wp_l, wp_m = string_match(k, "^(pool of water) by (.+)$")
		if not wp_l then wp_l, wp_m = string_match(k, "^(moat) by (.+)$") end
		if wp_l and wp_m then
			local pk <const> = WATER_PLACE_KEY[string_lower(wp_l)]
			return lang.t("nh.death.drowned_in_by", {
				place = death_noun(pk, wp_l, cur, nh),
				killer = localize_killer_entity(wp_m, cur),
			})
		end
		local wpk <const> = WATER_PLACE_KEY[low_noart]
		if wpk then
			return lang.t("nh.death.drowned_in", { place = death_noun(wpk, k, cur, nh) })
		end
		return lang.t("nh.death.drowned_by", { killer = localize_killer_entity(k, cur) })
	elseif how == 5 then -- BURNING
		local bpk <const> = BURN_PLACE_KEY[low_noart]
		if bpk then
			return lang.t("nh.death.burned_in", { place = death_noun(bpk, k, cur, nh) })
		end
		return lang.t("nh.death.burned_by", { killer = localize_killer_entity(k, cur) })
	elseif how == 7 then -- CRUSHING
		local ck <const> = CRUSH_THING_KEY[low_noart]
		if ck then
			return lang.t("nh.death.crushed_thing", { thing = death_noun(ck, k, cur, nh) })
		end
		return lang.t("nh.death.crushed_by", { killer = localize_killer_entity(k, cur) })
	elseif how == 1 then -- CHOKING
		local mk <const> = CHOKING_MEAL_KEY[low_noart]
		if mk then
			return lang.t("nh.death.choked_on", { killer = death_noun(mk, k, cur, nh) })
		end
		return lang.t("nh.death.choked_on", { killer = (cur == "english") and k or L.item(k) })
	elseif how == 2 then -- POISONING
		local pk <const> = POISON_ITEM_KEY[low_noart]
		if pk then
			return lang.t("nh.death.poisoned_item", { item = death_noun(pk, k, cur, nh) })
		end
		if string_find(low, "corpse", 1, true) or string_find(low, "potion", 1, true)
			or string_find(low, "dart", 1, true) or string_find(low, "arrow", 1, true) then
			return lang.t("nh.death.poisoned_item", { item = (cur == "english") and k or L.item(k) })
		end
		return lang.t("nh.death.poisoned_by", { killer = localize_killer_entity(k, cur) })
	elseif how == 8 then -- STONING
		if string_find(low, "corpse", 1, true) or string_find(low, "egg", 1, true) then
			return lang.t("nh.death.petrified_touch", { item = (cur == "english") and k or L.item(k) })
		end
		return lang.t("nh.death.petrified_by", { killer = localize_killer_entity(k, cur) })
	end

	-- Direct non-monster causes (how == 0 or how == nil)
	local dk <const> = DIRECT_DEATH_CAUSE_KEY[low_noart] or DIRECT_DEATH_CAUSE_KEY[low]
	if dk then
		return lang.t("nh.death.cause_plain", { cause = death_noun(dk, k, cur, nh) })
	end
	local ck0 <const> = CRUSH_THING_KEY[low_noart]
	if ck0 then
		return lang.t("nh.death.crushed_thing", { thing = death_noun(ck0, k, cur, nh) })
	end
	return nil
end

-- Translate death cause / endgame summary string for tombstone & ascension stele.
-- Preserves BOTH death mode AND killer across EN, ZH, and JA for killer-bearing modes
-- while respecting upstream action/terrain/event/monster grammar.
function L.death_cause(raw, how)
	local cur <const> = ensure_cache()
	local nh <const> = (cur ~= "english") and nh_tbl() or nil
	local s = trim(raw or "")

	local suffix = ""
	local base_s = string_match(s, "^(.-)%s+%(with the Amulet%)$")
	if base_s then
		s = trim(base_s)
		suffix = lang.t("nh.death.with_amulet")
	else
		base_s = string_match(s, "^(.-)%s+%(with a fake Amulet%)$")
		if base_s then
			s = trim(base_s)
			suffix = lang.t("nh.death.fake_amulet")
		else
			base_s = string_match(s, "^(.-)%s+%(in celestial disgrace%)$")
			if base_s then
				s = trim(base_s)
				suffix = lang.t("nh.death.disgrace")
			end
		end
	end

	local out = nil
	-- Always respect upstream hack.h enum game_end_types (`how`) FIRST so DIED (0) by a
	-- green slime / lava demon / poisonous corpse is NEVER misclassified as TURNED_SLIME (9) / DISSOLVED (6) / POISONING (2).
	if how ~= nil and how >= 1 and how <= 15 and HOW_DEATH_KEY[how] then
		local kk <const> = HOW_KILLER_KEY[how]
		if kk and s ~= "" then
			local k_clean <const> = trim(strip_killer_verb_prefix(s))
			if k_clean ~= "" and not GENERIC_HOW_KILLER[string_lower(k_clean)] then
				out = format_structured_cause(how, k_clean, cur, nh)
			end
		end
		if not out then
			out = lang.t(HOW_DEATH_KEY[how])
		end
	elseif s ~= "" then
		local m_k = string_match(s, "^killed by (.+)$")
		local m_p = not m_k and string_match(s, "^poisoned by (.+)$")
		local m_c = not m_k and not m_p and string_match(s, "^choked on (.+)$")
		local m_st = not m_k and not m_p and not m_c and string_match(s, "^petrified by (.+)$")
		local m_b = not m_k and not m_p and not m_c and not m_st and string_match(s, "^burned by (.+)$")
		local m_cr = not m_k and not m_p and not m_c and not m_st and not m_b and string_match(s, "^crushed by (.+)$")
		local m_dr_in = not m_k and not m_p and not m_c and not m_st and not m_b and not m_cr and string_match(s, "^drowned in (.+)$")
		local m_dr_by = not m_k and not m_p and not m_c and not m_st and not m_b and not m_cr and not m_dr_in and string_match(s, "^drowned by (.+)$")
		if m_k then
			out = format_structured_cause(0, m_k, cur, nh)
				or lang.t("nh.death.killed_by", { killer = localize_killer_entity(m_k, cur) })
		elseif m_p then
			out = format_structured_cause(2, m_p, cur, nh)
		elseif m_c then
			out = format_structured_cause(1, m_c, cur, nh)
		elseif m_st then
			out = format_structured_cause(8, m_st, cur, nh)
		elseif m_b then
			out = format_structured_cause(5, m_b, cur, nh)
		elseif m_cr then
			out = format_structured_cause(7, m_cr, cur, nh)
		elseif m_dr_in then
			out = format_structured_cause(4, m_dr_in, cur, nh)
		elseif m_dr_by then
			out = format_structured_cause(4, m_dr_by, cur, nh)
		elseif how == 0 then
			-- Explicit DIED (0): check structured non-monster causes first, otherwise treat `s` as killer entity!
			if s == "died" then
				out = lang.t("nh.death.died")
			elseif string_match(s, "^turned into ") then
				out = lang.t("nh.death.slimed")
			elseif string_match(s, "^turned to stone") then
				out = lang.t("nh.death.petrified")
			elseif string_match(s, "^fell into lava") or string_match(s, "^dissolved in ") then
				out = lang.t("nh.death.dissolved")
			elseif string_match(s, "^drowned in ") or s == "drowning" then
				out = lang.t("nh.death.drowned")
			elseif s == "starvation" then
				out = lang.t("nh.death.starved")
			else
				out = format_structured_cause(0, s, cur, nh)
				if not out then
					if cur == "english" and (string_match(s, "^zapped ") or string_match(s, "^fell ")
						or string_match(s, "^caught ") or string_match(s, "^shot ") or string_match(s, "^killed ")) then
						out = s
					else
						out = lang.t("nh.death.killed_by", { killer = localize_killer_entity(s, cur) })
					end
				end
			end
		elseif cur == "english" then
			out = s
		else
			-- how == nil (e.g. topten / overview prose string without numeric code)
			out = format_structured_cause(nil, s, cur, nh)
			if not out then
				if string_match(s, "^quit") then
					out = lang.t("nh.death.quit")
				elseif string_match(s, "^ascended") then
					out = lang.t("nh.death.ascended")
				elseif string_match(s, "^escaped") then
					out = lang.t("nh.death.escaped")
				elseif string_match(s, "^starved") or s == "starvation" then
					out = lang.t("nh.death.starved")
				elseif string_match(s, "^drowned") or s == "drowning" then
					out = lang.t("nh.death.drowned")
				elseif string_match(s, "^petrified") or string_match(s, "^turned to stone") then
					out = lang.t("nh.death.petrified")
				elseif string_match(s, "^turned into green slime") or string_match(s, "^turned to slime") then
					out = lang.t("nh.death.slimed")
				elseif string_match(s, "^choked") then
					out = lang.t("nh.death.choked")
				elseif string_match(s, "^poisoned") then
					out = lang.t("nh.death.poisoned")
				elseif string_match(s, "^burned") then
					out = lang.t("nh.death.burned")
				elseif string_match(s, "^dissolved") or string_match(s, "^fell into lava") then
					out = lang.t("nh.death.dissolved")
				elseif string_match(s, "^crushed") then
					out = lang.t("nh.death.crushed")
				else
					out = L.message(s, false)
				end
			end
		end
	elseif how ~= nil and HOW_DEATH_KEY[how] then
		out = lang.t(HOW_DEATH_KEY[how])
	end

	return (out or s) .. suffix
end

return L
