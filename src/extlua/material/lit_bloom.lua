local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
lit.set_bloom_id(ctx.id)

local size <const> = lit.bloom_instance_size
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-bloom",
	size = size * 3,
}
local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:sampler(0, render.sampler {
	label = "lit-bloom",
	min_filter = "linear",
	mag_filter = "linear",
	wrap_u = "edge",
	wrap_v = "edge",
})

local cobj <const> = matext.new {
	id = ctx.id,
	instance_size = size,
	inst_buffer = inst,
	transient_buffer = ctx.transient_buffer,
	bindings = bind,
	uniform_slot = 0,
	sr_buffer = ctx.sr_buffer,
	sprite_bank = ctx.bank_ptr,
	texture_view_slot = 0,
	hooks = lit.hooks_bloom,
	blend = false,
	label = "lit-bloom",
}

local m <const> = {}

function m:reset()
	cobj:reset()
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
end

function m:draw(ptr, n, tv, pass)
	cobj:draw(ptr, n, tv, pass)
end

return { cobj = m }
