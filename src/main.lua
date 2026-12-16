-- nh.soluna — NetHack 5.0 formal Soluna entry point (shared by main.game and debug.game).
-- Always-on real-time world tick (LOGIC_STEP = 0.5s, 2 Hz) via ltask.counter():
--   * Space toggles Pause / Resume during normal play (auto-paused in modals/prompts)
--   * Every player action executes immediately and resets idle_acc = 0 (zero ghost double-turns)
--   * debug.game sets debug=true to launch NetHack in native -D Wizard mode + F3 Debug menu
local package <const> = package
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local math_max <const> = math.max
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local string_byte <const> = string.byte
local string_char <const> = string.char
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_sub <const> = string.sub
local table_create <const> = table.create
local tostring <const> = tostring

local soluna <const> = require "soluna"
local soluna_app <const> = require "soluna.app"
local ltask <const> = require "ltask"
local lang <const> = require "core.language"
local progress <const> = require "core.progress"
local loader_mod <const> = require "core.loader"
local input_mod <const> = require "nh.input"
local palette <const> = require "nh.palette"
local hud_mod <const> = require "ui.hud"
local world_mod <const> = require "world.renderer"

global <const> none

local args <const> = ...
local batch <const> = args.batch
local settings <const> = soluna.settings()
local IS_DEBUG <const> = settings.debug == true

-- Boot unified bundled font & i18n catalogs BEFORE NetHack thread chdir().
lang.init(settings.lang)

local tracker <const> = progress.new()
local loader <const> = loader_mod.new(tracker)
local inp <const> = input_mod.new()
local hud <const> = hud_mod.new(args.width, args.height)
local world <const> = world_mod.new(args.width, args.height)
local nh = nil

local LOGIC_STEP <const> = 0.5   -- 2 Hz real-time world cadence
local HOLD_DELAY <const> = 0.28  -- initial delay before held movement repeats
local HOLD_REPEAT <const> = 0.16 -- controlled repeat cadence while holding a direction
local PICK_NONE <const> = palette.PICK_NONE
local PICK_ONE <const> = palette.PICK_ONE
local PICK_ANY <const> = palette.PICK_ANY

local PLAYER_NAME <const> = IS_DEBUG and "wizard" or tostring(settings.player or "Player")
local NETHACK_OPTIONS <const> = "color,lit_corridor,showexp,time,hitpointbar,!autopickup,name:" .. PLAYER_NAME

-- Real NetHack 5.0 Wizard-mode actions exposed ONLY when launched via debug.game.
local DEBUG_ACTIONS <const> = IS_DEBUG and {
	{ ch = "a", key_label = "a -", label_key = "debug.wizmap",       ctrl_byte = 6  }, -- ^F
	{ ch = "b", key_label = "b -", label_key = "debug.wizlevelport", ctrl_byte = 22 }, -- ^V
	{ ch = "c", key_label = "c -", label_key = "debug.wizwish",      ctrl_byte = 23 }, -- ^W
	{ ch = "d", key_label = "d -", label_key = "debug.wizgenesis",   ctrl_byte = 7  }, -- ^G
	{ ch = "e", key_label = "e -", label_key = "debug.wizidentify",  ctrl_byte = 9  }, -- ^I
	{ ch = "f", key_label = "f -", label_key = "debug.wizdetect",    ctrl_byte = 5  }, -- ^E
	{ ch = "g", key_label = "g -", label_key = "debug.wizmakemap",   ext_name = "wizmakemap" },
	{ ch = "h", key_label = "h -", label_key = "debug.wizkill",      ext_name = "wizkill" },
	{ ch = "t", key_label = "t -", label_key = "debug.cycle_tod",    cycle_tod = true },
} or nil

local state <const> = {
	debug = IS_DEBUG,
	debug_actions = DEBUG_ACTIONS,
	debug_menu_open = false,
	pending_ext_cmd = nil,
	started = false,
	start_error = nil,
	loading_frames = 0,
	snap = nil,
	last_gen = -1,
	paused = false,
	idle_acc = 0,
	logic_step = LOGIC_STEP,
	clock = 0,
	last_now = ltask.counter(),
	-- Prompt-specific transient UI state (reset whenever active prompt identity changes)
	last_pkind = "none",
	last_pwin = 0,
	last_phow = 0,
	last_pquery = "",
	line_buf = "",
	modal_scroll = 0,
	menu_selected = {},
	ext_all = nil,
	ext_query = "",
	ext_filtered = {},
	ext_selected = 1,
	suppress_next_char = nil,
	hover_tx = nil,
	hover_ty = nil,
}

local function load_world_assets()
	if world.ready or state.start_error then
		return
	end
	local <const> ok, err = pcall(world.load_assets, world)
	if not ok then
		print("[nh.soluna] " .. tostring(err))
		state.start_error = tostring(err)
		tracker:update("world", {
			label = lang.t("loading.failed"),
			ready = false,
			error = state.start_error,
		})
	end
end

-- On native platforms, load world PNG sprite sheets BEFORE NetHack thread calls chdir().
if not loader.is_web and loader.world_ready then
	load_world_assets()
end

local function current_prompt_kind()
	local snap <const> = state.snap
	if not snap or not snap.prompt then
		return "none"
	end
	return snap.prompt.kind or "none"
end

local function refresh_ext_filter()
	local all <const> = state.ext_all
	local q <const> = string_lower(state.ext_query or "")
	local out <const> = state.ext_filtered
	local n = 0
	if all then
		for i = 1, #all do
			local cmd <const> = all[i]
			local name <const> = string_lower(cmd.name or "")
			local desc <const> = string_lower(cmd.desc or "")
			if q == "" or string_find(name, q, 1, true) or string_find(desc, q, 1, true) then
				n = n + 1
				out[n] = cmd
			end
		end
	end
	for i = n + 1, #out do
		out[i] = nil
	end
	if state.ext_selected > n then
		state.ext_selected = math_max(1, n)
	end
	state.modal_scroll = 0
end

local function find_ext_cmd_index(target_name)
	local all <const> = state.ext_all or nh.ext_cmds()
	state.ext_all = all
	for i = 1, #all do
		local cmd <const> = all[i]
		if cmd.name == target_name then
			return cmd.index
		end
	end
	return nil
end

local function sync_prompt_state(snap)
	local p <const> = snap.prompt
	local pkind <const> = (p and p.kind) or "none"
	local pwin <const> = (p and p.win) or 0
	local phow <const> = (p and p.how) or 0
	local pquery <const> = (p and p.query) or ""
	if pkind == state.last_pkind and pwin == state.last_pwin and phow == state.last_phow and pquery == state.last_pquery then
		return
	end
	state.last_pkind = pkind
	state.last_pwin = pwin
	state.last_phow = phow
	state.last_pquery = pquery
	state.modal_scroll = 0
	state.line_buf = ""
	state.menu_selected = {}
	inp:clear_hold()

	if pkind == "menu" and p.items then
		local items <const> = p.items
		local sel <const> = state.menu_selected
		for i = 1, #items do
			local item <const> = items[i]
			if item.selected then
				sel[item.index] = true
			end
		end
	elseif pkind == "extcmd" then
		state.ext_all = state.ext_all or nh.ext_cmds()
		if state.pending_ext_cmd then
			local target <const> = state.pending_ext_cmd
			state.pending_ext_cmd = nil
			local idx <const> = find_ext_cmd_index(target)
			if idx then
				state.idle_acc = 0
				nh.send_ext_cmd(idx)
				return
			end
		end
		state.ext_query = ""
		state.ext_selected = 1
		refresh_ext_filter()
	elseif pkind == "exited" then
		state.debug_menu_open = false
		print("[NH-EXIT]")
		nh.ack_exit()
	end
end

local function refresh_snapshot(force)
	if not state.started then
		return
	end
	local gen <const> = nh.generation()
	if force or gen ~= state.last_gen then
		state.last_gen = gen
		state.snap = nh.snapshot()
		sync_prompt_state(state.snap)
		world:sync_world(state.snap)
	end
end

local function act_send_key(byte_val)
	state.idle_acc = 0
	if nh.send_key(byte_val) then
		refresh_snapshot(false)
		return true
	end
	return false
end

local function act_send_pos(x, y, mod)
	state.idle_acc = 0
	if nh.send_pos(x, y, mod or 1) then
		refresh_snapshot(false)
		return true
	end
	return false
end

local function first_selected_menu_item()
	local items <const> = state.snap and state.snap.prompt and state.snap.prompt.items
	if not items then
		return nil
	end
	local sel <const> = state.menu_selected
	for i = 1, #items do
		local item <const> = items[i]
		if item.selectable and sel[item.index] then
			return item.index
		end
	end
	return nil
end

local function submit_menu_selected()
	local items <const> = state.snap and state.snap.prompt and state.snap.prompt.items
	local chosen <const> = table_create(items and #items or 4, 0)
	if items then
		local sel <const> = state.menu_selected
		for i = 1, #items do
			local item <const> = items[i]
			if sel[item.index] then
				chosen[#chosen + 1] = item.index
			end
		end
	end
	state.idle_acc = 0
	nh.send_menu(chosen)
	refresh_snapshot(false)
end

local function run_debug_action(act)
	state.debug_menu_open = false
	if not act then
		return
	end
	if act.cycle_tod then
		world:cycle_tod()
		return
	end
	if current_prompt_kind() ~= "poskey" then
		return
	end
	if act.ctrl_byte then
		act_send_key(act.ctrl_byte)
	elseif act.ext_name then
		state.pending_ext_cmd = act.ext_name
		act_send_key(35) -- '#' opens extcmd, which sync_prompt_state fulfills immediately
	end
end

local function start_nethack()
	if state.started or state.start_error then
		return
	end
	if not nh then
		local <const> mod, lerr = loader:load_nh()
		if not mod then
			print("[nh.soluna] " .. tostring(lerr))
			state.start_error = lang.t("error.start_failed", { code = tostring(lerr) })
			tracker:update("extlua", {
				label = lang.t("loading.failed"),
				ready = false,
				error = state.start_error,
			})
			return
		end
		nh = mod
	end
	tracker:update("nhdata", {
		label = lang.t("loading.starting"),
		done = 1,
		total = 1,
		ready = false,
	})
	local nh_args <const> = IS_DEBUG and { "-D", "-u", "wizard" } or { "-u", PLAYER_NAME }
	local ok, rc = nh.start({
		dir = loader.play_dir,
		args = nh_args,
		options = NETHACK_OPTIONS,
	})
	if not ok then
		state.start_error = lang.t("error.start_failed", { code = rc })
		tracker:update("nhdata", {
			label = lang.t("loading.failed"),
			ready = false,
			error = state.start_error,
		})
		return
	end
	state.started = true
	tracker:update("nhdata", {
		label = lang.t("loading.ready"),
		done = 1,
		total = 1,
		ready = true,
	})
	refresh_snapshot(true)
end

local function toggle_language()
	local next_lang <const> = lang.toggle()
	loader:refresh_labels()
	if next_lang == "schinese" and not lang.font_ready("schinese") then
		loader:request_cjk()
	end
end

local function toggle_pause()
	state.paused = not state.paused
	state.idle_acc = 0
	inp:clear_hold()
end

local function toggle_debug_menu()
	if not IS_DEBUG or not state.started then
		return
	end
	if state.debug_menu_open then
		state.debug_menu_open = false
		state.modal_scroll = 0
	elseif current_prompt_kind() == "poskey" then
		state.debug_menu_open = true
		state.modal_scroll = 0
		state.idle_acc = 0
		inp:clear_hold()
	end
end

local function scroll_modal(delta)
	state.modal_scroll = math_max(0, (state.modal_scroll or 0) + delta)
end

local callback <const> = {}

function callback.window_resize(w, h)
	hud:resize(w, h)
	world:resize(w, h)
end

function callback.mouse_move(x, y)
	hud:set_mouse(x, y)
	state.hover_tx, state.hover_ty = world:screen_to_tile(x, y)
end

function callback.mouse_scroll(dy, dx)
	local pkind <const> = current_prompt_kind()
	if state.debug_menu_open or pkind == "menu" or pkind == "text" or pkind == "extcmd" then
		local step <const> = dy > 0 and -3 or (dy < 0 and 3 or 0)
		if step ~= 0 then
			scroll_modal(step)
		end
	end
end

function callback.touch_begin(x, y)
	hud:set_mouse(x, y)
	state.hover_tx, state.hover_ty = world:screen_to_tile(x, y)
	callback.mouse_button(0, 1)
end

function callback.mouse_button(btn, pressed)
	if pressed ~= 1 or btn ~= 0 then
		return
	end
	if world.unsupported or not state.started or not state.snap then
		return
	end
	local pkind <const> = current_prompt_kind()
	local modal_open <const> = state.debug_menu_open or pkind == "menu" or pkind == "text" or pkind == "extcmd" or pkind == "exited"
	local hit <const> = hud:hit_test(hud.hover_x, hud.hover_y, modal_open)
	if not hit then
		if not modal_open and pkind == "poskey" then
			local tx <const>, ty <const> = world:screen_to_tile(hud.hover_x, hud.hover_y)
			if tx and ty then
				act_send_pos(tx, ty, 1)
			end
		end
		return
	end

	if hit.kind == "button" then
		if hit.id == "lang" then
			toggle_language()
		elseif hit.id == "debug" then
			toggle_debug_menu()
		elseif hit.id == "pause" then
			toggle_pause()
		elseif hit.id == "save" and pkind == "poskey" then
			act_send_key(string_byte("S"))
		elseif hit.id == "help" and pkind == "poskey" then
			act_send_key(string_byte("?"))
		end
		return
	end

	if hit.kind == "modal_action" then
		if state.debug_menu_open then
			state.debug_menu_open = false
		elseif pkind == "menu" then
			if hit.id == "confirm" then
				submit_menu_selected()
			elseif hit.id == "cancel" then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			end
		elseif pkind == "text" then
			state.idle_acc = 0
			nh.send_key(32)
			refresh_snapshot(false)
		elseif pkind == "extcmd" then
			state.idle_acc = 0
			nh.send_ext_cmd(-1)
			refresh_snapshot(false)
		end
		return
	end

	if hit.kind == "modal_row" then
		local row <const> = hit.row
		if state.debug_menu_open and row.debug_index then
			run_debug_action(DEBUG_ACTIONS[row.debug_index])
		elseif pkind == "menu" and row.selectable then
			local how <const> = state.snap.prompt.how or PICK_NONE
			if how == PICK_ONE then
				state.idle_acc = 0
				nh.send_menu({ row.index })
				refresh_snapshot(false)
			elseif how == PICK_ANY then
				state.menu_selected[row.index] = not state.menu_selected[row.index]
			elseif how == PICK_NONE then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			end
		elseif pkind == "extcmd" then
			state.idle_acc = 0
			nh.send_ext_cmd(row.ext_index)
			refresh_snapshot(false)
		end
	end
end

function callback.key(keycode, pressed)
	local down <const> = (pressed == 1)
	if inp:update_modifier(keycode, down) then
		return
	end
	if not down then
		inp:stop_hold(keycode)
		return
	end

	if keycode == input_mod.K_F2 then
		toggle_language()
		return
	end
	if IS_DEBUG and keycode == input_mod.K_F3 then
		toggle_debug_menu()
		return
	end
	if keycode == input_mod.K_F4 then
		world:cycle_tod()
		return
	end

	if world.unsupported or not state.started or not state.snap then
		return
	end

	if state.debug_menu_open then
		if keycode == input_mod.K_ESCAPE then
			state.debug_menu_open = false
			state.modal_scroll = 0
		elseif keycode == input_mod.K_UP then
			scroll_modal(-1)
		elseif keycode == input_mod.K_DOWN then
			scroll_modal(1)
		elseif keycode == input_mod.K_PAGE_UP then
			scroll_modal(-math_max(1, hud.visible_modal_rows - 2))
		elseif keycode == input_mod.K_PAGE_DOWN then
			scroll_modal(math_max(1, hud.visible_modal_rows - 2))
		end
		return
	end

	local pkind <const> = current_prompt_kind()
	local prompt <const> = state.snap.prompt

	if pkind == "exited" then
		if keycode == input_mod.K_ESCAPE and soluna.platform ~= "wasm" then
			soluna_app.quit()
		end
		return
	end

	if pkind == "text" then
		if keycode == input_mod.K_SPACE or keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER or keycode == input_mod.K_ESCAPE then
			state.suppress_next_char = (keycode == input_mod.K_SPACE) and 32 or nil
			state.idle_acc = 0
			nh.send_key(32)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_UP then
			scroll_modal(-1)
		elseif keycode == input_mod.K_DOWN then
			scroll_modal(1)
		elseif keycode == input_mod.K_PAGE_UP then
			scroll_modal(-math_max(1, hud.visible_modal_rows - 2))
		elseif keycode == input_mod.K_PAGE_DOWN then
			scroll_modal(math_max(1, hud.visible_modal_rows - 2))
		end
		return
	end

	if pkind == "menu" then
		local how <const> = prompt.how or PICK_NONE
		if keycode == input_mod.K_ESCAPE then
			state.idle_acc = 0
			nh.send_menu(nil)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			if how == PICK_ANY then
				submit_menu_selected()
			elseif how == PICK_ONE then
				local sel <const> = first_selected_menu_item()
				if sel then
					state.idle_acc = 0
					nh.send_menu({ sel })
					refresh_snapshot(false)
				end
			elseif how == PICK_NONE then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			end
		elseif keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			if how == PICK_ANY then
				submit_menu_selected()
			elseif how == PICK_NONE then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			else
				local items <const> = prompt.items
				local total <const> = items and #items or 0
				local max_scroll <const> = math_max(0, total - hud.visible_modal_rows)
				if (state.modal_scroll or 0) < max_scroll then
					scroll_modal(math_max(1, hud.visible_modal_rows - 2))
				else
					local sel <const> = first_selected_menu_item()
					if sel then
						state.idle_acc = 0
						nh.send_menu({ sel })
						refresh_snapshot(false)
					end
				end
			end
		elseif keycode == input_mod.K_UP then
			scroll_modal(-1)
		elseif keycode == input_mod.K_DOWN then
			scroll_modal(1)
		elseif keycode == input_mod.K_PAGE_UP then
			scroll_modal(-math_max(1, hud.visible_modal_rows - 2))
		elseif keycode == input_mod.K_PAGE_DOWN then
			scroll_modal(math_max(1, hud.visible_modal_rows - 2))
		end
		return
	end

	if pkind == "extcmd" then
		if keycode == input_mod.K_ESCAPE then
			state.idle_acc = 0
			nh.send_ext_cmd(-1)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_BACKSPACE then
			if #state.ext_query > 0 then
				state.ext_query = string_sub(state.ext_query, 1, -2)
				refresh_ext_filter()
			end
		elseif keycode == input_mod.K_UP then
			if state.ext_selected > 1 then
				state.ext_selected = state.ext_selected - 1
				if state.ext_selected <= state.modal_scroll then
					state.modal_scroll = state.ext_selected - 1
				end
			end
		elseif keycode == input_mod.K_DOWN then
			if state.ext_selected < #state.ext_filtered then
				state.ext_selected = state.ext_selected + 1
				if state.ext_selected > state.modal_scroll + hud.visible_modal_rows then
					state.modal_scroll = state.ext_selected - hud.visible_modal_rows
				end
			end
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local sel <const> = state.ext_filtered[state.ext_selected]
			state.idle_acc = 0
			nh.send_ext_cmd(sel and sel.index or -1)
			refresh_snapshot(false)
		end
		return
	end

	if pkind == "line" then
		if keycode == input_mod.K_ESCAPE then
			state.idle_acc = 0
			nh.send_line(nil)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			state.idle_acc = 0
			nh.send_line(state.line_buf)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_BACKSPACE then
			if #state.line_buf > 0 then
				state.line_buf = string_sub(state.line_buf, 1, -2)
			end
		end
		return
	end

	if pkind == "yn" then
		if keycode == input_mod.K_ESCAPE then
			act_send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local def <const> = prompt.def or ""
			act_send_key(#def > 0 and string_byte(def, 1) or 13)
		elseif keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			local def <const> = prompt.def or ""
			act_send_key(#def > 0 and string_byte(def, 1) or 32)
		end
		return
	end

	if pkind == "poskey" then
		if keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			toggle_pause()
			return
		end
		local dir_b <const> = inp:dir_byte(keycode)
		if dir_b then
			act_send_key(dir_b)
			inp:start_hold(keycode, dir_b)
			return
		end
		local ctrl_b <const> = inp:ctrl_byte(keycode)
		if ctrl_b then
			act_send_key(ctrl_b)
			return
		end
		if keycode == input_mod.K_ESCAPE then
			act_send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			act_send_key(13)
		elseif keycode == input_mod.K_TAB then
			act_send_key(9)
		end
	elseif pkind == "key" then
		local dir_b <const> = inp:dir_byte(keycode)
		if dir_b then
			act_send_key(dir_b)
		elseif keycode == input_mod.K_ESCAPE then
			act_send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			act_send_key(13)
		elseif keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			act_send_key(32)
		end
	end
end

function callback.char(codepoint)
	if state.suppress_next_char and codepoint == state.suppress_next_char then
		state.suppress_next_char = nil
		return
	end
	state.suppress_next_char = nil

	if world.unsupported or not state.started or not state.snap then
		return
	end
	if codepoint < 32 or codepoint > 126 then
		return
	end

	local ch <const> = string_char(codepoint)

	if state.debug_menu_open then
		for i = 1, #DEBUG_ACTIONS do
			local act <const> = DEBUG_ACTIONS[i]
			if act.ch == ch then
				run_debug_action(act)
				return
			end
		end
		return
	end

	local pkind <const> = current_prompt_kind()
	local prompt <const> = state.snap.prompt

	if pkind == "line" then
		if #state.line_buf < 120 then
			state.line_buf = state.line_buf .. ch
		end
		return
	end

	if pkind == "extcmd" then
		if codepoint >= 33 and codepoint <= 126 and #state.ext_query < 40 then
			state.ext_query = state.ext_query .. ch
			refresh_ext_filter()
		end
		return
	end

	if pkind == "menu" then
		local items <const> = prompt.items
		local how <const> = prompt.how or PICK_NONE
		if how == PICK_NONE then
			state.idle_acc = 0
			nh.send_menu(nil)
			refresh_snapshot(false)
			return
		end
		if not items then
			return
		end
		for i = 1, #items do
			local item <const> = items[i]
			if item.selectable and item.ch == ch then
				if how == PICK_ONE then
					state.idle_acc = 0
					nh.send_menu({ item.index })
					refresh_snapshot(false)
				elseif how == PICK_ANY then
					state.menu_selected[item.index] = not state.menu_selected[item.index]
				end
				return
			end
		end
		return
	end

	if pkind == "text" then
		if ch == "q" or ch == "Q" or ch == " " then
			state.idle_acc = 0
			nh.send_key(32)
			refresh_snapshot(false)
		elseif ch == "j" then
			scroll_modal(1)
		elseif ch == "k" then
			scroll_modal(-1)
		end
		return
	end

	if pkind == "yn" or pkind == "key" then
		act_send_key(codepoint)
		return
	end

	if pkind == "poskey" then
		if inp.ctrl or inp.super then
			return
		end
		act_send_key(codepoint)
	end
end

function callback.frame()
	local now <const> = ltask.counter()
	local dt = now - state.last_now
	state.last_now = now
	if dt < 0 then
		dt = 0
	elseif dt > 0.25 then
		dt = 0.25
	end
	state.clock = state.clock + dt

	if world.unsupported then
		hud:draw_unsupported(batch)
		return
	end

	if not state.started then
		if loader.is_web and not loader.core_requested then
			if state.loading_frames >= 1 then
				loader:request_core()
			else
				state.loading_frames = state.loading_frames + 1
			end
		end
		if not world.ready and loader.world_ready then
			load_world_assets()
		end
		if loader.extlua_ready and loader.nhdata_ready and world.ready then
			start_nethack()
		end
		if not state.started then
			hud:draw_loading(batch, tracker, state.start_error or loader.error)
			return
		end
	end

	refresh_snapshot(false)

	local pkind <const> = current_prompt_kind()
	if pkind == "poskey" and not state.paused and not state.debug_menu_open then
		local rep <const> = inp:step_hold(dt, HOLD_DELAY, HOLD_REPEAT)
		if rep then
			act_send_key(rep)
		else
			state.idle_acc = state.idle_acc + dt
			if state.idle_acc >= LOGIC_STEP then
				state.idle_acc = 0
				if nh.send_key(46) then -- '.' wait one turn
					refresh_snapshot(false)
				end
			end
		end
	else
		if pkind ~= "poskey" then
			state.idle_acc = 0
		end
	end

	local modal_open <const> = state.debug_menu_open or pkind == "menu" or pkind == "text" or pkind == "extcmd" or pkind == "exited"
	local htx <const> = (not modal_open and pkind == "poskey") and state.hover_tx or nil
	local hty <const> = (not modal_open and pkind == "poskey") and state.hover_ty or nil
	local world_drawn <const> = world:draw(batch, state.snap, dt, state.clock, htx, hty)
	hud:draw(batch, state, world_drawn)
end

return callback
