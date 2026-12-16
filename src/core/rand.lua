-- Fast deterministic 64-bit SplitMix64 integer hashing and zero-allocation PRNG.
local math_floor <const> = math.floor

global <const> none

local INV_2_53 <const> = 1.0 / 9007199254740992.0

local function mix64(z)
	z = z + 0x9e3779b97f4a7c15
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
end

local function hash_xy(seed, x, y, stream)
	local ix <const> = math_floor(x * 16 + 0.5)
	local iy <const> = math_floor(y * 16 + 0.5)
	local h = seed ~ (stream * 0x9e3779b97f4a7c15)
	h = mix64(h ~ (ix * 0xbf58476d1ce4e5b9))
	return mix64(h ~ (iy * 0x94d049bb133111eb))
end

local function u32(seed, x, y, stream)
	return hash_xy(seed, x, y, stream) & 0xffffffff
end

local function next_float(state)
	local s <const> = mix64(state)
	return s, (s >> 11) * INV_2_53
end

local function uniform(state, a, b)
	local s <const> = mix64(state)
	return s, a + (b - a) * ((s >> 11) * INV_2_53)
end

local function choice(state, list)
	local s <const> = mix64(state)
	return s, list[((s >> 16) & 0x7fffffff) % #list + 1]
end

return {
	mix64 = mix64,
	hash_xy = hash_xy,
	u32 = u32,
	next_float = next_float,
	uniform = uniform,
	choice = choice,
}
