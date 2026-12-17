-- NetHack 5.0 runtime session owner: lifecycle, snapshot sync, 2 Hz turn cadence,
-- single command submission boundary, and protocol-level extended command dispatch.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local tostring <const> = tostring

local lang <const> = require "core.language"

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

function Session:probe_saves(play_dir, match_player)
	if not self._nh or not play_dir then
		return nil, nil, nil
	end
	local query <const> = self.debug and "wizard" or match_player
	local latest <const>, match <const>, issue <const> = self._nh.probe_saves(play_dir, query)
	if self.debug then
		return match, match, issue
	end
	return latest, match, issue
end

function Session:_launch_args(target_player)
	if self.debug then
		return { "-D", "-u", "wizard" }
	end
	return { "-u", target_player }
end

function Session:_launch(loader, tracker, nh_args, options, overwrite_save)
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
		overwrite_save = overwrite_save,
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
	tracker:update("nhdata", {
		label = lang.t("loading.ready"),
		done = 1,
		total = 1,
		ready = true,
	})
	self:refresh(true)
	return true
end

local function same_save_entry(a, b)
	return a ~= nil and b ~= nil
		and a.filename == b.filename
		and a.size == b.size
		and a.mtime == b.mtime
		and a.mtime_ns == b.mtime_ns
end

function Session:start_new(loader, tracker, cfg)
	if not self:ensure_loaded(loader, tracker) then
		return false, nil, nil, nil, false
	end
	local target_player <const> = self.debug and "wizard" or (cfg.player or self.player_name)
	if not self.debug then
		local vok <const>, vreason <const> = self._nh.validate_name(target_player)
		if not vok then
			return false, nil, nil, vreason or "invalid", false
		end
	end
	local synced_latest <const>, conflict <const>, issue <const> = self:probe_saves(loader.play_dir, target_player)
	if issue then
		return false, nil, synced_latest, issue, false
	end
	local overwrite_save = nil
	if conflict then
		local expected <const> = self.debug and cfg.confirm_overwrite or nil
		if not expected then
			return false, conflict, synced_latest, nil, false
		end
		if not same_save_entry(expected, conflict) then
			return false, conflict, synced_latest, nil, true
		end
		overwrite_save = conflict.filename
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
	local ok <const> = self:_launch(loader, tracker, self:_launch_args(target_player), opts, overwrite_save)
	return ok, nil, synced_latest, nil, false
end

function Session:start_resume(loader, tracker, save_entry)
	if not self:ensure_loaded(loader, tracker) then
		return false, nil, nil, nil
	end
	local target_player <const> = self.debug and "wizard" or (save_entry and save_entry.player or self.player_name)
	local synced_latest <const>, match <const>, issue <const> = self:probe_saves(loader.play_dir, target_player)
	if issue then
		return false, synced_latest, issue, nil
	end
	if not match then
		return false, synced_latest, "save_missing", nil
	end
	if save_entry and not same_save_entry(save_entry, match) then
		return false, synced_latest, "save_changed", match
	end
	local opts <const> = BASE_OPTIONS .. ",!tutorial,name:" .. target_player
	self.player_name = target_player
	return self:_launch(loader, tracker, self:_launch_args(target_player), opts), synced_latest, nil, nil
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
	self.snap = self._nh.snapshot()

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

function Session:ack_exit()
	if self._nh then
		self._nh.ack_exit()
	end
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
	local self <const> = setmetatable(table_create(0, 12), Session)
	local name <const> = is_debug and "wizard" or tostring(player_name or "Player")
	self.debug = is_debug == true
	self.player_name = name
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self.paused = false
	self.idle_acc = 0
	self._pending_ext_cmd = nil
	self._nh = nil
	self._ext_all = nil
	self._on_snapshot = on_snapshot
	return self
end

return session_mod
