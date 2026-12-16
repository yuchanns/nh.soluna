-- Language and unified bundled-font manager (cloudwu/deepfuture style).
-- Never loads OS system fonts: every platform (macOS/Linux/Windows/Web) uses
-- the repository's bundled TTF assets for identical glyph metrics and look.
local error <const> = error
local pairs <const> = pairs
local require <const> = require
local string_sub <const> = string.sub
local tostring <const> = tostring
local type <const> = type

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local font <const> = require "soluna.font"
local soluna <const> = require "soluna"
local localization <const> = require "core.localization"

global <const> none

local lang <const> = {}

local DATA = {}
local CURRENT = "english"
local IMPORTED_FILES <const> = {}
local FONT_IDS <const> = {}

local CATALOG_FILES <const> = {
	"localization/setting.dl",
	"localization/english.dl",
	"localization/schinese.dl",
}

local function merge_table(dst, src)
	for k, v in pairs(src) do
		if type(v) == "table" and type(dst[k]) == "table" then
			merge_table(dst[k], v)
		else
			dst[k] = v
		end
	end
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
	local data = file.load(path)
	if (not data or #data == 0) and soluna.platform == "wasm" and string_sub(path, 1, 1) ~= "/" then
		data = file.load("/" .. path)
	end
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

function lang.init(initial_lang)
	DATA = {}
	for i = 1, #CATALOG_FILES do
		local path <const> = CATALOG_FILES[i]
		local raw <const> = file.load(path)
		if not raw then
			error("Missing localization catalog: " .. path)
		end
		merge_table(DATA, datalist.parse(raw))
	end
	local en_cfg <const> = DATA.setting.english
	local mono_id <const> = load_bundled_font(en_cfg.monofile, en_cfg.mono)
	if not mono_id then
		error("Missing bundled boot font: " .. tostring(en_cfg.monofile))
	end
	FONT_IDS.mono = mono_id
	FONT_IDS.english = mono_id

	-- On native platforms all bundled fonts are local; preload before libnh chdir().
	if soluna.platform ~= "wasm" and DATA.setting then
		for name, cfg in pairs(DATA.setting) do
			if not FONT_IDS[name] and cfg.fontfile and cfg.font then
				local fid <const> = load_bundled_font(cfg.fontfile, cfg.font)
				if fid then
					FONT_IDS[name] = fid
				end
			end
		end
	end

	local target = initial_lang
	if not target or not DATA[target] then
		local settings <const> = soluna.settings()
		target = settings.lang or "english"
	end
	if not DATA[target] then
		target = "english"
	end
	lang.switch(target)
end

function lang.current()
	return CURRENT
end

function lang.mono_font_id()
	return FONT_IDS.mono
end

function lang.ui_font_id(name)
	local key <const> = name or CURRENT
	local cached <const> = FONT_IDS[key]
	if cached then
		return cached, true
	end
	local cfg <const> = DATA.setting and DATA.setting[key]
	if cfg then
		local id <const> = load_bundled_font(cfg.fontfile, cfg.font)
		if id then
			FONT_IDS[key] = id
			return id, true
		end
	end
	return FONT_IDS.mono, false
end

function lang.refresh_fonts(target_name)
	if target_name then
		if FONT_IDS[target_name] then
			return true
		end
		local cfg <const> = DATA.setting and DATA.setting[target_name]
		if cfg and cfg.fontfile and cfg.font then
			local id <const> = load_bundled_font(cfg.fontfile, cfg.font)
			if id then
				FONT_IDS[target_name] = id
				return true
			end
		end
		return false
	end
	local loaded_any = false
	local setting <const> = DATA.setting
	if setting then
		for name, cfg in pairs(setting) do
			if not FONT_IDS[name] and cfg.fontfile and cfg.font then
				local id <const> = load_bundled_font(cfg.fontfile, cfg.font)
				if id then
					FONT_IDS[name] = id
					loaded_any = true
				end
			end
		end
	end
	return loaded_any or (FONT_IDS[CURRENT] ~= nil)
end

function lang.font_ready(name)
	local key <const> = name or CURRENT
	if FONT_IDS[key] then
		return true
	end
	return lang.refresh_fonts(key)
end

function lang.font_file(name)
	local key <const> = name or CURRENT
	local cfg <const> = DATA.setting and DATA.setting[key]
	return cfg and cfg.fontfile or nil
end

function lang.switch(name)
	local target <const> = DATA[name] and name or "english"
	CURRENT = target
	localization.load(DATA[target])
	lang.refresh_fonts()
	local settings <const> = soluna.settings()
	local is_debug <const> = settings.debug == true or settings.debug == "true" or settings.debug == "1"
	local title <const> = localization.convert "app.title"
	soluna.set_window_title(is_debug and (title .. " [DEBUG]") or title)
end

function lang.toggle()
	if CURRENT == "schinese" then
		lang.switch("english")
	else
		lang.switch("schinese")
	end
	return CURRENT
end

function lang.t(key, args)
	return localization.convert(key, args)
end

return lang
