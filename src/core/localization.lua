-- Keyed text localization engine modeled after cloudwu/deepfuture:
-- supports static $(ref) cross-references and runtime ${key|default} interpolation.
local tointeger = math.tointeger

global pairs, type, tostring, error

local localization = {}
local TEXT = {}

local function substitution(text)
	if type(text) ~= "string" then
		return text
	end
	local function subtext(bracket_tag)
		local key = bracket_tag:sub(2, -2)
		local convert = TEXT[key]
		if type(convert) == "string" then
			TEXT[key] = nil
			local resolved = substitution(convert)
			TEXT[key] = resolved
			return resolved
		end
		return key
	end
	return (text:gsub("$(%b())", subtext))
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
		if type(v) == "string" then
			TEXT[k] = substitution(v)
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
	local function subargs(tag)
		tag = tag:sub(2, -2)
		local realtag, def = tag:match "(.-)|(.*)"
		if realtag then
			tag = realtag
		end
		local tbl = args
		if type(tbl) ~= "table" then
			return def or tag
		end
		for k in tag:gmatch "[^.]+" do
			local key = tointeger(k) or k
			local subtbl = tbl[key]
			if subtbl == nil then
				return def or tag
			end
			tbl = subtbl
		end
		return tostring(tbl)
	end
	local function replacement(text)
		local s = text:gsub("$(%b{})", subargs)
		local function subtext(tag)
			local key = tag:sub(2, -2)
			local val = TEXT[key]
			return type(val) == "string" and val or key
		end
		return (s:gsub("$(%b())", subtext))
	end
	local depth = 0
	repeat
		local next_t = replacement(t)
		depth = depth + 1
		if depth > 64 then
			error("Too deep localization replacement: " .. t)
		end
		if next_t == t then
			break
		end
		t = next_t
	until not t:find "${[^}]*}"
	return t
end

return localization
