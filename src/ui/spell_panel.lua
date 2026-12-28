-- SpellPanel: memorized spellbook drawer with per-school 16x16 pixel icons, MP cost,
-- failure rate %, memory retention decay bar, one-tap Cast + Quickbar Pin, empty-book jump
-- straight to Spellbooks in InventoryDrawer, and ZERO a..z slot letters on touch_ui.
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local matclip <const> = require "soluna.material.clip"
local matquad <const> = require "soluna.material.quad"
local lang <const> = require "core.language"
local L <const> = require "nh.localize"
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
local ALIGN_CV <const> = draw_mod.ALIGN_CV
local pt_in <const> = draw_mod.pt_in
local quad <const> = matquad.quad

local MAX_ROWS <const> = 12

local SpellPanel <const> = {}
SpellPanel.__index = SpellPanel

function SpellPanel:open()
	S.begin_batch()
	self._set_scroll(0)
	self._set_open(true)
	S.end_batch()
end

function SpellPanel:close()
	self._set_open(false)
end

function SpellPanel:on_scroll(delta)
	local p <const> = self._page()
	self._set_scroll(math_max(0, math_min(p.max_scroll, p.scroll + delta)))
end

function SpellPanel:on_touch_drag(dy)
	local steps, acc = draw_mod.step_touch_drag(self._drag_acc, dy, 28)
	self._drag_acc = acc
	if steps ~= 0 then self:on_scroll(steps) end
end

function SpellPanel:reset_drag()
	self._drag_acc = 0
end

function SpellPanel:handle_click(x, y, session, quickbar, on_open_spellbooks)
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
	if p.total == 0 then
		if pt_in(x, y, r.btn_books) then
			self:close()
			if on_open_spellbooks then on_open_spellbooks() end
			return true
		end
		return true
	end
	if pt_in(x, y, r.btn_up) then self:on_scroll(-3); return true end
	if pt_in(x, y, r.btn_down) then self:on_scroll(3); return true end

	for i = 1, p.count do
		local rr <const> = self._row_hits[i]
		if rr then
			local sp <const> = p.items[p.scroll + i]
			if sp then
				if pt_in(x, y, rr.cast) then
					self:close()
					session:cast_spell(sp.idx)
					return true
				end
				if pt_in(x, y, rr.pin) then
					if quickbar:is_pinned("spell", sp.sp_id) then
						quickbar:unpin("spell", sp.sp_id)
					else
						quickbar:pin("spell", sp.sp_id)
					end
					return true
				end
			end
		end
	end
	return true
end

function SpellPanel:draw(batch, ctx, hover_x, hover_y, ui_font, quickbar)
	if not self.open_sig() then return end
	local r <const> = self._rects
	local rm <const> = r.modal
	if not rm or rm.w <= 0 then return end

	local vw <const>, vh <const> = self._layout.vw_sig(), self._layout.vh_sig()
	local touch <const> = self._layout.touch_ui()
	local compact <const> = self._layout.compact()
	batch:add(quad(vw, vh, pui.BACKDROP), 0, 0)
	pui.indigo_panel(batch, rm.x, rm.y, rm.w, rm.h, true, false)

	local snap <const> = self._session.snap
	local hero <const> = snap and snap.world and snap.world.hero
	local cur_mp <const> = hero and hero.pw or 0
	local max_mp <const> = hero and hero.pwmax or 0

	-- Header
	pui.shadow_text(batch, ctx, ui_font, compact and 13 or 14, lang.t("spell.title"), r.title.x + 2, r.title.y, r.title.w - 4, r.title.h, pui.GOLD_HI, pui.INK, ALIGN_LV)
	local mp_lbl <const> = lang.t("hud.mp") .. " " .. cur_mp .. "/" .. max_mp
	pui.badge(batch, ctx, ui_font, 10, r.mp_pill.x, r.mp_pill.y + 3, r.mp_pill.w, r.mp_pill.h - 6, mp_lbl, pui.CYAN_BG, pui.CYAN, pui.TXT)
	pui.icon_close(batch, r.btn_close, pt_in(hover_x, hover_y, r.btn_close), false)

	local p <const> = self._page()
	local body <const> = r.list_body
	for i = 1, MAX_ROWS do self._row_hits[i] = nil end

	if p.total == 0 then
		pui.shadow_text(batch, ctx, ui_font, 12, lang.t("spell.empty"), body.x, body.y + 24, body.w, 24, pui.SUB, pui.INK, ALIGN_CV)
		if r.btn_books and r.btn_books.w > 0 then
			pui.btn(batch, ctx, ui_font, 12, r.btn_books, lang.t("spell.read_books"), true, pt_in(hover_x, hover_y, r.btn_books), false, false, "spellbook")
		end
		return
	end

	local list_w <const> = body.w - 10
	local row_h <const> = compact and 44 or 46
	local cast_lbl <const> = lang.t("spell.cast")
	local pin_lbl_on <const> = lang.t("spell.unpin")
	local pin_lbl_off <const> = lang.t("spell.pin")

	batch:add(matclip.rect(body.w, body.h), body.x, body.y)
	for i = 1, p.count do
		local sp <const> = p.items[p.scroll + i]
		if not sp then break end
		local ry <const> = body.y + (i - 1) * row_h
		local bg <const> = (i % 2 == 0) and 0xff121932 or 0xff161f3d
		batch:add(quad(list_w, row_h - 3, bg), body.x, ry)
		draw_mod.border(batch, body.x, ry, list_w, row_h - 3, pui.TRIM)

		local xcur = body.x + 6
		if not touch and sp.letter and sp.letter ~= "" then
			pui.shadow_text(batch, ctx, ui_font, 10, sp.letter, xcur, ry, 12, row_h - 3, pui.DIM, pui.INK, ALIGN_CV)
			xcur = xcur + 14
		end
		icons.draw(batch, icons.school_key(sp.school), xcur, ry, 20, row_h - 3, 1)
		xcur = xcur + 24

		-- Right action buttons: Pin + Cast
		local cast_w <const> = compact and 50 or 58
		local pin_w <const> = compact and 48 or 54
		local cast_r <const> = { x = body.x + list_w - cast_w - 4, y = ry + 8, w = cast_w, h = 26 }
		local pin_r <const> = { x = cast_r.x - pin_w - 4, y = ry + 8, w = pin_w, h = 26 }
		self._row_hits[i] = { cast = cast_r, pin = pin_r }

		local cost <const> = sp.cost or (sp.level * 5)
		local can_cast <const> = (cur_mp >= cost) and ((sp.know or 0) > 0)
		local pinned <const> = quickbar:is_pinned("spell", sp.sp_id) ~= nil

		pui.btn(batch, ctx, ui_font, 10, pin_r, pinned and pin_lbl_on or pin_lbl_off, false, pt_in(hover_x, hover_y, pin_r), pinned)
		pui.btn(batch, ctx, ui_font, 11, cast_r, cast_lbl, can_cast, pt_in(hover_x, hover_y, cast_r), false, not can_cast)

		-- Name + School + MP + Fail % + Memory decay bar
		local info_w <const> = math_max(60, pin_r.x - xcur - 6)
		pui.shadow_text(batch, ctx, ui_font, compact and 11 or 12, L.spell(sp.name), xcur, ry + 3, info_w, 16, pui.GOLD_HI, pui.INK, ALIGN_LV)
		local meta_str <const> = L.school(sp.school) .. " · " .. lang.t("spell.mp_cost", { n = cost }) .. " · " .. lang.t("spell.fail_pct", { n = sp.fail_pct or 0 })
		pui.shadow_text(batch, ctx, ui_font, 9, meta_str, xcur, ry + 19, info_w, 12, pui.SUB, pui.INK, ALIGN_LV)
		local ret <const> = math_max(0, math_min(20000, sp.know or 0)) / 20000.0
		local mcol <const> = ret > 0.5 and pui.JADE or (ret > 0.2 and pui.AMBER or pui.RED)
		pui.bar(batch, xcur, ry + 33, math_min(120, info_w), 5, ret, mcol, pui.TROUGH, pui.TRIM)
	end
	batch:add(matclip.rect())

	pui.scrollbar(batch, body.x + body.w - 6, body.y, 6, body.h, p.scroll, p.count, p.total)
	if p.total > p.count then
		pui.icon_btn(batch, r.btn_up, "tri_up", true, pt_in(hover_x, hover_y, r.btn_up))
		pui.icon_btn(batch, r.btn_down, "tri_down", true, pt_in(hover_x, hover_y, r.btn_down))
	end
end

local mod <const> = {}

function mod.new(layout, ctx, session, open_sig, set_open)
	local self <const> = setmetatable(table_create(0, 10), SpellPanel)
	self._layout = layout
	self._session = session
	self.open_sig = open_sig
	self._set_open = set_open
	self._row_hits = table_create(MAX_ROWS, 0)
	self._drag_acc = 0

	local scroll_sig <const>, set_scroll <const> = S.signal(0)
	self._set_scroll = set_scroll

	local modal_w <const> = S.memo(function()
		return math_min(layout.compact() and 372 or 540, layout.vw_sig() - (layout.compact() and 12 or 48))
	end)
	local modal_h <const> = S.memo(function()
		return math_min(layout.compact() and 420 or 440, layout.vh_sig() - (layout.compact() and 20 or 56))
	end)

	local page <const> = S.memo(function()
		local items <const> = session.spells_sig() or {}
		local total <const> = #items
		local row_h <const> = layout.compact() and 44 or 46
		local vis <const> = math_max(2, math_min(MAX_ROWS, math_floor((modal_h() - 78) / row_h)))
		local max_sc <const> = math_max(0, total - vis)
		local sc <const> = math_max(0, math_min(max_sc, scroll_sig()))
		return { items = items, total = total, scroll = sc, count = math_min(vis, total - sc), max_scroll = max_sc }
	end)
	self._page = page

	local view <const> = Column {
		position = "absolute",
		left = 0, top = 0,
		width = layout.vw_sig, height = layout.vh_sig,
		justify = "center", alignItems = "center",
		display = S.memo(function() return open_sig() and "flex" or "none" end),
		Column {
			id = "modal",
			width = modal_w, height = modal_h,
			padding = "8 10 8 10", gap = 6,
			Row {
				width = "100%", height = 26, gap = 6, alignItems = "center",
				Box { id = "title", flex = 1, height = "100%" },
				Box { id = "mp_pill", width = 84, height = "100%" },
				Box { id = "btn_close", width = 26, height = 26 },
			},
			Box { id = "list_body", width = "100%", flex = 1 },
			Row {
				width = "100%", height = 32, justify = "center", alignItems = "center",
				display = S.memo(function() return page().total == 0 and "flex" or "none" end),
				Box { id = "btn_books", width = 190, height = 28 },
			},
			Row {
				width = "100%", height = 24, gap = 4, alignItems = "center",
				display = S.memo(function() return page().total > page().count and "flex" or "none" end),
				Box { id = "btn_up", width = 26, height = 24 },
				Box { id = "btn_down", width = 26, height = 24 },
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
