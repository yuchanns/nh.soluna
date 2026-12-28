-- NetHack protocol prompt state & unified inline prompt controller (yn, msgmenu, key, line).
-- Parses prompt choices once per prompt transition so keyboard and touch UI share a single
-- authoritative option model. Modal dialog state lives inside ui/dialogs/*.lua.
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_char <const> = string.char
local string_find <const> = string.find
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local input_mod <const> = require "nh.input"
local S <const> = require "ui.signal"

global <const> none

local KEY_PAD <const> = {
	{ label = "NW", dir = 2 },
	{ label = "N",  dir = 3 },
	{ label = "NE", dir = 4 },
	{ label = "W",  dir = 1 },
	{ label = ".",  dir = 0 },
	{ label = "E",  dir = 5 },
	{ label = "SW", dir = 8 },
	{ label = "S",  dir = 7 },
	{ label = "SE", dir = 6 },
}

local function push_opt(out, n, label, label_key, action, byte_val, primary, kind)
	local idx <const> = n + 1
	local opt = out[idx]
	if not opt then
		opt = table_create(0, 6)
		out[idx] = opt
	end
	opt.label = label
	opt.label_key = label_key
	opt.action = action
	opt.byte = byte_val
	opt.primary = primary
	opt.kind = kind
	return idx
end

local function push_dir_pad(out, n, inp)
	for i = 1, #KEY_PAD do
		local d <const> = KEY_PAD[i]
		n = push_opt(out, n, d.label, nil, "key", inp:dir_slot_byte(d.dir, false), false, "dir")
	end
	return n
end

local function same_range_class(a, b)
	return (a >= 97 and b <= 122) or (a >= 65 and b <= 90) or (a >= 48 and b <= 57)
end

local function push_slot_ranges(out, n, spec)
	local seen <const> = table_create(0, 64)
	local len <const> = #spec
	local i = 1
	while i <= len do
		local a <const> = string_byte(spec, i)
		if i + 2 <= len and string_byte(spec, i + 1) == 45 then
			local b <const> = string_byte(spec, i + 2)
			if a <= b and same_range_class(a, b) then
				for c = a, b do
					if not seen[c] then
						seen[c] = true
						n = push_opt(out, n, string_char(c), nil, "key", c, false, "slot")
					end
				end
				i = i + 3
			else
				if a >= 33 and a <= 126 and not seen[a] then
					seen[a] = true
					n = push_opt(out, n, string_char(a), nil, "key", a, false, "slot")
				end
				i = i + 1
			end
		else
			if a >= 33 and a <= 126 and a ~= 45 and not seen[a] then
				seen[a] = true
				n = push_opt(out, n, string_char(a), nil, "key", a, false, "slot")
			end
			i = i + 1
		end
	end
	return n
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

function Prompt:_rebuild_inline_options(inp)
	local out <const> = self.options
	local k <const> = self.kind
	local n = 0
	self.parsed_def = self.def

	if k == "yn" then
		if self.is_dir then
			-- 8 horizontal directions live on the isometric world compass around the hero;
			-- the compact bottom bar provides Self (.), Up (<), Down (>), and Cancel.
			n = push_opt(out, n, ".", "prompt.dir_self", "key", 46, false, "action")
			n = push_opt(out, n, "<", "prompt.dir_up", "key", 60, false, "action")
			n = push_opt(out, n, ">", "prompt.dir_down", "key", 62, false, "action")
		else
			local q <const> = self.query
			local resp = self.resp
			local def = self.def
			local range_handled = false
			if #resp == 0 and #q > 0 then
				local rspec <const> = string_match(q, "%[([A-Za-z0-9%-]+)%]")
				local is_slot_prompt <const> = rspec ~= nil and (
					string_find(rspec, "-", 1, true) ~= nil
					or string_find(q, "to what [", 1, true) ~= nil
					or string_find(q, "(? see used letters)", 1, true) ~= nil
				)
				if is_slot_prompt then
					n = push_slot_ranges(out, n, rspec)
					if string_find(q, "(?", 1, true) or string_find(q, "?*", 1, true) then
						n = push_opt(out, n, "?", "prompt.used_slots", "key", 63, false, "action")
					end
					range_handled = true
				elseif string_find(q, "Split off how many?", 1, true) then
					for c = 49, 57 do
						n = push_opt(out, n, string_char(c), nil, "key", c, false, "slot")
					end
					range_handled = true
				else
					resp = string_match(q, "%[([A-Za-z0-9]+)%]%s*$")
						or string_match(q, "%[([A-Za-z0-9]+)%]%s*%([A-Za-z0-9]%)")
						or ""
					if #def == 0 then
						def = string_match(q, "%(([A-Za-z0-9])%)%s*$") or ""
					end
				end
			end
			self.parsed_def = def

			if range_handled then
				-- Slot letters (+ optional Used list button) already populated above.
			elseif #resp > 0 then
				local seen <const> = table_create(0, #resp)
				for i = 1, #resp do
					local b <const> = string_byte(resp, i)
					if b >= 33 and b <= 126 and not seen[b] then
						seen[b] = true
						local ch <const> = string_sub(resp, i, i)
						n = push_opt(out, n, ch, nil, "key", b, ch == def or (#def == 0 and i == 1), "char")
					end
				end
			elseif #q > 0 and string_find(q, "?*", 1, true) then
				n = push_opt(out, n, "?", nil, "key", string_byte("?"), true, "char")
				n = push_opt(out, n, "*", nil, "key", string_byte("*"), false, "char")
			elseif #q > 0 and string_find(q, "[*]", 1, true) then
				n = push_opt(out, n, "*", nil, "key", string_byte("*"), true, "char")
			else
				if #def > 0 then
					n = push_opt(out, n, def, nil, "key", string_byte(def, 1), true, "char")
				end
				n = push_opt(out, n, nil, "prompt.ok", "key", 13, #def == 0, "action")
			end
		end
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "msgmenu" then
		-- Single-candidate selection prompt (PICK_NONE returns early in nh_runtime.c).
		local def <const> = self.def
		n = push_opt(out, n, def, nil, "key", string_byte(def, 1), true, "char")
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "key" then
		n = push_dir_pad(out, n, inp)
		n = push_opt(out, n, nil, "prompt.continue", "key", 32, true, "wide")
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "line" then
		n = push_opt(out, n, nil, "prompt.ok", "line_ok", nil, true, "action")
		n = push_opt(out, n, nil, "prompt.cancel", "line_cancel", nil, false, "cancel")
	end

	self.option_count = n
end

local function publish_state(self)
	local opts_copy <const> = table_create(self.option_count, 0)
	for i = 1, self.option_count do
		local o <const> = self.options[i]
		opts_copy[i] = {
			label = o.label,
			label_key = o.label_key,
			action = o.action,
			byte = o.byte,
			primary = o.primary,
			kind = o.kind,
		}
	end
	S.begin_batch()
	self._set_state({
		kind = self.kind,
		win = self.win,
		how = self.how,
		command = self.command,
		prefix = self.prefix,
		targeting = self.targeting,
		inspecting = self.inspecting,
		is_dir = self.is_dir,
		is_inline = self:is_inline(),
		query = self.query,
		text_kind = self.text_kind,
		text_tag = self.text_tag,
		items = self.items,
		lines = self.lines,
		options = opts_copy,
		option_count = self.option_count,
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
	local pinspect <const> = (p and p.inspecting) == true
	local pdir <const> = (p and p.dir) == true
	local perase <const> = p and p.erase_key or nil
	local pquery <const> = (p and p.query) or ""
	local presp <const> = (p and p.resp) or ""
	local pdef <const> = (p and p.def) or ""
	local ptkind <const> = (p and p.text_kind) or "default"
	local pttag <const> = (p and p.text_tag) or ""
	local dser <const> = (snap and snap.dir_serial) or -1
	local pitems <const> = p and p.items or nil
	local plines <const> = p and p.lines or nil
	local items_changed <const> = (pitems ~= self.items) or (plines ~= self.lines)

	self.items = pitems
	self.lines = plines

	if pkind == self.kind and pwin == self.win and phow == self.how
		and pcmd == self.command and pprefix == self.prefix and ptarget == self.targeting
		and pinspect == self.inspecting and pdir == self.is_dir and perase == self.erase_key and dser == self._dir_serial
		and pquery == self.query and presp == self.resp and pdef == self.def
		and ptkind == self.text_kind and pttag == self.text_tag then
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
	self.inspecting = pinspect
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
	self.text_kind = ptkind
	self.text_tag = pttag
	self.line_buf = ""

	-- Keep held movement armed across transient command poskey -> none -> command poskey transitions;
	-- stop immediately on getpos targeting, non-command prompts, or dialogs.
	if not (pcmd or (pkind == "none" and not self.was_targeting)) then
		inp:clear_hold()
	end

	self:_rebuild_inline_options(inp)
	publish_state(self)
	return true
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
			if k == "key" then
				local dir_b <const> = inp:dir_byte(keycode, octant_offset)
				if dir_b then
					session:send_key(dir_b)
					return true, inp:kp_char_byte(keycode)
				end
			end
			if keycode == input_mod.K_ESCAPE then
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
	self.inspecting = false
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
	self.text_kind = "default"
	self.text_tag = ""
	self.items = nil
	self.lines = nil
	self.line_buf = ""
	self.is_dir = false
	self.option_count = 0
end

function Prompt:reset()
	init_prompt_state(self)
	publish_state(self)
end

local prompt_mod <const> = {}

function prompt_mod.new()
	local self <const> = setmetatable(table_create(0, 27), Prompt)
	self.options = table_create(12, 0)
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
