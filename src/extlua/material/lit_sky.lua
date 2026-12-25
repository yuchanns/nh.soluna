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
	size = size,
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

return { cobj = cobj }
