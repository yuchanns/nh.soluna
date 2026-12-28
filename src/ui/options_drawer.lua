-- OptionsDrawer: visual toggle panel for NetHack 'O' options + pixel-icon pickup_types selector.
-- Directly calls race-free C-bridge `session:set_option_bool` & `session:toggle_pickup_type`.
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local string_byte <const> = string.byte
local string_find <const> = string.find
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local draw_mod <const> = require "ui.draw"
local pui <const> = require "ui.pixel_ui"
local icons <const> = require "ui.pixel_icons"
local S <const> = require "ui.signal"
local V <const> = require "ui.view"

global <const> none

local Box <const> = V.Box
local Column <const> = V.Column
local Row <const> = V.Row

local ALIGN_LV <const> = draw_mod.ALIGN_LV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

-- Option bit indices matching clibs/nhbridge/nh_runtime.h NHRT_OPT_* / NHRT_OPTID_* (0..9)
local OPTS <const> = {
	{ id = 0, key = "opt.autopickup" },
	{ id = 1, key = "opt.autodig" },
	{ id = 2, key = "opt.autoopen" },
	{ id = 3, key = "opt.confirm" },
	{ id = 4, key = "opt.safe_pet" },
	{ id = 5, key = "opt.sparkle" },
	{ id = 6, key = "opt.lit_corridor" },
	{ id = 7, key = "opt.showexp" },
	{ id = 8, key = "opt.time" },
	{ id = 9, key = "opt.paranoid_quit" },
}

-- pickup_types item class icons (strictly 16x16 pixel icons, ZERO raw ASCII symbols!)
local PICKUP_CLASSES <const> = {
	{ ch = "$", byte = string_byte("$"), icon = "coin" },
	{ ch = "?", byte = string_byte("?"), icon = "scroll" },
	{ ch = "!", byte = string_byte("!"), icon = "potion" },
	{ ch = "/", byte = string_byte("/"), icon = "wand" },
	{ ch = "=", byte = string_byte("="), icon = "ring" },
	{ ch = '"', byte = string_byte('"'), icon = "amulet" },
	{ ch = "+", byte = string_byte("+"), icon = "spellbook" },
	{ ch = "%", byte = string_byte("%"), icon = "food" },
	{ ch = "(", byte = string_byte("("), icon = "tool" },
	{ ch = ")", byte = string_byte(")"), icon = "weapon" },
	{ ch = "[", byte = string_byte("["), icon = "armor" },
	{ ch = "*", byte = string_byte("*"), icon = "gem" },
}

local OptionsDrawer <const> = {}
OptionsDrawer.__index = OptionsDrawer

function OptionsDrawer:open()
	self._set_open(true)
end

function OptionsDrawer:close()
	self._set_open(false)
end

function OptionsDrawer:handle_click(x, y, session)
	local r <const> = self._rects
	if not pt_in(x, y, r.modal) then
		self:close()
		return true
	end
	if pt_in(x, y, r.btn_close) then
		self:close()
		return true
	end
	local snap <const> = session.snap
	local flags <const> = snap and snap.option_flags or 0
	for i = 1, #OPTS do
		if pt_in(x, y, r["opt_" .. i]) then
			local opt <const> = OPTS[i]
			local cur <const> = (flags & (1 << opt.id)) ~= 0
			session:set_option_bool(opt.id, not cur)
			return true
		end
	end
	for i = 1, #PICKUP_CLASSES do
		if pt_in(x, y, r["pk_" .. i]) then
			session:toggle_pickup_type(PICKUP_CLASSES[i].ch)
			return true
		end
	end
	return true
end

function OptionsDrawer:draw(batch, ctx, hover_x, hover_y, ui_font)
	if not self.open_sig() then return end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 then return end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local compact <const> = self._layout.compact()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, lang.t("opt.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	local snap <const> = self._session.snap
	local flags <const> = snap and snap.option_flags or 0
	local ptypes <const> = (snap and snap.pickup_types) or ""

	for i = 1, #OPTS do
		local ro <const> = r["opt_" .. i]
		if ro and ro.w > 0 then
			local opt <const> = OPTS[i]
			local on <const> = (flags & (1 << opt.id)) ~= 0
			local hov <const> = pt_in(hover_x, hover_y, ro)
			batch:add(quad(ro.w, ro.h, hov and 0xff1e2a50 or (i % 2 == 0 and 0xff121932 or 0xff161f3d)), ro.x, ro.y)
			pui.shadow_text(batch, ctx, ui_font, 11, lang.t(opt.key), ro.x + 8, ro.y, ro.w - 54, ro.h, pui.TXT, pui.INK, ALIGN_LV)
			pui.toggle(batch, ro.x + ro.w - 42, ro.y + ((ro.h - 16) // 2), 34, 16, on, hov)
		end
	end

	-- Pickup types pixel-icon selector
	if r.pk_lbl and r.pk_lbl.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, 10, lang.t("opt.pickup_types"), r.pk_lbl.x + 4, r.pk_lbl.y, r.pk_lbl.w - 8, r.pk_lbl.h, pui.GOLD, pui.INK, ALIGN_LV)
	end
	local all_on <const> = (ptypes == "")
	for i = 1, #PICKUP_CLASSES do
		local rp <const> = r["pk_" .. i]
		if rp and rp.w > 0 then
			local pc <const> = PICKUP_CLASSES[i]
			local on <const> = all_on or (string_find(ptypes, pc.ch, 1, true) ~= nil)
			pui.icon_btn(batch, rp, pc.icon, false, pt_in(hover_x, hover_y, rp), on, not on)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 6), OptionsDrawer)
	self._layout = layout
	self._session = session
	self.open_sig = open_sig
	self._set_open = set_open

	local pk1, pk2 = { width = "100%", height = 28, gap = 4 }, { width = "100%", height = 28, gap = 4 }
	for i = 1, 6 do
		pk1[i] = Box { id = "pk_" .. i, flex = 1, height = "100%" }
		pk2[i] = Box { id = "pk_" .. (i + 6), flex = 1, height = "100%" }
	end

	local modal_children <const> = {
		id = "modal",
		width = S.memo(function() return math_min(layout.compact() and 360 or 420, layout.vw_sig() - 16) end),
		padding = "8 10 10 10",
		gap = 3,
		Row {
			width = "100%", height = 26, gap = 6, alignItems = "center",
			Box { id = "title", flex = 1, height = "100%" },
			Box { id = "btn_close", width = 26, height = 26 },
		},
	}
	for i = 1, #OPTS do
		modal_children[#modal_children + 1] = Box { id = "opt_" .. i, width = "100%", height = 24 }
	end
	modal_children[#modal_children + 1] = Box { id = "pk_lbl", width = "100%", height = 18, margin = "4 0 0 0" }
	modal_children[#modal_children + 1] = Row(pk1)
	modal_children[#modal_children + 1] = Row(pk2)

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
