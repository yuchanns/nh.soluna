-- Staged resource loader for native and Web builds.
local io_open <const> = io.open
local os_getenv <const> = os.getenv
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

local function path_exists(p)
	if not p or p == "" then
		return false
	end
	local f <close> = io_open(p, "rb")
	return f ~= nil
end

local function read_all(p)
	local f <close>, err = io_open(p, "rb")
	if not f then
		return nil, err
	end
	return f:read "a"
end

local function write_all(p, data)
	local f <close>, err = io_open(p, "wb")
	if not f then
		return nil, err
	end
	local <const> ok, werr = f:write(data)
	if not ok then
		return nil, werr
	end
	local <const> cok, cerr = f:close()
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

local function resolve_playground_dir()
	local settings <const> = soluna.settings()
	local is_debug <const> = settings.debug == true
	if soluna.platform == "wasm" then
		return is_debug and "/run_debug" or "/run"
	end
	if settings.nhdir and settings.nhdir ~= "" then
		ensure_dir(settings.nhdir)
		return realpath_or(settings.nhdir)
	end
	local home <const> = os_getenv("HOME") or os_getenv("USERPROFILE")
	local base = (home and home ~= "") and (home .. "/.local/share/nh.soluna") or "bin/run"
	if is_debug then
		base = base .. "/debug"
	end
	ensure_dir(base)
	return realpath_or(base)
end

-- Authorize wizard (-D) in the staged runtime sysconf copy only (never touches 3rd/nh).
local function patch_debug_sysconf(content)
	local patched, count = string_gsub(content, "(\r?\n)WIZARDS=[^\r\n]*", "%1WIZARDS=*")
	if count == 0 then
		patched, count = string_gsub(content, "^WIZARDS=[^\r\n]*", "WIZARDS=*")
	end
	if count == 0 then
		patched = patched .. "\nWIZARDS=*\n"
	end
	return patched
end

local function stage_playground(src_dir, play_dir)
	local is_debug <const> = soluna.settings().debug == true
	local buffers <const> = table_create(#NHDATA_FILES, 0)
	for i = 1, #NHDATA_FILES do
		local name <const> = NHDATA_FILES[i]
		local data, rerr = read_all(src_dir .. "/" .. name)
		if not data or #data == 0 then
			local msg <const> = "Missing " .. name .. " in " .. src_dir
			print("[nh.soluna] " .. msg .. " (" .. realpath_or(src_dir) .. "/" .. name .. ": " .. tostring(rerr or "empty file") .. ")")
			return false, msg
		end
		if is_debug and name == "sysconf" then
			data = patch_debug_sysconf(data)
		end
		buffers[i] = data
	end
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
	for i = 1, #NHDATA_FILES do
		local name <const> = NHDATA_FILES[i]
		local <const> ok, err = write_all(play_dir .. "/" .. name, buffers[i])
		if not ok then
			return false, "Failed writing " .. play_dir .. "/" .. name .. ": " .. tostring(err)
		end
	end
	for i = 1, #EMPTY_RUNTIME_FILES do
		local target <const> = play_dir .. "/" .. EMPTY_RUNTIME_FILES[i]
		if not path_exists(target) then
			local <const> ok, err = write_all(target, "")
			if not ok then
				return false, "Failed creating " .. target .. ": " .. tostring(err)
			end
		end
	end
	return true
end

function Loader:request_cjk()
	if self.cjk_ready or not self.is_web then
		return
	end
	if not self.cjk_requested then
		self.cjk_requested = true
		print("[ASSET-NEED] font_cjk")
	end
end

function Loader:_stage(src_dir)
	self.play_dir = resolve_playground_dir()
	local <const> ok, err = stage_playground(src_dir, self.play_dir)
	if not ok then
		self.error = err
		self.tracker:update("nhdata", {
			label = lang.t("loading.nhdata"),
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
	if self.nh then
		return self.nh
	end
	local entry <const> = soluna.settings().extlua_entry or "extlua_init"
	local lib_path, search_err = package.searchpath("extlua_nh", package.cpath)
	if not lib_path and self.is_web then
		lib_path = "/runtime/extlua_nh.wasm"
	end
	if not lib_path then
		return nil, tostring(search_err or "extlua_nh not found in cpath")
	end
	local mod, err
	local function do_load()
		local <const> init_fn, lerr = package.loadlib(lib_path, entry)
		if not init_fn then
			err = tostring(lerr or ("failed to load " .. lib_path))
			return
		end
		local <const> ok, libs = pcall(extlua.load, init_fn)
		if not ok then
			err = tostring(libs)
			return
		end
		mod = libs and libs["ext.nh"]
		if not mod then
			err = "ext.nh module missing in " .. lib_path
		end
	end
	if self.is_web then
		-- Emscripten dlopen must execute on the browser main thread while ltask yields it,
		-- avoiding deadlock with boot.mainthread_wait() when invoked from a pthread worker.
		ltask.mainthread_run(do_load)
	else
		do_load()
	end
	if not mod then
		return nil, err
	end
	self.nh = mod
	return mod
end

function Loader:on_extlua_ready()
	if self.extlua_ready or self.error then
		return
	end
	self.extlua_ready = true
	self.tracker:update("extlua", {
		label = lang.t("loading.ready"),
		done = 1,
		total = 1,
		ready = true,
	})
end

function Loader:on_extlua_failed(err)
	local msg <const> = err or lang.t("loading.failed")
	self.error = self.error or msg
	self.tracker:update("extlua", {
		label = lang.t("loading.extlua"),
		ready = false,
		error = msg,
	})
end

function Loader:on_nhdata_ready()
	if self.nhdata_ready or self.error then
		return
	end
	self:_stage(WEB_NHDATA_DIR)
end

function loader.new(tracker)
	local is_web <const> = (soluna.platform == "wasm")
	local cjk_path <const> = lang.font_file("schinese")
	local self <const> = setmetatable(table_create(0, 9), Loader)
	self.is_web = is_web
	self.tracker = tracker
	self.play_dir = nil
	self.nh = nil
	self.extlua_ready = not is_web
	self.nhdata_ready = false
	self.cjk_requested = false
	self.cjk_ready = lang.font_ready("schinese") or (cjk_path == nil)
	self.error = nil

	if is_web then
		tracker:update("extlua", {
			label = lang.t("loading.extlua"),
			done = 0,
			total = 0,
			ready = false,
		})
		tracker:update("nhdata", {
			label = lang.t("loading.nhdata"),
			done = 0,
			total = 0,
			ready = false,
		})
		ltask.dispatch {
			_resource_progress = function(info)
				self.tracker:update(info.id, info)
				if info.error and (info.id == "extlua" or info.id == "nhdata") then
					self.error = info.error ~= "" and info.error or lang.t("loading.failed")
				end
			end,
			_extlua_ready = function()
				self:on_extlua_ready()
			end,
			_extlua_failed = function(err)
				self:on_extlua_failed(err)
			end,
			_nhdata_ready = function()
				self:on_nhdata_ready()
			end,
			_font_ready = function(lang_name)
				if lang.refresh_fonts(lang_name) then
					self.cjk_ready = true
				end
			end,
		}
		local cjk_full <const> = (not self.cjk_ready and cjk_path) and ("/" .. cjk_path) or ""
		ltask.spawn("resource_loader", ltask.self(), cjk_full)
		print("[ASSET-NEED] extlua")
		print("[ASSET-NEED] nhdata")
		if not self.cjk_ready then
			if lang.current() == "schinese" then
				self.cjk_requested = true
				print("[ASSET-NEED] font_cjk")
			else
				print("[ASSET-PREFETCH] font_cjk")
			end
		end
	else
		local settings <const> = soluna.settings()
		local src <const> = (settings.nhdata and settings.nhdata ~= "") and settings.nhdata or NHDATA_DIR
		self:_stage(src)
	end

	return self
end

return loader
