local require <const> = require
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

return lit.make(ctx, 4, lit.hooks_gnrm, "lit-gnrm", 0, 512)
