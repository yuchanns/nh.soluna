-- On-demand language & bundled-font manager (cloudwu/deepfuture style).
-- Boot loads ONLY setting.dl, english.dl, and the Latin pixel boot font; non-English
-- catalogs and per-language font packs stream strictly on demand without missing-glyph boxes.
local error <const> = error
local io_open <const> = io.open
local os_getenv <const> = os.getenv
local pairs <const> = pairs
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local string_sub <const> = string.sub
local string_unpack <const> = string.unpack
local table_create <const> = table.create
local tostring <const> = tostring
local type <const> = type

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local font <const> = require "soluna.font"
local lfs <const> = require "soluna.lfs"
local soluna <const> = require "soluna"
local localization <const> = require "core.localization"
local S <const> = require "ui.signal"

global <const> none

local lang <const> = {}

local DATA = {}
local ENC_DATA <const> = {}
local QUEST_DATA <const> = {}
local MSG_DATA <const> = {}
local CURRENT = "english"
local ROOT_DIR = nil
local IMPORTED_FILES <const> = {}
local FILE_RANGES <const> = {}
local FONT_IDS <const> = {}
local MONO_IDS <const> = {}
local FONT_RANGES <const> = {}
local LOADED_FONTS <const> = {}
local LOADED_FONT_SET <const> = {}
local FONT_VER = 0
local current_sig <const>, set_current_sig <const> = S.signal("english")
local font_ver_sig <const>, set_font_ver_sig <const> = S.signal(0)

local function push_cp_range(ranges, n, s, e)
	if s > e then
		return n
	end
	if n >= 2 and s <= ranges[n] + 1 then
		if e > ranges[n] then
			ranges[n] = e
		end
		return n
	end
	ranges[n + 1] = s
	ranges[n + 2] = e
	return n + 2
end

-- Parse TrueType cmap (format 12 UCS-4 or format 4 BMP) once on font import so
-- cross-language fallback knows exact glyph coverage with zero C/Soluna edits.
local function parse_ttf_cmap(data)
	if type(data) ~= "string" or #data < 12 then
		return nil
	end
	local num_tables <const> = string_unpack(">H", data, 5)
	if 12 + num_tables * 16 > #data then
		return nil
	end
	local cmap_off = nil
	for i = 0, num_tables - 1 do
		local pos <const> = 13 + i * 16
		if string_sub(data, pos, pos + 3) == "cmap" then
			cmap_off = string_unpack(">I4", data, pos + 8)
			break
		end
	end
	if not cmap_off or cmap_off + 4 > #data then
		return nil
	end
	local cmap_pos <const> = cmap_off + 1
	local nsub <const> = string_unpack(">H", data, cmap_pos + 2)
	if cmap_off + 4 + nsub * 8 > #data then
		return nil
	end

	local best_sub, best_fmt, best_prio = nil, nil, 0
	for i = 0, nsub - 1 do
		local rpos <const> = cmap_pos + 4 + i * 8
		local pid <const>, eid <const>, rel <const> = string_unpack(">HHI4", data, rpos)
		local sub <const> = cmap_pos + rel
		if sub + 1 >= 1 and sub + 1 <= #data then
			local fmt <const> = string_unpack(">H", data, sub)
			local prio = 0
			if fmt == 12 and ((pid == 3 and eid == 10) or (pid == 0 and eid == 4)) then
				prio = 4
			elseif fmt == 4 and (pid == 3 and eid == 1) then
				prio = 3
			elseif fmt == 4 and pid == 0 then
				prio = 2
			end
			if prio > best_prio then
				best_prio = prio
				best_sub = sub
				best_fmt = fmt
			end
		end
	end
	if not best_sub then
		return nil
	end

	local ranges <const> = table_create(256, 0)
	local n = 0
	if best_fmt == 12 then
		if best_sub + 15 > #data then
			return nil
		end
		local ngrp <const> = string_unpack(">I4", data, best_sub + 12)
		for g = 0, ngrp - 1 do
			local gpos <const> = best_sub + 16 + g * 12
			if gpos + 11 > #data then break end
			local sc <const>, ec <const> = string_unpack(">I4I4", data, gpos)
			n = push_cp_range(ranges, n, sc, ec)
		end
		return n > 0 and ranges or nil
	end

	if best_fmt == 4 then
		if best_sub + 13 > #data then
			return nil
		end
		local seg2 <const> = string_unpack(">H", data, best_sub + 6)
		local segc <const> = seg2 // 2
		local end_pos <const> = best_sub + 14
		local start_pos <const> = end_pos + seg2 + 2
		local delta_pos <const> = start_pos + seg2
		local range_pos <const> = delta_pos + seg2
		if range_pos + seg2 - 1 > #data then
			return nil
		end
		for s = 0, segc - 1 do
			local off <const> = s * 2
			local ec <const> = string_unpack(">H", data, end_pos + off)
			local sc <const> = string_unpack(">H", data, start_pos + off)
			if sc == 0xFFFF then break end
			local delta <const> = string_unpack(">h", data, delta_pos + off)
			local ro <const> = string_unpack(">H", data, range_pos + off)
			if ro == 0 then
				local zero_cp <const> = (-delta) & 0xFFFF
				if zero_cp >= sc and zero_cp <= ec then
					n = push_cp_range(ranges, n, sc, zero_cp - 1)
					n = push_cp_range(ranges, n, zero_cp + 1, ec)
				else
					n = push_cp_range(ranges, n, sc, ec)
				end
			else
				local base <const> = range_pos + off + ro
				for cp = sc, ec do
					local gpos <const> = base + (cp - sc) * 2
					if gpos + 1 <= #data then
						local gid <const> = string_unpack(">H", data, gpos)
						if gid ~= 0 and ((gid + delta) & 0xFFFF) ~= 0 then
							n = push_cp_range(ranges, n, cp, cp)
						end
					end
				end
			end
		end
		return n > 0 and ranges or nil
	end
	return nil
end

local function has_cp_in_ranges(ranges, cp)
	local hi = #ranges // 2
	local lo = 1
	while lo <= hi do
		local mid <const> = (lo + hi) // 2
		local idx <const> = mid * 2 - 1
		local s <const> = ranges[idx]
		if cp < s then
			hi = mid - 1
		elseif cp > ranges[idx + 1] then
			lo = mid + 1
		else
			return true
		end
	end
	return false
end

local function register_loaded_font(id, path)
	if not id or id <= 0 then
		return
	end
	if path and FILE_RANGES[path] and not FONT_RANGES[id] then
		FONT_RANGES[id] = FILE_RANGES[path]
	end
	if not LOADED_FONT_SET[id] then
		LOADED_FONT_SET[id] = true
		LOADED_FONTS[#LOADED_FONTS + 1] = id
		FONT_VER = FONT_VER + 1
		set_font_ver_sig(FONT_VER)
	end
end

local function merge_table(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" and type(dst[k]) == "table" then
			merge_table(dst[k], v)
		else
			dst[k] = v
		end
	end
end

local function load_raw(rel_path)
	if soluna.platform == "wasm" then
		local abs <const> = (string_sub(rel_path, 1, 1) == "/") and rel_path or ("/" .. rel_path)
		local data = file.load(abs)
		if data and #data > 0 then
			return data
		end
		return file.load(rel_path)
	end
	local data = file.load(rel_path)
	if data and #data > 0 then
		return data
	end
	if ROOT_DIR then
		local f <close> = io_open(ROOT_DIR .. "/" .. rel_path, "rb")
		if f then
			return f:read "a"
		end
	end
	return nil
end

local function fetch_font_id(names)
	if type(names) == "table" then
		for i = 1, #names do
			local name <const> = names[i]
			local id <const> = font.name(name)
			if id then
				return id, name
			end
		end
	elseif type(names) == "string" then
		local id <const> = font.name(names)
		if id then
			return id, names
		end
	end
	return nil, nil
end

local function try_import_font(path)
	if IMPORTED_FILES[path] then
		return
	end
	local data <const> = load_raw(path)
	if data and #data > 0 then
		font.import(data)
		IMPORTED_FILES[path] = true
		local ok <const>, ranges <const> = pcall(parse_ttf_cmap, data)
		if ok and ranges then
			FILE_RANGES[path] = ranges
		end
	end
end

local function load_bundled_font(fontfile, fontnames)
	local id, name = fetch_font_id(fontnames)
	if id then
		if type(fontfile) == "string" then
			register_loaded_font(id, fontfile)
		elseif type(fontfile) == "table" then
			for i = 1, #fontfile do
				if FILE_RANGES[fontfile[i]] then
					register_loaded_font(id, fontfile[i])
					break
				end
			end
			register_loaded_font(id, nil)
		else
			register_loaded_font(id, nil)
		end
		return id, name
	end
	if type(fontfile) == "table" then
		for i = 1, #fontfile do
			try_import_font(fontfile[i])
			id, name = fetch_font_id(fontnames)
			if id then
				register_loaded_font(id, fontfile[i])
				return id, name
			end
		end
	elseif type(fontfile) == "string" then
		try_import_font(fontfile)
		id, name = fetch_font_id(fontnames)
		if id then
			register_loaded_font(id, fontfile)
			return id, name
		end
	end
	return nil, nil
end

local function load_catalog(name)
	if DATA[name] then
		return true
	end
	local raw <const> = load_raw("localization/" .. name .. ".dl")
	if not raw then
		return false
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" or type(parsed[name]) ~= "table" then
		print("[nh.soluna] Failed to parse localization/" .. name .. ".dl: " .. tostring(parsed))
		return false
	end
	merge_table(DATA, parsed)
	return DATA[name] ~= nil
end

local LOCALE_ENV_VARS <const> = { "LC_ALL", "LC_MESSAGES", "LANGUAGE", "LANG" }

local function is_posix_c_locale(raw)
	if type(raw) ~= "string" then
		return true
	end
	local s <const> = raw:match("^%s*(.-)%s*$"):lower()
	return s == "" or s == "c" or s == "posix" or s:find("^c%.") ~= nil or s:find("^posix%.") ~= nil
end

local function match_locale_tag(raw)
	if type(raw) ~= "string" or raw == "" then
		return nil
	end
	for part in raw:gmatch("[^:,;]+") do
		local tag <const> = part:match("^%s*(.-)%s*$"):lower()
		local sub <const> = tag:match("^[a-z]+")
		if sub == "zh" then
			return "schinese"
		elseif sub == "ja" then
			return "japanese"
		elseif sub == "en" then
			return "english"
		end
	end
	return nil
end

function lang.resolve_locale(raw)
	return match_locale_tag(raw) or "english"
end

-- Detects native OS locale at startup from POSIX env vars.
-- Returns (lang_name, resolved_from_env): when false on macOS/Windows (GUI launch with no
-- POSIX locale env vars), app.lua queries ext.nh.system_locale() once before create_ready.
local function detect_system_lang()
	if soluna.platform == "wasm" then
		return "english", true
	end
	for i = 1, #LOCALE_ENV_VARS do
		local name <const> = LOCALE_ENV_VARS[i]
		local val <const> = os_getenv(name)
		if type(val) == "string" and val ~= "" then
			if is_posix_c_locale(val) then
				if name == "LANG" then
					break
				end
				return "english", true
			end
			return match_locale_tag(val) or "english", true
		end
	end
	return "english", false
end

function lang.init(initial_lang)
	if soluna.platform ~= "wasm" and lfs and lfs.realpath then
		local ok, real = pcall(lfs.realpath, ".")
		if ok and real then
			ROOT_DIR = real
		end
	end

	DATA = {}
	local setting_raw <const> = load_raw("localization/setting.dl")
	if not setting_raw then
		error("Missing localization catalog: localization/setting.dl")
	end
	merge_table(DATA, datalist.parse(setting_raw))

	if not load_catalog("english") then
		error("Missing localization catalog: localization/english.dl")
	end
	local en_cfg <const> = DATA.setting.english
	local boot_file <const> = en_cfg.monofile or en_cfg.fontfile
	local boot_names <const> = en_cfg.mono or en_cfg.font
	local mono_id <const> = load_bundled_font(boot_file, boot_names)
	if not mono_id then
		error("Missing bundled boot font: " .. tostring(boot_file))
	end
	FONT_IDS.mono = mono_id
	FONT_IDS.english = mono_id
	MONO_IDS.english = mono_id

	CURRENT = "english"
	localization.load(DATA.english)
	set_current_sig("english")

	-- Prefer explicit config (settings.lang / Web ?lang= or browser detect), else OS locale.
	-- Activate synchronously when local pack exists (native), or return pending for async Web load
	-- without emitting an intermediate English title that would overwrite the Web shell title.
	local requested, resolved
	if initial_lang ~= nil and initial_lang ~= "" then
		requested = (DATA.setting and DATA.setting[initial_lang]) and initial_lang or "english"
		resolved = true
	else
		requested, resolved = detect_system_lang()
	end
	if requested ~= "english" and DATA.setting and DATA.setting[requested] then
		if lang.load_pack(requested) then
			lang.switch(requested)
			return nil, true
		end
		return requested, true
	end
	lang.apply_title()
	return nil, resolved
end

function lang.apply_title()
	local title <const> = localization.convert "app.title"
	if soluna.platform == "wasm" then
		print("[APP-TITLE] " .. title)
		return
	end
	soluna.set_window_title(soluna.settings().debug == true and (title .. " [DEBUG]") or title)
end

lang.current = current_sig

function lang.toggle_target()
	local order <const> = DATA.setting and DATA.setting.order
	if type(order) == "table" and #order > 0 then
		for i = 1, #order do
			if order[i] == CURRENT then
				return order[(i % #order) + 1]
			end
		end
		return order[1]
	end
	return CURRENT == "schinese" and "english" or "schinese"
end

function lang.short_label(name)
	local key <const> = name or current_sig()
	local cfg <const> = DATA.setting and DATA.setting[key]
	if cfg and type(cfg.short) == "string" then
		return cfg.short
	end
	return key
end

function lang.mono_font_id(name)
	local key <const> = name or current_sig()
	local _ <const> = font_ver_sig()
	return MONO_IDS[key] or FONT_IDS.mono
end

function lang.ui_font_id(name)
	local key <const> = name or current_sig()
	local _ <const> = font_ver_sig()
	local cached <const> = FONT_IDS[key]
	if cached then
		return cached, true
	end
	return FONT_IDS.mono, false
end

function lang.loaded_fonts()
	local _ <const> = font_ver_sig()
	return LOADED_FONTS
end

function lang.font_has_glyph(font_id, cp)
	if not cp or cp <= 32 then
		return true
	end
	local ranges <const> = FONT_RANGES[font_id]
	if not ranges then
		return true
	end
	return has_cp_in_ranges(ranges, cp)
end

-- Suggest an unloaded language pack that likely covers an unrenderable CJK/Kana codepoint.
-- Never prefetches: only queried on demand when a user types or displays a missing glyph.
function lang.suggest_font_pack(cp)
	if not cp or cp < 0x2E80 then
		return nil
	end
	if (cp >= 0x3040 and cp <= 0x30FF) or (cp >= 0x31F0 and cp <= 0x31FF) or (cp >= 0xFF65 and cp <= 0xFF9F) then
		return (not lang.is_ready("japanese")) and "japanese" or nil
	end
	if (cp >= 0x2E80 and cp <= 0x2FDF) or (cp >= 0x3000 and cp <= 0x303F)
		or (cp >= 0x3400 and cp <= 0x4DBF) or (cp >= 0x4E00 and cp <= 0x9FFF)
		or (cp >= 0xF900 and cp <= 0xFAFF) or (cp >= 0xFF00 and cp <= 0xFF60) then
		if not lang.is_ready("schinese") then
			return "schinese"
		end
		if not lang.is_ready("japanese") then
			return "japanese"
		end
	end
	return nil
end

function lang.is_ready(name)
	local key <const> = name or current_sig()
	return DATA[key] ~= nil and FONT_IDS[key] ~= nil
end

function lang.load_pack(name)
	if lang.is_ready(name) then
		return true
	end
	local cfg <const> = DATA.setting and DATA.setting[name]
	if not cfg then
		return false
	end
	if not load_catalog(name) then
		return false
	end
	if not FONT_IDS[name] then
		local id <const> = load_bundled_font(cfg.fontfile, cfg.font)
		if not id then
			return false
		end
		FONT_IDS[name] = id
	end
	if not MONO_IDS[name] then
		local mid <const> = (cfg.monofile and cfg.mono) and load_bundled_font(cfg.monofile, cfg.mono) or FONT_IDS[name]
		MONO_IDS[name] = mid or FONT_IDS[name]
	end
	return true
end

function lang.switch(name)
	if not lang.is_ready(name) then
		return false
	end
	CURRENT = name
	localization.load(DATA[name])
	lang.apply_title()
	set_current_sig(name)
	return true
end

function lang.t(key, args)
	local _ <const> = current_sig()
	return localization.convert(key, args)
end

function lang.section(name)
	local cur <const> = current_sig()
	local cat <const> = DATA[cur]
	if cat and type(cat[name]) == "table" then
		return cat[name]
	end
	return nil
end

function lang.encyclopedia(name)
	local key <const> = name or current_sig()
	if key == "english" then
		return nil
	end
	local cached <const> = ENC_DATA[key]
	if cached ~= nil then
		return cached or nil
	end
	local raw <const> = load_raw("localization/encyclopedia_" .. key .. ".dl")
	if not raw then
		return nil
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" or type(parsed.encyclopedia) ~= "table" then
		print("[nh.soluna] Failed to parse localization/encyclopedia_" .. key .. ".dl: " .. tostring(parsed))
		ENC_DATA[key] = false
		return nil
	end
	ENC_DATA[key] = parsed.encyclopedia
	return parsed.encyclopedia
end

function lang.quest(name)
	local key <const> = name or current_sig()
	if key == "english" then
		return nil
	end
	local cached <const> = QUEST_DATA[key]
	if cached ~= nil then
		return cached or nil
	end
	local raw <const> = load_raw("localization/quest_" .. key .. ".dl")
	if not raw then
		return nil
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" or type(parsed.quest) ~= "table" then
		print("[nh.soluna] Failed to parse localization/quest_" .. key .. ".dl: " .. tostring(parsed))
		QUEST_DATA[key] = false
		return nil
	end
	QUEST_DATA[key] = parsed.quest
	return parsed.quest
end

function lang.messages(name)
	local key <const> = name or current_sig()
	if key == "english" then
		return nil
	end
	local cached <const> = MSG_DATA[key]
	if cached ~= nil then
		return cached or nil
	end
	local raw <const> = load_raw("localization/messages_" .. key .. ".dl")
	if not raw then
		return nil
	end
	local ok <const>, parsed <const> = pcall(datalist.parse, raw)
	if not ok or type(parsed) ~= "table" or type(parsed.messages) ~= "table" then
		print("[nh.soluna] Failed to parse localization/messages_" .. key .. ".dl: " .. tostring(parsed))
		MSG_DATA[key] = false
		return nil
	end
	MSG_DATA[key] = parsed.messages
	return parsed.messages
end

return lang
