local assert <const> = assert
local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
local size <const> = lit.slice_instance_size
local max_inst <const> = ctx.settings.draw_instance > 65536 and ctx.settings.draw_instance or 65536
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-slices",
	size = size * max_inst,
}
local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(0, ctx.views.storage)
bind:view(2, assert(lit.env_view, "Missing lit.env_view"))
bind:view(3, assert(lit.lights_view, "Missing lit.lights_view"))
bind:view(4, assert(lit.fog_view, "Missing lit.fog_view"))
bind:view(5, assert(lit.shd_view, "Missing lit.shd_view"))
bind:sampler(0, ctx.default_sampler)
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
	texture_view_slot = 1,
	hooks = lit.hooks_slices,
	blend = false,
	label = "lit-slices",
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

return { name = "lit_slices", cobj = m }
