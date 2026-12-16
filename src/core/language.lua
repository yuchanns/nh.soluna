-- Language and unified bundled-font manager (cloudwu/deepfuture style).
-- Never loads OS system fonts: every platform (macOS/Linux/Windows/Web) uses
-- the repository's bundled TTF assets for identical glyph metrics and look.
local datalist = require "soluna.datalist"
local file = require "soluna.file"
local font = require "soluna.font"
local soluna = require "soluna"
local localization = require "core.localization"

global pairs, ipairs, type, error, print, tostring

local lang = {}

local DATA = {}
local CURRENT = "english"
local IMPORTED_FILES = {}
local FONT_IDS = {}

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

local function listify(v)
	if v == nil then
		return {}
	end
	if type(v) == "table" then
		return v
	end
	return { v }
end

local function fetch_font_id(names)
	for _, name in ipairs(listify(names)) do
		local id = font.name(name)
		if id then
			return id, name
		end
	end
	return nil, nil
end

local function load_bundled_font(fontfile, fontnames)
	local id, name = fetch_font_id(fontnames)
	if id then
		return id, name
	end
	for _, path in ipairs(listify(fontfile)) do
		if not IMPORTED_FILES[path] then
			local data = file.load(path)
			if (not data or #data == 0) and soluna.platform == "wasm" and path:sub(1, 1) ~= "/" then
				data = file.load("/" .. path)
			end
			if data and #data > 0 then
				font.import(data)
				IMPORTED_FILES[path] = true
			end
		end
		id, name = fetch_font_id(fontnames)
		if id then
			return id, name
		end
	end
	return nil, nil
end

function lang.init(initial_lang)
	DATA = {}
	for _, path in ipairs(CATALOG_FILES) do
		local raw = file.load(path)
		if not raw then
			error("Missing localization catalog: " .. path)
		end
		merge_table(DATA, datalist.parse(raw))
	end
	-- Always load the boot monospace font immediately (available on all platforms).
	local en_cfg = DATA.setting.english
	local mono_id = load_bundled_font(en_cfg.monofile, en_cfg.mono)
	if not mono_id then
		error("Missing bundled boot font: " .. tostring(en_cfg.monofile))
	end
	FONT_IDS.mono = mono_id
	FONT_IDS.english = mono_id

	-- On native platforms all bundled fonts are local; preload before libnh chdir().
	if soluna.platform ~= "wasm" and DATA.setting then
		for name, cfg in pairs(DATA.setting) do
			if not FONT_IDS[name] and cfg.fontfile and cfg.font then
				local fid = load_bundled_font(cfg.fontfile, cfg.font)
				if fid then
					FONT_IDS[name] = fid
				end
			end
		end
	end

	local target = initial_lang
	if not target or not DATA[target] then
		local settings = soluna.settings()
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
	name = name or CURRENT
	if FONT_IDS[name] then
		return FONT_IDS[name], true
	end
	local cfg = DATA.setting and DATA.setting[name]
	if cfg then
		local id = load_bundled_font(cfg.fontfile, cfg.font)
		if id then
			FONT_IDS[name] = id
			return id, true
		end
	end
	-- Fallback to boot monospace font while deferred CJK font is still downloading on Web.
	return FONT_IDS.mono, false
end

function lang.refresh_fonts(target_name)
	if target_name then
		if FONT_IDS[target_name] then
			return true
		end
		local cfg = DATA.setting and DATA.setting[target_name]
		if cfg and cfg.fontfile and cfg.font then
			local id = load_bundled_font(cfg.fontfile, cfg.font)
			if id then
				FONT_IDS[target_name] = id
				return true
			end
		end
		return false
	end
	local loaded_any = false
	for name, cfg in pairs(DATA.setting or {}) do
		if not FONT_IDS[name] and cfg.fontfile and cfg.font then
			local id = load_bundled_font(cfg.fontfile, cfg.font)
			if id then
				FONT_IDS[name] = id
				loaded_any = true
			end
		end
	end
	return loaded_any or (FONT_IDS[CURRENT] ~= nil)
end

function lang.font_ready(name)
	name = name or CURRENT
	if FONT_IDS[name] then
		return true
	end
	return lang.refresh_fonts()
end

function lang.font_file(name)
	name = name or CURRENT
	local cfg = DATA.setting and DATA.setting[name]
	return cfg and cfg.fontfile or nil
end

function lang.switch(name)
	if not DATA[name] then
		name = "english"
	end
	CURRENT = name
	localization.load(DATA[name])
	lang.refresh_fonts()
	soluna.set_window_title(localization.convert "app.title")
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
