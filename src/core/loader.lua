-- Staged resource loader for native and Web builds (zero language prefetch, retryable on-demand packs).
local io_open <const> = io.open
local os_remove <const> = os.remove
local package <const> = package
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_gmatch <const> = string.gmatch
local string_gsub <const> = string.gsub
local string_sub <const> = string.sub
local table_create <const> = table.create
local tostring <const> = tostring

local soluna <const> = require "soluna"
local extlua <const> = require "soluna.extlua"
local file <const> = require "soluna.file"
local ltask <const> = require "ltask"
local lfs <const> = require "soluna.lfs"
local lang <const> = require "core.language"

global <const> none

local loader <const> = {}
local Loader <const> = {}
Loader.__index = Loader

local NHDATA_DIR <const> = "asset/nhdata"
local WEB_NHDATA_DIR <const> = "/asset/nhdata"

local NHDATA_FILES <const> = {
	"nhdat",
	"symbols",
	"sysconf",
	"license",
}

local EMPTY_RUNTIME_FILES <const> = {
	"record",
	"perm",
	"logfile",
	"xlogfile",
}

local function write_all(p, data)
	local f <close>, err = io_open(p, "wb")
	if not f then
		return nil, err
	end
	local ok <const>, werr <const> = f:write(data)
	if not ok then
		return nil, werr
	end
	local cok <const>, cerr <const> = f:close()
	if not cok then
		return nil, cerr
	end
	return true
end

local function ensure_dir(dir)
	if not dir or dir == "" then
		return
	end
	if lfs and lfs.mkdir then
		local prefix <const> = string_sub(dir, 1, 1) == "/" and "/" or ""
		local cur = prefix
		for seg in string_gmatch(dir, "[^/\\]+") do
			if cur == "" or cur == "/" then
				cur = cur .. seg
			else
				cur = cur .. "/" .. seg
			end
			pcall(lfs.mkdir, cur)
		end
	end
end

local function realpath_or(dir)
	if lfs and lfs.realpath then
		local ok, real = pcall(lfs.realpath, dir)
		if ok and real then
			return real
		end
	end
	return dir
end

local function normalize_dir(dir)
	local clean = string_gsub(dir, "^//+", "/")
	if #clean > 1 then
		clean = string_gsub(clean, "[/\\]+$", "")
	end
	return clean
end

local function resolve_dirs()
	local settings <const> = soluna.settings()
	local is_debug <const> = settings.debug == true
	local project <const> = (settings.project and settings.project ~= "") and settings.project or "gengshidao"
	local game_sub <const> = is_debug and (project .. "/debug") or project
	if soluna.platform == "wasm" then
		local play_dir <const> = is_debug and "/run_debug" or "/run"
		pcall(lfs.mkdir, play_dir)
		local save_dir <const> = normalize_dir(soluna.gamedir(game_sub))
		return play_dir, save_dir
	end
	if settings.nhdir and settings.nhdir ~= "" then
		ensure_dir(settings.nhdir)
		local dir <const> = realpath_or(settings.nhdir)
		return dir, dir
	end
	local dir <const> = realpath_or(normalize_dir(soluna.gamedir(game_sub)))
	return dir, dir
end

-- Patch staged runtime sysconf copy only (never touches 3rd/nh):
-- 1. Disable GENERICUSERS so explicit names (play, player, game, games, nethack, ...)
--    never trigger a secondary askname() prompt that bypasses Character Creation conflict checks.
-- 2. Bind mouse1 to mouseaction so map clicks travel/move directly instead of opening therecmdmenu.
-- 3. Authorize wizard (-D) in debug mode via WIZARDS=*.
local function patch_runtime_sysconf(content, is_debug)
	local patched = string_gsub(content, "(\r?\n)GENERICUSERS=[^\r\n]*", "%1#GENERICUSERS=")
	patched = string_gsub(patched, "^GENERICUSERS=[^\r\n]*", "#GENERICUSERS=")
	if is_debug then
		local count
		patched, count = string_gsub(patched, "(\r?\n)WIZARDS=[^\r\n]*", "%1WIZARDS=*")
		if count == 0 then
			patched, count = string_gsub(patched, "^WIZARDS=[^\r\n]*", "WIZARDS=*")
		end
		if count == 0 then
			patched = patched .. "\nWIZARDS=*\n"
		end
	end
	patched = patched .. "\nBIND=mouse1:mouseaction\n"
	return patched
end

local function stage_playground(src_dir, play_dir)
	local is_debug <const> = soluna.settings().debug == true
	local buffers <const> = table_create(#NHDATA_FILES, 0)
	for i = 1, #NHDATA_FILES do
		local name <const> = NHDATA_FILES[i]
		local data = file.local_load(src_dir .. "/" .. name)
		if not data or #data == 0 then
			local msg <const> = "Missing " .. name .. " in " .. src_dir
			print("[nh.soluna] " .. msg .. " (" .. realpath_or(src_dir) .. "/" .. name .. ")")
			return false, msg
		end
		if name == "sysconf" then
			data = patch_runtime_sysconf(data, is_debug)
		end
		buffers[i] = data
	end
	pcall(lfs.mkdir, play_dir .. "/save")
	for i = 1, #NHDATA_FILES do
		local name <const> = NHDATA_FILES[i]
		local ok <const>, err <const> = write_all(play_dir .. "/" .. name, buffers[i])
		if not ok then
			return false, "Failed writing " .. play_dir .. "/" .. name .. ": " .. tostring(err)
		end
	end
	for i = 1, #EMPTY_RUNTIME_FILES do
		local target <const> = play_dir .. "/" .. EMPTY_RUNTIME_FILES[i]
		if not file.local_exist(target) then
			local ok <const>, err <const> = write_all(target, "")
			if not ok then
				return false, "Failed creating " .. target .. ": " .. tostring(err)
			end
		end
	end
	return true
end

local CORE_STAGES <const> = {
	extlua = "loading.extlua",
	nhdata = "loading.nhdata",
	world = "loading.world",
}

local function stage_label_key(id, ready, err)
	if err then return "loading.failed" end
	if ready then return "loading.ready" end
	if string_sub(id, 1, 5) == "lang_" then
		return "loading.fonts"
	end
	return CORE_STAGES[id] or "loading.boot"
end

function Loader:stage_label_key(id, ready, err)
	return stage_label_key(id, ready, err)
end

function Loader:is_ready(id)
	if id == "extlua" then
		return self.extlua_ready
	elseif id == "nhdata" then
		return self.nhdata_ready
	elseif id == "world" then
		return self.world_ready
	elseif string_sub(id, 1, 5) == "lang_" then
		return lang.is_ready(string_sub(id, 6))
	end
	return self.tier_ready[id] == true
end

function Loader:is_loading(id)
	return self.loading[id] == true
end

-- Synchronously check or load a locally available resource without starting async Web fetches.
function Loader:ensure_sync(id)
	if self:is_ready(id) then
		return true
	end
	if (not self.is_web) and string_sub(id, 1, 5) == "lang_" then
		return lang.load_pack(string_sub(id, 6))
	end
	return false
end

-- Request any declared resource tier (core, lang_<name>, or future on-demand asset packs).
-- Returns true if ready immediately, false if async Web download is in flight.
function Loader:request(id, tracked)
	if self:ensure_sync(id) then
		return true
	end
	if not self.is_web then
		return false
	end

	if tracked then
		self.tracked[id] = true
		self.tracker:update(id, {
			label_key = stage_label_key(id, false, nil),
			current = "",
			done = 0,
			total = 0,
			ready = false,
			error = nil,
		})
	end
	if self.loading[id] then
		return false
	end
	self.loading[id] = true
	if CORE_STAGES[id] then
		print("[ASSET-NEED] " .. id)
		return false
	end
	-- Remove any stale terminal progress file from a prior failed attempt BEFORE
	-- emitting [ASSET-NEED] so the fresh resource_loader cannot read an old failure
	-- while Emscripten's print() message is still in flight to the JS main thread.
	os_remove("/progress_" .. id)
	print("[ASSET-NEED] " .. id)
	ltask.spawn("resource_loader", ltask.self(), id)
	return false
end

function Loader:_stage(src_dir)
	self.play_dir, self.save_dir = resolve_dirs()
	local ok <const>, err <const> = stage_playground(src_dir, self.play_dir)
	if not ok then
		self.error = err
		self.tracker:update("nhdata", {
			label_key = stage_label_key("nhdata", false, err),
			ready = false,
			error = err,
		})
	else
		self.nhdata_ready = true
		self.tracker:update("nhdata", {
			label_key = "loading.ready",
			done = 1,
			total = 1,
			ready = true,
		})
	end
end

function Loader:load_nh()
	local entry <const> = soluna.settings().extlua_entry
	local lib_path <const>, search_err <const> = package.searchpath("extlua_nh", package.cpath)
	if not lib_path then
		return nil, search_err
	end
	local init_fn <const>, lerr <const> = package.loadlib(lib_path, entry)
	if not init_fn then
		return nil, lerr
	end
	local ok <const>, libs <const> = pcall(extlua.load, init_fn)
	if not ok then
		return nil, libs
	end
	local mod <const> = libs["ext.nh"]
	if not mod then
		return nil, "ext.nh module missing in " .. lib_path
	end
	if self.is_web and mod.init_snapshot then
		if not mod.init_snapshot(lib_path) then
			return nil, "failed capturing ext.nh snapshot from " .. lib_path
		end
	end
	return mod
end

function Loader:_on_progress(info)
	local id <const> = info.id
	local err = info.error and (info.error ~= "" and info.error or true) or nil

	if string_sub(id, 1, 5) == "lang_" then
		local name <const> = string_sub(id, 6)
		if not info.ready and not err then
			if self.tracked[id] then
				self.tracker:update(id, {
					label_key = stage_label_key(id, false, nil),
					current = info.current,
					done = info.done,
					total = info.total,
					ready = false,
					error = nil,
				})
			end
			return
		end
		self.loading[id] = false
		local was_tracked <const> = self.tracked[id] == true
		self.tracked[id] = false
		local ok = false
		if info.ready then
			ok = lang.load_pack(name)
			if not ok then
				os_remove("/progress_" .. id)
				print("[ASSET-INVALIDATE] " .. id)
				err = "Failed loading language pack: " .. name
			end
		end
		if was_tracked then
			self.tracker:update(id, {
				label_key = stage_label_key(id, ok, ok and nil or err),
				current = info.current,
				done = info.done,
				total = info.total,
				ready = ok,
				error = ok and nil or err,
			})
		end
		if self._on_resource_done then
			self._on_resource_done(id, ok, ok and nil or err)
		end
		return
	end

	if id == "nhdata" and info.ready then
		self.loading[id] = false
		self.tracked[id] = false
		if not self.nhdata_ready and not self.error then
			self:_stage(WEB_NHDATA_DIR)
		end
		if self._on_resource_done then
			self._on_resource_done(id, self.nhdata_ready, self.error)
		end
		return
	end

	if self.tracked[id] or CORE_STAGES[id] then
		self.tracker:update(id, {
			label_key = stage_label_key(id, info.ready, err),
			current = info.current,
			done = info.done,
			total = info.total,
			ready = info.ready,
			error = err,
		})
	end
	if err then
		self.loading[id] = false
		self.tracked[id] = false
		if CORE_STAGES[id] then
			self.error = self.error or err
		end
		if self._on_resource_done then
			self._on_resource_done(id, false, err)
		end
	elseif info.ready then
		self.loading[id] = false
		self.tracked[id] = false
		if id == "extlua" then
			self.extlua_ready = true
		elseif id == "world" then
			self.world_ready = true
		else
			self.tier_ready[id] = true
		end
		if self._on_resource_done then
			self._on_resource_done(id, true, nil)
		end
	end
end

function loader.new(tracker, on_resource_done)
	local is_web <const> = (soluna.platform == "wasm")
	local self <const> = setmetatable(table_create(0, 14), Loader)
	self.is_web = is_web
	self.tracker = tracker
	self.play_dir = nil
	self.save_dir = nil
	self.extlua_ready = not is_web
	self.nhdata_ready = false
	self.world_ready = not is_web
	self.loading = table_create(0, 8)
	self.tracked = table_create(0, 8)
	self.tier_ready = table_create(0, 8)
	self.error = nil
	self._on_resource_done = on_resource_done

	if is_web then
		ltask.dispatch {
			_resource_progress = function(info)
				self:_on_progress(info)
			end,
		}
		ltask.spawn("resource_loader", ltask.self(), "core")
	else
		local settings <const> = soluna.settings()
		local src <const> = (settings.nhdata and settings.nhdata ~= "") and settings.nhdata or NHDATA_DIR
		self:_stage(src)
	end

	return self
end

return loader
