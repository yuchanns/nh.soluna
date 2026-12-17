local fs = require "bee.filesystem"
local subprocess = require "bee.subprocess"

local nh_root, work_dir, out_dir, makedefs_bin, dlb_bin = ...

nh_root = fs.absolute(fs.path(nh_root))
work_dir = fs.absolute(fs.path(work_dir))
out_dir = fs.absolute(fs.path(out_dir))
makedefs_bin = fs.absolute(fs.path(makedefs_bin))
dlb_bin = fs.absolute(fs.path(dlb_bin))

local dat_src = nh_root / "dat"
local stage_dir = work_dir / "dat"
fs.create_directories(stage_dir)
fs.create_directories(work_dir / "include")
fs.create_directories(out_dir)

local function copy_file(src, dst)
	fs.copy_file(src, dst, fs.copy_options.overwrite_existing)
end

local static_files = {
	"data.base",
	"rumors.tru",
	"rumors.fal",
	"help",
	"hh",
	"cmdhelp",
	"keyhelp",
	"history",
	"opthelp",
	"optmenu",
	"usagehlp",
	"wizhelp",
	"tribute",
}

for _, name in ipairs(static_files) do
	copy_file(dat_src / name, stage_dir / name)
end

local lua_files = {}
for path in fs.pairs(dat_src) do
	local name = path:filename():string()
	if name:sub(-4) == ".lua" or name:sub(-4) == ".txt" then
		copy_file(path, stage_dir / name)
		if name:sub(-4) == ".lua" then
			lua_files[#lua_files + 1] = name
		end
	end
end
table.sort(lua_files)

local function run(cmd, cwd)
	cmd.cwd = tostring(cwd)
	local proc = assert(subprocess.spawn(cmd))
	local code = proc:wait()
	if code ~= 0 then
		error(("command failed (%d): %s"):format(code, table.concat(cmd, " ")))
	end
end

for _, flag in ipairs({ "-d", "-r", "-h", "-1", "-2", "-3", "-v" }) do
	run({ tostring(makedefs_bin), flag }, stage_dir)
end

local dlb_cmd = {
	tostring(dlb_bin),
	"cf",
	tostring(out_dir / "nhdat"),
}
for _, name in ipairs(lua_files) do
	dlb_cmd[#dlb_cmd + 1] = name
end
local dlb_extra = {
	"data",
	"rumors",
	"oracles",
	"epitaph",
	"engrave",
	"bogusmon",
	"options",
	"help",
	"hh",
	"cmdhelp",
	"keyhelp",
	"history",
	"opthelp",
	"optmenu",
	"usagehlp",
	"wizhelp",
	"tribute",
}
for _, name in ipairs(dlb_extra) do
	dlb_cmd[#dlb_cmd + 1] = name
end
run(dlb_cmd, stage_dir)

copy_file(dat_src / "symbols", out_dir / "symbols")
copy_file(dat_src / "license", out_dir / "license")

local sysconf_in = assert(io.open(tostring(nh_root / "sys/libnh/sysconf"), "rb"))
local sysconf_data = sysconf_in:read "a"
sysconf_in:close()
-- Disable GENERICUSERS so explicit names from Character Creation (play, player, games,
-- nethack, etc.) are never discarded by NetHack's plnamesuffix() into a second prompt.
sysconf_data = sysconf_data:gsub("(\r?\n)GENERICUSERS=[^\r\n]*", "%1#GENERICUSERS=")
sysconf_data = sysconf_data:gsub("^GENERICUSERS=[^\r\n]*", "#GENERICUSERS=")
local sysconf_out = assert(io.open(tostring(out_dir / "sysconf"), "wb"))
sysconf_out:write(sysconf_data)
sysconf_out:close()
