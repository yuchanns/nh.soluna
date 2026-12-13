local subprocess = require "bee.subprocess"
local sys = require "bee.sys"

local mode, compiler = ...

local cmd = {
	sys.exe_path():string(),
	"-mode",
	mode,
	cwd = "3rd/soluna",
}

if compiler and compiler ~= "" then
	cmd[#cmd + 1] = "-compiler"
	cmd[#cmd + 1] = compiler
end

local process = assert(subprocess.spawn(cmd))
local code = process:wait()
if code ~= 0 then
	os.exit(code, true)
end
