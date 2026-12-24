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
local fog_img <const> = render.image {
	width = lit.fog_w,
	height = lit.fog_h,
	pixel_format = "RGBA8",
	label = "lit-fog",
}
local fog_view <const> = render.view {
	texture = fog_img,
}
local fog_smp <const> = render.sampler {
	label = "lit-fog",
	min_filter = "linear",
	mag_filter = "linear",
	wrap_u = "edge",
	wrap_v = "edge",
}
local sh_img <const> = render.image {
	width = lit.sh_w,
	height = lit.sh_h,
	pixel_format = "RGBA8",
	label = "lit-shadow",
}
local sh_view <const> = render.view {
	texture = sh_img,
}
ctx.views.lit_fog = fog_view
ctx.views.lit_fog_smp = fog_smp
ctx.views.lit_sh = sh_view

local bind <const> = render.bindings()
bind:vbuffer(0, inst)
bind:view(2, fog_view)
bind:view(3, sh_view)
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
	item_uniform = lit.uniform_buf(),
	item_uniform_slot = lit.uniform_slot,
	sr_buffer = ctx.sr_buffer,
	sprite_bank = ctx.bank_ptr,
	texture_view_slot = 0,
	hooks = lit.hooks_gbuf,
	blend = false,
	label = "lit-gbuf",
}

local transient_buffer <const> = ctx.transient_buffer
local views <const> = ctx.views
local fog_inited = false
local sh_inited = false
local base = 0
local pending_base = 0
local pending_n = 0
local pending_ptr = nil
local m <const> = {}

local function flush_pending(pass)
	if pending_n > 0 then
		local v0 <const> = views[1]
		local v1 <const> = views[2]
		bind:view(1, lit.view(v1 or v0))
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
end

function m:reset()
	cobj:reset()
	base = 0
	pending_base = 0
	pending_n = 0
	pending_ptr = nil
end

function m:submit(ptr, n)
	cobj:submit(ptr, n)
	local fog_ptr <const> = lit.take_fog_upload()
	if fog_ptr then
		fog_img:update(transient_buffer, fog_ptr)
		fog_inited = true
	elseif not fog_inited then
		fog_img:update(transient_buffer, lit.fog_zero())
		fog_inited = true
	end
	local sh_ptr <const> = lit.take_shadow_upload()
	if sh_ptr then
		sh_img:update(transient_buffer, sh_ptr)
		sh_inited = true
	elseif not sh_inited then
		sh_img:update(transient_buffer, lit.shadow_zero())
		sh_inited = true
	end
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
	flush_pending(pass)
	if tv ~= nil then
		bind:view(1, lit.view(tv))
		bind:base(base)
		cobj:draw(ptr, 1, tv, pass)
		if n > 1 then
			bind:voffset(0, (base + 1) * size)
			bind:apply()
			render.draw(0, 4, n - 1)
			bind:voffset(0, 0)
		end
	end
	base = base + n
	bind:base(base)
end

return { cobj = m }
