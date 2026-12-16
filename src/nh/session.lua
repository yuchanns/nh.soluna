-- NetHack 5.0 runtime session owner: lifecycle, snapshot sync, 2 Hz turn cadence,
-- single command submission boundary, and Wizard debug actions.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create
local tostring <const> = tostring

local lang <const> = require "core.language"

global <const> none

local LOGIC_STEP <const> = 0.5   -- 2 Hz real-time world cadence
local HOLD_DELAY <const> = 0.28  -- initial delay before held movement repeats
local HOLD_REPEAT <const> = 0.16 -- controlled repeat cadence while holding a direction

local DEBUG_ACTIONS <const> = {
	{ ch = "a", key_label = "a -", label_key = "debug.wizmap",       ctrl_byte = 6  }, -- ^F
	{ ch = "b", key_label = "b -", label_key = "debug.wizlevelport", ctrl_byte = 22 }, -- ^V
	{ ch = "c", key_label = "c -", label_key = "debug.wizwish",      ctrl_byte = 23 }, -- ^W
	{ ch = "d", key_label = "d -", label_key = "debug.wizgenesis",   ctrl_byte = 7  }, -- ^G
	{ ch = "e", key_label = "e -", label_key = "debug.wizidentify",  ctrl_byte = 9  }, -- ^I
	{ ch = "f", key_label = "f -", label_key = "debug.wizdetect",    ctrl_byte = 5  }, -- ^E
	{ ch = "g", key_label = "g -", label_key = "debug.wizmakemap",   ext_name = "wizmakemap" },
	{ ch = "h", key_label = "h -", label_key = "debug.wizkill",      ext_name = "wizkill" },
	{ ch = "t", key_label = "t -", label_key = "debug.cycle_tod",    cycle_tod = true },
}

local Session <const> = {}
Session.__index = Session

function Session:start(loader, tracker)
	if self.started or self.start_error then
		return false
	end
	if not self._nh then
		local <const> mod, lerr = loader:load_nh()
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
	end
	tracker:update("nhdata", {
		label = lang.t("loading.starting"),
		done = 1,
		total = 1,
		ready = false,
	})
	local nh_args <const> = self.debug and { "-D", "-u", "wizard" } or { "-u", self.player_name }
	local <const> ok, rc = self._nh.start({
		dir = loader.play_dir,
		args = nh_args,
		options = self.options,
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
	if self._on_snapshot then
		self._on_snapshot(self.snap)
	end
	return true
end

function Session:prompt_kind()
	local snap <const> = self.snap
	return (snap and snap.prompt and snap.prompt.kind) or "none"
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

function Session:run_debug_action(act, on_cycle_tod)
	if not act then return end
	if act.cycle_tod then
		if on_cycle_tod then on_cycle_tod() end
		return
	end
	if self:prompt_kind() ~= "poskey" then
		return
	end
	if act.ctrl_byte then
		self:send_key(act.ctrl_byte)
	elseif act.ext_name then
		self.pending_ext_cmd = act.ext_name
		self:send_key(35) -- '#' opens extcmd, fulfilled immediately by prompt:sync
	end
end

function Session:step_realtime(dt, inp, modal_open)
	self:refresh(false)
	if self:prompt_kind() == "poskey" and not self.paused and not modal_open then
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
	elseif self:prompt_kind() ~= "poskey" then
		self.idle_acc = 0
	end
end

local session_mod <const> = {}

function session_mod.new(is_debug, player_name, on_snapshot)
	local self <const> = setmetatable(table_create(0, 14), Session)
	local name <const> = is_debug and "wizard" or tostring(player_name or "Player")
	self.debug = is_debug == true
	self.debug_actions = self.debug and DEBUG_ACTIONS or nil
	self.player_name = name
	self.options = "color,lit_corridor,showexp,time,hitpointbar,!autopickup,name:" .. name
	self.started = false
	self.start_error = nil
	self.snap = nil
	self.last_gen = -1
	self.paused = false
	self.idle_acc = 0
	self.pending_ext_cmd = nil
	self._nh = nil
	self._ext_all = nil
	self._on_snapshot = on_snapshot
	return self
end

return session_mod
