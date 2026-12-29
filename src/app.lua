-- Application lifecycle controller driven by a global state machine (core.flow).
-- States (loading / create / play / unsupported) exclusively own their frame and input
-- handlers, while on-demand resources (boot core, language packs, future per-level assets)
-- all pass through the shared loading state before entering or resuming the target state.
local next <const> = next
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local table_create <const> = table.create
local table_insert <const> = table.insert
local table_remove <const> = table.remove
local tostring <const> = tostring

local soluna <const> = require "soluna"
local ltask <const> = require "ltask"
local flow_mod <const> = require "core.flow"
local lang <const> = require "core.language"
local progress <const> = require "core.progress"
local loader_mod <const> = require "core.loader"
local saves <const> = require "core.saves"
local input_mod <const> = require "nh.input"
local roles_mod <const> = require "nh.roles"
local session_mod <const> = require "nh.session"
local draw_mod <const> = require "ui.draw"
local layout_mod <const> = require "ui.layout"
local world_mod <const> = require "world.renderer"
local loading_screen_mod <const> = require "screens.loading"
local create_screen_mod <const> = require "screens.create"
local play_screen_mod <const> = require "screens.play"

global <const> none

local app_mod <const> = {}

function app_mod.new(args)
	local batch <const> = args.batch
	local settings <const> = soluna.settings()
	local IS_DEBUG <const> = settings.debug == true

	-- Boot English catalog & Latin pixel font BEFORE NetHack calls chdir().
	local init_lang <const>, locale_resolved = lang.init(settings.lang)
	local user_toggled_lang = false

	local tracker <const> = progress.new()
	local draw_ctx <const> = draw_mod.new()
	local ui_layout <const> = layout_mod.new(args.width, args.height)
	local world <const> = world_mod.new(args.width, args.height)
	local loading_screen <const> = loading_screen_mod.new(ui_layout, tracker, draw_ctx)

	local create
	local play
	local session
	local loader
	local flow
	local active_gate = nil
	local suspended_state = nil
	local loading_frames = 0

	-- Transition to target state; while viewport is unsupported, record the target
	-- so resizing back to a playable size lands directly in the up-to-date state.
	local function goto_state(name, arg)
		if flow:name() == "unsupported" and name ~= "unsupported" then
			suspended_state = name
			return
		end
		flow:switch(name, arg)
	end

	local function complete_gate(gate)
		active_gate = nil
		tracker:reset()
		local target <const> = gate.on_complete and gate.on_complete(gate.results) or gate.return_state
		if target then
			goto_state(target)
		end
	end

	local function start_gate(gate)
		if gate.started then
			return
		end
		gate.started = true
		local order <const> = gate.order
		for i = 1, #order do
			local id <const> = order[i]
			if gate.pending[id] and loader:request(id, true) then
				gate.pending[id] = nil
				gate.results[id] = true
				tracker:remove(id)
			end
		end
		if next(gate.pending) == nil and not gate.failed_required and active_gate == gate then
			complete_gate(gate)
		end
	end

	-- Unified on-demand resource gate: callers declare required/optional resource IDs
	-- (startup core + initial language, language switch, or future per-level texture packs).
	-- Ready batches finish immediately without leaving the current state; missing batches
	-- switch to the shared loading state, isolating input and realtime ticks until settled.
	local function enter_with_resources(opts)
		local reqs <const> = opts.required
		local opt_list <const> = opts.optional
		local defer_frame <const> = opts.defer_frame == true
		local results <const> = table_create(0, 4)
		local pending <const> = table_create(0, 4)
		local optional <const> = table_create(0, 2)
		local order <const> = table_create(4, 0)
		local missing = false

		if reqs then
			for i = 1, #reqs do
				local id <const> = reqs[i]
				if (not defer_frame) and loader:ensure_sync(id) then
					results[id] = true
				elseif loader:is_ready(id) then
					results[id] = true
				else
					missing = true
					pending[id] = true
					order[#order + 1] = id
				end
			end
		end
		if opt_list then
			for i = 1, #opt_list do
				local id <const> = opt_list[i]
				optional[id] = true
				if (not defer_frame) and loader:ensure_sync(id) then
					results[id] = true
				elseif loader:is_ready(id) then
					results[id] = true
				else
					missing = true
					pending[id] = true
					order[#order + 1] = id
				end
			end
		end

		local return_state <const> = opts.return_state or flow:name()
		if not missing then
			local target <const> = opts.on_complete and opts.on_complete(results) or return_state
			if target and target ~= flow:name() then
				goto_state(target)
			end
			return
		end

		if loader.error then
			active_gate = {
				pending = pending,
				optional = optional,
				order = order,
				results = results,
				failed_required = true,
				started = true,
				return_state = return_state,
				on_complete = opts.on_complete,
			}
			goto_state("loading")
			return
		end

		tracker:reset()
		loading_frames = 0
		for i = 1, #order do
			local id <const> = order[i]
			tracker:update(id, {
				label_key = loader:stage_label_key(id, false, nil),
				current = "",
				done = 0,
				total = 0,
				ready = false,
				error = nil,
			})
		end

		local gate <const> = {
			pending = pending,
			optional = optional,
			order = order,
			results = results,
			failed_required = false,
			started = false,
			return_state = return_state,
			on_complete = opts.on_complete,
		}
		active_gate = gate
		goto_state("loading")
		if not defer_frame then
			start_gate(gate)
		end
	end

	session = session_mod.new(IS_DEBUG, settings.player, function(snap)
		play:sync_snapshot(snap)
	end)

	loader = loader_mod.new(tracker, function(id, ok)
		local gate <const> = active_gate
		if not gate or not gate.pending[id] then
			return
		end
		gate.pending[id] = nil
		gate.results[id] = ok
		if not ok then
			if gate.optional[id] then
				tracker:remove(id)
			else
				gate.failed_required = true
			end
		end
		if next(gate.pending) == nil and not gate.failed_required then
			complete_gate(gate)
		end
	end)

	-- Stream missing CJK/Kana fallback font strictly on demand (never during ASCII boot)
	-- without changing the user's active UI language or leaving the current state.
	draw_ctx:set_font_request_cb(function(pack_name)
		if pack_name then
			local id <const> = "lang_" .. pack_name
			if not loader:is_ready(id) and not loader:is_loading(id) then
				loader:request(id, false)
			end
		end
	end)

	local function toggle_language()
		user_toggled_lang = true
		local target <const> = lang.toggle_target()
		local id <const> = "lang_" .. target
		enter_with_resources({
			optional = { id },
			on_complete = function(res)
				if res[id] then
					lang.switch(target)
				end
			end,
		})
	end

	local function remove_save_by_id(list, id)
		for i = 1, #list do
			if list[i].id == id then
				table_remove(list, i)
				return true
			end
		end
		return false
	end

	local function insert_save_sorted(list, slot)
		for i = 1, #list do
			local cur <const> = list[i]
			if slot.saved_at > cur.saved_at or (slot.saved_at == cur.saved_at and slot.id > cur.id) then
				table_insert(list, i, slot)
				return
			end
		end
		list[#list + 1] = slot
	end

	local function return_to_create()
		if not session.started then
			return
		end
		local captured <const>, consumed_id <const> = session:finalize_exit(loader)
		play:reset()
		world:reset_play_state()
		if consumed_id or captured then
			local list <const> = create.saves
			if consumed_id then
				remove_save_by_id(list, consumed_id)
			end
			if captured then
				insert_save_sorted(list, captured)
			end
			create:sync_saves(list)
		end
		goto_state("create")
		if captured and captured.history_meta_failed then
			create:show_notice("history_meta_failed")
		end
	end

	local function ensure_world_slices()
		if world.world_ready then
			return true
		end
		tracker:update("world", {
			label_key = "loading.world",
			current = "",
			done = 0,
			total = 0,
			ready = false,
			error = nil,
		})
		goto_state("loading")
		local ok <const>, err <const> = pcall(world.ensure_world_assets, world)
		if not ok then
			print("[nh.soluna] " .. tostring(err))
			session.start_error = tostring(err)
			tracker:update("world", {
				label_key = "loading.failed",
				ready = false,
				error = session.start_error,
			})
			return false
		end
		tracker:reset()
		return true
	end

	local function launch_new_game(cfg)
		if session.started then
			return
		end
		if not ensure_world_slices() then
			return
		end
		local ok <const>, err <const> = session:start_new(loader, tracker, cfg)
		if ok then
			goto_state("play")
		elseif session.start_error then
			goto_state("loading")
		else
			if flow:name() ~= "create" then
				goto_state("create")
			end
			if err then
				create:show_notice(err)
			end
		end
	end

	local function resume_saved_game(slot)
		if session.started then
			return
		end
		if not ensure_world_slices() then
			return
		end
		local ok <const>, reason <const> = session:start_resume(loader, tracker, slot)
		if ok then
			goto_state("play")
		elseif session.start_error then
			goto_state("loading")
		else
			if flow:name() ~= "create" then
				goto_state("create")
			end
			if reason then
				create.savelist:close()
				if remove_save_by_id(create.saves, slot.id) then
					create:sync_saves(create.saves)
				end
				create:show_notice(reason)
			end
		end
	end

	local function delete_saved_game(slot)
		if session.started or not slot then
			return
		end
		if saves.delete(slot, session:nh_mod()) and remove_save_by_id(create.saves, slot.id) then
			create:sync_saves(create.saves)
		end
	end

	create = create_screen_mod.new({
		world = world,
		draw_ctx = draw_ctx,
		is_debug = IS_DEBUG,
		on_launch = launch_new_game,
		on_resume = resume_saved_game,
		on_delete_save = delete_saved_game,
		on_toggle_lang = toggle_language,
	})

	play = play_screen_mod.new({
		world = world,
		session = session,
		ui_layout = ui_layout,
		draw_ctx = draw_ctx,
		on_toggle_lang = toggle_language,
		on_return_to_create = return_to_create,
	})

	local function load_world_assets()
		if world.ready or session.start_error then
			return
		end
		local ok <const>, err <const> = pcall(world.load_assets, world)
		if not ok then
			print("[nh.soluna] " .. tostring(err))
			session.start_error = tostring(err)
			tracker:update("world", {
				label_key = "loading.failed",
				ready = false,
				error = session.start_error,
			})
		end
	end

	local function finish_startup(res)
		if init_lang then
			local init_id <const> = "lang_" .. init_lang
			if res and res[init_id] then
				lang.switch(init_lang)
			else
				-- Initial requested language pack failed: sync title honestly to active English fallback.
				lang.apply_title()
			end
		end
		load_world_assets()
		if not world.ready or session.start_error then
			return "loading"
		end
		if not session:ensure_loaded(loader, tracker) then
			return "loading"
		end
		if not locale_resolved and not user_toggled_lang then
			locale_resolved = true
			local sys_lang <const> = lang.resolve_locale(session:system_locale())
			if sys_lang ~= lang.current() and lang.load_pack(sys_lang) then
				lang.switch(sys_lang)
			end
		end
		local info <const> = session:creation_info()
		local initial_saves <const> = saves.list(loader.save_dir)
		local init_player = settings.player
		if IS_DEBUG then
			init_player = nil
		end
		local roles <const> = roles_mod.new(info, init_player)
		create:init_roles(roles, initial_saves)
		return "create"
	end

	local loading_hx, loading_hy = -1, -1
	local function retry_loading()
		if active_gate and active_gate.failed_required then
			loader.error = nil
			session.start_error = nil
			active_gate.failed_required = false
			active_gate.started = false
			loading_frames = 0
		end
	end

	-- Explicit top-level states: each owns its own frame & input methods exclusively.
	local states <const> = {
		loading = {
			mouse_move = function(x, y)
				loading_hx, loading_hy = x or -1, y or -1
			end,
			mouse_button = function(btn, pressed)
				if btn == 0 and pressed == 1 then
					loading_screen:handle_loading_click(loading_hx, loading_hy, retry_loading)
				end
			end,
			touch_begin = function(x, y)
				loading_hx, loading_hy = x or -1, y or -1
				loading_screen:handle_loading_click(loading_hx, loading_hy, retry_loading)
			end,
			frame = function()
				if active_gate and not active_gate.started then
					if loading_frames >= 1 then
						start_gate(active_gate)
						if flow:name() ~= "loading" then
							return
						end
					else
						loading_frames = loading_frames + 1
					end
				end
				loading_screen:draw_loading(batch, draw_ctx, loading_hx, loading_hy)
			end,
		},
		create = {
			leave = function()
				create:deactivate()
			end,
			mouse_move = function(x, y)
				create:on_mouse_move(x, y)
			end,
			mouse_scroll = function(dy)
				create:on_mouse_scroll(dy)
			end,
			touch_begin = function(x, y)
				create:on_pointer_down(x, y)
			end,
			touch_moved = function(x, y)
				create:on_mouse_move(x, y)
			end,
			touch_end = function()
				create:on_pointer_up()
			end,
			touch_cancelled = function()
				create:on_pointer_up(true)
			end,
			mouse_button = function(btn, pressed)
				if btn ~= 0 then return end
				if pressed == 0 then
					create:on_pointer_up()
				elseif pressed == 1 then
					create:on_pointer_down()
				end
			end,
			key = function(keycode, was_down)
				if keycode == input_mod.K_F2 then
					if not was_down then
						toggle_language()
					end
					return
				end
				if keycode == input_mod.K_F4 then
					if not was_down then
						create:cycle_tod()
					end
					return
				end
				create:on_key_down(keycode, was_down)
			end,
			char = function(codepoint)
				create:on_char(codepoint)
			end,
			frame = function(dt, clock)
				create:draw(batch, draw_ctx, dt, clock, draw_ctx.ui_font())
			end,
		},
		play = {
			leave = function()
				play:deactivate()
				session:reset_idle()
			end,
			mouse_move = function(x, y)
				play:on_mouse_move(x, y)
			end,
			mouse_scroll = function(dy)
				play:on_mouse_scroll(dy)
			end,
			touch_begin = function(x, y)
				play:on_touch_begin(x, y)
			end,
			touch_moved = function(x, y)
				play:on_touch_moved(x, y)
			end,
			touch_end = function(x, y)
				play:on_touch_end(x, y)
			end,
			touch_cancelled = function()
				play:on_touch_cancelled()
			end,
			mouse_button = function(btn, pressed)
				play:on_mouse_button(btn, pressed)
			end,
			key = function(keycode, was_down)
				if keycode == input_mod.K_F2 then
					if not was_down then
						toggle_language()
					end
					return
				end
				if IS_DEBUG and keycode == input_mod.K_F3 then
					if not was_down then
						play:toggle_debug()
					end
					return
				end
				if keycode == input_mod.K_F4 then
					if not was_down then
						play:cycle_tod()
					end
					return
				end
				play:on_key_down(keycode, was_down)
			end,
			char = function(codepoint)
				play:on_char(codepoint)
			end,
			frame = function(dt, clock)
				session:refresh(false)
				if session.snap and session.snap.exited and session.snap.saved then
					return_to_create()
					if flow:name() == "create" then
						create:draw(batch, draw_ctx, dt, clock, draw_ctx.ui_font())
					end
					return
				end
				if not session.snap then
					loading_screen:draw_loading(batch, draw_ctx)
					return
				end
				play:draw(batch, draw_ctx, dt, clock, draw_ctx.mono_font(), draw_ctx.ui_font())
			end,
		},
		unsupported = {
			enter = function(_, prev_name)
				if prev_name and prev_name ~= "unsupported" then
					suspended_state = prev_name
				end
			end,
			frame = function()
				if active_gate and not active_gate.started then
					start_gate(active_gate)
				end
				loading_screen:draw_unsupported(batch, draw_ctx)
			end,
		},
	}

	flow = flow_mod.new(states)

	-- Declare initial CreateScreen resource requirements through the unified gate.
	-- Native builds load world & stage .dl manifests + PNGs BEFORE libnh chdir().
	enter_with_resources({
		required = { "extlua", "nhdata", "world" },
		optional = init_lang and { "lang_" .. init_lang } or nil,
		defer_frame = loader.is_web,
		return_state = "loading",
		on_complete = finish_startup,
	})
	if world.unsupported then
		flow:switch("unsupported")
	end

	local clock = 0
	local last_now = ltask.counter()
	local last_pace_active = nil
	local callback <const> = {}

	function callback.window_resize(w, h)
		ui_layout:resize(w, h)
		world:resize(w, h)
		if world.unsupported then
			if flow:name() ~= "unsupported" then
				flow:switch("unsupported")
			end
		elseif flow:name() == "unsupported" then
			local target <const> = suspended_state or "loading"
			suspended_state = nil
			flow:switch(target)
		end
	end

	function callback.window_focus(focused)
		if not focused then
			create:on_focus_lost()
			play:on_focus_lost()
		end
	end

	function callback.mouse_move(x, y)
		local fn <const> = flow:current().mouse_move
		if fn then fn(x, y) end
	end

	function callback.mouse_scroll(dy, dx)
		local fn <const> = flow:current().mouse_scroll
		if fn then fn(dy, dx) end
	end

	function callback.touch_begin(x, y)
		local fn <const> = flow:current().touch_begin
		if fn then fn(x, y) end
	end

	function callback.touch_moved(x, y)
		local fn <const> = flow:current().touch_moved
		if fn then fn(x, y) end
	end

	function callback.touch_end(x, y)
		local fn <const> = flow:current().touch_end
		if fn then fn(x, y) end
	end

	function callback.touch_cancelled()
		local fn <const> = flow:current().touch_cancelled
		if fn then fn() end
	end

	function callback.mouse_button(btn, pressed)
		local fn <const> = flow:current().mouse_button
		if fn then fn(btn, pressed) end
	end

	function callback.key(keycode, pressed)
		if pressed ~= 1 then
			-- Always forward key-up and modifier release across state transitions so held keys never stick.
			play:on_key_up(keycode)
			return
		end
		local was_down <const>, is_mod <const> = play:track_key_down(keycode)
		if is_mod then
			return
		end
		local fn <const> = flow:current().key
		if fn then fn(keycode, was_down) end
	end

	function callback.char(codepoint)
		local fn <const> = flow:current().char
		if fn then fn(codepoint) end
	end

	function callback.frame()
		local now <const> = ltask.counter()
		local dt = now - last_now
		last_now = now
		if dt < 0 then
			dt = 0
		elseif dt > 0.25 then
			dt = 0.25
		end
		clock = clock + dt
		flow:current().frame(dt, clock)
		if loader.is_web then
			local st <const> = flow:name()
			local active <const> = (st == "loading" and active_gate ~= nil and not active_gate.failed_required)
				or (st == "play" and (not session.snap or play:is_animating()))
				or (st == "create" and create:is_animating())
			if active ~= last_pace_active then
				last_pace_active = active
				print(active and "[RENDER-PACE] active" or "[RENDER-PACE] idle")
			end
		end
	end

	return callback
end

return app_mod
