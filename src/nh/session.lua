-- NetHack 5.0 runtime session owner: lifecycle, snapshot sync, 2 Hz turn cadence,
-- single command submission boundary, and protocol-level extended command dispatch.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_gsub <const> = string.gsub
local table_create <const> = table.create
local tostring <const> = tostring

local soluna <const> = require "soluna"
local lang <const> = require "core.language"

global <const> none

local BASE_OPTIONS <const> = "color,lit_corridor,showexp,time,hitpointbar,!autopickup"
local LOGIC_STEP <const> = 0.5   -- 2 Hz real-time world cadence
local HOLD_DELAY <const> = 0.28  -- initial delay before held movement repeats
local HOLD_REPEAT <const> = 0.16 -- controlled repeat cadence while holding a direction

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
	if not self._creation_info then
		self._creation_info = self._nh.creation_info()
	end
	return self._creation_info
end

function Session:list_saves(play_dir)
	if not self._nh or not play_dir then
		return nil
	end
	return self._nh.list_saves(play_dir)
end

local function clear_colliding_saves(nh, play_dir, target_player)
	local saves <const> = nh.list_saves(play_dir)
	if not saves or #saves == 0 then
		return
	end
	local reg <const> = string_gsub(target_player, "[./ ]", "_")
	local deleted = false
	for i = 1, #saves do
		local entry <const> = saves[i]
		if entry.player == target_player or entry.player == reg then
			if nh.delete_save(play_dir, entry.filename) then
				deleted = true
			end
		end
	end
	if deleted and soluna.platform == "wasm" then
		print("[NH-FLUSH]")
	end
end

function Session:_launch(loader, tracker, nh_args, options)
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

function Session:start_new(loader, tracker, cfg)
	if not self:ensure_loaded(loader, tracker) then
		return false
	end
	local target_player <const> = self.debug and "wizard" or (cfg.player or self.player_name)
	clear_colliding_saves(self._nh, loader.play_dir, target_player)
	local nh_args <const> = self.debug and { "-D", "-u", "wizard" } or { "-u", target_player }
	local tut_opt <const> = cfg.tutorial and "tutorial" or "!tutorial"
	local opts <const> = BASE_OPTIONS
		.. "," .. tut_opt
		.. ",role:" .. cfg.role_nh
		.. ",race:" .. cfg.race_nh
		.. ",gender:" .. cfg.gend_nh
		.. ",align:" .. cfg.align_nh
		.. ",name:" .. target_player
	self.player_name = target_player
	self.options = opts
	return self:_launch(loader, tracker, nh_args, opts)
end

function Session:start_resume(loader, tracker, save_entry)
	if not self:ensure_loaded(loader, tracker) then
		return false
	end
	local target_player <const> = self.debug and "wizard" or (save_entry and save_entry.player or self.player_name)
	local nh_args <const> = self.debug and { "-D", "-u", "wizard" } or { "-u", target_player }
	local opts <const> = BASE_OPTIONS .. ",!tutorial,name:" .. target_player
	self.player_name = target_player
	self.options = opts
	return self:_launch(loader, tracker, nh_args, opts)
end

function Session:start(loader, tracker)
	local nh_args <const> = self.debug and { "-D", "-u", "wizard" } or { "-u", self.player_name }
	return self:_launch(loader, tracker, nh_args, self.options)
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

function Session:step_realtime(dt, inp, modal_open)
	self:refresh(false)
	local is_cmd <const> = self:is_command()
	if is_cmd and not self.paused and not modal_open then
		local rep <const> = inp:step_hold(dt, HOLD_DELAY, HOLD_REPEAT)
		if rep then
			self:send_key(rep)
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
	local self <const> = setmetatable(table_create(0, 13), Session)
	local name <const> = is_debug and "wizard" or tostring(player_name or "Player")
	self.debug = is_debug == true
	self.player_name = name
	self.options = BASE_OPTIONS .. ",name:" .. name
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self.paused = false
	self.idle_acc = 0
	self._pending_ext_cmd = nil
	self._nh = nil
	self._creation_info = nil
	self._ext_all = nil
	self._on_snapshot = on_snapshot
	return self
end

return session_mod
