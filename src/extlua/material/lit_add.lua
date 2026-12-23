local require <const> = require
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

return lit.make(ctx, 2, lit.hooks_add, "lit-add", 7, 1024)
