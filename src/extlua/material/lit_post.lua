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
	size = size * 4,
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

local base = 0
local geo_ready = false
local m <const> = {}

function m:reset()
	cobj:reset()
	base = 0
	geo_ready = false
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
end

function m:draw(ptr, n, tv, pass)
	if not geo_ready then
		bind:view(1, lit.view(tv))
		base = base + n
		bind:base(base)
		geo_ready = true
		return
	end
	geo_ready = false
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
