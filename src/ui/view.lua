-- Declarative reactive Yoga UI layout binder for Lua 5.5.
-- Mounts a single static Yoga node tree from pure Lua tables, binds function-valued
-- style props via ui.signal effects, and coalesces changes into one yoga.node_calc
-- + cached integer rect pass per batch.
local error <const> = error
local math_floor <const> = math.floor
local pairs <const> = pairs
local table_create <const> = table.create
local type <const> = type

local yoga <const> = require "soluna.layout.yoga"
local S <const> = require "ui.signal"

global <const> none

local ELEMENT <const> = {}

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

local function mount_element(tree, parent_cobj, spec)
	local cobj <const> = yoga.node_new(parent_cobj)
	local id <const> = spec.id
	if id then
		if tree.rects[id] then
			error("ui.view: duplicate node id '" .. id .. "'", 2)
		end
		local rect <const> = { x = 0, y = 0, w = 0, h = 0 }
		tree.rects[id] = rect
		local n <const> = tree._nodes_n + 1
		tree._nodes[n] = { cobj = cobj, rect = rect }
		tree._nodes_n = n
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
	for i = 1, #spec do
		local child <const> = spec[i]
		if child then
			mount_element(tree, cobj, child)
		end
	end
	return cobj
end

local V <const> = {}

function V.Box(props)
	local p <const> = props or {}
	p[ELEMENT] = true
	return p
end

function V.Column(props)
	local p <const> = props or {}
	if p.direction == nil then
		p.direction = "column"
	end
	p[ELEMENT] = true
	return p
end

function V.Row(props)
	local p <const> = props or {}
	if p.direction == nil then
		p.direction = "row"
	end
	p[ELEMENT] = true
	return p
end

-- Mounts a single responsive Yoga tree inside the active S.root (or a new one),
-- returning cached integer rects and a layout_ver signal.
-- opts: { ready = fn() -> bool, on_layout = fn(rects) }
function V.mount(spec, opts)
	if not spec or not spec[ELEMENT] then
		error("ui.view.mount: root must be a Box/Row/Column element", 2)
	end
	local ready_fn <const> = opts and opts.ready or nil
	local on_layout <const> = opts and opts.on_layout or nil

	local tree <const> = table_create(0, 8)
	tree.rects = table_create(0, 40)
	tree._nodes = table_create(40, 0)
	tree._nodes_n = 0
	tree.root = nil

	function tree:ref(id)
		return self.rects[id]
	end

	local on_layout_cb <const> = on_layout and function()
		on_layout(tree.rects)
	end or nil

	local dirty = false
	local dirty_seq = 0
	local layout_seq = 0

	S.root(function()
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
			if tree.root then
				yoga.node_free(tree.root)
				tree.root = nil
			end
		end)

		S.batch(function()
			tree.root = mount_element(tree, nil, spec)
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
				local nodes <const> = tree._nodes
				for i = 1, tree._nodes_n do
					local entry <const> = nodes[i]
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

	return tree
end

-- Declarative click-outside & Escape dismissal registry backed by ui.signal + Yoga node refs.
-- `layers` is a fixed priority-ordered array (highest z-order first); each entry provides
-- `{ active = sig, refs = { r1, ... }, on_dismiss = fn }`.
-- One S.memo (`top`) caches the topmost active entry so touch capture, outside hit-testing,
-- and Escape share a single O(1) read with zero steady-frame or per-input allocations.
function V.dismiss_scope(layers)
	local n <const> = #layers
	local top <const> = S.memo(function()
		for i = 1, n do
			local layer <const> = layers[i]
			if layer.active() then
				return layer
			end
		end
		return nil
	end)

	local scope <const> = {
		top = top,
	}

	function scope:has_active()
		return top() ~= nil
	end

	-- If the topmost active layer has at least one laid-out Yoga ref and (x, y) lies outside
	-- all of its refs, invoke on_dismiss and return true (click consumed).
	function scope:handle_outside(x, y)
		local layer <const> = top()
		if not layer then
			return false
		end
		local refs <const> = layer.refs
		local laid_out = false
		if refs then
			for i = 1, #refs do
				local r <const> = refs[i]
				if r and r.w > 0 and r.h > 0 then
					laid_out = true
					if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
						return false
					end
				end
			end
		end
		if not laid_out then
			return false
		end
		layer.on_dismiss()
		return true
	end

	function scope:dismiss_top()
		local layer <const> = top()
		if not layer then
			return false
		end
		layer.on_dismiss()
		return true
	end

	return scope
end

return V
