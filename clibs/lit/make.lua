local lm = require "luamake"
local platform = require "bee.platform"

lm.rootdir = lm.basedir

local function shdc_plat()
	if lm.os == "windows" then
		return "win32"
	end
	if lm.os == "linux" then
		return platform.Arch == "arm64" and "linux_arm64" or "linux"
	end
	if lm.os == "macos" then
		return platform.Arch == "arm64" and "osx_arm64" or "osx"
	end
	return "unknown"
end

local function shader_lang()
	local plat = lm.platform
	if plat == "msvc" or plat == "clang-cl" or plat == "mingw" then
		return "hlsl4"
	end
	if plat == "macos" then
		return "metal_macos"
	end
	if plat == "emcc" then
		return "wgsl"
	end
	if plat == "linux" then
		return "glsl430"
	end
	return "unknown"
end

local shdc_name = lm.os == "windows" and "sokol-shdc.exe" or "sokol-shdc"
local shdc = tostring(lm.basedir / "3rd/soluna/bin/sokol-tools-bin/bin" / shdc_plat() / shdc_name)

lm:runlua "lit_shader" {
	script = lm.basedir / "3rd/soluna/clibs/soluna/shader2c.lua",
	inputs = lm.basedir / "clibs/lit/lit.glsl",
	outputs = lm.basedir / lm.builddir / "lit.glsl.h",
	args = {
		shdc,
		"$in",
		"$out",
		shader_lang(),
	},
}

lm:dll "extlua_lit" {
	objdeps = { "lit_shader" },
	sources = {
		"3rd/soluna/extlua/extlua.c",
		"3rd/soluna/extlua/materialapi.c",
		"clibs/lit/lit.c",
	},
	includes = {
		"3rd/soluna/3rd/lua",
		"3rd/soluna/3rd",
		"3rd/soluna/extlua",
		lm.builddir,
	},
	emcc = {
		flags = { "-pthread", "-fPIC", "-fwasm-exceptions" },
		ldflags = { "-pthread", "-fwasm-exceptions" },
	},
}
