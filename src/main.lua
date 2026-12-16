-- nh.soluna — NetHack 5.0 formal Soluna entry point.
-- Always-on real-time world tick (LOGIC_STEP = 0.5s, 2 Hz) in callback.frame:
--   * Space toggles Pause / Resume during normal play (auto-paused in modals/prompts)
--   * Every player action executes immediately and resets idle_acc = 0 (zero ghost double-turns)
--   * Unified bundled fonts on all platforms + Day-0 i18n + in-game Web staged loading
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local soluna = require "soluna"
local ltask = require "ltask"
local nh = require "ext.nh"
local lang = require "core.language"
local progress = require "core.progress"
local loader_mod = require "core.loader"
local input_mod = require "nh.input"
local palette = require "nh.palette"
local terminal_mod = require "nh.terminal"

local math = math
local string = string
local table = table
local pairs = pairs
local ipairs = ipairs
local tostring = tostring
local print = print

local args = ...
local batch = args.batch
local settings = soluna.settings()

-- Boot unified bundled font & i18n catalogs BEFORE NetHack thread chdir().
lang.init(settings.lang)

local tracker = progress.new()
local loader = loader_mod.new(settings, tracker)
local inp = input_mod.new()
local term = terminal_mod.new(args.width, args.height)

local LOGIC_STEP <const> = 0.5   -- 2 Hz real-time world cadence
local HOLD_DELAY <const> = 0.28  -- initial delay before held movement repeats
local HOLD_REPEAT <const> = 0.16 -- controlled repeat cadence while holding a direction

local NETHACK_OPTIONS <const> = "color,lit_corridor,showexp,time,hitpointbar,!autopickup,name:" .. tostring(settings.player or "Player")

local state = {
	started = false,
	start_error = nil,
	snap = nil,
	last_gen = -1,
	paused = false,
	idle_acc = 0,
	logic_step = LOGIC_STEP,
	clock = 0,
	last_now = ltask.counter(),
	-- Prompt-specific transient UI state (reset whenever generation/prompt changes)
	last_prompt_sig = "",
	line_buf = "",
	modal_scroll = 0,
	menu_selected = {},
	ext_all = nil,
	ext_query = "",
	ext_filtered = {},
	ext_selected = 1,
	-- Guard to avoid sending duplicate key+char for Space or printable keys
	suppress_next_char = nil,
}

local function current_prompt_kind()
	if not state.snap or not state.snap.prompt then
		return "none"
	end
	return state.snap.prompt.kind or "none"
end

local function refresh_ext_filter()
	local all = state.ext_all or {}
	local q = string.lower(state.ext_query or "")
	local out = {}
	for _, cmd in ipairs(all) do
		local name = string.lower(cmd.name or "")
		local desc = string.lower(cmd.desc or "")
		if q == "" or name:find(q, 1, true) or desc:find(q, 1, true) then
			out[#out + 1] = cmd
		end
	end
	state.ext_filtered = out
	if state.ext_selected > #out then
		state.ext_selected = math.max(1, #out)
	end
	state.modal_scroll = 0
end

local function sync_prompt_state(snap)
	local p = snap.prompt or {}
	local sig = string.format("%s:%d:%d:%s", p.kind or "none", p.win or 0, p.how or 0, p.query or "")
	if sig == state.last_prompt_sig then
		return
	end
	state.last_prompt_sig = sig
	state.modal_scroll = 0
	state.line_buf = ""
	state.menu_selected = {}
	inp:clear_hold()

	if p.kind == "menu" and p.items then
		for _, item in ipairs(p.items) do
			if item.selected then
				state.menu_selected[item.index] = true
			end
		end
	elseif p.kind == "extcmd" then
		state.ext_all = state.ext_all or nh.ext_cmds()
		state.ext_query = ""
		state.ext_selected = 1
		refresh_ext_filter()
	elseif p.kind == "exited" then
		-- Acknowledge exit cleanly so libnh flushes save/bones/log files and Web syncs IDBFS.
		nh.ack_exit()
	end
end

local function refresh_snapshot(force)
	if not state.started then
		return
	end
	local gen = nh.generation()
	if force or gen ~= state.last_gen then
		state.last_gen = gen
		state.snap = nh.snapshot()
		sync_prompt_state(state.snap)
	end
end

-- Send a player action to NetHack and reset the 2 Hz idle world-tick timer (no ghost double-turns).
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
	local items = (state.snap and state.snap.prompt and state.snap.prompt.items) or {}
	for _, item in ipairs(items) do
		if item.selectable and state.menu_selected[item.index] then
			return item.index
		end
	end
	return nil
end

local function submit_menu_selected()
	local chosen = {}
	local items = (state.snap and state.snap.prompt and state.snap.prompt.items) or {}
	for _, item in ipairs(items) do
		if state.menu_selected[item.index] then
			chosen[#chosen + 1] = item.index
		end
	end
	state.idle_acc = 0
	nh.send_menu(chosen)
	refresh_snapshot(false)
end

local function start_nethack()
	if state.started or state.start_error then
		return
	end
	tracker:update("nhdata", {
		label = lang.t("loading.starting"),
		done = 1,
		total = 1,
		ready = false,
	})
	local player_name = tostring(settings.player or "Player")
	local ok, rc = nh.start({
		dir = loader.play_dir,
		args = { "-u", player_name },
		options = NETHACK_OPTIONS,
	})
	if not ok then
		state.start_error = lang.t("error.start_failed", { code = rc })
		tracker:update("nhdata", {
			label = state.start_error,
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
	local next_lang = lang.toggle()
	if next_lang == "schinese" and not lang.font_ready("schinese") then
		loader:request_cjk()
	end
end

local function toggle_pause()
	state.paused = not state.paused
	state.idle_acc = 0
	inp:clear_hold()
end

local function scroll_modal(delta)
	state.modal_scroll = math.max(0, (state.modal_scroll or 0) + delta)
end

local callback = {}

function callback.window_resize(w, h)
	term:resize(w, h)
end

function callback.mouse_move(x, y)
	term:set_mouse(x, y)
end

function callback.mouse_scroll(dy, dx)
	local pkind = current_prompt_kind()
	if pkind == "menu" or pkind == "text" or pkind == "extcmd" then
		local step = dy > 0 and -3 or (dy < 0 and 3 or 0)
		if step ~= 0 then
			scroll_modal(step)
		end
	end
end

function callback.touch_begin(x, y)
	term:set_mouse(x, y)
	callback.mouse_button(0, 1)
end

function callback.mouse_button(btn, pressed)
	if pressed ~= 1 or btn ~= 0 then
		return
	end
	if not state.started or not state.snap then
		return
	end
	local pkind = current_prompt_kind()
	local modal_open = (pkind == "menu" or pkind == "text" or pkind == "extcmd" or pkind == "exited")
	local hit = term:hit_test(term.hover_x, term.hover_y, modal_open)
	if not hit then
		return
	end

	if hit.kind == "button" then
		if hit.id == "lang" then
			toggle_language()
		elseif hit.id == "pause" then
			toggle_pause()
		elseif hit.id == "save" and pkind == "poskey" then
			act_send_key(string.byte("S"))
		elseif hit.id == "help" and pkind == "poskey" then
			act_send_key(string.byte("?"))
		end
		return
	end

	if hit.kind == "map" and pkind == "poskey" then
		act_send_pos(hit.x, hit.y, 1)
		return
	end

	if hit.kind == "modal_action" then
		if pkind == "menu" then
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
		local row = hit.row
		if pkind == "menu" and row.selectable then
			local how = state.snap.prompt.how or palette.PICK_NONE
			if how == palette.PICK_ONE then
				state.idle_acc = 0
				nh.send_menu({ row.index })
				refresh_snapshot(false)
			elseif how == palette.PICK_ANY then
				state.menu_selected[row.index] = not state.menu_selected[row.index]
			elseif how == palette.PICK_NONE then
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
	local down = (pressed == 1)
	if inp:update_modifier(keycode, down) then
		return
	end
	if not down then
		inp:stop_hold(keycode)
		return
	end

	-- F2 switches language immediately anywhere.
	if keycode == input_mod.K_F2 then
		toggle_language()
		return
	end

	if not state.started or not state.snap then
		return
	end

	local pkind = current_prompt_kind()
	local prompt = state.snap.prompt

	if pkind == "exited" then
		if keycode == input_mod.K_ESCAPE and soluna.platform ~= "wasm" then
			soluna.quit()
		end
		return
	end

	-- Modal: NHW_TEXT (scrollable help / lore / previous messages)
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
			scroll_modal(-math.max(1, term.visible_modal_rows - 2))
		elseif keycode == input_mod.K_PAGE_DOWN then
			scroll_modal(math.max(1, term.visible_modal_rows - 2))
		end
		return
	end

	-- Modal: NHW_MENU
	if pkind == "menu" then
		local how = prompt.how or palette.PICK_NONE
		if keycode == input_mod.K_ESCAPE then
			state.idle_acc = 0
			nh.send_menu(nil)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			if how == palette.PICK_ANY then
				submit_menu_selected()
			elseif how == palette.PICK_ONE then
				local sel = first_selected_menu_item()
				if sel then
					state.idle_acc = 0
					nh.send_menu({ sel })
					refresh_snapshot(false)
				end
			elseif how == palette.PICK_NONE then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			end
		elseif keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			if how == palette.PICK_ANY then
				submit_menu_selected()
			elseif how == palette.PICK_NONE then
				state.idle_acc = 0
				nh.send_menu(nil)
				refresh_snapshot(false)
			else
				local total = #(prompt.items or {})
				local max_scroll = math.max(0, total - term.visible_modal_rows)
				if (state.modal_scroll or 0) < max_scroll then
					scroll_modal(math.max(1, term.visible_modal_rows - 2))
				else
					local sel = first_selected_menu_item()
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
			scroll_modal(-math.max(1, term.visible_modal_rows - 2))
		elseif keycode == input_mod.K_PAGE_DOWN then
			scroll_modal(math.max(1, term.visible_modal_rows - 2))
		end
		return
	end

	-- Modal: # Extended command picker
	if pkind == "extcmd" then
		if keycode == input_mod.K_ESCAPE then
			state.idle_acc = 0
			nh.send_ext_cmd(-1)
			refresh_snapshot(false)
		elseif keycode == input_mod.K_BACKSPACE then
			if #state.ext_query > 0 then
				state.ext_query = state.ext_query:sub(1, -2)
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
				if state.ext_selected > state.modal_scroll + term.visible_modal_rows then
					state.modal_scroll = state.ext_selected - term.visible_modal_rows
				end
			end
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local sel = state.ext_filtered[state.ext_selected]
			state.idle_acc = 0
			nh.send_ext_cmd(sel and sel.index or -1)
			refresh_snapshot(false)
		end
		return
	end

	-- Inline prompt: getlin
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
				state.line_buf = state.line_buf:sub(1, -2)
			end
		end
		return
	end

	-- Inline prompt: yn_function
	if pkind == "yn" then
		if keycode == input_mod.K_ESCAPE then
			act_send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local def = prompt.def or ""
			act_send_key(#def > 0 and string.byte(def, 1) or 13)
		elseif keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			local def = prompt.def or ""
			act_send_key(#def > 0 and string.byte(def, 1) or 32)
		end
		return
	end

	-- Normal gameplay: poskey / key
	if pkind == "poskey" then
		if keycode == input_mod.K_SPACE then
			state.suppress_next_char = 32
			toggle_pause()
			return
		end
		local dir_b = inp:dir_byte(keycode)
		if dir_b then
			act_send_key(dir_b)
			inp:start_hold(keycode, dir_b)
			return
		end
		local ctrl_b = inp:ctrl_byte(keycode)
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
		local dir_b = inp:dir_byte(keycode)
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

	if not state.started or not state.snap then
		return
	end
	if codepoint < 32 or codepoint > 126 then
		return
	end

	local ch = string.char(codepoint)
	local pkind = current_prompt_kind()
	local prompt = state.snap.prompt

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
		local items = prompt.items or {}
		local how = prompt.how or palette.PICK_NONE
		if how == palette.PICK_NONE then
			state.idle_acc = 0
			nh.send_menu(nil)
			refresh_snapshot(false)
			return
		end
		for _, item in ipairs(items) do
			if item.selectable and item.ch == ch then
				if how == palette.PICK_ONE then
					state.idle_acc = 0
					nh.send_menu({ item.index })
					refresh_snapshot(false)
				elseif how == palette.PICK_ANY then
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

function callback.frame(count)
	local now = ltask.counter()
	local dt = now - state.last_now
	state.last_now = now
	if dt < 0 then
		dt = 0
	elseif dt > 0.25 then
		dt = 0.25
	end
	state.clock = state.clock + dt

	-- Stage 1: Wait for nhdata (instant on native; streamed in-game on Web) and launch NetHack.
	if not state.started then
		if loader:poll() then
			start_nethack()
		end
		if not state.started then
			term:draw_loading(batch, tracker, state.start_error or loader.error)
			return
		end
	else
		-- Continue polling on Web so deferred CJK font hot-swaps seamlessly when downloaded.
		loader:poll()
	end

	refresh_snapshot(false)

	-- Stage 2: Always-on 2 Hz real-time world cadence in poskey play (unless paused).
	local pkind = current_prompt_kind()
	if pkind == "poskey" and not state.paused then
		local rep = inp:step_hold(dt, HOLD_DELAY, HOLD_REPEAT)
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

	term:draw(batch, state)
end

return callback
