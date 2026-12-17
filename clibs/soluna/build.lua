local fs = require "bee.filesystem"
local subprocess = require "bee.subprocess"
local sys = require "bee.sys"

local mode, compiler = ...
local makefile = (fs.current_path() / "clibs/soluna/soluna.lua"):string()
local luamake = sys.exe_path():string()

local function run(args)
	args.cwd = "3rd/soluna"
	local process = assert(subprocess.spawn(args))
	local code = process:wait()
	if code ~= 0 then
		os.exit(code, true)
	end
end

if compiler == "emcc" then
	-- Host Lua is needed by 3rd/soluna/clibs/soluna/compile_lua.lua during emcc cross-compile.
	run { luamake, "build", "-f", makefile, "-builddir", "build/host", "-mode", mode, "lua" }
	run { luamake, "build", "-f", makefile, "-mode", mode, "-compiler", "emcc", "soluna" }
else
	local cmd = { luamake, "build", "-f", makefile, "-mode", mode }
	if compiler and compiler ~= "" then
		cmd[#cmd + 1] = "-compiler"
		cmd[#cmd + 1] = compiler
	end
	cmd[#cmd + 1] = "soluna"
	run(cmd)
end
