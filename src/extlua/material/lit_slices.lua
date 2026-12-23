local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
lit.set_slice_id(ctx.id)
local size <const> = lit.slice_instance_size
local max_inst <const> = ctx.settings.draw_instance > 131072 and ctx.settings.draw_instance or 131072
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-slices",
	size = size * max_inst,
}
local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(0, ctx.views.storage)
bind:sampler(0, ctx.default_sampler)

local cobj <const> = matext.new {
	id = ctx.id,
	instance_size = size,
	inst_buffer = inst,
	transient_buffer = ctx.transient_buffer,
	bindings = bind,
	uniform_slot = 0,
	item_uniform = lit.uniform_buf(),
	item_uniform_slot = lit.uniform_slot,
	sr_buffer = ctx.sr_buffer,
	sprite_bank = ctx.bank_ptr,
	texture_view_slot = 1,
	hooks = lit.hooks_slices,
	blend = false,
	label = "lit-slices",
}

local views <const> = ctx.views
local base = 0
local pending_base = 0
local pending_n = 0
local pending_ptr = nil
local m <const> = {}

function m:reset()
	cobj:reset()
	base = 0
	pending_base = 0
	pending_n = 0
	pending_ptr = nil
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
end

function m:draw(ptr, n, tv, pass)
	local v0 <const> = views[1]
	local v1 <const> = views[2]
	if tv ~= nil and (tv == v0 or tv == v1) then
		if pending_n == 0 then
			pending_base = base
			pending_ptr = ptr
		end
		pending_n = pending_n + n
		base = base + n
		return
	end
	if pending_n > 0 then
		bind:view(2, lit.view(v1 or v0))
		bind:base(pending_base)
		cobj:draw(pending_ptr, 1, v0, pass)
		if pending_n > 1 then
			bind:voffset(0, (pending_base + 1) * size)
			bind:apply()
			render.draw(0, 4, pending_n - 1)
			bind:voffset(0, 0)
		end
		pending_n = 0
		pending_ptr = nil
	end
	base = base + n
	bind:base(base)
end

return { name = "lit_slices", cobj = m }
