-- Zero-ticker native message feedback router.
-- Consumes each emitted NetHack message strictly once via monotonic snap.message_seqs[]
-- and routes it into 3 native channels (NO top/corner scrolling announcement ticker):
--   1. Urgent alerts -> top-center crimson-gold banner (via urgent_sig)
--   2. Short combat/pickup/door/blocked/action lines -> rising colored floating text above hero
--   3. Longer ambient/hearing/tutorial/lore lines -> soft borderless fading bottom subtitle
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_format <const> = string.format
local string_lower <const> = string.lower
local string_match <const> = string.match
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local quad <const> = matquad.quad
local Box <const> = V.Box
local Column <const> = V.Column
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in

local MFLAG_URGENT <const> = 1
local MFLAG_VERBALIZE <const> = 2

local MAX_FLOATS <const> = 5
local MAX_BUBBLES <const> = 3
local FLOAT_DUR <const> = 1.95
local FLOAT_FADE <const> = 0.50
local BUBBLE_DUR <const> = 3.80
local BUBBLE_FADE <const> = 0.60
local NPC_BOX_DUR <const> = 5.40
local NPC_BOX_FADE <const> = 0.65
local SUB_DUR <const> = 3.40
local SUB_FADE <const> = 0.65
local URGENT_DUR <const> = 4.20

local COL_DANGER  <const> = 0xffff6c7a
local COL_COMBAT  <const> = 0xffffe678
local COL_GAIN    <const> = 0xff7cf2ac
local COL_BLOCKED <const> = 0xfff4be72
local COL_INFO    <const> = 0xfff4f8ff
local COL_SUB_TXT <const> = 0xfff2f0e4
local COL_SPEECH  <const> = 0xffffe8a4

-- Upstream NetHack tut-1.lua & tut-2.lua key-prompting floor engraving patterns.
-- Each rule matches the full sentence shape (^...$) plus NetHack's direction-key single-char
-- sets strictly once on arrival inside sync_snapshot() when snap.world.tutorial == true and the
-- line is an engraving read/feel message ("You read: \"...\"" / "You feel the words: \"...\"").
-- Leaves ordinary player phrases (e.g. "Move around with me if you can"), item names,
-- non-tutorial lines, desktop display, and ^P history untouched.
local TUT_ENGR_RULES <const> = {
	{ pat = "^Note: Outside the tutorial, Ctrl%-key combinations are shown prefixed with a caret, like '%^[A-Z]'$", key = "hud.tut.ctrl_note" },
	{ pat = "^Move around with [hjkl4286] [hjkl4286] [hjkl4286] [hjkl4286]$",             key = "hud.tut.move" },
	{ pat = "^Move diagonally with [yubnz1379] [yubnz1379] [yubnz1379] [yubnz1379]$",    key = "hud.tut.diag" },
	{ pat = "^Knights can jump with '[^']+'$",                                           key = "hud.tut.jump" },
	{ pat = "^Close the door with '[^']+'$",                                             key = "hud.tut.close" },
	{ pat = "^This door is locked%. Kick it with '[^']+'$",                              key = "hud.tut.kick" },
	{ pat = "^Look around the map with '[^']+', press ESC when you're done$",            key = "hud.tut.glance" },
	{ pat = "^Use '[^']+' to search for secret doors$",                                  key = "hud.tut.search" },
	{ pat = "^Some traps can be disabled with '[^']+'$",                                 key = "hud.tut.untrap" },
	{ pat = "^Pick up items with '[^']+'$",                                              key = "hud.tut.pickup" },
	{ pat = "^Wear armor with '[^']+'$",                                                 key = "hud.tut.wear" },
	{ pat = "^Wield weapons with '[^']+'$",                                              key = "hud.tut.wield" },
	{ pat = "^Take off armor with '[^']+'$",                                             key = "hud.tut.takeoff" },
	{ pat = "^Pick up this scroll, read it with '[^']+', and try to remove the armor again$", key = "hud.tut.read_scroll" },
	{ pat = "^Drop items with '[^']+'$",                                                 key = "hud.tut.drop" },
	{ pat = "^You can drop partial stacks by prefixing the item slot letter with a number$", key = "hud.tut.drop_partial" },
	{ pat = "^Throw items with '[^']+'$",                                                key = "hud.tut.throw" },
	{ pat = "^Use '[^']+' to fire missiles with the wielded launcher$",                  key = "hud.tut.fire" },
	{ pat = "^Firing launches items from your quiver; Use '[^']+' to put items in it$",  key = "hud.tut.quiver" },
	{ pat = "^You can wait a turn with '[^']+'$",                                        key = "hud.tut.wait" },
	{ pat = "^You loot containers with '[^']+'$",                                        key = "hud.tut.loot" },
	{ pat = "^Containers can also be emptied with '[^']+'$",                             key = "hud.tut.tip" },
	{ pat = "^Magic wands are used with '[^']+'$",                                       key = "hud.tut.zap" },
	{ pat = "^You can run by prefixing a movement key with '[^']+'$",                    key = "hud.tut.run" },
	{ pat = "^Travel across the level with '[^']+'$",                                    key = "hud.tut.travel" },
	{ pat = "^Use '[^']+' to eat edible things$",                                        key = "hud.tut.eat" },
	{ pat = "^Use '[^']+' to use two weapons at once$",                                  key = "hud.tut.twoweapon" },
	{ pat = "^Swap weapons quickly with '[^']+'$",                                       key = "hud.tut.swap" },
	{ pat = "^Put on accessories with '[^']+'$",                                         key = "hud.tut.puton" },
	{ pat = "^Remove accessories with '[^']+'$",                                         key = "hud.tut.remove" },
	{ pat = "^Use '[^']+' to go down the stairs$",                                       key = "hud.tut.down" },
	{ pat = "^Use '[^']+' to go up the stairs$",                                         key = "hud.tut.up" },
	{ pat = "^Drop multiple items with '[^']+'$",                                        key = "hud.tut.droptype" },
	{ pat = "^Use '[^']+' to see what spells you know%.$",                               key = "hud.tut.showspells" },
	{ pat = "^Pick up the spellbook with '[^']+'$",                                      key = "hud.tut.pickup_book" },
	{ pat = "^Read the spellbook with '[^']+'$",                                         key = "hud.tut.read_book" },
	{ pat = "^Use '[^']+' to cast a spell$",                                             key = "hud.tut.cast" },
	{ pat = '^You "quaff" potions with \'[^\']+\'$',                                     key = "hud.tut.quaff" },
}
local TUT_RULE_COUNT <const> = #TUT_ENGR_RULES

local TUT_FMT_ARGS <const> = { text = "" }

local function format_tutorial_touch(touch_key, touch_mode)
	if touch_mode == "direct" then
		return lang.t(touch_key)
	end
	local fmt_key <const> = (touch_mode == "feel") and "hud.tut.feel_fmt" or "hud.tut.read_fmt"
	TUT_FMT_ARGS.text = lang.t(touch_key)
	local out <const> = lang.t(fmt_key, TUT_FMT_ARGS)
	TUT_FMT_ARGS.text = ""
	return out
end

local function match_tutorial_hint(text, in_tut)
	if not in_tut then
		return nil, nil
	end
	-- Direct hunger tutorial prompt from upstream dat/nhlib.lua tutorial_turn()
	if string_match(text, "^Comestibles are eaten with '[^']+'$") then
		return "hud.tut.eat", "direct"
	end
	local mode = nil
	local inner = string_match(text, '^You read: "(.*)"%.?$')
	if inner then
		mode = "read"
	else
		inner = string_match(text, '^You feel the words: "(.*)"%.?$')
		if inner then
			mode = "feel"
		end
	end
	if not inner then
		return nil, nil
	end
	for i = 1, TUT_RULE_COUNT do
		local rule <const> = TUT_ENGR_RULES[i]
		if string_match(inner, rule.pat) then
			return rule.key, mode
		end
	end
	return nil, nil
end

-- General (non-tutorial-only) upstream engine hints that reference keyboard keys on touch:
-- getpos.c:844, do.c:2353/2373, detect.c:2099, and hack.c:1867 (TIP_SWIM).
-- Matches exact upstream sentence shapes; preserves original text for desktop and ^P history.
local function match_general_touch_hint(text)
	if string_match(text, "^%(For instructions type a '[^']+'%)$") then
		return nil, "hud.touch.getpos_help"
	end
	if string_match(text, "^%(Tip: use '[^']+' prefix to step in if you really want to%.%)$") then
		return nil, "hud.touch.swim_tip"
	end
	local safe_wait <const> = string_match(text, "^(Are you waiting to get hit%?)  Use '[^']+' prefix to force a no%-op %(to rest%)%.$")
	if safe_wait then
		return safe_wait, nil
	end
	local safe_search <const> = string_match(text, "^(You already found a monster%.)  Use '[^']+' prefix to force another search%.$")
	if safe_search then
		return safe_search, nil
	end
	return nil, nil
end

local function with_alpha(argb, alpha_frac)
	local a <const> = math_floor(math_max(0, math_min(1, alpha_frac)) * 255 + 0.5)
	return (a << 24) | (argb & 0x00ffffff)
end

-- Narrow core NetHack crisis sentences only (never bare words like "fatal" or "dying"
-- that can appear in item names or dialogue).
local function is_urgent_text(low)
	return string_find(low, "turning to stone", 1, true) ~= nil
		or string_find(low, "limbs are stiffening", 1, true) ~= nil
		or string_find(low, "you are slowing down", 1, true) ~= nil
		or string_find(low, "turning into slime", 1, true) ~= nil
		or string_find(low, "becoming a green slime", 1, true) ~= nil
		or string_find(low, "being strangled", 1, true) ~= nil
		or string_find(low, "constricts your throat", 1, true) ~= nil
		or string_find(low, "you feel deathly sick", 1, true) ~= nil
		or string_find(low, "you feel much worse", 1, true) ~= nil
		or string_find(low, "deadly poison", 1, true) ~= nil
		or string_find(low, "you are beginning to starve", 1, true) ~= nil
		or string_find(low, "you are fainting", 1, true) ~= nil
		or string_find(low, "faint from lack of food", 1, true) ~= nil
end

local function is_slot_prefixed(text)
	return string_match(text, "^[a-zA-Z] %- ") ~= nil
end

local function is_inv_or_named_line(has_slot, low)
	return has_slot
		or string_find(low, "you pick up", 1, true) ~= nil
		or string_find(low, "you drop", 1, true) ~= nil
		or string_find(low, " named ", 1, true) ~= nil
		or string_find(low, " called ", 1, true) ~= nil
end

local function classify_message(text, mflags, has_slot)
	if (mflags & MFLAG_URGENT) ~= 0 then
		return "urgent", COL_DANGER
	end
	if (mflags & MFLAG_VERBALIZE) ~= 0 then
		return "subtitle", COL_SPEECH
	end
	local low <const> = string_lower(text)
	if (not is_inv_or_named_line(has_slot, low)) and is_urgent_text(low) then
		return "urgent", COL_DANGER
	end
	-- Short combat, pickup, door, bump, and immediate tactile feedback float above hero.
	local is_short <const> = #text <= 62
	if is_short then
		if string_find(low, " hits you", 1, true)
			or string_find(low, " bites you", 1, true)
			or string_find(low, " claws you", 1, true)
			or string_find(low, " kicks you", 1, true)
			or string_find(low, " stings you", 1, true)
			or string_find(low, " burns you", 1, true)
			or string_find(low, " zaps you", 1, true)
			or string_find(low, "ouch", 1, true)
			or string_find(low, "trapped", 1, true)
			or string_find(low, "fall into", 1, true) then
			return "float", COL_DANGER
		end
		if string_find(low, "you kill", 1, true)
			or string_find(low, "you hit", 1, true)
			or string_find(low, "you miss", 1, true)
			or string_find(low, "you strike", 1, true)
			or string_find(low, "welcome to experience level", 1, true)
			or string_find(low, "barely miss", 1, true) then
			return "float", COL_COMBAT
		end
		if string_find(low, "gold piece", 1, true)
			or string_find(low, "you pick up", 1, true)
			or string_find(low, " - ", 1, true)
			or string_find(low, "you feel better", 1, true)
			or string_find(low, "you open", 1, true)
			or string_find(low, "you close", 1, true)
			or string_find(low, "you drop", 1, true) then
			return "float", COL_GAIN
		end
		if string_find(low, "you can't", 1, true)
			or string_find(low, "cannot", 1, true)
			or string_find(low, "locked", 1, true)
			or string_find(low, "resists", 1, true)
			or string_find(low, "nothing happens", 1, true)
			or string_find(low, "you bump", 1, true)
			or string_find(low, "door is closed", 1, true)
			or string_find(low, "nothing here", 1, true)
			or string_find(low, "don't know any spells", 1, true)
			or string_find(low, "not carrying", 1, true) then
			return "float", COL_BLOCKED
		end
		if string_find(low, "you see here", 1, true)
			or string_find(low, "things that are here", 1, true)
			or string_find(low, "there is a ", 1, true)
			or string_find(low, "there are ", 1, true) then
			return "subtitle", COL_SUB_TXT
		end
		if #text <= 40 then
			return "float", COL_INFO
		end
	end
	return "subtitle", COL_SUB_TXT
end

local HIDDEN_NPC_BOX <const> = {
	visible = false,
	box_w = 240,
	plate_w = 0,
	text_h = 20,
	fs = 12,
	outer_pad = "0 8 74 8",
	text = nil,
	speaker = nil,
}

local WorldFeedback <const> = {}
WorldFeedback.__index = WorldFeedback

function WorldFeedback:reset()
	self._last_seq = 0
	self._seeded = false
	for i = 1, MAX_FLOATS do
		local f <const> = self._floats[i]
		f.active = false
		f.touch_key = nil
	end
	self._float_count = 0
	for i = 1, MAX_BUBBLES do
		self._bubbles[i].active = false
	end
	self._bubble_count = 0
	self._npc_box_age = 0
	self._set_npc_box(nil)
	self._pending_speech = nil
	self._set_npc_speech(nil)
	self._sub_l1 = nil
	self._sub_l1_touch = nil
	self._sub_l1_tkey = nil
	self._sub_l1_tmode = nil
	self._sub_l2 = nil
	self._sub_l2_touch = nil
	self._sub_l2_tkey = nil
	self._sub_l2_tmode = nil
	self._sub_col = COL_SUB_TXT
	self._sub_age = 0
	self._urgent_ttl = 0
	self._set_urgent(nil)
end

function WorldFeedback:dismiss_urgent()
	self._urgent_ttl = 0
	self._set_urgent(nil)
end

function WorldFeedback:dismiss_npc_box()
	if self._npc_box_sig() ~= nil then
		self._npc_box_age = 0
		self._set_npc_box(nil)
		return true
	end
	return false
end

function WorldFeedback:hit_test_npc_box(x, y)
	local vm <const> = self._npc_box_vm and self._npc_box_vm() or nil
	if not vm or not vm.visible then
		return false
	end
	local rects <const> = self._npc_box_rects
	if not rects then
		return false
	end
	local r <const> = rects.npc_box
	if r and pt_in(x, y, r) then
		return true
	end
	if vm.plate_w > 0 then
		local rp <const> = rects.npc_plate
		if rp and rp.w > 0 and rp.h > 0 and pt_in(x, y, rp) then
			return true
		end
	end
	return false
end

function WorldFeedback:_push_bubble(text, sx, sy, speaker)
	local bubbles <const> = self._bubbles
	local slot = nil
	local oldest_i = 1
	local oldest_age = -1
	for i = 1, MAX_BUBBLES do
		local b <const> = bubbles[i]
		if b.active then
			if b.sx == sx and b.sy == sy then
				-- Replace active bubble on the same NPC so rapid remarks stay crisp.
				b.text = text
				b.speaker = speaker or ""
				b.age = 0
				b.dur = BUBBLE_DUR
				return
			end
			if b.age > oldest_age then
				oldest_age = b.age
				oldest_i = i
			end
		elseif not slot then
			slot = i
		end
	end
	local idx <const> = slot or oldest_i
	local b <const> = bubbles[idx]
	b.active = true
	b.text = text
	b.sx = sx
	b.sy = sy
	b.speaker = speaker or ""
	b.age = 0
	b.dur = BUBBLE_DUR
	if slot then
		self._bubble_count = self._bubble_count + 1
	end
end

function WorldFeedback:_push_npc_box(text, speaker)
	self._npc_box_age = 0
	self._set_npc_box({
		text = text,
		speaker = (speaker and speaker ~= "") and speaker or nil,
	})
end

function WorldFeedback:_route_non_prompt_speech(text, sx, sy, spk)
	local has_spk <const> = (spk ~= nil and spk ~= "")
	if has_spk and #text <= 68 and sx >= 0 and sy >= 0 then
		-- Short verified NPC shout/greeting -> world-anchored overhead pixel speech bubble.
		self:_push_bubble(text, sx, sy, spk)
	elseif has_spk and #text > 68 then
		-- Longer verified NPC monologue -> portrait-less Style C bottom RPG dialogue box.
		self:_push_npc_box(text, spk)
	else
		-- Unknown/divine/unseen speaker -> nameless golden subtitle (never blames nearby NPCs).
		self:_push_subtitle(text, COL_SPEECH, text)
	end
end

function WorldFeedback:_push_float(text, col, touch_text, touch_key)
	local floats <const> = self._floats
	-- Shift existing floats slightly upward so simultaneous events stay legible.
	local slot = nil
	local oldest_i = 1
	local oldest_age = -1
	for i = 1, MAX_FLOATS do
		local f <const> = floats[i]
		if f.active then
			f.stack_y = f.stack_y + 18
			if f.age > oldest_age then
				oldest_age = f.age
				oldest_i = i
			end
		elseif not slot then
			slot = i
		end
	end
	local idx <const> = slot or oldest_i
	local f <const> = floats[idx]
	f.active = true
	f.text = text
	f.touch_key = touch_key
	f.touch_text = touch_key and lang.t(touch_key) or (touch_text or text)
	f.col = col
	f.age = 0
	f.dur = FLOAT_DUR
	f.stack_y = 0
	if slot then
		self._float_count = self._float_count + 1
	end
end

function WorldFeedback:_push_subtitle(text, col, touch_text, touch_key, touch_mode)
	if self._sub_l2 and self._sub_age < 1.6 and self._sub_l2 ~= text then
		self._sub_l1 = self._sub_l2
		self._sub_l1_touch = self._sub_l2_touch
		self._sub_l1_tkey = self._sub_l2_tkey
		self._sub_l1_tmode = self._sub_l2_tmode
	elseif not self._sub_l2 or self._sub_age >= 1.6 then
		self._sub_l1 = nil
		self._sub_l1_touch = nil
		self._sub_l1_tkey = nil
		self._sub_l1_tmode = nil
	end
	self._sub_l2 = text
	self._sub_l2_tkey = touch_key
	self._sub_l2_tmode = touch_mode
	if touch_key then
		self._sub_l2_touch = format_tutorial_touch(touch_key, touch_mode)
	else
		self._sub_l2_touch = touch_text or text
	end
	self._sub_col = col or COL_SUB_TXT
	self._sub_age = 0
end

function WorldFeedback:sync_snapshot(snap)
	if not snap then
		return
	end
	local p <const> = snap.prompt
	local pkind <const> = p and p.kind or "none"
	local prompt_inline <const> = ((pkind == "yn" and not p.dir) or pkind == "line")

	-- Strictly scope npc_speech_sig to active inline Q&A: clear immediately upon returning
	-- to command mode / modals / directional prompts even when msg_seq did not change.
	if not prompt_inline then
		if pkind ~= "none" then
			if self.npc_speech_sig() ~= nil then
				self._set_npc_speech(nil)
			end
			local pend <const> = self._pending_speech
			if pend then
				self._pending_speech = nil
				self:_route_non_prompt_speech(pend.text, pend.sx, pend.sy, pend.speaker)
			end
		end
	else
		local pend <const> = self._pending_speech
		if pend then
			self._pending_speech = nil
			self._set_npc_speech(pend)
		end
	end

	local latest_seq <const> = snap.msg_seq or 0
	if latest_seq == self._last_seq then
		return
	end
	if latest_seq < self._last_seq then
		self._last_seq = 0
		self._seeded = false
	end
	local msgs <const> = snap.messages
	local seqs <const> = snap.message_seqs
	local flags <const> = snap.message_flags
	local sxs <const> = snap.message_sx
	local sys <const> = snap.message_sy
	local spks <const> = snap.message_speakers
	local n <const> = msgs and #msgs or 0
	if n == 0 or not seqs then
		self._last_seq = latest_seq
		return
	end

	local in_tut <const> = (snap.world and snap.world.tutorial) == true

	-- Compute exact unread window in O(new) using monotonic latest_seq.
	local last_seq = self._last_seq
	local start_i
	if not self._seeded then
		self._seeded = true
		start_i = math_max(1, n - 1)
	else
		local delta <const> = latest_seq - last_seq
		start_i = (delta > 0 and delta < n) and (n - delta + 1) or 1
		if start_i > 1 and (seqs[start_i - 1] or 0) > last_seq then
			start_i = 1
		end
	end

	for i = start_i, n do
		local seq <const> = seqs[i] or 0
		if seq > last_seq then
			last_seq = seq
			local text <const> = msgs[i]
			if text and text ~= "" then
				local mf <const> = (flags and flags[i]) or 0
				local has_slot <const> = is_slot_prefixed(text)
				local kind <const>, col <const> = classify_message(text, mf, has_slot)
				local tkey <const>, tmode <const> = match_tutorial_hint(text, in_tut)
				if kind == "urgent" then
					self._urgent_ttl = URGENT_DUR
					self._set_urgent(text)
					self:_push_float(text, COL_DANGER, text)
				elseif (mf & MFLAG_VERBALIZE) ~= 0 then
					local sx <const> = (sxs and sxs[i]) or -1
					local sy <const> = (sys and sys[i]) or -1
					local spk <const> = (spks and spks[i]) or ""
					if prompt_inline then
						self._pending_speech = nil
						self._set_npc_speech({ text = text, speaker = spk, sx = sx, sy = sy, seq = seq })
					elseif pkind == "none" then
						-- Engine worker is mid-turn; defer until it lands on either an inline prompt
						-- or command mode so we neither lose Q&A speech nor leak it into later turns.
						self._pending_speech = { text = text, speaker = spk, sx = sx, sy = sy, seq = seq }
					else
						self._pending_speech = nil
						self:_route_non_prompt_speech(text, sx, sy, spk)
					end
				elseif tkey then
					-- Route matched tutorial hints (floor engravings & direct tutorial_turn prompts)
					-- to the wrapping bottom subtitle so localized touch guidance never clips.
					self:_push_subtitle(text, COL_SUB_TXT, nil, tkey, tmode)
				else
					local gen_touch <const>, gen_key <const> = match_general_touch_hint(text)
					local touch_text <const> = gen_touch or (has_slot and string_sub(text, 5) or text)
					if kind == "float" then
						self:_push_float(text, col, touch_text, gen_key)
					else
						self:_push_subtitle(text, col, touch_text, gen_key, gen_key and "direct" or nil)
					end
				end
			end
		end
	end
	self._last_seq = math_max(last_seq, latest_seq)
end

function WorldFeedback:update(dt)
	if dt <= 0 then
		return
	end
	if self._float_count > 0 then
		local floats <const> = self._floats
		local alive = 0
		for i = 1, MAX_FLOATS do
			local f <const> = floats[i]
			if f.active then
				f.age = f.age + dt
				if f.age >= f.dur then
					f.active = false
				else
					alive = alive + 1
				end
			end
		end
		self._float_count = alive
	end
	if self._bubble_count > 0 then
		local bubbles <const> = self._bubbles
		local alive = 0
		for i = 1, MAX_BUBBLES do
			local b <const> = bubbles[i]
			if b.active then
				b.age = b.age + dt
				if b.age >= b.dur then
					b.active = false
				else
					alive = alive + 1
				end
			end
		end
		self._bubble_count = alive
	end
	if self._npc_box_sig() ~= nil then
		self._npc_box_age = self._npc_box_age + dt
		if self._npc_box_age >= NPC_BOX_DUR then
			self:dismiss_npc_box()
		end
	end
	if self._sub_l2 ~= nil then
		self._sub_age = self._sub_age + dt
		if self._sub_age >= SUB_DUR then
			self._sub_l1 = nil
			self._sub_l1_touch = nil
			self._sub_l1_tkey = nil
			self._sub_l1_tmode = nil
			self._sub_l2 = nil
			self._sub_l2_touch = nil
			self._sub_l2_tkey = nil
			self._sub_l2_tmode = nil
			self._sub_age = 0
		end
	end
	if self._urgent_ttl > 0 then
		self._urgent_ttl = self._urgent_ttl - dt
		if self._urgent_ttl <= 0 then
			self._urgent_ttl = 0
			self._set_urgent(nil)
		end
	end
end

function WorldFeedback:is_animating()
	return self._float_count > 0 or self._bubble_count > 0 or self._npc_box_sig() ~= nil
		or self._sub_l2 ~= nil or self._urgent_ttl > 0
end

function WorldFeedback:draw(batch, ctx, world, vw, vh, dock_top_y, hide_subtitle, ui_font)
	if not ui_font or ui_font <= 0 then
		return
	end
	local touch <const> = self._touch_ui and self._touch_ui() or false
	-- 1. In-world rising floating text anchored above hero
	if self._float_count > 0 then
		local hx, hy = nil, nil
		if world and world.hero_screen_pos then
			hx, hy = world:hero_screen_pos()
		end
		local base_x <const> = hx or (vw * 0.5)
		local base_y <const> = (hy and (hy - 52)) or (vh * 0.44)
		local floats <const> = self._floats
		local fw <const> = math_min(360, vw - 24)
		local ffs <const> = vw < 540 and 12 or 13
		local fx <const> = math_floor(math_max(12, math_min(vw - fw - 12, base_x - fw * 0.5)))
		for i = 1, MAX_FLOATS do
			local f <const> = floats[i]
			if f.active then
				local disp <const> = touch and f.touch_text or f.text
				local prog <const> = f.age / f.dur
				local rem <const> = f.dur - f.age
				local alpha <const> = rem < FLOAT_FADE and (rem / FLOAT_FADE) or 1.0
				local rise <const> = math_floor(prog * 30 + f.stack_y)
				local fy <const> = math_floor(math_max(54, base_y - rise))
				local fg <const> = with_alpha(f.col, alpha)
				local sh <const> = with_alpha(pui.INK, alpha * 0.94)
				pui.outlined_text(batch, ctx, ui_font, ffs, disp, fx, fy, fw, 18, fg, sh, ALIGN_CV)
			end
		end
	end

	-- 1b. World-anchored NPC overhead pixel speech bubbles (short verbalize shouts)
	if self._bubble_count > 0 and world and world.tile_to_screen then
		local bubbles <const> = self._bubbles
		local bfs <const> = vw < 540 and 11 or 12
		local max_bw <const> = math_min(230, vw - 24)
		for i = 1, MAX_BUBBLES do
			local b <const> = bubbles[i]
			if b.active then
				local px <const>, py <const> = world:tile_to_screen(b.sx, b.sy, 0.72)
				if px and py then
					local rem <const> = b.dur - b.age
					local alpha <const> = rem < BUBBLE_FADE and math_max(0, rem / BUBBLE_FADE) or 1.0
					if alpha > 0.02 then
						local tw <const> = math_min(max_bw - 14, math_max(44, ctx:measure_width(ui_font, bfs, b.text) + 4))
						local th <const> = math_min(44, ctx:measure_height(ui_font, bfs, b.text, tw, 46))
						local has_spk <const> = b.speaker ~= ""
						local spk_h <const> = has_spk and 13 or 0
						local spk_w <const> = has_spk and math_min(max_bw - 14, ctx:measure_width(ui_font, 10, b.speaker) + 6) or 0
						local bw <const> = math_max(58, math_max(tw, spk_w) + 14)
						local bh <const> = th + spk_h + 10
						local bx <const> = math_floor(math_max(8, math_min(vw - bw - 8, px - bw * 0.5)))
						local by <const> = math_floor(math_max(52, math_min(vh - bh - 76, py - bh - 10)))
						local bg_col <const> = with_alpha(0x00141b38, alpha * 0.92)
						local rim_col <const> = with_alpha(pui.GOLD, alpha)
						local ink_col <const> = with_alpha(pui.INK, alpha * 0.92)
						batch:add(quad(bw + 2, bh + 2, ink_col), bx - 1, by - 1)
						batch:add(quad(bw, bh, bg_col), bx, by)
						batch:add(quad(bw, 1, rim_col), bx, by)
						batch:add(quad(bw, 1, rim_col), bx, by + bh - 1)
						batch:add(quad(1, bh, rim_col), bx, by)
						batch:add(quad(1, bh, rim_col), bx + bw - 1, by)
						-- Crisp 4px speech tail pointing down toward the speaking NPC
						local tx_p <const> = math_floor(math_max(bx + 8, math_min(bx + bw - 9, px)))
						for row = 0, 3 do
							local hw <const> = 3 - row
							batch:add(quad(hw * 2 + 1, 1, row == 3 and rim_col or bg_col), tx_p - hw, by + bh + row)
							batch:add(quad(1, 1, rim_col), tx_p - hw, by + bh + row)
							batch:add(quad(1, 1, rim_col), tx_p + hw, by + bh + row)
						end
						local ty_cur = by + 5
						if has_spk then
							pui.shadow_text(batch, ctx, ui_font, 10, b.speaker, bx + 7, ty_cur, bw - 14, 12,
								with_alpha(pui.GOLD_HI, alpha), ink_col, draw_mod.ALIGN_LV)
							ty_cur = ty_cur + spk_h
						end
						pui.shadow_text(batch, ctx, ui_font, bfs, b.text, bx + 7, ty_cur, bw - 14, th + 2,
							with_alpha(COL_SPEECH, alpha), ink_col, draw_mod.ALIGN_LT)
					end
				end
			end
		end
	end

	-- 2. Portrait-less Style C Bottom RPG Dialogue Box (ui.signal + ui.view Yoga layout & hit rect)
	local npc_vm <const> = self._npc_box_vm and self._npc_box_vm() or nil
	if not hide_subtitle and npc_vm and npc_vm.visible then
		local nr <const> = self._npc_box_rects and self._npc_box_rects.npc_box or nil
		local nt <const> = self._npc_box_rects and self._npc_box_rects.npc_text or nil
		local rem <const> = NPC_BOX_DUR - self._npc_box_age
		local alpha <const> = rem < NPC_BOX_FADE and math_max(0, rem / NPC_BOX_FADE) or 1.0
		if nr and nt and nr.w > 0 and nr.h > 0 and alpha > 0.02 then
			-- Ornate Style C dialogue frame (STRICTLY NO SPEAKER PORTRAIT)
			pui.indigo_panel(batch, nr.x, nr.y, nr.w, nr.h, true, false)
			if npc_vm.plate_w > 0 and npc_vm.speaker then
				local rp <const> = self._npc_box_rects and self._npc_box_rects.npc_plate or nil
				if rp and rp.w > 0 then
					pui.speaker_nameplate(batch, ctx, ui_font, rp, npc_vm.speaker)
				end
			end
			pui.shadow_text(batch, ctx, ui_font, npc_vm.fs, npc_vm.text, nt.x, nt.y, nt.w, nt.h,
				with_alpha(COL_SPEECH, alpha), with_alpha(pui.INK, alpha * 0.94), draw_mod.ALIGN_LT)
		end
	elseif not hide_subtitle and self._sub_l2 ~= nil then
		local rem <const> = SUB_DUR - self._sub_age
		local alpha <const> = rem < SUB_FADE and math_max(0, rem / SUB_FADE) or 1.0
		if alpha > 0.02 then
			local fs <const> = vw < 540 and 12 or 13
			local max_w <const> = math_min(620, vw - 28)
			local l1 <const> = touch and self._sub_l1_touch or self._sub_l1
			local l2 <const> = touch and self._sub_l2_touch or self._sub_l2
			local has_two <const> = l1 ~= nil and l1 ~= l2
			local h2 <const> = math_min(52, ctx:measure_height(ui_font, fs, l2, max_w - 16, 56))
			local h1 <const> = has_two and math_min(28, ctx:measure_height(ui_font, fs - 1, l1, max_w - 16, 30)) or 0
			local total_h <const> = h2 + (has_two and (h1 + 2) or 0) + 8
			local w2 <const> = math_min(max_w, ctx:measure_width(ui_font, fs, l2) + 24)
			local w1 <const> = has_two and math_min(max_w, ctx:measure_width(ui_font, fs - 1, l1) + 24) or 0
			local box_w <const> = math_max(120, math_max(w1, w2))
			local bx <const> = math_floor((vw - box_w) * 0.5)
			local anchor_y <const> = (dock_top_y and dock_top_y > 60) and (dock_top_y - total_h - 8) or (vh - total_h - 70)
			local by <const> = math_max(68, math_floor(anchor_y))
			-- Soft borderless translucent vignette strip for instant readability over bright ground
			batch:add(quad(box_w, total_h, with_alpha(0x00080c18, alpha * 0.56)), bx, by)
			local sh <const> = with_alpha(pui.INK, alpha * 0.90)
			local cy = by + 4
			if has_two then
				local fg1 <const> = with_alpha(pui.SUB, alpha * 0.85)
				pui.shadow_text(batch, ctx, ui_font, fs - 1, l1, bx + 8, cy, box_w - 16, h1, fg1, sh, ALIGN_CV)
				cy = cy + h1 + 2
			end
			local fg2 <const> = with_alpha(self._sub_col, alpha)
			pui.shadow_text(batch, ctx, ui_font, fs, l2, bx + 8, cy, box_w - 16, h2, fg2, sh, ALIGN_CV)
		end
	end
end

function WorldFeedback:mount_npc_box(layout, ctx, dock_top_y_sig, hide_sub_sig)
	local vw <const> = layout.vw_sig
	local vh <const> = layout.vh_sig
	local npc_box_sig <const> = self._npc_box_sig

	local npc_box_vm <const> = S.memo(function()
		local box <const> = npc_box_sig()
		if not box or (hide_sub_sig and hide_sub_sig()) then
			return HIDDEN_NPC_BOX
		end
		local w <const>, h <const> = vw(), vh()
		local ufid <const> = ctx.ui_font()
		if w <= 0 or h <= 0 or ufid <= 0 then
			return HIDDEN_NPC_BOX
		end
		local fs <const> = w < 540 and 12 or 13
		local box_w <const> = math_max(220, math_min(520, w - (w < 540 and 16 or 40)))
		local plate_w <const> = pui.speaker_nameplate_width(ctx, ufid, box_w, box.speaker)
		local plate_h <const> = plate_w > 0 and 13 or 0
		local inner_w <const> = box_w - 24
		local text_h <const> = math_min(96, ctx:measure_height(ufid, fs, box.text, inner_w, 100) + 4)
		local box_h <const> = text_h + 20
		local dock_top <const> = dock_top_y_sig and dock_top_y_sig() or nil
		local pad_bot = (dock_top and dock_top > 60) and math_max(8, h - dock_top + 10) or 74
		local max_pad_bot <const> = math_max(8, h - box_h - plate_h - 68)
		if pad_bot > max_pad_bot then
			pad_bot = max_pad_bot
		end
		return {
			visible = true,
			box_w = box_w,
			plate_w = plate_w,
			text_h = text_h,
			fs = fs,
			outer_pad = string_format("0 8 %d 8", pad_bot),
			text = box.text,
			speaker = box.speaker,
		}
	end)

	local view <const> = Column {
		width = vw,
		height = vh,
		justify = "flex-end",
		alignItems = "center",
		padding = S.memo(function() return npc_box_vm().outer_pad end),
		Column {
			width = S.memo(function() return npc_box_vm().box_w end),
			alignItems = "flex-start",
			display = S.memo(function() return npc_box_vm().visible and "flex" or "none" end),
			Box {
				id = "npc_plate",
				width = S.memo(function()
					local pw <const> = npc_box_vm().plate_w
					return pw > 0 and (pw + 2) or 0
				end),
				height = 13,
				margin = "0 0 0 11",
				display = S.memo(function() return npc_box_vm().plate_w > 0 and "flex" or "none" end),
			},
			Box {
				id = "npc_box",
				width = "100%",
				padding = "10 12 10 12",
				Box {
					id = "npc_text",
					width = "100%",
					height = S.memo(function() return npc_box_vm().text_h end),
				},
			},
		},
	}

	local ready <const> = S.memo(function()
		return npc_box_vm().visible and vw() > 0 and vh() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._npc_box_vm = npc_box_vm
	self._npc_box_rects = tree.rects
end

local mod <const> = {}

function mod.new(layout)
	local self <const> = setmetatable(table_create(0, 24), WorldFeedback)
	self._touch_ui = layout and layout.touch_ui or nil
	local floats <const> = table_create(MAX_FLOATS, 0)
	for i = 1, MAX_FLOATS do
		floats[i] = {
			active = false, text = "", touch_text = "", touch_key = nil,
			col = COL_INFO, age = 0, dur = FLOAT_DUR, stack_y = 0,
		}
	end
	self._floats = floats
	self._float_count = 0
	local bubbles <const> = table_create(MAX_BUBBLES, 0)
	for i = 1, MAX_BUBBLES do
		bubbles[i] = { active = false, text = "", speaker = "", sx = -1, sy = -1, age = 0, dur = BUBBLE_DUR }
	end
	self._bubbles = bubbles
	self._bubble_count = 0
	self._npc_box_age = 0
	local npc_box_sig <const>, set_npc_box <const> = S.signal(nil)
	self._npc_box_sig = npc_box_sig
	self._set_npc_box = set_npc_box
	self._npc_box_vm = nil
	self._npc_box_rects = nil
	self._pending_speech = nil
	local npc_speech_sig <const>, set_npc_speech <const> = S.signal(nil)
	self.npc_speech_sig = npc_speech_sig
	self._set_npc_speech = set_npc_speech
	self._last_seq = 0
	self._seeded = false
	self._sub_l1 = nil
	self._sub_l1_touch = nil
	self._sub_l1_tkey = nil
	self._sub_l1_tmode = nil
	self._sub_l2 = nil
	self._sub_l2_touch = nil
	self._sub_l2_tkey = nil
	self._sub_l2_tmode = nil
	self._sub_col = COL_SUB_TXT
	self._sub_age = 0
	self._urgent_ttl = 0
	local urgent_sig <const>, set_urgent <const> = S.signal(nil)
	self.urgent_sig = urgent_sig
	self._set_urgent = set_urgent
	-- Re-localize cached touch feedback reactively when language switches (0 alloc in draw()).
	S.effect(function()
		local _ <const> = lang.current()
		for i = 1, MAX_FLOATS do
			local f <const> = floats[i]
			if f.active and f.touch_key then
				f.touch_text = lang.t(f.touch_key)
			end
		end
		if self._sub_l1_tkey then
			self._sub_l1_touch = format_tutorial_touch(self._sub_l1_tkey, self._sub_l1_tmode)
		end
		if self._sub_l2_tkey then
			self._sub_l2_touch = format_tutorial_touch(self._sub_l2_tkey, self._sub_l2_tmode)
		end
	end)
	return self
end

return mod
