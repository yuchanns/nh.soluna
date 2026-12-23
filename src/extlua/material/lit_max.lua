local require <const> = require
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

return lit.make(ctx, 1, lit.hooks_max, "lit-max", 7, 4096)
