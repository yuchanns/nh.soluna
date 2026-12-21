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
	if soluna.platform == "wasm" then
		local play_dir <const> = is_debug and "/run_debug" or "/run"
		local save_dir = normalize_dir(soluna.gamedir(project))
		if is_debug then
			save_dir = save_dir .. "/debug"
			pcall(lfs.mkdir, save_dir)
		end
		return play_dir, save_dir
	end
	if settings.nhdir and settings.nhdir ~= "" then
		ensure_dir(settings.nhdir)
		local dir <const> = realpath_or(settings.nhdir)
		return dir, dir
	end
	local base = normalize_dir(soluna.gamedir(project))
	if is_debug then
		base = base .. "/debug"
		pcall(lfs.mkdir, base)
	end
	local dir <const> = realpath_or(base)
	return dir, dir
end

-- Patch staged runtime sysconf copy only (never touches 3rd/nh):
-- 1. Disable GENERICUSERS so explicit names (play, player, game, games, nethack, ...)
--    never trigger a secondary askname() prompt that bypasses Character Creation conflict checks.
-- 2. Authorize wizard (-D) in debug mode via WIZARDS=*.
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
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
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

local function stage_label(id, ready, err)
	if err then return lang.t("loading.failed") end
	if ready then return lang.t("loading.ready") end
	return lang.t("loading." .. id)
end

function Loader:request_core()
	if self.core_requested or not self.is_web then
		return
	end
	self.core_requested = true
	print("[ASSET-NEED] extlua")
	print("[ASSET-NEED] nhdata")
	print("[ASSET-NEED] world")
end

-- Request an on-demand language pack (catalog .dl + bundled font). Never prefetched.
-- Returns true if already ready immediately, false if async download started.
function Loader:request_lang(name)
	if lang.is_ready(name) then
		return true
	end
	if not self.is_web then
		return lang.load_pack(name)
	end
	if self.lang_loading[name] then
		return false
	end
	self.lang_loading[name] = true
	-- Remove any stale terminal progress file from a prior failed attempt BEFORE
	-- emitting [ASSET-NEED] so the fresh resource_loader cannot read an old failure
	-- while Emscripten's print() message is still in flight to the JS main thread.
	os_remove("/progress_lang_" .. name)
	print("[ASSET-NEED] lang_" .. name)
	ltask.spawn("resource_loader", ltask.self(), "lang_" .. name)
	return false
end

function Loader:is_lang_loading(name)
	return self.lang_loading[name] == true
end

function Loader:refresh_labels()
	local tr <const> = self.tracker
	for i = 1, #tr do
		local st <const> = tr[i]
		if st.id == "extlua" or st.id == "nhdata" or st.id == "world" then
			st.label = stage_label(st.id, st.ready, st.error)
		end
	end
end

function Loader:_stage(src_dir)
	self.play_dir, self.save_dir = resolve_dirs()
	local ok <const>, err <const> = stage_playground(src_dir, self.play_dir)
	if not ok then
		self.error = err
		self.tracker:update("nhdata", {
			label = stage_label("nhdata", false, err),
			ready = false,
			error = err,
		})
	else
		self.nhdata_ready = true
		self.tracker:update("nhdata", {
			label = lang.t("loading.ready"),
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
	if string_sub(id, 1, 5) == "lang_" then
		local name <const> = string_sub(id, 6)
		if info.ready then
			self.lang_loading[name] = false
			local ok <const> = lang.load_pack(name)
			if not ok then
				os_remove("/progress_lang_" .. name)
				print("[ASSET-INVALIDATE] lang_" .. name)
			end
			if self._on_lang_result then
				self._on_lang_result(name, ok)
			end
		elseif info.error then
			self.lang_loading[name] = false
			if self._on_lang_result then
				self._on_lang_result(name, false, info.error)
			end
		end
		return
	end
	if id == "nhdata" and info.ready then
		if not self.nhdata_ready and not self.error then
			self:_stage(WEB_NHDATA_DIR)
		end
		return
	end
	local err <const> = info.error and (info.error ~= "" and info.error or lang.t("loading.failed")) or nil
	self.tracker:update(id, {
		label = stage_label(id, info.ready, err),
		current = info.current,
		done = info.done,
		total = info.total,
		ready = info.ready,
		error = err,
	})
	if err then
		self.error = self.error or err
	elseif id == "extlua" and info.ready then
		self.extlua_ready = true
	elseif id == "world" and info.ready then
		self.world_ready = true
	end
end

function loader.new(tracker, on_lang_result)
	local is_web <const> = (soluna.platform == "wasm")
	local self <const> = setmetatable(table_create(0, 12), Loader)
	self.is_web = is_web
	self.tracker = tracker
	self.play_dir = nil
	self.save_dir = nil
	self.extlua_ready = not is_web
	self.nhdata_ready = false
	self.world_ready = not is_web
	self.core_requested = not is_web
	self.lang_loading = table_create(0, 4)
	self.error = nil
	self._on_lang_result = on_lang_result

	if is_web then
		tracker:update("extlua", { label = lang.t("loading.extlua"), done = 0, total = 0, ready = false })
		tracker:update("nhdata", { label = lang.t("loading.nhdata"), done = 0, total = 0, ready = false })
		tracker:update("world",  { label = lang.t("loading.world"),  done = 0, total = 0, ready = false })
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
