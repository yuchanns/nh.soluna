-- Smooth 8-direction Jianxiu hero interpolation, multi-tile waypoint queue,
-- gait-phase-preserving walk/run transitions, elevation, and swordbox layer assembly.
local math_abs <const> = math.abs
local math_atan <const> = math.atan
local math_floor <const> = math.floor
local math_max <const> = math.max
local math_min <const> = math.min
local math_pi <const> = math.pi
local math_sqrt <const> = math.sqrt
local require <const> = require
local setmetatable <const> = setmetatable
local table_create <const> = table.create

local coords <const> = require "world.coords"
local sprites_mod <const> = require "world.sprites"

global <const> none

local project_rot <const> = coords.project_rot
local ground_z <const> = coords.ground_z
local sample_frame <const> = sprites_mod.sample_frame

local FALLBACK_ACTIONS <const> = {
	idle = { frames = 4, fps = 5.5, total = 4 / 5.5 },
	walk = { frames = 8, fps = 10.0, total = 8 / 10.0 },
	run = { frames = 8, fps = 14.0, total = 8 / 14.0 },
}

local OCTANT <const> = { [0] = 3, 2, 1, 8, 7, 6, 5, 4 }

local MAX_Q <const> = 128
local WALK_SPEED <const> = 2.8
local RUN_SPEED <const> = 4.8
local RUN_ACCEL <const> = 10.0
local RUN_DECEL <const> = 14.0
local RUN_ACT_THRESH <const> = 3.6
local HOLD_GRACE <const> = 0.045

local function face_dir_rot(dx, dy, ca, sa, fallback)
	local rx <const> = ca * dx - sa * dy
	local ry <const> = sa * dx + ca * dy
	local su <const> = 35.5 * (rx - ry)
	local sv <const> = 35.5 * (rx + ry)
	if su * su + sv * sv < 1e-8 then
		return fallback
	end
	return OCTANT[math_floor(math_atan(sv, su) / (math_pi * 0.25) + 0.5) % 8]
end

local Hero <const> = {}
Hero.__index = Hero

function Hero:_set_active_vis(vis)
	if vis ~= nil then
		self.active_vis = vis
		self.active_vis_seq = self.active_vis_seq + 1
	end
end

function Hero:_clear_queue()
	if self._qcount > 0 then
		local qv <const> = self._qvis
		local idx = self._qhead
		for _ = 1, self._qcount do
			qv[idx] = nil
			idx = (idx % MAX_Q) + 1
		end
	end
	self._qhead = 1
	self._qtail = 0
	self._qcount = 0
	self._qtail_dist = 0.0
	self._qvis_applied = false
	self._multi_run = false
end

function Hero:_push_waypoint(wx, wy, wvis)
	if self._qcount >= MAX_Q then
		self:_clear_queue()
		self.x, self.y = wx, wy
		return true
	end
	if self._qcount > 0 then
		local prev_t <const> = self._qtail
		local dx <const>, dy <const> = wx - self._qx[prev_t], wy - self._qy[prev_t]
		self._qtail_dist = self._qtail_dist + math_sqrt(dx * dx + dy * dy)
	end
	local tail <const> = (self._qtail % MAX_Q) + 1
	self._qtail = tail
	self._qx[tail] = wx
	self._qy[tail] = wy
	self._qvis[tail] = wvis
	self._qcount = self._qcount + 1
	return false
end

function Hero:remaining_dist()
	if self._qcount == 0 then
		return 0.0
	end
	local head <const> = self._qhead
	local dx <const>, dy <const> = self._qx[head] - self.x, self._qy[head] - self.y
	return math_sqrt(dx * dx + dy * dy) + self._qtail_dist
end

function Hero:sync(hero_data, level_changed, world_vis, vis_changed)
	if not hero_data then
		return false
	end
	local hx <const>, hy <const> = hero_data.x or 0, hero_data.y or 0
	local snap_seq <const> = hero_data.snap_seq
	local snapped <const> = level_changed
		or not self.has_pos
		or (snap_seq ~= nil and self._snap_seq ~= nil and snap_seq ~= self._snap_seq)

	if snapped then
		self:_clear_queue()
		self.x, self.y = hx, hy
		self.tx, self.ty = hx, hy
		self.has_pos = true
		self._snap_seq = snap_seq
		self.speed = WALK_SPEED
		self._hold_grace = 0
		self:_set_active_vis(world_vis)
		return true
	end

	self._snap_seq = snap_seq

	local steps <const> = hero_data.steps
	local step_vis <const> = hero_data.step_vis
	if steps and #steps >= 2 then
		local n_steps <const> = #steps // 2
		local final_vis <const> = (step_vis == nil and vis_changed) and world_vis or nil
		local prev_x, prev_y = self.tx, self.ty
		local added = 0
		for k = 1, n_steps do
			local sx <const>, sy <const> = steps[k * 2 - 1], steps[k * 2]
			if sx ~= prev_x or sy ~= prev_y then
				local sv <const> = step_vis and step_vis[k]
					or ((k == n_steps and sx == hx and sy == hy) and final_vis or nil)
				if self:_push_waypoint(sx, sy, sv) then
					self.x, self.y = hx, hy
					self.tx, self.ty = hx, hy
					self.speed = WALK_SPEED
					self._hold_grace = 0
					self:_set_active_vis(world_vis)
					return true
				end
				prev_x, prev_y = sx, sy
				added = added + 1
			end
		end
		if hx ~= prev_x or hy ~= prev_y then
			if math_abs(hx - prev_x) > 1 or math_abs(hy - prev_y) > 1 then
				self:_clear_queue()
				self.x, self.y = hx, hy
				self.tx, self.ty = hx, hy
				self.speed = WALK_SPEED
				self._hold_grace = 0
				self:_set_active_vis(world_vis)
				return true
			end
			if self:_push_waypoint(hx, hy, final_vis) then
				self.x, self.y = hx, hy
				self.tx, self.ty = hx, hy
				self.speed = WALK_SPEED
				self._hold_grace = 0
				self:_set_active_vis(world_vis)
				return true
			end
			added = added + 1
		end
		if added >= 2 then
			self._multi_run = true
			if self.speed < RUN_SPEED then
				self.speed = RUN_SPEED
			end
		end
		self.tx, self.ty = hx, hy
		return false
	end

	if hx ~= self.tx or hy ~= self.ty then
		local dx <const>, dy <const> = hx - self.tx, hy - self.ty
		if math_abs(dx) > 2 or math_abs(dy) > 2 then
			self:_clear_queue()
			self.x, self.y = hx, hy
			self.tx, self.ty = hx, hy
			self.speed = WALK_SPEED
			self:_set_active_vis(world_vis)
			return true
		end
		self.tx, self.ty = hx, hy
		if self:_push_waypoint(hx, hy, vis_changed and world_vis or nil) then
			self.speed = WALK_SPEED
			self._hold_grace = 0
			self:_set_active_vis(world_vis)
			return true
		end
	elseif vis_changed and world_vis ~= nil then
		if self._qcount == 0 or (self._qcount == 1 and self._qvis_applied) then
			self:_set_active_vis(world_vis)
		else
			self._qvis[self._qtail] = world_vis
		end
	end
	return false
end

function Hero:update(dt, key_held, want_run, sheets)
	local want_sprint <const> = want_run == true or self._multi_run
	local moving = false

	if self._qcount > 0 then
		if want_sprint then
			self.speed = math_min(RUN_SPEED, self.speed + RUN_ACCEL * dt)
		else
			self.speed = math_max(WALK_SPEED, self.speed - RUN_DECEL * dt)
		end

		local budget = self.speed * dt
		local qx <const> = self._qx
		local qy <const> = self._qy
		local qv <const> = self._qvis
		while self._qcount > 0 and budget > 0 do
			local head <const> = self._qhead
			local wx <const>, wy <const> = qx[head], qy[head]
			local dx <const>, dy <const> = wx - self.x, wy - self.y
			local dist <const> = math_sqrt(dx * dx + dy * dy)
			if dist > 1e-6 then
				self.face_dx = dx / dist
				self.face_dy = dy / dist
			end
			if budget >= dist then
				self.x, self.y = wx, wy
				if not self._qvis_applied then
					local wv <const> = qv[head]
					if wv then
						self:_set_active_vis(wv)
					end
				end
				qv[head] = nil
				self._qvis_applied = false
				local next_head <const> = (head % MAX_Q) + 1
				self._qhead = next_head
				self._qcount = self._qcount - 1
				if self._qcount == 0 then
					self._qtail_dist = 0.0
				else
					local ndx <const>, ndy <const> = qx[next_head] - wx, qy[next_head] - wy
					self._qtail_dist = math_max(0.0, self._qtail_dist - math_sqrt(ndx * ndx + ndy * ndy))
				end
				budget = budget - dist
			else
				local inv <const> = budget / dist
				self.x = self.x + dx * inv
				self.y = self.y + dy * inv
				if not self._qvis_applied and math_floor(self.x + 0.5) == wx and math_floor(self.y + 0.5) == wy then
					local wv <const> = qv[head]
					if wv then
						self:_set_active_vis(wv)
					end
					self._qvis_applied = true
				end
				budget = 0
			end
		end
		moving = true
		if self._qcount == 0 then
			self._multi_run = false
		end
		self._hold_grace = key_held and HOLD_GRACE or 0
	else
		self._multi_run = false
		if key_held and self._hold_grace > 0 then
			self._hold_grace = self._hold_grace - dt
			moving = true
		else
			self._hold_grace = 0
			self.speed = WALK_SPEED
		end
	end

	local next_act <const> = moving and ((self._multi_run or self.speed >= RUN_ACT_THRESH) and "run" or "walk") or "idle"
	if next_act ~= self.action then
		local prev <const> = self.action
		if (prev == "walk" and next_act == "run") or (prev == "run" and next_act == "walk") then
			local acts <const> = (sheets and sheets.actions) or FALLBACK_ACTIONS
			local p_info <const> = acts[prev] or FALLBACK_ACTIONS[prev]
			local n_info <const> = acts[next_act] or FALLBACK_ACTIONS[next_act]
			local phase <const> = (self._anim_t % p_info.total) / p_info.total
			self._anim_t = phase * n_info.total
		else
			self._anim_t = 0
		end
		self.action = next_act
	else
		self._anim_t = self._anim_t + dt
	end
end

function Hero:collect_layers(sheets, cells, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local act <const> = self.action
	local info <const> = (sheets.actions and sheets.actions[act]) or FALLBACK_ACTIONS[act]
	local fi <const> = sample_frame(info, self._anim_t)
	local gz_vis <const>, gz_dep <const> = ground_z(cells, self.x, self.y)
	local u <const>, v <const> = project_rot(self.x, self.y, gz_vis, vw, vh, cam_wx, cam_wy, ca, sa, ps)
	local fu <const> = math_floor(u + 0.5)
	local fv <const> = math_floor(v + 0.5)

	local dir <const> = face_dir_rot(self.face_dx, self.face_dy, ca, sa, self.dir)
	self.dir = dir
	local swords <const> = self.swords
	local list <const> = self.layers
	local ln = 0

	local back_act <const> = sheets.back[act]
	if back_act then
		for i = 1, swords + 1 do
			local part <const> = back_act[i]
			local pair <const> = part and part[dir] and part[dir][fi]
			if pair then
				ln = ln + 1
				list[ln] = pair
			end
		end
	end
	local base_pair <const> = sheets.base[act][dir][fi]
	if base_pair then
		ln = ln + 1
		list[ln] = base_pair
	end
	local front_act <const> = sheets.front[act]
	if front_act then
		for i = 1, swords + 1 do
			local part <const> = front_act[i]
			local pair <const> = part and part[dir] and part[dir][fi]
			if pair then
				ln = ln + 1
				list[ln] = pair
			end
		end
	end
	return ln, fu, fv, gz_dep, fi, dir
end

local hero_mod <const> = {}

function hero_mod.new()
	local self <const> = setmetatable(table_create(0, 26), Hero)
	self.has_pos = false
	self.x = 0
	self.y = 0
	self.tx = 0
	self.ty = 0
	self.dir = 1
	self.face_dx = 0.70710678
	self.face_dy = 0.70710678
	self.action = "idle"
	self.speed = WALK_SPEED
	self.swords = 3
	self._anim_t = 0
	self._hold_grace = 0
	self._multi_run = false
	self._snap_seq = nil
	self._qx = table_create(MAX_Q, 0)
	self._qy = table_create(MAX_Q, 0)
	self._qvis = table_create(MAX_Q, 0)
	self._qhead = 1
	self._qtail = 0
	self._qcount = 0
	self._qtail_dist = 0.0
	self._qvis_applied = false
	self.active_vis = nil
	self.active_vis_seq = 0
	self.layers = table_create(12, 0)
	return self
end

return hero_mod
