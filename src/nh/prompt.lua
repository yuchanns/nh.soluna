-- NetHack protocol prompt state & unified inline prompt controller (yn, msgmenu, key, line).
-- Tracks reactive prompt state and handles keyboard input for inline prompts.
-- Modal dialog state lives inside ui/dialogs/*.lua; inline button UI lives in ui/prompt_overlay.lua.
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local input_mod <const> = require "nh.input"
local S <const> = require "ui.signal"

global <const> none

local function detect_paranoid(q, resp, k)
	if k == "line" then
		-- Matches NetHack cmd.c paranoid_ynq() exact suffixes: [yes|no], [yes|no|quit], [yes|n] (n), [yes|n|q] (n).
		return string_find(q, "[yes|", 1, true) ~= nil
	elseif k == "yn" then
		if string_find(q, "Really quit", 1, true) or string_find(q, "Really attack", 1, true)
			or string_find(q, "Are you sure you want to pray", 1, true)
			or string_find(q, "Really save", 1, true)
			or string_find(q, "leave the tutorial", 1, true)
			or string_find(q, "Really ", 1, true) then
			return true
		end
	end
	return false
end

local function detect_line_mode(q)
	if string_find(q, "engrave", 1, true) or string_find(q, "write in the dust", 1, true)
		or string_find(q, "write on the", 1, true) then
		return "engrave"
	end
	if string_find(q, "What do you want to call", 1, true) or string_find(q, "Name a ", 1, true)
		or string_find(q, "What do you want to name", 1, true) then
		return "name"
	end
	if string_find(q, "To what level", 1, true) then
		return "levelport"
	end
	if string_find(q, "For what do you wish", 1, true) then
		return "wish"
	end
	if string_find(q, "What monster", 1, true) then
		return "monster"
	end
	return "generic"
end

local function detect_item_yn(q, resp)
	if string_find(q, "?", 1, true) and (string_find(q, "?*", 1, true) or string_find(q, "[*]", 1, true)
		or string_find(q, "What do you want to ", 1, true)) then
		return true
	end
	if resp and #resp > 0 and (string_find(resp, "?", 1, true) or string_find(resp, "*", 1, true)) then
		return true
	end
	return false
end

local function parse_yn_default(q, resp, def)
	if #def > 0 then return def end
	if #resp == 0 and #q > 0 then
		return string_match(q, "%(([A-Za-z0-9])%)%s*$") or ""
	end
	return ""
end

local Prompt <const> = {}
Prompt.__index = Prompt

function Prompt:step_busy(dt)
	if self.kind ~= "none" then
		self.busy_time = 0
		self._busy_armed = false
	elseif not self._busy_armed then
		-- First frame observing transient 'none' starts at 0 so a slow prior frame's
		-- dt is never charged against a command just dispatched on this frame.
		self._busy_armed = true
		self.busy_time = 0
	else
		self.busy_time = self.busy_time + dt
	end
	self._set_ui_cmd(self:is_ui_command())
end

-- Steady UI command predicate: absorbs brief (< 0.20s) worker-thread turn transitions
-- so topbar badges and buttons never flicker on 0.5s ticks or consecutive steps.
function Prompt:is_ui_command()
	if self.command then
		return true
	end
	return self.kind == "none" and self.settled_command and self.busy_time < 0.20
end

function Prompt:is_inline()
	local k <const> = self.kind
	return k == "yn" or k == "line" or k == "key" or k == "msgmenu"
end

local function publish_state(self)
	S.begin_batch()
	self._set_state({
		kind = self.kind,
		win = self.win,
		how = self.how,
		command = self.command,
		prefix = self.prefix,
		targeting = self.targeting,
		is_dir = self.is_dir,
		is_inline = self:is_inline(),
		paranoid = self.paranoid,
		line_mode = self.line_mode,
		item_yn = self.item_yn,
		engrave_add = self.engrave_add,
		query = self.query,
		resp = self.resp,
		def = self.def,
		parsed_def = self.parsed_def,
		is_bill = self.is_bill,
		shop_credit = self.shop_credit,
		is_prevmsg = self.is_prevmsg,
		items = self.items,
		lines = self.lines,
	})
	self._set_ui_cmd(self:is_ui_command())
	self._set_line_buf(self.line_buf)
	S.end_batch()
end

function Prompt:sync(snap, inp)
	local p <const> = snap and snap.prompt or nil
	local pkind <const> = (p and p.kind) or "none"
	local pwin <const> = (p and p.win) or 0
	local phow <const> = (p and p.how) or 0
	local pcmd <const> = (p and p.command) == true
	local pprefix <const> = (p and p.prefix) == true
	local ptarget <const> = (p and p.targeting) == true
	local pdir <const> = (p and p.dir) == true
	local perase <const> = p and p.erase_key or nil
	local pquery <const> = (p and p.query) or ""
	local presp <const> = (p and p.resp) or ""
	local pdef <const> = (p and p.def) or ""
	local pis_bill <const> = (p and p.is_bill) == true
	local pcredit <const> = (p and p.shop_credit) or 0
	local pis_prevmsg <const> = (p and p.is_prevmsg) == true
	local dser <const> = (snap and snap.dir_serial) or -1
	local pitems <const> = p and p.items or nil
	local plines <const> = p and p.lines or nil
	local items_changed <const> = (pitems ~= self.items) or (plines ~= self.lines)
		or (pis_bill ~= self.is_bill) or (pcredit ~= self.shop_credit)
		or (pis_prevmsg ~= self.is_prevmsg)

	self.items = pitems
	self.lines = plines
	self.is_bill = pis_bill
	self.shop_credit = pcredit
	self.is_prevmsg = pis_prevmsg

	if pkind == self.kind and pwin == self.win and phow == self.how
		and pcmd == self.command and pprefix == self.prefix and ptarget == self.targeting
		and pdir == self.is_dir and perase == self.erase_key and dser == self._dir_serial
		and pquery == self.query and presp == self.resp and pdef == self.def then
		if items_changed then
			publish_state(self)
		end
		return false
	end

	self.kind = pkind
	self.win = pwin
	self.how = phow
	self.command = pcmd
	self.prefix = pprefix
	self.targeting = ptarget
	self.is_dir = pdir
	self.erase_key = perase
	self._dir_serial = dser
	if pkind == "poskey" then
		self.was_targeting = ptarget
		self.settled_command = pcmd
		self.busy_time = 0
		self._busy_armed = false
	elseif pkind ~= "none" then
		self.was_targeting = false
		self.settled_command = false
		self.busy_time = 0
		self._busy_armed = false
	end
	self.query = pquery
	self.resp = presp
	self.def = pdef
	self.parsed_def = (pkind == "yn" and not pdir) and parse_yn_default(pquery, presp, pdef) or pdef
	self.line_buf = ""
	self.paranoid = detect_paranoid(pquery, presp, pkind)
	self.line_mode = (pkind == "line") and detect_line_mode(pquery) or nil
	self.item_yn = (pkind == "yn" and not pdir) and detect_item_yn(pquery, presp) or false
	self.engrave_add = (pkind == "yn") and (string_find(pquery, "add to the current engraving", 1, true) ~= nil) or false

	-- Keep held movement armed across transient command poskey -> none -> command poskey transitions;
	-- stop immediately on getpos targeting, non-command prompts, or dialogs.
	if not (pcmd or (pkind == "none" and not self.was_targeting)) then
		inp:clear_hold()
	end

	publish_state(self)
	return true
end

function Prompt:set_line_text(text)
	self.line_buf = text or ""
	self._set_line_buf(self.line_buf)
end

function Prompt:on_button(action, byte_val, session)
	if action == "key" and byte_val then
		session:send_key(byte_val)
	elseif action == "line_ok" then
		session:send_line(self.line_buf)
	elseif action == "line_cancel" then
		session:send_line(nil)
	end
end

-- Returns (handled, suppress_char_codepoint) for inline prompts (line, yn, msgmenu, key).
function Prompt:on_key(keycode, session, inp, is_repeat, octant_offset)
	local k <const> = self.kind
	if k == "line" then
		if keycode == input_mod.K_BACKSPACE then
			if #self.line_buf > 0 then
				self.line_buf = string_sub(self.line_buf, 1, -2)
				self._set_line_buf(self.line_buf)
			end
		elseif not is_repeat then
			if keycode == input_mod.K_ESCAPE then
				session:send_line(nil)
			elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
				session:send_line(self.line_buf)
			end
		end
		return true, nil
	end

	if k == "yn" or k == "msgmenu" or k == "key" then
		if is_repeat then
			local sup <const> = (keycode == input_mod.K_SPACE) and 32 or inp:kp_char_byte(keycode)
			return true, sup
		end
		if k == "yn" then
			if self.is_dir then
				local dir_b <const> = inp:dir_byte(keycode, octant_offset)
				if dir_b then
					session:send_key(dir_b)
					return true, inp:kp_char_byte(keycode)
				end
			end
			if keycode == input_mod.K_ESCAPE then
				session:send_key(27)
			elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
				local def <const> = self.parsed_def
				session:send_key(#def > 0 and string_byte(def, 1) or 13)
			elseif keycode == input_mod.K_SPACE then
				local def <const> = self.parsed_def
				session:send_key(#def > 0 and string_byte(def, 1) or 32)
				return true, 32
			end
		else
			local is_count_key <const> = (k == "key") and (string_find(self.query, "^Count:") ~= nil)
			if k == "key" and not is_count_key then
				local dir_b <const> = inp:dir_byte(keycode, octant_offset)
				if dir_b then
					session:send_key(dir_b)
					return true, inp:kp_char_byte(keycode)
				end
			end
			if is_count_key and keycode == input_mod.K_BACKSPACE then
				session:send_key(8)
			elseif keycode == input_mod.K_ESCAPE then
				session:send_key(27)
			elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
				session:send_key(13)
			elseif keycode == input_mod.K_SPACE then
				session:send_key(32)
				return true, 32
			end
		end
		return true, nil
	end

	return false, nil
end

function Prompt:on_char(codepoint, ch, session, is_repeat)
	local k <const> = self.kind
	if k == "line" then
		if #self.line_buf < 120 then
			self.line_buf = self.line_buf .. ch
			self._set_line_buf(self.line_buf)
		end
		return true
	end
	if k == "msgmenu" then
		if not is_repeat and codepoint == string_byte(self.def, 1) then
			session:send_key(codepoint)
		end
		return true
	end
	if k == "yn" or k == "key" then
		if not is_repeat then
			session:send_key(codepoint)
		end
		return true
	end
	return false
end

local function init_prompt_state(self)
	self.kind = "none"
	self.win = 0
	self.how = 0
	self.command = false
	self.prefix = false
	self.targeting = false
	self.was_targeting = false
	self.settled_command = false
	self.busy_time = 0
	self._busy_armed = false
	self.erase_key = nil
	self._dir_serial = -1
	self.query = ""
	self.resp = ""
	self.def = ""
	self.parsed_def = ""
	self.is_bill = false
	self.shop_credit = 0
	self.is_prevmsg = false
	self.items = nil
	self.lines = nil
	self.line_buf = ""
	self.is_dir = false
	self.paranoid = false
	self.line_mode = nil
	self.item_yn = false
	self.engrave_add = false
end

function Prompt:reset()
	init_prompt_state(self)
	publish_state(self)
end

local prompt_mod <const> = {}

function prompt_mod.new()
	local self <const> = setmetatable(table_create(0, 25), Prompt)
	local state_sig <const>, set_state <const> = S.signal(nil)
	local ui_cmd_sig <const>, set_ui_cmd <const> = S.signal(false)
	local line_buf_sig <const>, set_line_buf <const> = S.signal("")
	self.state_sig = state_sig
	self.ui_cmd_sig = ui_cmd_sig
	self.line_buf_sig = line_buf_sig
	self._set_state = set_state
	self._set_ui_cmd = set_ui_cmd
	self._set_line_buf = set_line_buf
	init_prompt_state(self)
	publish_state(self)
	return self
end

return prompt_mod
