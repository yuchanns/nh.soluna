local lm = require "luamake"
local fs = require "bee.filesystem"

lm:required_version "1.11"

local function detect_emcc()
	if lm.compiler == "emcc" then
		return true
	end
	return type(lm.cc) == "string" and lm.cc:find("emcc", 1, true) ~= nil
end

local osplat = (function()
	if lm.os == "windows" then
		if lm.compiler == "gcc" then
			return "mingw"
		end
		if lm.cc == "clang-cl" then
			return "clang-cl"
		end
		return "msvc"
	end
	return lm.os
end)()

local plat = detect_emcc() and "emcc" or osplat

lm.platform = plat
lm.basedir = lm:path "."
lm.fs_basedir = fs.path(tostring(lm.basedir))
lm.builddir = ("build/%s/%s"):format(plat, lm.mode)
lm.bindir = ("bin/%s/%s"):format(plat, lm.mode)

lm:conf {
	c = "c11",
	cxx = "c++20",
	flags = {
		lm.mode ~= "debug" and "-O2",
	},
	gcc = {
		defines = {
			"_POSIX_C_SOURCE=200809L",
			"_GNU_SOURCE",
		},
	},
	emcc = {
		c = "gnu11",
		flags = {
			"-pthread",
			"-fPIC",
			"-fwasm-exceptions",
		},
		ldflags = {
			"-pthread",
			"-fwasm-exceptions",
		},
		defines = {
			"_POSIX_C_SOURCE=200809L",
			"_GNU_SOURCE",
		},
	},
}

lm:import "clibs/soluna/make.lua"
lm:import "clibs/nh/make.lua"
lm:import "clibs/lit/make.lua"
lm:import "clibs/nhbridge/make.lua"

if lm.platform == "emcc" then
	lm:default { "soluna", "extlua_lit", "extlua_nh" }
else
	lm:default { "soluna", "nh", "nh_data", "nh_core", "extlua_lit", "extlua_nh" }
end
