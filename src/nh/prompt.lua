-- NetHack protocol prompt state & inline prompt controller (yn, line, key).
-- Modal dialog state & interaction live inside their respective ui/dialogs/*.lua modules.
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_sub <const> = string.sub
local table_create <const> = table.create

local input_mod <const> = require "nh.input"

global <const> none

local Prompt <const> = {}
Prompt.__index = Prompt

function Prompt:sync(snap, session, inp)
	local p <const> = snap and snap.prompt or nil
	local pkind <const> = (p and p.kind) or "none"
	local pwin <const> = (p and p.win) or 0
	local phow <const> = (p and p.how) or 0
	local pquery <const> = (p and p.query) or ""

	self.raw = p
	self.items = p and p.items or nil
	self.lines = p and p.lines or nil
	self.resp = (p and p.resp) or ""
	self.def = (p and p.def) or ""

	if pkind == self.kind and pwin == self.win and phow == self.how and pquery == self.query then
		return false
	end

	self.kind = pkind
	self.win = pwin
	self.how = phow
	self.query = pquery
	self.line_buf = ""
	if inp then
		inp:clear_hold()
	end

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

-- Returns (handled, suppress_char_codepoint) for inline prompts (line, yn, key).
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
		if #self.resp == 0 then
			local dir_b <const> = inp:dir_byte(keycode)
			if dir_b then
				session:send_key(dir_b)
				return true, nil
			end
		end
		if keycode == input_mod.K_ESCAPE then
			session:send_key(27)
		elseif keycode == input_mod.K_ENTER or keycode == input_mod.K_KP_ENTER then
			local def <const> = self.def
			session:send_key(#def > 0 and string_byte(def, 1) or 13)
		elseif keycode == input_mod.K_SPACE then
			local def <const> = self.def
			session:send_key(#def > 0 and string_byte(def, 1) or 32)
			return true, 32
		end
		return true, nil
	end

	if k == "key" then
		local dir_b <const> = inp:dir_byte(keycode)
		if dir_b then
			session:send_key(dir_b)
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
	if k == "yn" or k == "key" then
		session:send_key(codepoint)
		return true
	end
	return false
end

local prompt_mod <const> = {}

function prompt_mod.new()
	local self <const> = setmetatable(table_create(0, 10), Prompt)
	self.kind = "none"
	self.win = 0
	self.how = 0
	self.query = ""
	self.resp = ""
	self.def = ""
	self.raw = nil
	self.items = nil
	self.lines = nil
	self.line_buf = ""
	return self
end

return prompt_mod
