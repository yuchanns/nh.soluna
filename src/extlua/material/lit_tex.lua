local require <const> = require
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

lit.set_id(3, ctx.id)

local textures = lit.textures
if not textures then
	textures = {}
	lit.textures = textures
end
local k = 0

local m <const> = {}

function m:reset()
	k = 0
end

function m:submit()
end

function m:draw(ptr, n, tv)
	for _ = 1, n do
		k = k % 7 + 1
		textures[k] = tv
	end
end

return { cobj = m }
