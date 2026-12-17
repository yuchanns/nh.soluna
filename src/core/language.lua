-- On-demand language & bundled-font manager (cloudwu/deepfuture style).
-- Boot loads ONLY setting.dl, english.dl, and the Latin pixel boot font; non-English
-- catalogs and per-language font packs stream strictly on demand without missing-glyph boxes.
local error <const> = error
local io_open <const> = io.open
local pairs <const> = pairs
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local string_sub <const> = string.sub
local tostring <const> = tostring
local type <const> = type

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local font <const> = require "soluna.font"
local lfs <const> = require "soluna.lfs"
local soluna <const> = require "soluna"
local localization <const> = require "core.localization"

global <const> none

local lang <const> = {}

local DATA = {}
local CURRENT = "english"
local ROOT_DIR = nil
local IMPORTED_FILES <const> = {}
local FONT_IDS <const> = {}
local MONO_IDS <const> = {}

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
	end
end

local function load_bundled_font(fontfile, fontnames)
	local id, name = fetch_font_id(fontnames)
	if id then
		return id, name
	end
	if type(fontfile) == "table" then
		for i = 1, #fontfile do
			try_import_font(fontfile[i])
			id, name = fetch_font_id(fontnames)
			if id then
				return id, name
			end
		end
	elseif type(fontfile) == "string" then
		try_import_font(fontfile)
		id, name = fetch_font_id(fontnames)
		if id then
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
	local mono_id <const> = load_bundled_font(en_cfg.monofile, en_cfg.mono)
	if not mono_id then
		error("Missing bundled boot font: " .. tostring(en_cfg.monofile))
	end
	FONT_IDS.mono = mono_id
	FONT_IDS.english = mono_id
	MONO_IDS.english = mono_id

	CURRENT = "english"
	localization.load(DATA.english)
	lang.apply_title()

	-- If configured directly to a non-English language and assets exist locally (native), activate now;
	-- otherwise return the requested language so the caller can stream it on demand without showing boxes.
	local requested <const> = initial_lang or soluna.settings().lang or "english"
	if requested ~= "english" and DATA.setting and DATA.setting[requested] then
		if lang.load_pack(requested) then
			lang.switch(requested)
			return nil
		end
		return requested
	end
	return nil
end

function lang.apply_title()
	local title <const> = localization.convert "app.title"
	soluna.set_window_title(soluna.settings().debug == true and (title .. " [DEBUG]") or title)
end

function lang.current()
	return CURRENT
end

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
	local key <const> = name or CURRENT
	local cfg <const> = DATA.setting and DATA.setting[key]
	if cfg and type(cfg.short) == "string" then
		return cfg.short
	end
	return key
end

function lang.mono_font_id(name)
	local key <const> = name or CURRENT
	return MONO_IDS[key] or FONT_IDS.mono
end

function lang.ui_font_id(name)
	local key <const> = name or CURRENT
	local cached <const> = FONT_IDS[key]
	if cached then
		return cached, true
	end
	return FONT_IDS.mono, false
end

function lang.is_ready(name)
	local key <const> = name or CURRENT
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
	return true
end

function lang.t(key, args)
	return localization.convert(key, args)
end

return lang
