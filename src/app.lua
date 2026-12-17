-- Application lifecycle controller: bootstrap, staged loading, language switching,
-- global shortcuts, and screen switching between screens.loading and screens.play.
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local tostring <const> = tostring

local soluna <const> = require "soluna"
local soluna_app <const> = require "soluna.app"
local ltask <const> = require "ltask"
local lang <const> = require "core.language"
local progress <const> = require "core.progress"
local loader_mod <const> = require "core.loader"
local input_mod <const> = require "nh.input"
local session_mod <const> = require "nh.session"
local draw_mod <const> = require "ui.draw"
local layout_mod <const> = require "ui.layout"
local world_mod <const> = require "world.renderer"
local loading_screen_mod <const> = require "screens.loading"
local play_screen_mod <const> = require "screens.play"

global <const> none

local app_mod <const> = {}

function app_mod.new(args)
	local batch <const> = args.batch
	local settings <const> = soluna.settings()
	local IS_DEBUG <const> = settings.debug == true

	-- Boot English catalog & monospace font BEFORE NetHack calls chdir().
	local pending_lang = lang.init(settings.lang)

	local tracker <const> = progress.new()
	local draw_ctx <const> = draw_mod.new()
	local ui_layout <const> = layout_mod.new(args.width, args.height)
	local world <const> = world_mod.new(args.width, args.height)
	local loading_screen <const> = loading_screen_mod.new(args.width, args.height)

	local play
	local session
	session = session_mod.new(IS_DEBUG, settings.player, function(snap)
		play:sync_snapshot(snap)
	end)

	local loader
	local function apply_lang_switch(name)
		if lang.switch(name) then
			loader:refresh_labels()
			draw_ctx:sync_fonts()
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

	local function toggle_language()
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

	local function quit_native()
		if soluna.platform ~= "wasm" then
			soluna_app.quit()
		end
	end

	play = play_screen_mod.new({
		world = world,
		session = session,
		ui_layout = ui_layout,
		draw_ctx = draw_ctx,
		on_toggle_lang = toggle_language,
		on_quit = quit_native,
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

	-- Native builds load world .dl manifests + PNGs BEFORE libnh chdir().
	if not loader.is_web and loader.world_ready then
		load_world_assets()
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
			play:deactivate()
		end
		play:on_resize()
	end

	function callback.window_focus(focused)
		if focused == 0 then
			play:on_focus_lost()
		end
	end

	function callback.mouse_move(x, y)
		play:on_mouse_move(x, y)
	end

	function callback.mouse_scroll(dy, _dx)
		if play_active() then
			play:on_mouse_scroll(dy)
		end
	end

	function callback.touch_begin(x, y)
		if play_active() then
			play:on_pointer_down(x, y)
		end
	end

	function callback.mouse_button(btn, pressed)
		if pressed ~= 1 or btn ~= 0 then
			return
		end
		if play_active() then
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
		if play_active() then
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
			play:deactivate()
			loading_screen:draw_unsupported(batch, draw_ctx)
			return
		end

		if not session.started then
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
			if loader.extlua_ready and loader.nhdata_ready and world.ready then
				session:start(loader, tracker)
			end
			if not session.started then
				play:deactivate()
				loading_screen:draw_loading(batch, draw_ctx, tracker, session.start_error or loader.error)
				return
			end
		end

		local lang_busy <const> = (pending_lang ~= nil) and loader:is_lang_loading(pending_lang)
		play:draw(batch, draw_ctx, dt, clock, lang_busy, mono_font, ui_font)
	end

	return callback
end

return app_mod
