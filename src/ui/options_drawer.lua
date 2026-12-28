-- OptionsDrawer: visual toggle panel for NetHack 'O' options + pixel-icon pickup_types selector.
-- Directly calls race-free C-bridge `session:set_option_bool` & `session:toggle_pickup_type`.
-- Responsive Yoga layout: full 1-page panel on tall viewports; fixed header/footer with wheel,
-- touch-drag, and button scrolling across all 10 toggles + 12 pickup icons on short viewports (320x240).
local math_floor <const> = math.floor
local math_max <const> = math.max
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

-- 12 logical scrollable rows: 1..10 = option toggles, 11 = pickup row 1 (with header), 12 = pickup row 2
local TOTAL_ROWS <const> = 12
local OPT_IDS <const> = table_create(10, 0)
for i = 1, 10 do OPT_IDS[i] = "opt_" .. i end
local PK_IDS <const> = table_create(12, 0)
for i = 1, 12 do PK_IDS[i] = "pk_" .. i end

local OptionsDrawer <const> = {}
OptionsDrawer.__index = OptionsDrawer

function OptionsDrawer:open()
	S.begin_batch()
	self._set_scroll(0)
	self._set_open(true)
	S.end_batch()
end

function OptionsDrawer:close()
	self._set_open(false)
end

function OptionsDrawer:on_scroll(delta)
	local p <const> = self._page()
	if p.max_scroll <= 0 then return end
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function OptionsDrawer:on_touch_drag(dy)
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 24)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
end

function OptionsDrawer:reset_drag()
	self._drag_acc = 0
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
	local p <const> = self._page()
	if p.needs_scroll then
		if pt_in(x, y, r.btn_up) then
			self:on_scroll(-math_max(1, p.vis - 1))
			return true
		end
		if pt_in(x, y, r.btn_down) then
			self:on_scroll(math_max(1, p.vis - 1))
			return true
		end
	end
	local snap <const> = session.snap
	local flags <const> = snap and snap.option_flags or 0
	for i = 1, #OPTS do
		if i > p.scroll and i <= p.last_row then
			local ro <const> = r[OPT_IDS[i]]
			if ro and ro.w > 0 and pt_in(x, y, ro) then
				local opt <const> = OPTS[i]
				local cur <const> = (flags & (1 << opt.id)) ~= 0
				session:set_option_bool(opt.id, not cur)
				return true
			end
		end
	end
	if p.show_pk1 then
		for i = 1, 6 do
			local rp <const> = r[PK_IDS[i]]
			if rp and rp.w > 0 and pt_in(x, y, rp) then
				session:toggle_pickup_type(PICKUP_CLASSES[i].ch)
				return true
			end
		end
	end
	if p.show_pk2 then
		for i = 7, 12 do
			local rp <const> = r[PK_IDS[i]]
			if rp and rp.w > 0 and pt_in(x, y, rp) then
				session:toggle_pickup_type(PICKUP_CLASSES[i].ch)
				return true
			end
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
	local p <const> = self._page()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, not p.short, false)

	pui.shadow_text(batch, ctx, ui_font, compact and 12 or 14, lang.t("opt.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	local snap <const> = self._session.snap
	local flags <const> = snap and snap.option_flags or 0
	local ptypes <const> = (snap and snap.pickup_types) or ""

	-- Pass 1: option backgrounds & toggles (reduces quad/text pipeline switches)
	for i = 1, #OPTS do
		if i > p.scroll and i <= p.last_row then
			local ro <const> = r[OPT_IDS[i]]
			if ro and ro.w > 0 then
				local opt <const> = OPTS[i]
				local on <const> = (flags & (1 << opt.id)) ~= 0
				local hov <const> = pt_in(hover_x, hover_y, ro)
				batch:add(quad(ro.w, ro.h, hov and 0xff1e2a50 or (i % 2 == 0 and 0xff121932 or 0xff161f3d)), ro.x, ro.y)
				pui.toggle(batch, ro.x + ro.w - 40, ro.y + ((ro.h - 14) // 2), 32, 14, on, hov)
			end
		end
	end
	-- Pass 2: option labels
	for i = 1, #OPTS do
		if i > p.scroll and i <= p.last_row then
			local ro <const> = r[OPT_IDS[i]]
			if ro and ro.w > 0 then
				pui.shadow_text(batch, ctx, ui_font, p.short and 10 or 11, lang.t(OPTS[i].key), ro.x + 6, ro.y, ro.w - 50, ro.h, pui.TXT, pui.INK, ALIGN_LV)
			end
		end
	end

	-- Pickup types pixel-icon selector
	if (p.show_pk1 or p.show_pk2) and r.pk_lbl and r.pk_lbl.w > 0 then
		pui.shadow_text(batch, ctx, ui_font, 10, lang.t("opt.pickup_types"), r.pk_lbl.x + 4, r.pk_lbl.y, r.pk_lbl.w - 8, r.pk_lbl.h, pui.GOLD, pui.INK, ALIGN_LV)
	end
	local all_on <const> = (ptypes == "")
	if p.show_pk1 then
		for i = 1, 6 do
			local rp <const> = r[PK_IDS[i]]
			if rp and rp.w > 0 then
				local pc <const> = PICKUP_CLASSES[i]
				local on <const> = all_on or (string_find(ptypes, pc.ch, 1, true) ~= nil)
				pui.icon_btn(batch, rp, pc.icon, false, pt_in(hover_x, hover_y, rp), on, not on)
			end
		end
	end
	if p.show_pk2 then
		for i = 7, 12 do
			local rp <const> = r[PK_IDS[i]]
			if rp and rp.w > 0 then
				local pc <const> = PICKUP_CLASSES[i]
				local on <const> = all_on or (string_find(ptypes, pc.ch, 1, true) ~= nil)
				pui.icon_btn(batch, rp, pc.icon, false, pt_in(hover_x, hover_y, rp), on, not on)
			end
		end
	end

	if p.needs_scroll then
		local rb <const> = r.body
		if rb and rb.w > 0 then
			pui.scrollbar(batch, rb.x + rb.w - 5, rb.y, 5, rb.h, p.scroll, p.vis, TOTAL_ROWS)
		end
		pui.icon_btn(batch, r.btn_up, "tri_up", true, pt_in(hover_x, hover_y, r.btn_up))
		pui.icon_btn(batch, r.btn_down, "tri_down", true, pt_in(hover_x, hover_y, r.btn_down))
		if r.scroll_lbl and r.scroll_lbl.w > 0 then
			local info <const> = lang.t("modal.scroll_info_s", { top = p.scroll + 1, bottom = p.last_row, total = TOTAL_ROWS })
			pui.shadow_text(batch, ctx, ui_font, 10, info, r.scroll_lbl.x, r.scroll_lbl.y, r.scroll_lbl.w, r.scroll_lbl.h, pui.SUB, pui.INK, ALIGN_LV)
		end
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 8), OptionsDrawer)
	self._layout = layout
	self._session = session
	self.open_sig = open_sig
	self._set_open = set_open
	self._drag_acc = 0

	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._set_scroll = set_scroll

	local is_short <const> = S.memo(function() return layout.vh_sig() < 424 end)
	local row_h_sig <const> = S.memo(function() return layout.vh_sig() < 320 and 22 or 24 end)
	local pk_h_sig <const> = S.memo(function() return layout.vh_sig() < 320 and 24 or 28 end)
	local modal_h_sig <const> = S.memo(function()
		local vh <const> = layout.vh_sig()
		if vh < 424 then
			return math_max(200, vh - 12)
		end
		return 410
	end)

	local page <const> = S.memo(function()
		local vh <const> = layout.vh_sig()
		local short <const> = is_short()
		if not short then
			return {
				short = false,
				needs_scroll = false,
				scroll = 0,
				vis = TOTAL_ROWS,
				last_row = TOTAL_ROWS,
				max_scroll = 0,
				show_pk1 = true,
				show_pk2 = true,
			}
		end
		local mh <const> = modal_h_sig()
		-- Fixed chrome on short viewports: pad(10) + header(24) + footer(22) + gaps(8) + pk_lbl reserve(18) = 82
		local stride <const> = math_max(row_h_sig(), pk_h_sig()) + 3
		local avail <const> = math_max(stride * 2, mh - 86)
		local vis <const> = math_max(3, math_min(TOTAL_ROWS, math_floor(avail / stride)))
		local max_sc <const> = math_max(0, TOTAL_ROWS - vis)
		local sc <const> = math_max(0, math_min(max_sc, scroll_sig()))
		local last <const> = math_min(TOTAL_ROWS, sc + vis)
		return {
			short = vh < 320,
			needs_scroll = max_sc > 0,
			scroll = sc,
			vis = vis,
			last_row = last,
			max_scroll = max_sc,
			show_pk1 = (11 > sc and 11 <= last),
			show_pk2 = (12 > sc and 12 <= last),
		}
	end)
	self._page = page

	local pk1 = {
		width = "100%", height = pk_h_sig, gap = 4,
		display = S.memo(function() return page().show_pk1 and "flex" or "none" end),
	}
	local pk2 = {
		width = "100%", height = pk_h_sig, gap = 4,
		display = S.memo(function() return page().show_pk2 and "flex" or "none" end),
	}
	for i = 1, 6 do
		pk1[i] = Box { id = PK_IDS[i], flex = 1, height = "100%" }
		pk2[i] = Box { id = PK_IDS[i + 6], flex = 1, height = "100%" }
	end

	local body_children <const> = {
		id = "body",
		width = "100%",
		flex = 1,
		gap = 3,
		padding = S.memo(function() return page().needs_scroll and "0 8 0 0" or "0 0 0 0" end),
	}
	for i = 1, #OPTS do
		local idx <const> = i
		body_children[#body_children + 1] = Box {
			id = OPT_IDS[i],
			width = "100%",
			height = row_h_sig,
			display = S.memo(function()
				local p <const> = page()
				return (idx > p.scroll and idx <= p.last_row) and "flex" or "none"
			end),
		}
	end
	body_children[#body_children + 1] = Box {
		id = "pk_lbl",
		width = "100%",
		height = 16,
		margin = "2 0 0 0",
		display = S.memo(function()
			local p <const> = page()
			return (p.show_pk1 or p.show_pk2) and "flex" or "none"
		end),
	}
	body_children[#body_children + 1] = Row(pk1)
	body_children[#body_children + 1] = Row(pk2)

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column {
			id = "modal",
			width = S.memo(function() return math_min(layout.compact() and 360 or 420, layout.vw_sig() - 12) end),
			height = modal_h_sig,
			padding = S.memo(function() return layout.vh_sig() < 320 and "5 8 5 8" or "8 10 10 10" end),
			gap = S.memo(function() return layout.vh_sig() < 320 and 3 or 4 end),
			Row {
				width = "100%",
				height = S.memo(function() return layout.vh_sig() < 320 and 22 or 26 end),
				gap = 6,
				alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box { id = "btn_close", width = 24, height = 24 },
			},
			Column(body_children),
			Row {
				width = "100%",
				height = 22,
				gap = 4,
				alignItems = "center",
				display = S.memo(function() return page().needs_scroll and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = 22 },
				Box { id = "btn_down", width = 26, height = 22 },
				Box { id = "scroll_lbl", flex = 1, height = "100%" },
			},
		},
	}

	local ready <const> = S.memo(function()
		return open_sig() and layout.vw_sig() > 0 and layout.vh_sig() > 0 and ctx.ui_font() > 0
	end)
	local tree <const> = V.mount(view, { ready = ready })
	self._rects = tree.rects
	return self
end

return mod
