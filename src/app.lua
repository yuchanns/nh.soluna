-- Application lifecycle controller: bootstrap, staged loading, language switching,
-- global shortcuts, and screen switching across loading -> create -> play.
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local tostring <const> = tostring

local soluna <const> = require "soluna"
local ltask <const> = require "ltask"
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
	local pending_lang, locale_resolved = lang.init(settings.lang)
	local user_toggled_lang = false

	local tracker <const> = progress.new()
	local draw_ctx <const> = draw_mod.new()
	local ui_layout <const> = layout_mod.new(args.width, args.height)
	local world <const> = world_mod.new(args.width, args.height)
	local loading_screen <const> = loading_screen_mod.new(args.width, args.height)

	local create
	local play
	local session
	local loader
	local create_ready = false
	local pending_capture = nil

	session = session_mod.new(IS_DEBUG, settings.player, function(snap)
		play:sync_snapshot(snap)
	end)

	local function apply_lang_switch(name)
		if lang.switch(name) then
			loader:refresh_labels()
			local _, ui_font <const> = draw_ctx:sync_fonts()
			if create and not session.started then
				local busy <const> = (pending_lang ~= nil) and loader:is_lang_loading(pending_lang)
				create:on_lang_changed(ui_font, busy)
			end
			if play then
				play:on_resize()
			end
		end
	end

	loader = loader_mod.new(tracker, function(name, ok)
		if ok and pending_lang == name then
			pending_lang = nil
			apply_lang_switch(name)
		elseif not ok and pending_lang == name then
			pending_lang = nil
		end
	end)

	-- Stream missing CJK/Kana fallback font strictly on demand (never during ASCII boot)
	-- without changing the user's active UI language.
	draw_ctx:set_font_request_cb(function(pack_name)
		if pack_name and not lang.is_ready(pack_name) and not loader:is_lang_loading(pack_name) then
			loader:request_lang(pack_name)
		end
	end)

	local function toggle_language()
		user_toggled_lang = true
		if pending_lang then
			pending_lang = nil
			return
		end
		local target <const> = lang.toggle_target()
		if loader:request_lang(target) then
			apply_lang_switch(target)
		else
			pending_lang = target
		end
	end

	local function refresh_saves()
		create:sync_saves(saves.list(loader.play_dir))
	end

	local function retry_pending_capture()
		local ok <const>, rem <const>, reason <const> = saves.retry_pending(loader.play_dir, pending_capture, session:nh_mod())
		pending_capture = rem
		refresh_saves()
		if ok then
			create:clear_notice()
			return true
		end
		create:show_notice(reason or "save_capture_failed")
		return false
	end

	local function return_to_create()
		if not session.started then
			return
		end
		local notice <const>, pending <const> = session:finalize_exit(loader)
		if pending then
			pending_capture = pending
		end
		play:reset()
		world:reset_play_state()
		refresh_saves()
		create:on_resize()
		if notice then
			create:show_notice(notice)
		end
	end

	local function launch_new_game(cfg)
		if session.started then
			return
		end
		if pending_capture and not retry_pending_capture() then
			return
		end
		local ok <const>, err <const> = session:start_new(loader, tracker, cfg)
		if ok then
			create:deactivate()
		elseif err then
			create:show_notice(err)
		end
	end

	local function resume_saved_game(slot)
		if session.started then
			return
		end
		if pending_capture and not retry_pending_capture() then
			return
		end
		local ok <const>, reason <const> = session:start_resume(loader, tracker, slot)
		if ok then
			create:deactivate()
		elseif reason then
			create.savelist:close()
			refresh_saves()
			create:show_notice(reason)
		end
	end

	local function delete_saved_game(slot)
		if session.started or not slot then
			return
		end
		local ok <const>, err <const> = saves.delete_slot(slot, session:nh_mod())
		refresh_saves()
		if not ok then
			create.savelist:close()
			create:show_notice(err or "save_delete_failed")
		end
	end

	create = create_screen_mod.new({
		world = world,
		draw_ctx = draw_ctx,
		is_debug = IS_DEBUG,
		on_launch = launch_new_game,
		on_resume = resume_saved_game,
		on_delete_save = delete_saved_game,
		on_retry_capture = retry_pending_capture,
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

	local loading_frames = 0
	local clock = 0
	local last_now = ltask.counter()

	local function load_world_assets()
		if world.ready or session.start_error then
			return
		end
		local ok <const>, err <const> = pcall(world.load_assets, world)
		if not ok then
			print("[nh.soluna] " .. tostring(err))
			session.start_error = tostring(err)
			tracker:update("world", {
				label = lang.t("loading.failed"),
				ready = false,
				error = session.start_error,
			})
		end
	end

	-- Native builds load world & stage .dl manifests + PNGs BEFORE libnh chdir().
	if not loader.is_web and loader.world_ready then
		load_world_assets()
	end

	local function create_active()
		return not world.unsupported and create_ready and not session.started
	end

	local function play_active()
		return not world.unsupported and session.started and session.snap ~= nil
	end

	local callback <const> = {}

	function callback.window_resize(w, h)
		ui_layout:resize(w, h)
		loading_screen:resize(w, h)
		world:resize(w, h)
		if world.unsupported then
			if not session.started then
				create:deactivate()
			end
			play:deactivate()
		end
		if not session.started then
			create:on_resize()
		end
		play:on_resize()
	end

	function callback.window_focus(focused)
		if not focused then
			create:on_focus_lost()
			play:on_focus_lost()
		end
	end

	function callback.mouse_move(x, y)
		if create_active() then
			create:on_mouse_move(x, y)
		end
		play:on_mouse_move(x, y)
	end

	function callback.mouse_scroll(dy, _dx)
		if create_active() then
			create:on_mouse_scroll(dy)
		elseif play_active() then
			play:on_mouse_scroll(dy)
		end
	end

	function callback.touch_begin(x, y)
		if create_active() then
			create:on_pointer_down(x, y)
		elseif play_active() then
			play:on_touch_begin(x, y)
		end
	end

	function callback.touch_moved(x, y)
		if create_active() then
			create:on_mouse_move(x, y)
		elseif play_active() then
			play:on_touch_moved(x, y)
		end
	end

	function callback.touch_end(x, y)
		if create_active() then
			create:on_pointer_up()
		elseif play_active() then
			play:on_touch_end(x, y)
		end
	end

	function callback.touch_cancelled()
		if create_active() then
			create:on_pointer_up(true)
		elseif play_active() then
			play:on_touch_cancelled()
		end
	end

	function callback.mouse_button(btn, pressed)
		if btn ~= 0 then
			return
		end
		if pressed == 0 then
			if create_active() then
				create:on_pointer_up()
			end
			return
		end
		if pressed ~= 1 then
			return
		end
		if create_active() then
			create:on_pointer_down()
		elseif play_active() then
			play:on_pointer_down()
		end
	end

	function callback.key(keycode, pressed)
		if pressed ~= 1 then
			-- Always forward key-up and modifier release even when inactive / unsupported
			-- so held directional repeat and Shift/Ctrl/Alt/Super state never get stuck.
			play:on_key_up(keycode)
			return
		end
		local was_down <const>, is_mod <const> = play:track_key_down(keycode)
		if is_mod then
			return
		end
		if keycode == input_mod.K_F2 then
			if not was_down then
				toggle_language()
			end
			return
		end
		if create_active() then
			if keycode == input_mod.K_F4 then
				if not was_down then
					create:cycle_tod()
				end
				return
			end
			create:on_key_down(keycode, was_down)
			return
		end
		if not play_active() then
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
	end

	function callback.char(codepoint)
		if create_active() then
			create:on_char(codepoint)
		elseif play_active() then
			play:on_char(codepoint)
		end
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

		local mono_font <const>, ui_font <const> = draw_ctx:sync_fonts()
		if world.unsupported then
			create:deactivate()
			play:deactivate()
			loading_screen:draw_unsupported(batch, draw_ctx)
			return
		end

		if not create_ready then
			if loader.is_web and not loader.core_requested then
				if loading_frames >= 1 then
					loader:request_core()
					if pending_lang then
						loader:request_lang(pending_lang)
					end
				else
					loading_frames = loading_frames + 1
				end
			end
			if not world.ready and loader.world_ready then
				load_world_assets()
			end
			if loader.extlua_ready and loader.nhdata_ready and world.ready and not session.start_error then
				if session:ensure_loaded(loader, tracker) then
					if not locale_resolved and not user_toggled_lang then
						locale_resolved = true
						local sys_lang <const> = lang.resolve_locale(session:system_locale())
						if sys_lang ~= lang.current() and lang.load_pack(sys_lang) then
							apply_lang_switch(sys_lang)
						end
					end
					local info <const> = session:creation_info()
					local cap_ok <const>, rem_pending <const>, cap_reason <const> = saves.retry_pending(loader.play_dir, pending_capture, session:nh_mod())
					pending_capture = rem_pending
					local initial_saves <const> = saves.list(loader.play_dir)
					local init_player = settings.player
					if IS_DEBUG then
						init_player = nil
					end
					local roles <const> = roles_mod.new(info, init_player)
					create:init_roles(roles, initial_saves)
					if not cap_ok then
						create:show_notice(cap_reason or "save_capture_failed")
					end
					create_ready = true
				end
			end
			if not create_ready then
				play:deactivate()
				loading_screen:draw_loading(batch, draw_ctx, tracker, session.start_error or loader.error)
				return
			end
		end

		local lang_busy <const> = (pending_lang ~= nil) and loader:is_lang_loading(pending_lang)
		if session.start_error then
			play:deactivate()
			loading_screen:draw_loading(batch, draw_ctx, tracker, session.start_error)
			return
		end
		if not session.started then
			create:draw(batch, draw_ctx, dt, clock, lang_busy, ui_font)
			return
		end

		session:refresh(false)
		if session.snap and session.snap.exited and (session.snap.saved or session.snap.restore_failed) then
			return_to_create()
			create:draw(batch, draw_ctx, dt, clock, lang_busy, ui_font)
			return
		end

		if not session.snap then
			loading_screen:draw_loading(batch, draw_ctx, tracker, session.start_error or loader.error)
			return
		end

		play:draw(batch, draw_ctx, dt, clock, lang_busy, mono_font, ui_font)
	end

	return callback
end

return app_mod
