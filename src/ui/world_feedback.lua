-- WorldFeedback: floating overhead combat/loot popups, NPC overhead speech bubbles
-- (PLINE_VERBALIZE + msg_loc), frameless dark-outlined ambient subtitle (NO gray box!),
-- compact parchment tutorial engraving banner, and portrait-less wide bottom RPG dialogue box.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_find <const> = string.find
local string_match <const> = string.match
local table_create <const> = table.create
local utf8_len <const> = utf8.len

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"

global <const> none

local ALIGN_CV <const> = draw_mod.ALIGN_CV
local ALIGN_LV <const> = draw_mod.ALIGN_LV
local quad <const> = matquad.quad

local FLAG_URGENT    <const> = 1
local FLAG_VERBALIZE <const> = 2
local FLAG_HAS_LOC   <const> = 8

local MAX_FLOATERS <const> = 10
local FLOATER_TTL  <const> = 1.45
local BUBBLE_TTL   <const> = 3.20
local SUBTITLE_TTL <const> = 2.50
local DLG_MIN_WIDTH <const> = 170 -- rendered px at 12px font (language-agnostic visible length threshold)

local function measure_speech_width(ctx, text)
	if not text or text == "" then return 0 end
	if ctx and ctx.ui_text_width then
		return ctx:ui_text_width(text, 12)
	end
	return (utf8_len(text) or #text) * 10
end

local function classify_floater(raw)
	if string_find(raw, "hits you", 1, true) or string_find(raw, "bites you", 1, true)
		or string_find(raw, "scratches you", 1, true) or string_find(raw, "fall into a pit", 1, true) then
		return pui.RED, true
	end
	if string_find(raw, "You kill", 1, true) or string_find(raw, "You destroy", 1, true) then
		return pui.GOLD_HI, false
	end
	if string_find(raw, "You hit", 1, true) then
		return pui.AMBER, false
	end
	if string_find(raw, "Welcome to experience level", 1, true) or string_find(raw, "feel more confident", 1, true) then
		return pui.CYAN, false
	end
	if string_find(raw, "gold piece", 1, true) or string_find(raw, "feel better", 1, true)
		or string_find(raw, "feel healthier", 1, true) or string_find(raw, "You find", 1, true) then
		return pui.JADE, false
	end
	return nil, false
end

local WorldFeedback <const> = {}
WorldFeedback.__index = WorldFeedback

function WorldFeedback:reset()
	self._last_seq = 0
	self._last_lang = nil
	self._last_touch = false
	self._last_tut = false
	self._last_role = nil
	self._last_hero_name = nil
	self._float_n = 0
	self._bubble = nil
	self._subtitle = nil
	self._subtitle_raw = nil
	self._subtitle_t = 0
	self._subtitle_col = pui.TXT
	self._engrave = nil
	self._engrave_raw = nil
	self._engrave_literal = false
	self._npc_dlg = nil
	self._toast = nil
	self._toast_t = 0
	self._toast_col = pui.AMBER
end

function WorldFeedback:push_toast(msg, col)
	if not msg or msg == "" then return end
	self._toast = msg
	self._toast_t = SUBTITLE_TTL
	self._toast_col = col or pui.AMBER
end

function WorldFeedback:dismiss_engrave()
	self._engrave = nil
	self._engrave_raw = nil
	self._engrave_literal = false
end

local function translate_speech(raw, touch_ui, is_tut, role_code, hero_name, pre_tr, cnames)
	local tr <const> = pre_tr or L.message(raw, touch_ui, is_tut, role_code, hero_name, false, cnames)
	if tr ~= raw or lang.current() == "english" then
		return tr
	end
	local inner <const> = string_match(raw, '^"(.+)"$')
	if inner then
		local tr_in <const> = L.message(inner, touch_ui, is_tut, role_code, hero_name, false, cnames)
		if tr_in ~= inner then
			return tr_in
		end
	end
	return tr
end

function WorldFeedback:_retranslate_if_needed(touch_ui, is_tut, role_code, hero_name)
	local cur_l <const> = lang.current()
	if cur_l == self._last_lang and touch_ui == self._last_touch and is_tut == self._last_tut
		and role_code == self._last_role and hero_name == self._last_hero_name then
		return
	end
	self._last_lang = cur_l
	self._last_touch = touch_ui
	self._last_tut = is_tut
	self._last_role = role_code
	self._last_hero_name = hero_name
	if self._subtitle_raw then
		self._subtitle = L.message(self._subtitle_raw, touch_ui, is_tut, role_code, hero_name, false, self._subtitle_custom)
	end
	if self._engrave_raw then
		if self._engrave_literal then
			self._engrave = self._engrave_raw
		else
			self._engrave = L.tutorial_text(self._engrave_raw, touch_ui, is_tut)
				or L.message(self._engrave_raw, touch_ui, is_tut, role_code, hero_name)
		end
	end
	local bub <const> = self._bubble
	if bub and bub.raw then
		bub.text = translate_speech(bub.raw, touch_ui, is_tut, role_code, hero_name, nil, bub.cnames)
		if bub.spk_raw then
			bub.speaker = L.monster(bub.spk_raw, true, bub.cnames)
		end
	end
	local dlg <const> = self._npc_dlg
	if dlg and dlg.raw then
		if bub and bub.raw == dlg.raw then
			dlg.text = bub.text
		else
			dlg.text = translate_speech(dlg.raw, touch_ui, is_tut, role_code, hero_name, nil, dlg.cnames)
		end
		if dlg.spk_raw then
			if bub and bub.spk_raw == dlg.spk_raw then
				dlg.speaker = bub.speaker
			else
				dlg.speaker = L.monster(dlg.spk_raw, true, dlg.cnames)
			end
		end
	end
end

function WorldFeedback:sync(snap, touch_ui, ctx, role_code, hero_name)
	local is_tut <const> = (snap ~= nil and snap.world ~= nil and snap.world.tutorial == true)
	local hero <const> = snap and snap.world and snap.world.hero
	local rc <const> = role_code
	self:_retranslate_if_needed(touch_ui, is_tut, rc, hero_name)
	if not snap or not snap.messages or not snap.msg_meta then return end
	local seq <const> = snap.msg_seq or 0
	if seq == self._last_seq then return end
	local prev_seq <const> = self._last_seq
	self._last_seq = seq

	local msgs <const> = snap.messages
	local meta <const> = snap.msg_meta
	local hx <const> = hero and hero.x or 0
	local hy <const> = hero and hero.y or 0

	-- Clear engraving banner once hero moves to a new tile
	if self._engrave and (self._engrave_x ~= hx or self._engrave_y ~= hy) then
		self._engrave = nil
	end

	local count <const> = #msgs
	for i = 1, count do
		local mm <const> = meta[i]
		local mseq <const> = mm and mm.seq or 0
		if mseq > prev_seq then
			local raw <const> = msgs[i] or ""
			local flags <const> = mm and mm.flags or 0
			local cnames <const> = (mm and mm.custom_names) or ""
			local tr <const> = L.message(raw, touch_ui, is_tut, rc, hero_name, false, cnames)

			-- 1. Engraving / tutorial floor text -> compact warm parchment banner
			-- Only translate built-in tutorial engravings inside tutorial games; preserve player text verbatim!
			if string_find(raw, "You read:", 1, true)
				or string_find(raw, "You feel the words:", 1, true)
				or string_find(raw, "The engraving now reads:", 1, true)
				or string_find(raw, "engraved here", 1, true) then
				local inner <const> = string_match(raw, '"(.+)"')
				if inner then
					local tut_tr <const> = is_tut and L.tutorial_text(inner, touch_ui, true) or nil
					self._engrave_raw = inner
					if tut_tr then
						self._engrave_literal = false
						self._engrave = tut_tr
					else
						self._engrave_literal = true
						self._engrave = inner
					end
				else
					self._engrave_raw = raw
					self._engrave_literal = false
					self._engrave = tr
				end
				self._engrave_x = hx
				self._engrave_y = hy
			-- 2. NPC speech (PLINE_VERBALIZE direct quotes OR `X says "..."`)
			elseif (flags & FLAG_VERBALIZE) ~= 0 or string_find(raw, ' says', 1, true) or string_find(raw, ' says,', 1, true) then
				local spk, speech = string_match(raw, '^(.+) says?,?%s*"(.+)"$')
				local loc_x <const> = ((flags & FLAG_HAS_LOC) ~= 0 and mm.x > 0) and mm.x or hx
				local loc_y <const> = ((flags & FLAG_HAS_LOC) ~= 0 and mm.y > 0) and mm.y or hy
				if spk and speech then
					local quoted <const> = '"' .. speech .. '"'
					local tr_speech <const> = translate_speech(quoted, touch_ui, is_tut, rc, hero_name, nil, cnames)
					local spk_name <const> = L.monster(spk, true, cnames)
					self._bubble = {
						tx = loc_x, ty = loc_y,
						raw = quoted, spk_raw = spk, cnames = cnames,
						text = tr_speech,
						speaker = spk_name,
						t = BUBBLE_TTL,
					}
					if measure_speech_width(ctx, tr_speech) > DLG_MIN_WIDTH then
						self._npc_dlg = { raw = quoted, spk_raw = spk, cnames = cnames, speaker = spk_name, text = tr_speech, t = 5.5 }
					end
				else
					-- Preserve full raw verbalize line (including quotes) and reuse already-localized `tr`
					-- so shopkeeper & deity rules stay identical across overhead bubble, bottom dialogue,
					-- chronicle, and live language switching without re-translating `raw`.
					local tr_v <const> = translate_speech(raw, touch_ui, is_tut, rc, hero_name, tr, cnames)
					self._bubble = { tx = loc_x, ty = loc_y, raw = raw, spk_raw = nil, cnames = cnames, text = tr_v, speaker = nil, t = BUBBLE_TTL }
					if measure_speech_width(ctx, tr_v) > DLG_MIN_WIDTH then
						self._npc_dlg = { raw = raw, spk_raw = nil, cnames = cnames, speaker = nil, text = tr_v, t = 5.5 }
					end
				end
			else
				-- 3. Floating combat/loot text
				local fcol <const>, is_hurt <const> = classify_floater(raw)
				if fcol then
					local fx <const> = ((flags & FLAG_HAS_LOC) ~= 0 and mm.x > 0) and mm.x or hx
					local fy <const> = ((flags & FLAG_HAS_LOC) ~= 0 and mm.y > 0) and mm.y or hy
					local idx <const> = (self._float_n % MAX_FLOATERS) + 1
					self._float_n = idx
					self._floaters[idx] = {
						tx = fx, ty = fy,
						text = tr,
						col = fcol,
						t = FLOATER_TTL,
						yoff = is_hurt and 0 or -10,
					}
				end
				-- 4. Frameless ambient subtitle (urgent crimson/amber or clean ivory)
				self._subtitle_raw = raw
				self._subtitle_custom = cnames
				self._subtitle = tr
				self._subtitle_t = SUBTITLE_TTL
				self._subtitle_col = ((flags & FLAG_URGENT) ~= 0) and pui.AMBER or pui.TXT
			end
		end
	end
end

function WorldFeedback:update(dt)
	for i = 1, MAX_FLOATERS do
		local f <const> = self._floaters[i]
		if f and f.t > 0 then
			f.t = f.t - dt
		end
	end
	if self._bubble and self._bubble.t > 0 then
		self._bubble.t = self._bubble.t - dt
		if self._bubble.t <= 0 then self._bubble = nil end
	end
	if self._subtitle_t > 0 then
		self._subtitle_t = self._subtitle_t - dt
		if self._subtitle_t <= 0 then self._subtitle = nil end
	end
	if self._npc_dlg and self._npc_dlg.t > 0 then
		self._npc_dlg.t = self._npc_dlg.t - dt
		if self._npc_dlg.t <= 0 then self._npc_dlg = nil end
	end
	if self._toast_t > 0 then
		self._toast_t = self._toast_t - dt
		if self._toast_t <= 0 then self._toast = nil end
	end
end

function WorldFeedback:is_animating()
	if self._toast_t > 0 then return true end
	for i = 1, MAX_FLOATERS do
		local f <const> = self._floaters[i]
		if f and f.t > 0 then return true end
	end
	return false
end

function WorldFeedback:hit_test(x, y)
	if self._npc_dlg and self._npc_rect and draw_mod.pt_in(x, y, self._npc_rect) then
		self._npc_dlg = nil
		return "consume"
	end
	if self._engrave and self._eng_rect and draw_mod.pt_in(x, y, self._eng_rect) then
		self._engrave = nil
		return "consume"
	end
	return nil
end

function WorldFeedback:draw(batch, ctx, world, vw, vh, dock_h, ui_font, suppress_bottom)
	if not ui_font or ui_font <= 0 then return end
	self:_retranslate_if_needed(self._last_touch, self._last_tut, self._last_role, self._last_hero_name)

	-- 1. Floating overhead combat/loot popups
	for i = 1, MAX_FLOATERS do
		local f <const> = self._floaters[i]
		if f and f.t > 0 then
			local sx, sy = world:tile_to_screen(f.tx, f.ty, 0.85)
			if sx and sy then
				local prog <const> = 1.0 - (f.t / FLOATER_TTL)
				local dy <const> = math_floor(prog * 28) + (f.yoff or 0)
				local alpha <const> = (f.t < 0.35) and math_floor(255 * (f.t / 0.35)) or 255
				local col <const> = (f.col & 0x00ffffff) | (alpha << 24)
				local out_c <const> = (0x080a14) | (alpha << 24)
				local tw <const> = math_min(240, ctx:ui_text_width(f.text, 12) + 8)
				pui.outlined_text(batch, ctx, ui_font, 12, f.text, sx - (tw // 2), sy - 24 - dy, tw, 16, col, out_c, ALIGN_CV)
			end
		end
	end

	-- 2. NPC overhead speech bubble (PLINE_VERBALIZE)
	local bub <const> = self._bubble
	if bub and bub.t > 0 then
		local sx, sy = world:tile_to_screen(bub.tx, bub.ty, 1.0)
		if sx and sy then
			local bw <const> = math_min(220, math_max(84, ctx:ui_text_width(bub.text, 11) + 18))
			local bh <const> = math_max(24, ctx:measure_height(ui_font, 11, bub.text, bw - 14, 64) + 10)
			local bx <const> = math_max(8, math_min(vw - bw - 8, sx - (bw // 2)))
			local by <const> = math_max(44, sy - bh - 26)
			batch:add(quad(bw + 2, bh + 2, pui.INK), bx - 1, by - 1)
			batch:add(quad(bw, bh, pui.PARCH_HI), bx, by)
			draw_mod.border(batch, bx, by, bw, bh, pui.PARCH_RIM)
			-- Little tail pointer toward speaker
			local tx <const> = math_max(bx + 8, math_min(bx + bw - 12, sx - 3))
			batch:add(quad(6, 4, pui.PARCH_HI), tx, by + bh)
			batch:add(quad(6, 1, pui.INK), tx, by + bh + 4)
			batch:add(ctx:make_text(ui_font, 11, pui.PARCH_INK, ALIGN_CV, bub.text, bw - 12, bh - 4), bx + 6, by + 2)
		end
	end

	if suppress_bottom then return end

	local base_y = vh - dock_h - 8

	-- 3. Portrait-less wide bottom RPG NPC dialogue box (Board 04)
	if self._npc_dlg then
		local d <const> = self._npc_dlg
		local dw <const> = math_min(600, vw - 24)
		local dh <const> = math_max(54, ctx:measure_height(ui_font, 12, d.text, dw - 24, 90) + 22)
		local dx <const> = (vw - dw) // 2
		local dy <const> = base_y - dh
		self._npc_rect = { x = dx, y = dy, w = dw, h = dh }
		pui.indigo_panel(batch, dx, dy, dw, dh, true, false)
		-- Floating gold real speaker nameplate (NO portrait!)
		if d.speaker and d.speaker ~= "" then
			local nw <const> = math_min(180, ctx:ui_text_width(d.speaker, 11) + 18)
			local nx <const> = dx + 14
			local ny <const> = dy - 13
			batch:add(quad(nw + 2, 20, pui.INK), nx - 1, ny - 1)
			batch:add(quad(nw, 18, 0xff222d5a), nx, ny)
			draw_mod.border(batch, nx, ny, nw, 18, pui.GOLD_HI)
			pui.shadow_text(batch, ctx, ui_font, 11, d.speaker, nx + 4, ny, nw - 8, 18, pui.GOLD_HI, pui.INK, ALIGN_CV)
		end
		pui.shadow_text(batch, ctx, ui_font, 12, d.text, dx + 12, dy + 10, dw - 24, dh - 18, pui.TXT, pui.INK, ALIGN_LV)
		base_y = dy - 16
	else
		self._npc_rect = nil
	end

	-- 4. Compact warm parchment tutorial engraving banner
	if self._engrave then
		local ew <const> = math_min(460, vw - 24)
		local eh <const> = math_max(28, ctx:measure_height(ui_font, 11, self._engrave, ew - 24, 56) + 12)
		local ex <const> = (vw - ew) // 2
		local ey <const> = base_y - eh
		self._eng_rect = { x = ex, y = ey, w = ew, h = eh }
		batch:add(quad(ew + 2, eh + 2, pui.INK), ex - 1, ey - 1)
		batch:add(quad(ew, eh, pui.PARCH_HI), ex, ey)
		draw_mod.border(batch, ex, ey, ew, eh, pui.PARCH_RIM)
		batch:add(quad(ew - 4, 2, 0x60b89658), ex + 2, ey + eh - 3)
		batch:add(ctx:make_text(ui_font, 11, pui.PARCH_INK, ALIGN_CV, self._engrave, ew - 18, eh - 4), ex + 9, ey + 2)
		base_y = ey - 6
	else
		self._eng_rect = nil
	end

	-- 5. Frameless dark-outlined ambient subtitle (STRICTLY NO gray/black backdrop box!)
	if self._subtitle and self._subtitle_t > 0 then
		local alpha <const> = (self._subtitle_t < 0.8) and math_floor(255 * (self._subtitle_t / 0.8)) or 255
		local fg <const> = (self._subtitle_col & 0x00ffffff) | (alpha << 24)
		local out <const> = (0x080a14) | (alpha << 24)
		local sfs <const> = vh < 300 and 11 or 12
		local sw <const> = math_min(vw - 20, 540)
		local sh <const> = math_max(18, math_min(34, ctx:measure_height(ui_font, sfs, self._subtitle, sw - 4, 34) + 4))
		local sx <const> = (vw - sw) // 2
		local sy <const> = math_max(vh < 300 and 66 or 52, base_y - sh)
		batch:add(matclip.rect(sw, sh), sx, sy)
		pui.outlined_text(batch, ctx, ui_font, sfs, self._subtitle, sx, sy, sw, sh, fg, out, ALIGN_CV)
		batch:add(matclip.rect())
	end
end

-- Transient Style C toast banner drawn above drawers (e.g., quickbar full warning).
function WorldFeedback:draw_toast(batch, ctx, vw, vh, ui_font)
	if not self._toast or self._toast_t <= 0 or not ui_font or ui_font <= 0 then return end
	local fs <const> = vh < 300 and 11 or 12
	local tw <const> = math_min(vw - 24, math_max(140, ctx:ui_text_width(self._toast, fs) + 22))
	local th <const> = math_max(24, ctx:measure_height(ui_font, fs, self._toast, tw - 16, 48) + 10)
	local tx <const> = (vw - tw) // 2
	local ty <const> = vh < 300 and 8 or 16
	batch:add(quad(tw + 2, th + 2, pui.INK), tx - 1, ty - 1)
	batch:add(quad(tw, th, pui.AMBER_BG), tx, ty)
	draw_mod.border(batch, tx, ty, tw, th, self._toast_col)
	pui.shadow_text(batch, ctx, ui_font, fs, self._toast, tx + 8, ty + 2, tw - 16, th - 4, 0xfffff2d4, pui.INK, ALIGN_CV)
end

local mod <const> = {}

function mod.new()
	local self <const> = setmetatable(table_create(0, 10), WorldFeedback)
	self._floaters = table_create(MAX_FLOATERS, 0)
	self:reset()
	return self
end

return mod
