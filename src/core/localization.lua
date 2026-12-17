-- Keyed text localization engine modeled after cloudwu/deepfuture:
-- supports static $(ref) cross-references and runtime ${key|default} interpolation.
local error <const> = error
local pairs <const> = pairs
local string_find <const> = string.find
local string_gmatch <const> = string.gmatch
local string_gsub <const> = string.gsub
local string_match <const> = string.match
local string_sub <const> = string.sub
local tointeger <const> = math.tointeger
local tostring <const> = tostring
local type <const> = type

global <const> none

local localization <const> = {}
local TEXT = {}
local CURRENT_ARGS = nil

local function subtext_static(bracket_tag)
	local key <const> = string_sub(bracket_tag, 2, -2)
	local val <const> = TEXT[key]
	if type(val) == "string" then
		TEXT[key] = nil
		local resolved <const> = string_gsub(val, "$(%b())", subtext_static)
		TEXT[key] = resolved
		return resolved
	end
	return key
end

local function subtext_runtime(tag)
	local key <const> = string_sub(tag, 2, -2)
	local val <const> = TEXT[key]
	return type(val) == "string" and val or key
end

local function subargs(tag)
	local inner = string_sub(tag, 2, -2)
	local <const> realtag, def = string_match(inner, "(.-)|(.*)")
	if realtag then
		inner = realtag
	end
	local tbl = CURRENT_ARGS
	if type(tbl) ~= "table" then
		return def or inner
	end
	for k in string_gmatch(inner, "[^.]+") do
		local key <const> = tointeger(k) or k
		local subtbl <const> = tbl[key]
		if subtbl == nil then
			return def or inner
		end
		tbl = subtbl
	end
	return tostring(tbl)
end

function localization.load(source)
	TEXT = {}
	if type(source) ~= "table" then
		return
	end
	for k, v in pairs(source) do
		TEXT[k] = v
	end
	for k, v in pairs(source) do
		if type(v) == "string" and string_find(v, "$(", 1, true) then
			TEXT[k] = string_gsub(v, "$(%b())", subtext_static)
		end
	end
end

function localization.convert(str, args)
	local t = TEXT[str]
	if t == nil then
		return str
	end
	if type(t) ~= "string" then
		return tostring(t)
	end
	-- Fast path: plain localized strings allocate nothing.
	if not string_find(t, "$", 1, true) then
		return t
	end
	-- Expand any remaining catalog $(ref) references on the template itself FIRST,
	-- then substitute runtime ${key|default} arguments in a single pass so literal
	-- user values (e.g. "${name}1", "$(app.title)") are never re-expanded.
	if string_find(t, "$(", 1, true) then
		local depth = 0
		repeat
			local next_t <const> = string_gsub(t, "$(%b())", subtext_runtime)
			depth = depth + 1
			if depth > 64 then
				error("Too deep localization replacement: " .. t)
			end
			if next_t == t then
				break
			end
			t = next_t
		until not string_find(t, "$(", 1, true)
	end
	if string_find(t, "${", 1, true) then
		CURRENT_ARGS = args
		t = string_gsub(t, "$(%b{})", subargs)
		CURRENT_ARGS = nil
	end
	return t
end

return localization
