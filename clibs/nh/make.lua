local lm = require "luamake"

local nh_root = lm.basedir / "3rd/nh"
local rename_hdr = tostring(lm.basedir / "clibs/nhbridge/nhlua_rename.h")
local force_include = (lm.os == "windows" and lm.compiler == "msvc")
	and { "/FI" .. rename_hdr }
	or { "-include", rename_hdr }

lm.rootdir = nh_root

local lua_defines = {}
if lm.platform == "emcc" then
	lua_defines[#lua_defines + 1] = "LUA_USE_POSIX"
elseif lm.os == "macos" then
	lua_defines[#lua_defines + 1] = "LUA_USE_MACOSX"
elseif lm.os == "linux" then
	lua_defines[#lua_defines + 1] = "LUA_USE_LINUX"
end

local pic_flags = lm.os ~= "windows" and { "-fPIC" } or {}
-- NetHack's Win32 fname_encode() passes raw `char` to `sprintf("%02X", *sp)`.
-- Compiling with unsigned char avoids signed-char 0xFFFFFFXX corruption/aliasing on UTF-8 names
-- (NetHack already defines `typedef signed char schar;` for explicit signed byte fields).
local win_uchar_flags = {}
if lm.os == "windows" and lm.platform ~= "emcc" then
	win_uchar_flags = (lm.compiler == "msvc") and { "/J" } or { "-funsigned-char" }
end
local function concat_flags(...)
	local out = {}
	for i = 1, select("#", ...) do
		local t = select(i, ...)
		if t then
			for j = 1, #t do
				out[#out + 1] = t[j]
			end
		end
	end
	return out
end

lm:source_set "nhlua_src" {
	sources = {
		"nhlua/lua/src/*.c",
		"!nhlua/lua/src/lua.c",
		"!nhlua/lua/src/luac.c",
	},
	defines = lua_defines,
	flags = concat_flags(pic_flags, force_include),
	visibility = "hidden",
}

local nh_sources = {
	"src/*.c",
}

local nh_defines = {
	"SHIM_GRAPHICS",
	"NOTTYGRAPHICS",
	"NOSHELL",
	"LIBNH",
	"DLB",
	"NOMAIL",
	"NONHUUID",
	"SND_LIB_VISSOUND",
	"SND_SPEECH",
	'DEFAULT_WINDOW_SYS=\\"shim\\"',
	'HACKDIR=\\".\\"',
	"exit=nhrt_nh_exit",
}

if lm.os == "windows" and lm.platform ~= "emcc" then
	nh_sources[#nh_sources + 1] = "sys/share/pcmain.c"
	nh_sources[#nh_sources + 1] = "sys/share/pcsys.c"
	nh_sources[#nh_sources + 1] = "sys/share/pctty.c"
	nh_sources[#nh_sources + 1] = "sys/share/pcunix.c"
	nh_sources[#nh_sources + 1] = "sys/share/pmatchregex.c"
	nh_defines[#nh_defines + 1] = "WIN32"
	nh_defines[#nh_defines + 1] = "main=nhmain"
else
	nh_sources[#nh_sources + 1] = "sys/unix/unixmain.c"
	nh_sources[#nh_sources + 1] = "sys/share/ioctl.c"
	nh_sources[#nh_sources + 1] = "sys/share/unixtty.c"
	nh_sources[#nh_sources + 1] = "sys/unix/unixunix.c"
	nh_sources[#nh_sources + 1] = "sys/unix/unixres.c"
	nh_sources[#nh_sources + 1] = "sys/share/posixregex.c"
	nh_defines[#nh_defines + 1] = "main=nhmain"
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
	flags = concat_flags(pic_flags, win_uchar_flags, force_include),
	visibility = "hidden",
}

if lm.platform ~= "emcc" then
	local util_links = lm.os ~= "windows" and { "m" } or nil

	lm:exe "nh_makedefs" {
		sources = {
			"util/makedefs.c",
			"src/monst.c",
			"src/objects.c",
			"src/date.c",
			"src/alloc.c",
			"util/panic.c",
			"src/hacklib.c",
		},
		includes = {
			"include",
			"util",
			"nhlua/lua/src",
		},
		defines = {
			"SHIM_GRAPHICS",
			"NOTTYGRAPHICS",
			"NOSHELL",
			"LIBNH",
			"DLB",
			"NOMAIL",
			"NONHUUID",
			'DEFAULT_WINDOW_SYS=\\"shim\\"',
			'HACKDIR=\\".\\"',
		},
		links = util_links,
	}

	lm:exe "nh_dlb" {
		sources = {
			"util/dlb_main.c",
			"src/dlb.c",
			"src/alloc.c",
			"util/panic.c",
			"src/hacklib.c",
		},
		includes = {
			"include",
			"util",
			"nhlua/lua/src",
		},
		defines = {
			"SHIM_GRAPHICS",
			"NOTTYGRAPHICS",
			"NOSHELL",
			"LIBNH",
			"DLB",
			"NOMAIL",
			"NONHUUID",
			'DEFAULT_WINDOW_SYS=\\"shim\\"',
			'HACKDIR=\\".\\"',
		},
		links = util_links,
	}

	local exe_ext = lm.os == "windows" and ".exe" or ""

	lm.rootdir = lm.basedir
	lm:runlua "nh_data" {
		deps = { "nh_makedefs", "nh_dlb" },
		script = "clibs/nh/build_data.lua",
		outputs = {
			"asset/nhdata/nhdat",
			"asset/nhdata/symbols",
			"asset/nhdata/sysconf",
			"asset/nhdata/license",
		},
		args = {
			tostring(nh_root),
			tostring(lm.basedir / lm.builddir / "nhdata_work"),
			tostring(lm.basedir / "asset/nhdata"),
			tostring(lm.basedir / lm.bindir / ("nh_makedefs" .. exe_ext)),
			tostring(lm.basedir / lm.bindir / ("nh_dlb" .. exe_ext)),
		},
	}
end
