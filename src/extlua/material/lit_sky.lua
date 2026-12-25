local assert <const> = assert
local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
lit.set_sky_id(ctx.id)

local size <const> = lit.sky_instance_size
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-sky",
	size = size * 4,
}
local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(2, assert(lit.env_view, "Missing lit.env_view"))

local cobj <const> = matext.new {
	id = ctx.id,
	instance_size = size,
	inst_buffer = inst,
	transient_buffer = ctx.transient_buffer,
	bindings = bind,
	uniform_slot = 0,
	sr_buffer = ctx.sr_buffer,
	sprite_bank = ctx.bank_ptr,
	hooks = lit.hooks_sky,
	blend = false,
	label = "lit-sky",
}

local base = 0
local m <const> = {}

function m:reset()
	cobj:reset()
	base = 0
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
end

function m:draw(ptr, n, tv, pass)
	cobj:draw(ptr, 1, tv, pass)
	if n > 1 then
		bind:voffset(0, (base + 1) * size)
		bind:apply()
		render.draw(0, 4, n - 1)
		bind:voffset(0, 0)
		bind:base(base + n)
	end
	base = base + n
end

return { cobj = m }
