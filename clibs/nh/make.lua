local lm = require "luamake"

local nh_root = lm.basedir / "3rd/nh"

lm.rootdir = nh_root

local lua_defines = {}
if lm.platform == "emcc" then
	lua_defines[#lua_defines + 1] = "LUA_USE_POSIX"
elseif lm.os == "macos" then
	lua_defines[#lua_defines + 1] = "LUA_USE_MACOSX"
elseif lm.os == "linux" then
	lua_defines[#lua_defines + 1] = "LUA_USE_LINUX"
end

lm:source_set "nhlua_src" {
	sources = {
		"nhlua/lua/src/*.c",
		"!nhlua/lua/src/lua.c",
		"!nhlua/lua/src/luac.c",
	},
	defines = lua_defines,
	visibility = "hidden",
}

local nh_sources = {
	"src/*.c",
	"win/shim/winshim.c",
}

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
	nh_sources[#nh_sources + 1] = "sys/share/pcmain.c"
	nh_sources[#nh_sources + 1] = "sys/share/pcsys.c"
	nh_sources[#nh_sources + 1] = "sys/share/pctty.c"
	nh_sources[#nh_sources + 1] = "sys/share/pcunix.c"
	nh_sources[#nh_sources + 1] = "sys/share/pmatchregex.c"
	nh_defines[#nh_defines + 1] = "WIN32"
else
	nh_sources[#nh_sources + 1] = "sys/libnh/libnhmain.c"
	nh_sources[#nh_sources + 1] = "sys/share/ioctl.c"
	nh_sources[#nh_sources + 1] = "sys/share/unixtty.c"
	nh_sources[#nh_sources + 1] = "sys/unix/unixunix.c"
	nh_sources[#nh_sources + 1] = "sys/unix/unixres.c"
	nh_sources[#nh_sources + 1] = "sys/share/posixregex.c"
end

if lm.platform == "emcc" then
	nh_defines[#nh_defines + 1] = "CROSSCOMPILE"
	nh_defines[#nh_defines + 1] = "CROSSCOMPILE_TARGET"
	nh_defines[#nh_defines + 1] = "CROSS_TO_WASM"
end

lm:lib "nh" {
	deps = { "nhlua_src" },
	sources = nh_sources,
	includes = {
		"include",
		"nhlua/lua/src",
	},
	defines = nh_defines,
	flags = lm.os ~= "windows" and {
		"-fPIC",
	},
	visibility = "default",
}
