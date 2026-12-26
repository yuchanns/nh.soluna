local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...
lit.set_id(ctx.id)

local size <const> = lit.instance_size
local cap <const> = ctx.settings.draw_instance < 8192 and ctx.settings.draw_instance or 8192
local inst <const> = render.buffer {
	type = "vertex",
	label = "lit-gbuf",
	size = size * cap,
}
local env_buf <const> = render.buffer {
	type = "storage",
	label = "lit-env",
	size = lit.env_size,
}
local env_view <const> = render.view {
	storage = env_buf,
}
lit.env_view = env_view

local lights_buf <const> = render.buffer {
	type = "storage",
	label = "lit-lights",
	size = lit.lights_size,
}
local lights_view <const> = render.view {
	storage = lights_buf,
}
lit.lights_view = lights_view

local fog_img <const> = render.image {
	width = lit.fog_width,
	height = lit.fog_height,
	label = "lit-fog",
	pixel_format = "RGBA8",
}
local fog_view <const> = render.view {
	texture = fog_img,
}
local fog_smp <const> = render.sampler {
	label = "lit-fog-lin",
	min_filter = "linear",
	mag_filter = "linear",
	wrap_u = "edge",
	wrap_v = "edge",
}
lit.fog_view = fog_view
lit.fog_smp = fog_smp

local shd_img <const> = render.image {
	width = lit.shd_width,
	height = lit.shd_height,
	label = "lit-shd",
	pixel_format = "RGBA8",
}
local shd_view <const> = render.view {
	texture = shd_img,
}
lit.shd_view = shd_view

local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(2, env_view)
bind:view(3, lights_view)
bind:view(4, fog_view)
bind:view(5, shd_view)
bind:sampler(0, render.sampler {
	label = "lit-gbuf",
	min_filter = "nearest",
	mag_filter = "nearest",
	wrap_u = "edge",
	wrap_v = "edge",
})
bind:sampler(1, fog_smp)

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
	hooks = lit.hooks_gbuf,
	blend = false,
	label = "lit-gbuf",
}

local tb <const> = ctx.transient_buffer
local base = 0
local m <const> = {}

function m:reset()
	cobj:reset()
	base = 0
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
	local eptr <const>, esz <const> = lit.env_commit()
	if eptr then
		env_buf:update(tb, eptr, esz)
	end
	local lptr <const>, lsz <const> = lit.lights_commit()
	if lptr then
		lights_buf:update(tb, lptr, lsz)
	end
	local fptr <const> = lit.fog_commit()
	if fptr then
		fog_img:update(tb, fptr)
	end
	local sptr <const> = lit.shd_commit()
	if sptr then
		shd_img:update(tb, sptr)
	end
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
