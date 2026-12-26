local assert <const> = assert
local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
lit.set_post_id(ctx.id)

local size <const> = lit.post_instance_size
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-post",
	size = size * 3,
}
local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(2, assert(lit.env_view, "Missing lit.env_view"))
bind:view(3, assert(lit.fog_view, "Missing lit.fog_view"))
bind:sampler(0, render.sampler {
	label = "lit-post",
	min_filter = "nearest",
	mag_filter = "nearest",
	wrap_u = "edge",
	wrap_v = "edge",
})
bind:sampler(1, assert(lit.fog_smp, "Missing lit.fog_smp"))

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
	hooks = lit.hooks_post,
	blend = false,
	label = "lit-post",
}

local step = 0
local m <const> = {}

function m:reset()
	cobj:reset()
	step = 0
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
end

function m:draw(ptr, n, tv, pass)
	if step == 0 then
		bind:view(1, lit.view(tv))
		step = 1
		return
	elseif step == 1 then
		bind:view(4, lit.view(tv))
		step = 2
		bind:base(2)
		return
	end
	step = 0
	cobj:draw(ptr, 1, tv, pass)
end

return { cobj = m }
