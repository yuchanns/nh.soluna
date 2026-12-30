-- NetHack 5.0 runtime session owner: lifecycle, snapshot sync, 2 Hz turn cadence,
-- single command submission boundary, and protocol-level extended command dispatch.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local string_match <const> = string.match
local table_create <const> = table.create
local tostring <const> = tostring

local function is_topten_lines(lines)
	if not lines or #lines == 0 then return false end
	local n <const> = #lines < 6 and #lines or 6
	for i = 1, n do
		local t <const> = lines[i] and lines[i].text
		if t and (string_match(t, "No%s+Points")
			or string_find(t, "score list will not be checked", 1, true)
			or string_find(t, "top ten list", 1, true)
			or string_find(t, "previous score of", 1, true)
			or string_find(t, "place on the top", 1, true)) then
			return true
		end
	end
	return false
end

local lang <const> = require "core.language"
local saves <const> = require "core.saves"
local L <const> = require "nh.localize"
local S <const> = require "ui.signal"

global <const> none

local BASE_OPTIONS <const> = "color,lit_corridor,showexp,time,hitpointbar,!autopickup"
local LOGIC_STEP <const> = 0.5     -- 2 Hz real-time world cadence while idle
local HOLD_MIN_DELAY <const> = 0.15 -- prevents quick single taps from queuing a 2nd tile
local HOLD_PREFIRE <const> = 0.45   -- tiles remaining before pre-firing next held step
local HOLD_BUMP_CD <const> = 0.22   -- repeat interval when blocked by wall or attacking in place

local Session <const> = {}
Session.__index = Session

function Session:ensure_loaded(loader, tracker)
	if self._nh then
		return true
	end
	if self.start_error then
		return false
	end
	local mod <const>, lerr <const> = loader:load_nh()
	if not mod then
		print("[nh.soluna] " .. tostring(lerr))
		self.start_error = lang.t("error.start_failed", { code = tostring(lerr) })
		tracker:update("extlua", {
			label_key = "loading.failed",
			ready = false,
			error = self.start_error,
		})
		return false
	end
	self._nh = mod
	return true
end

function Session:creation_info()
	if not self._nh then
		return nil
	end
	return self._nh.creation_info()
end

function Session:system_locale()
	if not self._nh or not self._nh.system_locale then
		return nil
	end
	return self._nh.system_locale()
end

function Session:nh_mod()
	return self._nh
end

function Session:_launch_args(target_player)
	if self.debug then
		return { "-D", "-u", "wizard" }
	end
	return { "-u", target_player }
end

function Session:_launch(loader, tracker, nh_args, options, run_meta, hist_meta)
	if self.started or self.start_error then
		return false
	end
	if not self:ensure_loaded(loader, tracker) then
		return false
	end
	tracker:update("nhdata", {
		label_key = "loading.starting",
		done = 1,
		total = 1,
		ready = false,
	})
	local ok <const>, rc <const> = self._nh.start({
		dir = loader.play_dir,
		args = nh_args,
		options = options,
		hist_meta = hist_meta,
	})
	if not ok then
		self.start_error = lang.t("error.start_failed", { code = rc })
		tracker:update("nhdata", {
			label_key = "loading.failed",
			ready = false,
			error = self.start_error,
		})
		return false
	end
	self.started = true
	self.active_run = run_meta
	tracker:update("nhdata", {
		label_key = "loading.ready",
		done = 1,
		total = 1,
		ready = true,
	})
	self:refresh(true)
	return true
end

function Session:start_new(loader, tracker, cfg)
	if not self:ensure_loaded(loader, tracker) then
		return false, nil
	end
	local display_name <const> = (cfg.player and cfg.player ~= "") and cfg.player
		or (self.debug and lang.t("cc.default_name") or self.player_name)
	local target_player <const> = self.debug and "wizard" or display_name
	if not self.debug then
		local vok <const>, vreason <const> = self._nh.validate_name(target_player)
		if not vok then
			return false, vreason or "invalid"
		end
	end
	local tut_opt <const> = cfg.tutorial and "tutorial" or "!tutorial"
	local opts <const> = BASE_OPTIONS
		.. "," .. tut_opt
		.. ",role:" .. cfg.role_nh
		.. ",race:" .. cfg.race_nh
		.. ",gender:" .. cfg.gend_nh
		.. ",align:" .. cfg.align_nh
		.. ",name:" .. target_player
	self.player_name = target_player
	local run_meta <const> = {
		name = display_name,
		nh_player = target_player,
		role = cfg.role_code or "Wiz",
		race = cfg.race_code or "Hum",
		gend = cfg.gend_idx or 1,
		align = cfg.align_code or "Neu",
		dlvl = 1,
		hp = 1,
		hpmax = 1,
		turns = 0,
		resumed_slot = nil,
		staged_path = nil,
		consumed_slot_id = nil,
		tutorial = cfg.tutorial == true,
	}
	local ok <const> = self:_launch(loader, tracker, self:_launch_args(target_player), opts, run_meta, nil)
	return ok, nil
end

function Session:start_resume(loader, tracker, slot)
	if not self:ensure_loaded(loader, tracker) then
		return false, nil
	end
	local staged_path <const> = saves.stage(loader.play_dir, slot)
	if not staged_path then
		return false, "save_missing"
	end
	local target_player <const> = self.debug and "wizard" or slot.nh_player
	local opts <const> = BASE_OPTIONS .. ",!tutorial,name:" .. target_player
	self.player_name = target_player
	local run_meta <const> = {
		name = slot.name,
		nh_player = target_player,
		role = slot.role,
		race = slot.race,
		gend = slot.gend,
		align = slot.align,
		dlvl = slot.dlvl,
		hp = slot.hp,
		hpmax = slot.hpmax,
		turns = slot.turns,
		resumed_slot = slot,
		staged_path = staged_path,
		consumed_slot_id = nil,
	}
	local hist_meta <const> = saves.load_history(slot)
	local ok <const> = self:_launch(loader, tracker, self:_launch_args(target_player), opts, run_meta, hist_meta)
	if not ok then
		saves.remove_staged(staged_path)
		return false, nil
	end
	return true, nil
end

function Session:finalize_exit(loader)
	local snap <const> = self.snap
	local run <const> = self.active_run
	local captured = nil
	local consumed_id <const> = run and run.consumed_slot_id or nil

	if snap and snap.saved and loader and run then
		local hist_entries <const> = (self._nh and self._nh.history) and self._nh.history() or nil
		captured = saves.capture(loader.play_dir, loader.save_dir, run, snap.save_file, self._nh, hist_entries)
	elseif run and run.staged_path then
		saves.remove_staged(run.staged_path)
	end

	if self._nh and self._nh.reset then
		self._nh.reset()
	end
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self.paused = false
	self.idle_acc = 0
	self._pending_ext_cmd = nil
	self._pending_keys = nil
	self._pending_key_idx = 0
	self._named_mons_str = ""
	L.set_custom_mon_names(nil)
	self._skip_endgame_disclosure = false
	self._topten_win = nil
	self._ext_all = nil
	self.active_run = nil
	self._inv_ver = -1
	self._spell_ver = -1
	self._hist_ver = -1
	self._sheet_ver = -1
	S.begin_batch()
	self._set_snap(nil)
	self._set_paused(false)
	self._set_inv(nil)
	self._set_spells(nil)
	self._set_history(nil)
	self._set_sheet(nil)
	self._set_topten(nil)
	S.end_batch()
	return captured, consumed_id
end

local function clear_pending_keys(self)
	self._pending_keys = nil
	self._pending_key_idx = 0
end

local function send_raw_key(self, byte_val)
	if not self.started then return false end
	self.idle_acc = 0
	if self._nh.send_key(byte_val) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:refresh(force)
	if not self.started then
		return false
	end
	local gen <const> = self._nh.generation()
	if not force and gen == self.last_gen then
		return false
	end
	self.last_gen = gen
	local snap <const> = self._nh.snapshot()
	self.snap = snap

	local run <const> = self.active_run
	if run and snap then
		-- Track live run stats while active (NetHack sets uhp = -1 after dosave0).
		if not snap.exited and snap.world and snap.world.ready then
			local w <const> = snap.world
			if w.dlevel and w.dlevel > 0 then
				run.dlvl = w.dlevel
			end
			local hero <const> = w.hero
			if hero and hero.hpmax and hero.hpmax > 0 and hero.hp and hero.hp >= 0 then
				run.hp = hero.hp
				run.hpmax = hero.hpmax
				run.turns = hero.moves or run.turns
			end
		end
		-- Consume resumed slot once NetHack enters live play (or honor debug keep-save y/n).
		if snap.in_game and run.resumed_slot then
			local slot <const> = run.resumed_slot
			local staged_path <const> = run.staged_path
			run.resumed_slot = nil
			run.staged_path = nil
			if saves.on_resumed(slot, staged_path, self.debug, self._nh) then
				run.consumed_slot_id = slot.id
			end
		end
	end

	if snap and (snap.exited or not snap.in_endgame) then
		self._skip_endgame_disclosure = false
	end

	-- Capture NetHack's topten NHW_TEXT window before exit_nhwindows() so ExitedDialog
	-- presents the exact 7-step order: E6 Tombstone/Ascension Plaque FIRST -> E7 Hall of Fame!
	if snap and snap.in_endgame and not snap.exited and snap.prompt and snap.prompt.kind == "text" then
		local p <const> = snap.prompt
		if p.lines and self._topten_win ~= p.win and is_topten_lines(p.lines) then
			self._topten_win = p.win
			local copied <const> = table_create(#p.lines, 0)
			for i = 1, #p.lines do
				local ln <const> = p.lines[i]
				copied[i] = { text = ln.text or "", attr = ln.attr or 0 }
			end
			self._set_topten(copied)
			self:send_key(32)
			return true
		end
	end

	-- Fast-forward remaining endgame disclosure windows cleanly when player clicked "Skip to Tombstone".
	if self._skip_endgame_disclosure and snap and snap.in_endgame and not snap.exited then
		local p <const> = snap.prompt
		local pkind <const> = p and p.kind or "none"
		if pkind == "menu" and (p.how or 0) == 0 then
			self:send_menu(nil)
			return true
		elseif pkind == "text" or pkind == "key" then
			self:send_key(32)
			return true
		elseif pkind == "yn" then
			local resp <const> = p.resp or ""
			if string_find(resp, "q", 1, true) then
				self:send_key(string_byte("q"))
				return true
			elseif string_find(resp, "n", 1, true) then
				self:send_key(string_byte("n"))
				return true
			end
		end
	end

	-- Auto-fulfill protocol-initiated multi-key prefix sequences (e.g. 'm'+dir nopick, '20.' rest)
	-- strictly while NetHack remains in NHRT_INPUT_COMMAND_PREFIX; clear on any other state or failure.
	if self._pending_keys then
		local pkind <const> = self:prompt_kind()
		local pr <const> = snap and snap.prompt
		if pkind == "poskey" and pr and pr.prefix then
			local idx <const> = self._pending_key_idx
			local b <const> = self._pending_keys[idx]
			if idx >= #self._pending_keys then
				clear_pending_keys(self)
			else
				self._pending_key_idx = idx + 1
			end
			if b then
				if not send_raw_key(self, b) then
					clear_pending_keys(self)
				end
				return true
			end
		elseif pkind ~= "none" then
			clear_pending_keys(self)
		end
	end

	-- Auto-fulfill protocol-initiated extended commands (e.g. #wizmakemap, #wizkill)
	-- directly in the nh layer without leaking pending state into UI dialogs.
	if self._pending_ext_cmd then
		local pkind <const> = self:prompt_kind()
		if pkind == "extcmd" then
			local target <const> = self._pending_ext_cmd
			self._pending_ext_cmd = nil
			local all <const> = self:ext_cmds()
			if all then
				for i = 1, #all do
					if all[i].name == target then
						self:send_ext_cmd(all[i].index)
						return true
					end
				end
			end
			self:send_ext_cmd(-1)
			return true
		elseif pkind ~= "none" then
			self._pending_ext_cmd = nil
		end
	end

	local w <const> = snap and snap.world
	local nm_str <const> = (w and w.ready and w.named_mons) or ""
	if nm_str ~= self._named_mons_str then
		self._named_mons_str = nm_str
		L.set_custom_mon_names(nm_str ~= "" and nm_str or nil)
	end
	if self._on_snapshot then
		self._on_snapshot(self.snap)
	end
	S.begin_batch()
	self._set_snap(self.snap)
	if w and w.ready and self._nh then
		if w.inv_ver ~= self._inv_ver and self._nh.inventory then
			self._inv_ver = w.inv_ver
			self._set_inv(self._nh.inventory())
		end
		if w.spell_ver ~= self._spell_ver and self._nh.spells then
			self._spell_ver = w.spell_ver
			self._set_spells(self._nh.spells())
		end
		if w.sheet_ver ~= self._sheet_ver and self._nh.char_sheet then
			self._sheet_ver = w.sheet_ver
			self._set_sheet(self._nh.char_sheet())
		end
	end
	if snap and snap.hist_ver ~= self._hist_ver and self._nh and self._nh.history then
		self._hist_ver = snap.hist_ver
		self._set_history(self._nh.history())
	end
	S.end_batch()
	return true
end

function Session:prompt_kind()
	local snap <const> = self.snap
	return (snap and snap.prompt and snap.prompt.kind) or "none"
end

function Session:is_command()
	local snap <const> = self.snap
	return (snap and snap.prompt and snap.prompt.command) == true
end

function Session:is_tutorial()
	local snap <const> = self.snap_sig()
	local world <const> = snap and snap.world
	if world and world.ready then
		return world.tutorial == true
	end
	return (self.active_run and self.active_run.tutorial) == true
end

function Session:reset_idle()
	self.idle_acc = 0
end

function Session:toggle_pause(inp)
	self.paused = not self.paused
	self.idle_acc = 0
	if inp then
		inp:clear_hold()
	end
	self._set_paused(self.paused)
end

function Session:ext_cmds()
	if not self._ext_all and self._nh then
		self._ext_all = self._nh.ext_cmds()
	end
	return self._ext_all
end

function Session:skip_endgame_disclosure()
	self._skip_endgame_disclosure = true
	local snap <const> = self.snap
	local p <const> = snap and snap.prompt
	local pkind <const> = p and p.kind or "none"
	if pkind == "menu" then
		self:send_menu(nil)
	elseif pkind == "text" or pkind == "key" then
		self:send_key(32)
	elseif pkind == "yn" then
		local resp <const> = p.resp or ""
		if string_find(resp, "q", 1, true) then
			self:send_key(string_byte("q"))
		elseif string_find(resp, "n", 1, true) then
			self:send_key(string_byte("n"))
		else
			self:send_key(27)
		end
	end
end

function Session:send_key(byte_val)
	if not self.started then return false end
	clear_pending_keys(self)
	return send_raw_key(self, byte_val)
end

function Session:send_pos(x, y, mod)
	if not self.started then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	if self._nh.send_pos(x, y, mod or 1) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:send_menu(chosen)
	if not self.started then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	local ok <const> = self._nh.send_menu(chosen)
	self:refresh(false)
	return ok
end

function Session:send_line(text)
	if not self.started then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	local ok <const> = self._nh.send_line(text)
	self:refresh(false)
	return ok
end

function Session:hero_display_name()
	local run <const> = self.active_run
	if run and run.name and run.name ~= "" then
		return run.name
	end
	return lang.t("cc.default_name")
end

function Session:role_code(snap_opt)
	local snap <const> = snap_opt or self.snap or self.snap_sig()
	local rc <const> = snap and snap.world and snap.world.hero and snap.world.hero.role_code
	if rc and rc ~= "" then
		return rc
	end
	local run <const> = self.active_run
	if run and run.role and run.role ~= "" then
		return run.role
	end
	return nil
end

function Session:do_inv_action(o_id, action, count)
	if not self.started or not self._nh or not self._nh.do_inv_action then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	if self._nh.do_inv_action(o_id, action, count or 0) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:cast_spell(spell_idx)
	if not self.started or not self._nh or not self._nh.cast_spell then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	if self._nh.cast_spell(spell_idx) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:do_tile_action(tx, ty, action, o_id)
	if not self.started or not self._nh or not self._nh.do_tile_action then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	if self._nh.do_tile_action(tx, ty, action, o_id or 0) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:inspect_tile(tx, ty)
	if not self.started or not self._nh or not self._nh.inspect_tile then return nil end
	return self._nh.inspect_tile(tx, ty)
end

function Session:interrupt_occupation()
	if not self.started or not self._nh or not self._nh.interrupt_occupation then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	local ok <const> = self._nh.interrupt_occupation()
	if ok then
		self:refresh(false)
	end
	return ok
end

function Session:set_option_bool(opt_id, value)
	if not self.started or not self._nh or not self._nh.set_option_bool then return false end
	if self._nh.set_option_bool(opt_id, value == true) then
		self:refresh(true)
		return true
	end
	return false
end

function Session:toggle_pickup_type(ch_byte)
	if not self.started or not self._nh or not self._nh.toggle_pickup_type then return false end
	if self._nh.toggle_pickup_type(ch_byte) then
		self:refresh(true)
		return true
	end
	return false
end

function Session:count_prefix()
	local s <const> = self.snap
	return (s and s.count_prefix) or 0
end

function Session:send_key_seq(keys)
	if not self.started or not keys or #keys == 0 or not self:is_command() then return false end
	if #keys == 1 then
		return self:send_key(keys[1])
	end
	self._pending_keys = keys
	self._pending_key_idx = 2
	if send_raw_key(self, keys[1]) then
		return true
	end
	clear_pending_keys(self)
	return false
end

function Session:send_ext_cmd(index)
	if not self.started then return false end
	clear_pending_keys(self)
	self.idle_acc = 0
	local ok <const> = self._nh.send_ext_cmd(index)
	self:refresh(false)
	return ok
end

local function submit_ext_cmd(self, name)
	self._pending_ext_cmd = name
	if self:send_key(35) then -- '#' opens extcmd, fulfilled immediately by refresh()
		return true
	end
	self._pending_ext_cmd = nil
	return false
end

function Session:request_ext_cmd(name)
	if not self.started or not self:is_command() then
		return false
	end
	return submit_ext_cmd(self, name)
end

function Session:request_count_move(name)
	local snap <const> = self.snap
	if not self.started or not (snap and snap.prompt and snap.prompt.erase_key) then
		return false
	end
	return submit_ext_cmd(self, name)
end

function Session:step_realtime(dt, inp, modal_open, hero_rem, hero_tx, hero_ty)
	local is_cmd <const> = self:is_command()
	if is_cmd and not self.paused and not modal_open then
		local rep <const> = inp:step_hold(dt, hero_rem or 0, hero_tx, hero_ty, HOLD_MIN_DELAY, HOLD_PREFIRE, HOLD_BUMP_CD)
		if rep then
			self:send_key(rep)
		elseif inp.held_byte or (hero_rem and hero_rem > 0.01) then
			self.idle_acc = 0
		else
			self.idle_acc = self.idle_acc + dt
			if self.idle_acc >= LOGIC_STEP then
				if self._nh.send_key(46) then -- '.' wait one turn
					self.idle_acc = self.idle_acc - LOGIC_STEP
					self:refresh(false)
				else
					self.idle_acc = 0
				end
			end
		end
	elseif not is_cmd then
		self.idle_acc = 0
	end
end

local session_mod <const> = {}

function session_mod.new(is_debug, player_name, on_snapshot)
	local self <const> = setmetatable(table_create(0, 25), Session)
	local name <const> = is_debug and "wizard" or tostring(player_name or "Player")
	self.debug = is_debug == true
	self.player_name = name
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self._inv_ver = -1
	self._spell_ver = -1
	self._hist_ver = -1
	self._sheet_ver = -1
	self.paused = false
	self.idle_acc = 0
	self.active_run = nil
	self._pending_ext_cmd = nil
	self._pending_keys = nil
	self._pending_key_idx = 0
	self._named_mons_str = ""
	self._topten_win = nil
	self._nh = nil
	self._ext_all = nil
	self._on_snapshot = on_snapshot
	local snap_sig <const>, set_snap <const> = S.signal(nil)
	local paused_sig <const>, set_paused <const> = S.signal(false)
	local inv_sig <const>, set_inv <const> = S.signal(nil)
	local spells_sig <const>, set_spells <const> = S.signal(nil)
	local history_sig <const>, set_history <const> = S.signal(nil)
	local sheet_sig <const>, set_sheet <const> = S.signal(nil)
	local topten_sig <const>, set_topten <const> = S.signal(nil)
	self.snap_sig = snap_sig
	self.paused_sig = paused_sig
	self.inv_sig = inv_sig
	self.spells_sig = spells_sig
	self.history_sig = history_sig
	self.sheet_sig = sheet_sig
	self.topten_sig = topten_sig
	self._set_snap = set_snap
	self._set_paused = set_paused
	self._set_inv = set_inv
	self._set_spells = set_spells
	self._set_history = set_history
	self._set_sheet = set_sheet
	self._set_topten = set_topten
	return self
end

return session_mod
