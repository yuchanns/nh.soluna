local lm = require "luamake"

lm.rootdir = lm.basedir

local rename_hdr = tostring(lm.basedir / "clibs/nhbridge/nhlua_rename.h")
local force_include = (lm.os == "windows" and lm.compiler == "msvc")
	and { "/FI" .. rename_hdr }
	or { "-include", rename_hdr }

local nh_defines = {
	"SHIM_GRAPHICS",
	"NOTTYGRAPHICS",
	"NOSHELL",
	"LIBNH",
	"DLB",
	"NOMAIL",
	"NONHUUID",
	'DEFAULT_WINDOW_SYS=\\"shim\\"',
	'HACKDIR=\\".\\"',
}

if lm.os == "windows" and lm.platform ~= "emcc" then
	nh_defines[#nh_defines + 1] = "WIN32"
end

if lm.platform == "emcc" then
	nh_defines[#nh_defines + 1] = "CROSSCOMPILE"
	nh_defines[#nh_defines + 1] = "CROSSCOMPILE_TARGET"
	nh_defines[#nh_defines + 1] = "CROSS_TO_WASM"
end

local pic_flags = lm.os ~= "windows" and { "-fPIC" } or {}
local win_uchar_flags = {}
if lm.os == "windows" and lm.platform ~= "emcc" then
	win_uchar_flags = (lm.compiler == "msvc") and { "/J" } or { "-funsigned-char" }
end
local nhcore_flags = {}
for i = 1, #pic_flags do nhcore_flags[#nhcore_flags + 1] = pic_flags[i] end
for i = 1, #win_uchar_flags do nhcore_flags[#nhcore_flags + 1] = win_uchar_flags[i] end
for i = 1, #force_include do nhcore_flags[#nhcore_flags + 1] = force_include[i] end

lm:source_set "nhcore_src" {
	sources = {
		"clibs/nhbridge/nh_runtime.c",
	},
	includes = {
		"3rd/nh/include",
		"3rd/nh/nhlua/lua/src",
		"clibs/nhbridge",
	},
	defines = nh_defines,
	flags = nhcore_flags,
	visibility = "hidden",
}

if lm.platform == "emcc" then
	lm:dll "extlua_nh" {
		deps = { "nhcore_src", "nh" },
		sources = {
			"3rd/soluna/extlua/extlua.c",
			"clibs/nhbridge/luanh.c",
		},
		includes = {
			"3rd/soluna/3rd/lua",
			"clibs/nhbridge",
		},
		emcc = {
			flags = { "-pthread", "-fPIC", "-fwasm-exceptions" },
			ldflags = { "-pthread", "-fwasm-exceptions" },
		},
	}
else
	-- Pure-C NetHack core DLL reloaded cleanly via dlopen/dlclose (LoadLibrary/FreeLibrary)
	-- between sessions so every new or resumed run starts with virgin NetHack static state.
	lm:dll "nh_core" {
		deps = { "nhcore_src", "nh" },
		macos = {
			links = { "m", "pthread" },
		},
		linux = {
			links = { "m", "pthread" },
		},
	}

	lm:dll "extlua_nh" {
		sources = {
			"3rd/soluna/extlua/extlua.c",
			"clibs/nhbridge/luanh.c",
		},
		includes = {
			"3rd/soluna/3rd/lua",
			"clibs/nhbridge",
		},
		defines = { "NH_DYNAMIC_CORE" },
		macos = {
			frameworks = { "CoreFoundation" },
		},
		linux = {
			links = { "dl" },
		},
	}
end
