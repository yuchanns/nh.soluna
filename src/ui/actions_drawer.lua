-- ActionsDrawer: tactical quick-actions grid with pixel icons + one-tap jump to '#' all extended commands.
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local ACTIONS <const> = {
	{ key = "act.search",  icon = "search",   send_key = string_byte("s") },
	{ key = "act.rest",    icon = "wait",     ext_cmd = nil, count_seq = { string_byte("2"), string_byte("0"), string_byte(".") } },
	{ key = "act.open",    icon = "door",     send_key = string_byte("o") },
	{ key = "act.close",   icon = "door",     send_key = string_byte("c") },
	{ key = "act.kick",    icon = "action",   send_key = 4 }, -- ^D
	{ key = "act.loot",    icon = "chest",    ext_cmd = "loot" },
	{ key = "act.pickup",  icon = "bag",      send_key = string_byte(",") },
	{ key = "act.engrave", icon = "scroll",   send_key = string_byte("E") },
	{ key = "act.pray",    icon = "altar",    ext_cmd = "pray" },
	{ key = "act.offer",   icon = "amulet",   ext_cmd = "offer" },
	{ key = "act.pay",     icon = "coin",     send_key = string_byte("p") },
	{ key = "act.chat",    icon = "npc",      ext_cmd = "chat" },
	{ key = "act.sit",     icon = "hero",     ext_cmd = "sit" },
	{ key = "act.untrap",  icon = "trap",     ext_cmd = "untrap" },
	{ key = "act.twoweap", icon = "weapon",   ext_cmd = "twoweapon" },
	{ key = "act.swap",    icon = "swap",     send_key = string_byte("x") },
	{ key = "act.enhance", icon = "spell",    ext_cmd = "enhance" },
	{ key = "act.look",    icon = "eye",      send_key = string_byte(";") },
	{ key = "act.wipe",    icon = "potion",   ext_cmd = "wipe" },
	{ key = "act.jump",    icon = "arrow_up", ext_cmd = "jump" },
	{ key = "act.ride",    icon = "horse",    ext_cmd = "ride" },
}

local ActionsDrawer <const> = {}
ActionsDrawer.__index = ActionsDrawer

function ActionsDrawer:open()
	self._set_open(true)
end

function ActionsDrawer:close()
	self._set_open(false)
end

function ActionsDrawer:handle_click(x, y, session)
	local r <const> = self._rects
	if not pt_in(x, y, r.modal) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_close) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_ext) then
		self:close()
		if session:is_command() then
			session:send_key(35) -- '#' opens full searchable extended command panel!
		end
		return true
	end
	for i = 1, #ACTIONS do
		if pt_in(x, y, r["act_" .. i]) then
			local a <const> = ACTIONS[i]
			self:close()
			if not session:is_command() then
				return true
			end
			if a.ext_cmd then
				session:request_ext_cmd(a.ext_cmd)
			elseif a.send_key then
				session:send_key(a.send_key)
			elseif a.count_seq then
				local pfx <const> = session:count_prefix()
				if pfx and pfx > 0 then
					local n <const> = #a.count_seq
					local seq <const> = table_create(n + 1, 0)
					seq[1] = pfx
					for j = 1, n do seq[j + 1] = a.count_seq[j] end
					session:send_key_seq(seq)
				else
					session:send_key_seq(a.count_seq)
				end
			elseif a.send_seq then
				session:send_key_seq(a.send_seq)
			end
			return true
		end
	end
	return true
end

function ActionsDrawer:draw(batch, ctx, hover_x, hover_y, ui_font)
	if not self.open_sig() then return end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 then return end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local compact <const> = self._layout.compact()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, lang.t("act.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	for i = 1, #ACTIONS do
		local ra <const> = r["act_" .. i]
		if ra and ra.w > 0 then
			local a <const> = ACTIONS[i]
			pui.btn(batch, ctx, ui_font, compact and 10 or 11, ra, lang.t(a.key), false, pt_in(hover_x, hover_y, ra), false, false, a.icon)
		end
	end

	pui.btn(batch, ctx, ui_font, 11, r.btn_ext, lang.t("act.extcmd"), true, pt_in(hover_x, hover_y, r.btn_ext), false, false, "gear")
end

local mod <const> = {}

function mod.new(layout, ctx, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 6), ActionsDrawer)
	self._layout = layout
	self.open_sig = open_sig
	self._set_open = set_open

	local rows <const> = {}
	local row_h_sig <const> = S.memo(function()
		local vh <const> = layout.vh_sig()
		if vh < 340 then return 20 end
		return layout.compact() and 25 or 28
	end)
	local gap_sig <const> = S.memo(function()
		return layout.vh_sig() < 340 and 2 or 4
	end)
	-- 7 rows x 3 cols = 21 tactical actions
	for row_i = 1, 7 do
		local rp = { width = "100%", height = row_h_sig, gap = gap_sig }
		for col_i = 1, 3 do
			local idx <const> = (row_i - 1) * 3 + col_i
			rp[col_i] = Box { id = "act_" .. idx, flex = 1, height = "100%" }
		end
		rows[row_i] = Row(rp)
	end

	local modal_children <const> = {
		id = "modal",
		width = S.memo(function() return math_min(layout.compact() and 366 or 460, layout.vw_sig() - 16) end),
		padding = S.memo(function() return layout.vh_sig() < 340 and "5 8 6 8" or "8 10 10 10" end),
		gap = gap_sig,
		Row {
			width = "100%", height = S.memo(function() return layout.vh_sig() < 340 and 22 or 26 end), gap = 6, alignItems = "center",
			Box { id = "title", flex = 1, height = "100%" },
			Box { id = "btn_close", width = 24, height = 24 },
		},
	}
	for i = 1, #rows do modal_children[#modal_children + 1] = rows[i] end
	modal_children[#modal_children + 1] = Box { id = "btn_ext", width = "100%", height = S.memo(function() return layout.vh_sig() < 340 and 24 or 28 end), margin = "2 0 0 0" }

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column(modal_children),
	}

	local ready <const> = S.memo(function()
		return open_sig() and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
