-- NetHack 5.0 runtime session owner: lifecycle, snapshot sync, 2 Hz turn cadence,
-- single command submission boundary, and protocol-level extended command dispatch.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local tostring <const> = tostring

local lang <const> = require "core.language"
local saves <const> = require "core.saves"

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
			label = lang.t("loading.failed"),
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

function Session:_launch(loader, tracker, nh_args, options, run_meta, expect_resume)
	if self.started or self.start_error then
		return false
	end
	if not self:ensure_loaded(loader, tracker) then
		return false
	end
	tracker:update("nhdata", {
		label = lang.t("loading.starting"),
		done = 1,
		total = 1,
		ready = false,
	})
	local ok <const>, rc <const> = self._nh.start({
		dir = loader.play_dir,
		args = nh_args,
		options = options,
		resume = expect_resume == true,
	})
	if not ok then
		self.start_error = lang.t("error.start_failed", { code = rc })
		tracker:update("nhdata", {
			label = lang.t("loading.failed"),
			ready = false,
			error = self.start_error,
		})
		return false
	end
	self.started = true
	self._play_dir = loader.play_dir
	self.active_run = run_meta
	tracker:update("nhdata", {
		label = lang.t("loading.ready"),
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
	local display_name <const> = cfg.player or self.player_name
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
		name = self.debug and "wizard" or display_name,
		nh_player = target_player,
		role = cfg.role_code or "Wiz",
		race = cfg.race_code or "Hum",
		gend = cfg.gend_idx or 1,
		align = cfg.align_code or "Neu",
		tutorial = cfg.tutorial == true,
		dlvl = 1,
		hp = 1,
		hpmax = 1,
		turns = 0,
		resumed_slot = nil,
		staged_file = nil,
		staged_path = nil,
	}
	local ok <const> = self:_launch(loader, tracker, self:_launch_args(target_player), opts, run_meta, false)
	return ok, nil
end

function Session:start_resume(loader, tracker, slot)
	if not self:ensure_loaded(loader, tracker) then
		return false, nil
	end
	local staged_path <const>, reason <const> = saves.stage_for_resume(loader.play_dir, slot, self.debug)
	if not staged_path then
		return false, reason or "save_missing"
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
		tutorial = slot.tutorial,
		dlvl = slot.dlvl,
		hp = slot.hp,
		hpmax = slot.hpmax,
		turns = slot.turns,
		resumed_slot = slot,
		staged_file = slot.save_file,
		staged_path = staged_path,
	}
	local ok <const> = self:_launch(loader, tracker, self:_launch_args(target_player), opts, run_meta, true)
	if not ok then
		saves.remove_staged(loader.play_dir, slot.save_file)
		return false, nil
	end
	return true, nil
end

-- Returns (notice_or_nil, pending_capture_or_nil).
function Session:finalize_exit(loader)
	local snap <const> = self.snap
	local run <const> = self.active_run
	local play_dir <const> = (loader and loader.play_dir) or self._play_dir
	local notice = nil
	local pending = nil

	if snap and snap.saved and play_dir and run then
		local cap <const> = saves.prepare_capture(play_dir, run, snap.save_file)
		if not cap then
			notice = "save_capture_failed"
		else
			local ok <const>, reason <const> = saves.commit_capture(play_dir, cap, self._nh)
			if not ok then
				local persisted <const> = saves.save_pending(play_dir, cap)
				cap.persisted = persisted
				pending = cap
				if reason == "save_corrupt" then
					notice = "save_corrupt"
				else
					notice = persisted and "save_capture_failed" or "save_capture_failed_mem"
				end
			end
		end
	elseif play_dir then
		if run and run.staged_file then
			saves.remove_staged(play_dir, run.staged_file)
		else
			saves.flush_web()
		end
		if snap and snap.restore_failed then
			notice = "save_corrupt"
		end
	end
	if run and run.unconsumed_slot then
		local dok <const> = saves.delete_slot(run.unconsumed_slot, self._nh)
		if not dok and not notice then
			notice = "save_delete_failed"
		end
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
	self._ext_all = nil
	self.active_run = nil
	self._play_dir = nil
	return notice, pending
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
		if snap.in_game and not snap.restore_failed and run.resumed_slot then
			local slot <const> = run.resumed_slot
			local staged_path <const> = run.staged_path
			run.resumed_slot = nil
			run.staged_file = nil
			run.staged_path = nil
			local ok <const> = saves.on_resumed_in_game(self._play_dir, slot, staged_path, self.debug, self._nh)
			if not ok then
				run.unconsumed_slot = slot
			end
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

	if self._on_snapshot then
		self._on_snapshot(self.snap)
	end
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

function Session:reset_idle()
	self.idle_acc = 0
end

function Session:toggle_pause(inp)
	self.paused = not self.paused
	self.idle_acc = 0
	if inp then
		inp:clear_hold()
	end
end

function Session:ext_cmds()
	if not self._ext_all and self._nh then
		self._ext_all = self._nh.ext_cmds()
	end
	return self._ext_all
end

function Session:send_key(byte_val)
	if not self.started then return false end
	self.idle_acc = 0
	if self._nh.send_key(byte_val) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:send_pos(x, y, mod)
	if not self.started then return false end
	self.idle_acc = 0
	if self._nh.send_pos(x, y, mod or 1) then
		self:refresh(false)
		return true
	end
	return false
end

function Session:send_menu(chosen)
	if not self.started then return false end
	self.idle_acc = 0
	local ok <const> = self._nh.send_menu(chosen)
	self:refresh(false)
	return ok
end

function Session:send_line(text)
	if not self.started then return false end
	self.idle_acc = 0
	local ok <const> = self._nh.send_line(text)
	self:refresh(false)
	return ok
end

function Session:send_ext_cmd(index)
	if not self.started then return false end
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
				self.idle_acc = 0
				if self._nh.send_key(46) then -- '.' wait one turn
					self:refresh(false)
				end
			end
		end
	elseif not is_cmd then
		self.idle_acc = 0
	end
end

local session_mod <const> = {}

function session_mod.new(is_debug, player_name, on_snapshot)
	local self <const> = setmetatable(table_create(0, 14), Session)
	local name <const> = is_debug and "wizard" or tostring(player_name or "Player")
	self.debug = is_debug == true
	self.player_name = name
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self.paused = false
	self.idle_acc = 0
	self.active_run = nil
	self._play_dir = nil
	self._pending_ext_cmd = nil
	self._nh = nil
	self._ext_all = nil
	self._on_snapshot = on_snapshot
	return self
end

return session_mod
