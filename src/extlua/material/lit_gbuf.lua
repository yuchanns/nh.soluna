local require <const> = require
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

return lit.make(ctx, 3, lit.hooks_gbuf, "lit-gbuf", 0, 8192)
