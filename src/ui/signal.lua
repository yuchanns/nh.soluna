-- Lightweight SolidJS-style fine-grained reactive signal runtime for Lua 5.5.
-- Push-pull versioned dependency graph: glitch-free diamond memos, automatic dynamic
-- branch subscription cleanup, zero-allocation steady-state reads and flushes, and
-- scoped ownership via root() / on_cleanup().
local error <const> = error
local pcall <const> = pcall
local table_create <const> = table.create

global <const> none

local KIND_SIGNAL <const> = 1
local KIND_MEMO <const> = 2
local KIND_EFFECT <const> = 3
local KIND_ROOT <const> = 4

local CLEAN <const> = 0
local CHECK <const> = 1
local STALE <const> = 2
local DISPOSED <const> = 3

local MAX_FLUSH_PASSES <const> = 64

local ACTIVE_OBSERVER = nil
local ACTIVE_OWNER = nil
local BATCH_DEPTH = 0
local FLUSHING = false

local PENDING = table_create(16, 0)
local PENDING_N = 0
local DRAIN = table_create(16, 0)

local update_if_necessary
local dispose_node

local function is_equal(eq, a, b)
	if eq == false then
		return false
	end
	if eq then
		return eq(a, b) == true
	end
	return a == b
end

local function add_sub(src, sub)
	local subs <const> = src.subs
	local n <const> = src.subs_n
	for i = 1, n do
		if subs[i] == sub then
			return
		end
	end
	local nn <const> = n + 1
	subs[nn] = sub
	src.subs_n = nn
end

local function remove_sub(src, sub)
	local subs <const> = src.subs
	local n <const> = src.subs_n
	for i = 1, n do
		if subs[i] == sub then
			subs[i] = subs[n]
			subs[n] = nil
			src.subs_n = n - 1
			return
		end
	end
end

local function clear_deps(comp)
	local deps <const> = comp.deps
	local vers <const> = comp.dep_vers
	local n <const> = comp.deps_n
	for i = 1, n do
		remove_sub(deps[i], comp)
		deps[i] = nil
		vers[i] = nil
	end
	comp.deps_n = 0
end

local function track(src)
	local obs <const> = ACTIVE_OBSERVER
	if not obs or obs.state == DISPOSED then
		return
	end
	local deps <const> = obs.deps
	local n <const> = obs.deps_n
	for i = 1, n do
		if deps[i] == src then
			obs.dep_vers[i] = src.ver
			return
		end
	end
	local nn <const> = n + 1
	deps[nn] = src
	obs.dep_vers[nn] = src.ver
	obs.deps_n = nn
	add_sub(src, obs)
end

local function attach_child(owner, child)
	if not owner or owner.state == DISPOSED then
		return
	end
	local children = owner.children
	if not children then
		children = table_create(4, 0)
		owner.children = children
	end
	local nn <const> = owner.children_n + 1
	children[nn] = child
	owner.children_n = nn
end

local function run_cleanups(node)
	local prev_obs <const> = ACTIVE_OBSERVER
	ACTIVE_OBSERVER = nil
	local first_err = nil
	local cleanups <const> = node.cleanups
	local cn <const> = node.cleanups_n
	if cleanups and cn > 0 then
		node.cleanups_n = 0
		for i = cn, 1, -1 do
			local fn <const> = cleanups[i]
			cleanups[i] = nil
			if fn then
				local ok <const>, err <const> = pcall(fn)
				if not ok and not first_err then
					first_err = err
				end
			end
		end
	end
	local children <const> = node.children
	local chn <const> = node.children_n
	if children and chn > 0 then
		node.children_n = 0
		for i = chn, 1, -1 do
			local ch <const> = children[i]
			children[i] = nil
			if ch then
				local ok <const>, err <const> = pcall(dispose_node, ch)
				if not ok and not first_err then
					first_err = err
				end
			end
		end
	end
	ACTIVE_OBSERVER = prev_obs
	if first_err then
		error(first_err, 0)
	end
end

dispose_node = function(node)
	if node.state == DISPOSED then
		return
	end
	node.state = DISPOSED
	if node.deps then
		clear_deps(node)
	end
	run_cleanups(node)
	if node.subs then
		local subs <const> = node.subs
		for i = 1, node.subs_n do
			subs[i] = nil
		end
		node.subs_n = 0
	end
	node.fn = nil
end

local function enqueue_effect(eff)
	if eff.queued or eff.state == DISPOSED then
		return
	end
	eff.queued = true
	local nn <const> = PENDING_N + 1
	PENDING[nn] = eff
	PENDING_N = nn
end

local function mark_subs(src, target_state)
	local subs <const> = src.subs
	local n <const> = src.subs_n
	for i = 1, n do
		local sub <const> = subs[i]
		local st <const> = sub.state
		if st < target_state then
			sub.state = target_state
			if sub.kind == KIND_MEMO then
				mark_subs(sub, CHECK)
			elseif sub.kind == KIND_EFFECT then
				enqueue_effect(sub)
			end
		elseif sub.kind == KIND_EFFECT and st ~= DISPOSED then
			enqueue_effect(sub)
		end
	end
end

local function run_computation(comp)
	if comp.running then
		error("ui.signal: circular dependency detected", 2)
	end
	clear_deps(comp)
	run_cleanups(comp)
	comp.state = CLEAN
	comp.running = true

	local prev_obs <const> = ACTIVE_OBSERVER
	local prev_owner <const> = ACTIVE_OWNER
	ACTIVE_OBSERVER = comp
	ACTIVE_OWNER = comp

	local ok <const>, res <const> = pcall(comp.fn)

	ACTIVE_OBSERVER = prev_obs
	ACTIVE_OWNER = prev_owner
	comp.running = false

	if not ok then
		comp.state = STALE
		error(res, 0)
	end
	return res
end

update_if_necessary = function(comp)
	local st <const> = comp.state
	if st == CLEAN or st == DISPOSED then
		return
	end
	if st == CHECK then
		local deps <const> = comp.deps
		local vers <const> = comp.dep_vers
		local changed = false
		for i = 1, comp.deps_n do
			local src <const> = deps[i]
			if src.kind == KIND_MEMO and src.state ~= CLEAN then
				update_if_necessary(src)
			end
			if src.ver ~= vers[i] then
				changed = true
				break
			end
		end
		if not changed then
			comp.state = CLEAN
			return
		end
	end

	if comp.kind == KIND_MEMO then
		local next_val <const> = run_computation(comp)
		if comp.ver == 0 or not is_equal(comp.eq, comp.val, next_val) then
			comp.val = next_val
			comp.ver = comp.ver + 1
		end
	else
		run_computation(comp)
	end
end

local function flush()
	if FLUSHING or BATCH_DEPTH > 0 or PENDING_N == 0 then
		return
	end
	FLUSHING = true
	local passes = 0
	local first_err = nil
	while PENDING_N > 0 do
		passes = passes + 1
		if passes > MAX_FLUSH_PASSES then
			-- Clear remaining queue so runtime stays usable after error.
			for i = 1, PENDING_N do
				local eff <const> = PENDING[i]
				if eff then
					eff.queued = false
					PENDING[i] = nil
				end
			end
			PENDING_N = 0
			first_err = "ui.signal: reactive effect cycle exceeded " .. MAX_FLUSH_PASSES .. " passes"
			break
		end
		local q <const> = PENDING
		local n <const> = PENDING_N
		PENDING = DRAIN
		DRAIN = q
		PENDING_N = 0
		for i = 1, n do
			local eff <const> = q[i]
			q[i] = nil
			eff.queued = false
			if eff.state ~= CLEAN and eff.state ~= DISPOSED then
				local ok <const>, err <const> = pcall(update_if_necessary, eff)
				if not ok and not first_err then
					first_err = err
				end
			end
		end
	end
	FLUSHING = false
	if first_err then
		error(first_err, 0)
	end
end

local S <const> = {}

function S.begin_batch()
	BATCH_DEPTH = BATCH_DEPTH + 1
end

function S.end_batch()
	if BATCH_DEPTH > 0 then
		BATCH_DEPTH = BATCH_DEPTH - 1
	end
	if BATCH_DEPTH == 0 then
		flush()
	end
end

function S.batch(fn)
	BATCH_DEPTH = BATCH_DEPTH + 1
	local ok <const>, res <const> = pcall(fn)
	BATCH_DEPTH = BATCH_DEPTH - 1
	if BATCH_DEPTH == 0 then
		if ok then
			flush()
		else
			-- Drain queued effects cleanly before propagating fn's error.
			pcall(flush)
		end
	end
	if not ok then
		error(res, 0)
	end
	return res
end

function S.untrack(fn)
	local prev_obs <const> = ACTIVE_OBSERVER
	ACTIVE_OBSERVER = nil
	local ok <const>, res <const> = pcall(fn)
	ACTIVE_OBSERVER = prev_obs
	if not ok then
		error(res, 0)
	end
	return res
end

function S.on_cleanup(fn)
	local owner <const> = ACTIVE_OWNER
	if not owner or owner.state == DISPOSED then
		return
	end
	local cleanups = owner.cleanups
	if not cleanups then
		cleanups = table_create(2, 0)
		owner.cleanups = cleanups
	end
	local nn <const> = owner.cleanups_n + 1
	cleanups[nn] = fn
	owner.cleanups_n = nn
end

function S.root(fn)
	local node <const> = table_create(0, 6)
	node.kind = KIND_ROOT
	node.state = CLEAN
	node.cleanups = nil
	node.cleanups_n = 0
	node.children = nil
	node.children_n = 0
	attach_child(ACTIVE_OWNER, node)

	local function dispose()
		dispose_node(node)
	end

	local prev_obs <const> = ACTIVE_OBSERVER
	local prev_owner <const> = ACTIVE_OWNER
	ACTIVE_OBSERVER = nil
	ACTIVE_OWNER = node

	local ok <const>, res <const> = pcall(fn, dispose)

	ACTIVE_OBSERVER = prev_obs
	ACTIVE_OWNER = prev_owner

	if not ok then
		dispose_node(node)
		error(res, 0)
	end
	return res, dispose
end

function S.signal(initial, equals)
	local node <const> = table_create(0, 5)
	node.kind = KIND_SIGNAL
	node.val = initial
	node.eq = equals
	node.subs = table_create(4, 0)
	node.subs_n = 0
	node.ver = 1

	local function read()
		if ACTIVE_OBSERVER then
			track(node)
		end
		return node.val
	end

	local function write(next_val)
		if is_equal(node.eq, node.val, next_val) then
			return false
		end
		node.val = next_val
		node.ver = node.ver + 1
		if node.subs_n > 0 then
			mark_subs(node, STALE)
			if BATCH_DEPTH == 0 then
				flush()
			end
		end
		return true
	end

	return read, write
end

function S.memo(fn, equals)
	local node <const> = table_create(0, 13)
	node.kind = KIND_MEMO
	node.fn = fn
	node.val = nil
	node.eq = equals
	node.state = STALE
	node.ver = 0
	node.deps = table_create(4, 0)
	node.dep_vers = table_create(4, 0)
	node.deps_n = 0
	node.subs = table_create(4, 0)
	node.subs_n = 0
	node.cleanups = nil
	node.cleanups_n = 0
	node.children = nil
	node.children_n = 0
	node.running = false
	attach_child(ACTIVE_OWNER, node)

	local function read()
		if node.running then
			error("ui.signal: circular dependency detected", 2)
		end
		if node.state == DISPOSED then
			return node.val
		end
		if node.state ~= CLEAN then
			update_if_necessary(node)
		end
		if ACTIVE_OBSERVER then
			track(node)
		end
		return node.val
	end

	return read
end

function S.effect(fn)
	local node <const> = table_create(0, 11)
	node.kind = KIND_EFFECT
	node.fn = fn
	node.state = STALE
	node.queued = false
	node.deps = table_create(4, 0)
	node.dep_vers = table_create(4, 0)
	node.deps_n = 0
	node.cleanups = nil
	node.cleanups_n = 0
	node.children = nil
	node.children_n = 0
	node.running = false
	attach_child(ACTIVE_OWNER, node)

	update_if_necessary(node)

	return function()
		dispose_node(node)
	end
end

return S
