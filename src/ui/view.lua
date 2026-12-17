-- Declarative SolidJS-style reactive Yoga UI component runtime for Lua 5.5.
-- Builds native soluna.layout.yoga node trees directly from pure Lua component
-- tables (zero .dl layout files), binds function-valued style props to
-- fine-grained ui.signal effects, and coalesces all style/branch changes into
-- a single yoga.node_calc + cached integer rect pass per reactive batch.
local error <const> = error
local math_floor <const> = math.floor
local pairs <const> = pairs
local table_create <const> = table.create
local type <const> = type

local yoga <const> = require "soluna.layout.yoga"
local S <const> = require "ui.signal"

global <const> none

local KIND <const> = {} -- private sentinel key separating descriptors from style keys
local KIND_EL <const> = 1
local KIND_SHOW <const> = 2

local function register_node(tree, id, cobj)
	if tree._idx[id] then
		error("ui.view: duplicate node id '" .. id .. "'", 2)
	end
	local rects <const> = tree.rects
	local rect = rects[id]
	if not rect then
		rect = { x = 0, y = 0, w = 0, h = 0 }
		rects[id] = rect
	end
	local entry = tree._entries[id]
	if not entry then
		entry = { id = id, cobj = cobj, rect = rect }
		tree._entries[id] = entry
	else
		entry.cobj = cobj
	end
	local n <const> = tree._active_n + 1
	tree._active[n] = entry
	tree._active_n = n
	tree._idx[id] = n

	S.on_cleanup(function()
		local idx <const> = tree._idx[id]
		if not idx then
			return
		end
		local last_n <const> = tree._active_n
		local last <const> = tree._active[last_n]
		if idx ~= last_n then
			tree._active[idx] = last
			tree._idx[last.id] = idx
		end
		tree._active[last_n] = nil
		tree._active_n = last_n - 1
		tree._idx[id] = nil
		entry.cobj = nil
		rect.x = 0
		rect.y = 0
		rect.w = 0
		rect.h = 0
	end)
end

local function bind_prop(tree, cobj, key, getter)
	local has_prev = false
	local prev = nil
	S.effect(function()
		local val <const> = getter()
		if val ~= nil and (not has_prev or val ~= prev) then
			has_prev = true
			prev = val
			yoga.node_set(cobj, key, val)
			tree._mark_dirty()
		end
	end)
end

local mount_item

local function mount_children(tree, parent_cobj, spec)
	for i = 1, #spec do
		local child <const> = spec[i]
		if child then
			mount_item(tree, parent_cobj, child)
		end
	end
end

local function mount_element(tree, parent_cobj, spec, track_top)
	local cobj <const> = yoga.node_new(parent_cobj)
	if track_top then
		-- Registered before child cleanups so LIFO cleanup unregisters child IDs first,
		-- then detaches & frees the native Yoga subtree when a Show branch unmounts.
		S.on_cleanup(function()
			if not tree._disposed then
				yoga.node_remove(parent_cobj, cobj)
				yoga.node_free(cobj)
			end
		end)
	end
	local id <const> = spec.id
	if id then
		register_node(tree, id, cobj)
	end
	for k, v in pairs(spec) do
		if type(k) == "string" and k ~= "id" then
			if type(v) == "function" then
				bind_prop(tree, cobj, k, v)
			elseif v ~= nil then
				yoga.node_set(cobj, k, v)
			end
		end
	end
	mount_children(tree, cobj, spec)
	return cobj
end

local function mount_show(tree, parent_cobj, desc)
	local when_fn <const> = desc.when
	local then_fn <const> = desc.then_fn
	local else_fn <const> = desc.else_fn
	local cond <const> = S.memo(function()
		return when_fn() and true or false
	end)
	S.effect(function()
		local active <const> = cond()
		local builder <const> = active and then_fn or else_fn
		if builder then
			local branch <const> = S.untrack(builder)
			if branch then
				if branch[KIND] == KIND_EL then
					mount_element(tree, parent_cobj, branch, true)
				elseif branch[KIND] == KIND_SHOW then
					mount_show(tree, parent_cobj, branch)
				else
					for i = 1, #branch do
						local item <const> = branch[i]
						if item and item[KIND] == KIND_EL then
							mount_element(tree, parent_cobj, item, true)
						elseif item and item[KIND] == KIND_SHOW then
							mount_show(tree, parent_cobj, item)
						end
					end
				end
			end
		end
		tree._mark_dirty()
	end)
end

mount_item = function(tree, parent_cobj, item)
	local kind <const> = item[KIND]
	if kind == KIND_EL then
		return mount_element(tree, parent_cobj, item, false)
	elseif kind == KIND_SHOW then
		mount_show(tree, parent_cobj, item)
		return nil
	end
	for i = 1, #item do
		local sub <const> = item[i]
		if sub then
			mount_item(tree, parent_cobj, sub)
		end
	end
	return nil
end

local V <const> = {}

function V.Box(props)
	local p <const> = props or {}
	p[KIND] = KIND_EL
	return p
end

function V.Column(props)
	local p <const> = props or {}
	if p.direction == nil then
		p.direction = "column"
	end
	p[KIND] = KIND_EL
	return p
end

function V.Row(props)
	local p <const> = props or {}
	if p.direction == nil then
		p.direction = "row"
	end
	p[KIND] = KIND_EL
	return p
end

function V.Show(when, then_fn, else_fn)
	return {
		[KIND] = KIND_SHOW,
		when = when,
		then_fn = then_fn,
		else_fn = else_fn,
	}
end

-- Mounts a declarative component tree inside the current S.root (or a new one if none),
-- returning a tree handle with pre-allocated integer rects and layout_ver signal.
-- opts: { ready = fn() -> bool, on_layout = fn(rects) }
function V.mount(spec, opts)
	if not spec or spec[KIND] ~= KIND_EL then
		error("ui.view.mount: root must be a Box/Row/Column element", 2)
	end
	local ready_fn <const> = opts and opts.ready or nil
	local on_layout <const> = opts and opts.on_layout or nil

	local tree <const> = table_create(0, 12)
	tree.rects = table_create(0, 32)
	tree._entries = table_create(0, 32)
	tree._active = table_create(32, 0)
	tree._active_n = 0
	tree._idx = table_create(0, 32)
	tree._disposed = false
	tree.root = nil

	local on_layout_cb <const> = on_layout and function()
		on_layout(tree.rects)
	end or nil

	local dirty = false
	local dirty_seq = 0
	local layout_seq = 0

	local _, root_dispose <const> = S.root(function()
		local dirty_sig <const>, set_dirty_sig <const> = S.signal(0)
		local layout_ver <const>, set_layout_ver <const> = S.signal(0)
		tree.layout_ver = layout_ver

		local function mark_dirty()
			if not dirty then
				dirty = true
				dirty_seq = dirty_seq + 1
				set_dirty_sig(dirty_seq)
			end
		end
		tree._mark_dirty = mark_dirty

		S.on_cleanup(function()
			tree._disposed = true
			if tree.root then
				yoga.node_free(tree.root)
				tree.root = nil
			end
		end)

		S.batch(function()
			tree.root = mount_element(tree, nil, spec, false)
			mark_dirty()

			if ready_fn then
				S.effect(function()
					if ready_fn() and dirty then
						dirty_seq = dirty_seq + 1
						set_dirty_sig(dirty_seq)
					end
				end)
			end

			S.effect(function()
				local _ <const> = dirty_sig()
				if not dirty or not tree.root then
					return
				end
				if ready_fn and not S.untrack(ready_fn) then
					return
				end
				dirty = false
				yoga.node_calc(tree.root)
				local active <const> = tree._active
				for i = 1, tree._active_n do
					local entry <const> = active[i]
					local x <const>, y <const>, w <const>, h <const> = yoga.node_get(entry.cobj)
					local r <const> = entry.rect
					r.x = math_floor(x + 0.5)
					r.y = math_floor(y + 0.5)
					r.w = math_floor(w + 0.5)
					r.h = math_floor(h + 0.5)
				end
				if on_layout_cb then
					S.untrack(on_layout_cb)
				end
				layout_seq = layout_seq + 1
				set_layout_ver(layout_seq)
			end)
		end)
	end)

	function tree.dispose()
		if tree._disposed then
			return
		end
		tree._disposed = true
		root_dispose()
	end

	return tree
end

return V