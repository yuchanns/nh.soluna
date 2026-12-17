-- 24-hour lighting and scenic fog preset loader and zero-allocation interpolator.
local error <const> = error
local math_abs <const> = math.abs
local math_sqrt <const> = math.sqrt
local require <const> = require

local datalist <const> = require "soluna.datalist"
local file <const> = require "soluna.file"
local soluna <const> = require "soluna"

global <const> none

local tod <const> = {}

local function lerp(a, b, t)
	return a + (b - a) * t
end

local function lerp3(dst, a, b, t)
	dst[1] = a[1] + (b[1] - a[1]) * t
	dst[2] = a[2] + (b[2] - a[2]) * t
	dst[3] = a[3] + (b[3] - a[3]) * t
end

function tod.load()
	local prefix <const> = (soluna.platform == "wasm") and "/" or ""
	local path <const> = prefix .. "asset/world/tod.dl"
	local raw <const> = file.load(path)
	if not raw then
		error("Missing lighting preset file: " .. path)
	end
	return datalist.parse(raw)
end

function tod.new_state()
	return {
		sun = { 0, 0, 1 },
		lit = { 1, 1, 1 },
		shade = { 1, 1, 1 },
		sh_tint = { 1, 1, 1 },
		gain = { 1, 1, 1 },
		lift = { 0, 0, 0 },
		sh_str = 0.68,
		lamp_g = 0.02,
		win_g = 0.01,
		emi = 0.72,
		bloom = 0.10,
		expo = 1.13,
		sat = 1.02,
		vig = 0.04,
		bg_lum = 1.0,
		fog_day = 1.0,
		fog_dusk = 0.0,
	}
end

function tod.cycle(data, hour)
	local presets <const> = data.presets
	for i = 1, #presets do
		if math_abs(hour - presets[i]) < 0.05 then
			return presets[i % #presets + 1]
		end
	end
	return presets[1]
end

function tod.preset_count(data)
	return (data and data.presets) and #data.presets or 0
end

function tod.preset_hour(data, idx)
	local presets <const> = data and data.presets
	if not presets or #presets == 0 then
		return 18.5
	end
	local n <const> = #presets
	return presets[((idx - 1) % n) + 1]
end

function tod.nearest_preset(data, hour)
	local presets <const> = data and data.presets
	if not presets or #presets == 0 then
		return 1
	end
	local best_i = 1
	local best_d = 24.0
	local h <const> = hour % 24.0
	for i = 1, #presets do
		local d = math_abs(h - presets[i])
		if d > 12.0 then
			d = 24.0 - d
		end
		if d < best_d then
			best_d = d
			best_i = i
		end
	end
	return best_i
end

function tod.eval(data, h, out)
	h = h % 24
	local keys <const> = data.keys
	local n <const> = #keys
	for i = 1, n do
		local a <const> = keys[i]
		local b <const> = keys[i % n + 1]
		local h0 = a.h
		local h1 = b.h
		if h1 <= h0 then h1 = h1 + 24 end
		local hh = h
		if hh < h0 then hh = hh + 24 end
		if hh >= h0 and hh < h1 then
			local t <const> = (hh - h0) / (h1 - h0)
			lerp3(out.sun, a.sun, b.sun, t)
			local s <const> = out.sun
			local len <const> = math_sqrt(s[1] * s[1] + s[2] * s[2] + s[3] * s[3])
			s[1], s[2], s[3] = s[1] / len, s[2] / len, s[3] / len
			lerp3(out.lit, a.lit, b.lit, t)
			lerp3(out.shade, a.shade, b.shade, t)
			lerp3(out.sh_tint, a.sh_tint, b.sh_tint, t)
			lerp3(out.gain, a.gain, b.gain, t)
			lerp3(out.lift, a.lift, b.lift, t)
			out.sh_str = lerp(a.sh_str, b.sh_str, t)
			out.lamp_g = lerp(a.lamp_g, b.lamp_g, t)
			out.win_g = lerp(a.win_g, b.win_g, t)
			out.emi = lerp(a.emi, b.emi, t)
			out.bloom = lerp(a.bloom, b.bloom, t)
			out.expo = lerp(a.expo, b.expo, t)
			out.sat = lerp(a.sat, b.sat, t)
			out.vig = lerp(a.vig, b.vig, t)
			out.bg_lum = lerp(a.bg_lum, b.bg_lum, t)
			out.fog_day = lerp(a.fog_day, b.fog_day, t)
			out.fog_dusk = lerp(a.fog_dusk, b.fog_dusk, t)
			return out
		end
	end
	return out
end

return tod
