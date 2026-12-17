-- NetHack protocol prompt state & unified inline prompt controller (yn, msgmenu, key, line).
-- Parses prompt choices once per prompt transition so keyboard and touch UI share a single
-- authoritative option model. Modal dialog state lives inside ui/dialogs/*.lua.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local input_mod <const> = require "nh.input"

global <const> none

local KEY_PAD <const> = {
	{ label = "NW", dir = 2, fallback = string_byte("y") },
	{ label = "N",  dir = 3, fallback = string_byte("k") },
	{ label = "NE", dir = 4, fallback = string_byte("u") },
	{ label = "W",  dir = 1, fallback = string_byte("h") },
	{ label = ".",  dir = 0, fallback = string_byte(".") },
	{ label = "E",  dir = 5, fallback = string_byte("l") },
	{ label = "SW", dir = 8, fallback = string_byte("b") },
	{ label = "S",  dir = 7, fallback = string_byte("j") },
	{ label = "SE", dir = 6, fallback = string_byte("n") },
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

local Prompt <const> = {}
Prompt.__index = Prompt

function Prompt:is_inline()
	local k <const> = self.kind
	return k == "yn" or k == "line" or k == "key" or k == "msgmenu"
end

function Prompt:hint_key(paused)
	local k <const> = self.kind
	if k == "yn" or k == "msgmenu" then return "hud.hint.yn" end
	if k == "line" then return "hud.hint.line" end
	if k == "key" or self.targeting then return "hud.hint.key" end
	if paused then return "hud.hint.paused" end
	return "hud.hint.live"
end

function Prompt:_rebuild_inline_options(inp)
	local out <const> = self.options
	local k <const> = self.kind
	local n = 0
	self.is_dir = false
	self.parsed_def = self.def

	if k == "yn" then
		local q <const> = self.query
		local resp = self.resp
		local def = self.def
		if #resp == 0 and #q > 0 then
			resp = string_match(q, "%[([A-Za-z0-9]+)%]%s*$")
				or string_match(q, "%[([A-Za-z0-9]+)%]%s*%([A-Za-z0-9]%)")
				or ""
			if #def == 0 then
				def = string_match(q, "%(([A-Za-z0-9])%)%s*$") or ""
			end
		end
		self.parsed_def = def

		if #resp > 0 then
			local seen <const> = table_create(0, #resp)
			for i = 1, #resp do
				local b <const> = string_byte(resp, i)
				if b >= 33 and b <= 126 and not seen[b] then
					seen[b] = true
					local ch <const> = string_sub(resp, i, i)
					n = push_opt(out, n, ch, nil, "key", b, ch == def or (#def == 0 and i == 1), "char")
				end
			end
		elseif #q > 0 and string_find(string_lower(q), "direction", 1, true) then
			self.is_dir = true
			for i = 1, #KEY_PAD do
				local d <const> = KEY_PAD[i]
				local b <const> = inp and inp:dir_slot_byte(d.dir, false) or d.fallback
				n = push_opt(out, n, d.label, nil, "key", b, false, "dir")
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
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "msgmenu" then
		-- Single-candidate selection prompt (PICK_NONE returns early in nh_runtime.c).
		local def <const> = self.def
		n = push_opt(out, n, def, nil, "key", string_byte(def, 1), true, "char")
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "key" then
		self.is_dir = true
		for i = 1, #KEY_PAD do
			local d <const> = KEY_PAD[i]
			local b <const> = inp and inp:dir_slot_byte(d.dir, false) or d.fallback
			n = push_opt(out, n, d.label, nil, "key", b, false, "dir")
		end
		n = push_opt(out, n, nil, "prompt.continue", "key", 32, true, "wide")
		n = push_opt(out, n, nil, "prompt.cancel", "key", 27, false, "cancel")
	elseif k == "line" then
		n = push_opt(out, n, nil, "prompt.ok", "line_ok", nil, true, "action")
		n = push_opt(out, n, nil, "prompt.cancel", "line_cancel", nil, false, "cancel")
	end

	self.option_count = n
end

function Prompt:sync(snap, session, inp)
	local p <const> = snap and snap.prompt or nil
	local pkind <const> = (p and p.kind) or "none"
	local pwin <const> = (p and p.win) or 0
	local phow <const> = (p and p.how) or 0
	local pcmd <const> = (p and p.command) == true
	local pprefix <const> = (p and p.prefix) == true
	local ptarget <const> = (p and p.targeting) == true
	local perase <const> = p and p.erase_key or nil
	local pquery <const> = (p and p.query) or ""
	local presp <const> = (p and p.resp) or ""
	local pdef <const> = (p and p.def) or ""
	local dser <const> = (snap and snap.dir_serial) or -1

	self.items = p and p.items or nil
	self.lines = p and p.lines or nil

	if pkind == self.kind and pwin == self.win and phow == self.how
		and pcmd == self.command and pprefix == self.prefix and ptarget == self.targeting
		and perase == self.erase_key and dser == self._dir_serial
		and pquery == self.query and presp == self.resp and pdef == self.def then
		return false
	end

	self.kind = pkind
	self.win = pwin
	self.how = phow
	self.command = pcmd
	self.prefix = pprefix
	self.targeting = ptarget
	self.erase_key = perase
	self._dir_serial = dser
	if pkind == "poskey" then
		self.was_targeting = ptarget
	elseif pkind ~= "none" then
		self.was_targeting = false
	end
	self.query = pquery
	self.resp = presp
	self.def = pdef
	self.line_buf = ""

	-- Keep held movement armed across transient command poskey -> none -> command poskey transitions;
	-- stop immediately on getpos targeting, non-command prompts, or dialogs.
	if inp and not (pcmd or (pkind == "none" and not self.was_targeting)) then
		inp:clear_hold()
	end

	self:_rebuild_inline_options(inp)

	if pkind == "exited" then
		print("[NH-EXIT]")
		session:ack_exit()
	end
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
function Prompt:on_key(keycode, session, inp)
	local k <const> = self.kind
	if k == "line" then
		if keycode == input_mod.K_ESCAPE then
			session:send_line(nil)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			session:send_line(self.line_buf)
		elseif keycode == input_mod.K_BACKSPACE then
			if #self.line_buf > 0 then
				self.line_buf = string_sub(self.line_buf, 1, -2)
			end
		end
		return true, nil
	end

	if k == "yn" then
		if self.is_dir or #self.resp == 0 then
			local dir_b <const> = inp:dir_byte(keycode)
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
		return true, nil
	end

	if k == "msgmenu" then
		if keycode == input_mod.K_ESCAPE then
			session:send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			session:send_key(13)
		elseif keycode == input_mod.K_SPACE then
			session:send_key(32)
			return true, 32
		end
		return true, nil
	end

	if k == "key" then
		local dir_b <const> = inp:dir_byte(keycode)
		if dir_b then
			session:send_key(dir_b)
			return true, inp:kp_char_byte(keycode)
		elseif keycode == input_mod.K_ESCAPE then
			session:send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			session:send_key(13)
		elseif keycode == input_mod.K_SPACE then
			session:send_key(32)
			return true, 32
		end
		return true, nil
	end

	return false, nil
end

function Prompt:on_char(codepoint, ch, session)
	local k <const> = self.kind
	if k == "line" then
		if #self.line_buf < 120 then
			self.line_buf = self.line_buf .. ch
		end
		return true
	end
	if k == "msgmenu" then
		if codepoint == string_byte(self.def, 1) then
			session:send_key(codepoint)
		end
		return true
	end
	if k == "yn" or k == "key" then
		session:send_key(codepoint)
		return true
	end
	return false
end

local prompt_mod <const> = {}

function prompt_mod.new()
	local self <const> = setmetatable(table_create(0, 20), Prompt)
	self.kind = "none"
	self.win = 0
	self.how = 0
	self.command = false
	self.prefix = false
	self.targeting = false
	self.was_targeting = false
	self.erase_key = nil
	self._dir_serial = -1
	self.query = ""
	self.resp = ""
	self.def = ""
	self.parsed_def = ""
	self.items = nil
	self.lines = nil
	self.line_buf = ""
	self.is_dir = false
	self.options = table_create(12, 0)
	self.option_count = 0
	return self
end

return prompt_mod
