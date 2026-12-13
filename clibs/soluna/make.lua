local lm = require "luamake"

lm.rootdir = lm.basedir

local args = {
	lm.mode,
}

if lm.platform == "emcc" then
	args[#args + 1] = "emcc"
end

lm:runlua "soluna" {
	script = "clibs/soluna/build.lua",
	args = args,
	pool = "console",
}
