local require <const> = require

local render <const> = require "soluna.render"
local matext <const> = require "soluna.material.ext"
local lit <const> = require "ext.material.lit"

global <const> none

local ctx <const> = ...

local textures = lit.textures
if not textures then
	textures = {}
	lit.textures = textures
end

function lit.make(mctx, slot, hooks, label, views, max_inst)
	lit.set_id(slot, mctx.id)
	local size <const> = lit.instance_size
	local cap <const> = max_inst and (max_inst < mctx.settings.draw_instance and max_inst or mctx.settings.draw_instance) or mctx.settings.draw_instance
	local inst <const> = render.buffer {
		type = "vertex",
		label = label,
		size = size * cap,
	}
	local bind <const> = render.bindings()
	bind:vbuffer(0, inst)
	bind:sampler(0, render.sampler {
		label = label,
		min_filter = "nearest",
		mag_filter = "nearest",
		wrap_u = "edge",
		wrap_v = "edge",
	})
	local cobj <const> = matext.new {
		id = mctx.id,
		instance_size = size,
		inst_buffer = inst,
		transient_buffer = mctx.transient_buffer,
		bindings = bind,
		uniform_slot = 0,
		sr_buffer = mctx.sr_buffer,
		sprite_bank = mctx.bank_ptr,
		texture_view_slot = 0,
		hooks = hooks,
		blend = false,
		label = label,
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
		for i = 1, views do
			bind:view(i, lit.view(textures[i]))
		end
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
end

return lit.make(ctx, 0, lit.hooks_put, "lit-put", 7, 1024)
