-- Staged resource loader supporting both:
--   - Native (macOS/Linux/Windows): instant local nhdata + bundled fonts + persistent playground
--   - WebAssembly (GitHub Pages): fast entry into Soluna after engine + boot scripts,
--     then streaming nhdata and CJK font in-game via atomic placeholder->ready swaps in MEMFS.
local io_open <const> = io.open
local os_getenv <const> = os.getenv
local pcall <const> = pcall
local print <const> = print
local require <const> = require
local setmetatable <const> = setmetatable
local string_format <const> = string.format
local string_gmatch <const> = string.gmatch
local string_gsub <const> = string.gsub
local string_sub <const> = string.sub
local table_create <const> = table.create
local tonumber <const> = tonumber
local tostring <const> = tostring

local soluna <const> = require "soluna"
local lfs <const> = require "soluna.lfs"
local file <const> = require "soluna.file"
local lang <const> = require "core.language"

global <const> none

local loader <const> = {}
local Loader <const> = {}
Loader.__index = Loader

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

local NATIVE_NHDATA_CANDIDATES <const> = {
	"bin/macos/release/nhdata",
	"bin/linux/release/nhdata",
	"bin/msvc/release/nhdata",
	"bin/mingw/release/nhdata",
	"nhdata",
}

local function path_exists(p)
	if not p or p == "" then
		return false
	end
	local f <close> = io_open(p, "rb")
	return f ~= nil
end

local function read_all(p)
	local f <close> = io_open(p, "rb")
	if not f then
		return nil
	end
	return f:read "a"
end

local function write_all(p, data)
	local f <close>, err = io_open(p, "wb")
	if not f then
		return nil, err
	end
	f:write(data)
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

local function resolve_native_nhdata(args)
	local candidates <const> = table_create(8, 0)
	if args and args.nhdata and args.nhdata ~= "" then
		candidates[#candidates + 1] = args.nhdata
	end
	local plat <const> = soluna.platform or "macos"
	candidates[#candidates + 1] = string_format("bin/%s/release/nhdata", plat)
	candidates[#candidates + 1] = string_format("bin/%s/debug/nhdata", plat)
	for i = 1, #NATIVE_NHDATA_CANDIDATES do
		candidates[#candidates + 1] = NATIVE_NHDATA_CANDIDATES[i]
	end
	for i = 1, #candidates do
		local dir <const> = candidates[i]
		if path_exists(dir .. "/nhdat") and path_exists(dir .. "/sysconf") then
			return realpath_or(dir)
		end
	end
	return nil
end

local function resolve_playground_dir(args, debug_mode)
	if soluna.platform == "wasm" then
		return "/run"
	end
	if args and args.nhdir and args.nhdir ~= "" then
		ensure_dir(args.nhdir)
		return realpath_or(args.nhdir)
	end
	local home <const> = os_getenv("HOME") or os_getenv("USERPROFILE")
	local base = (home and home ~= "") and (home .. "/.local/share/nh.soluna") or "bin/run"
	if debug_mode then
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

local function stage_playground(src_dir, play_dir, debug_mode)
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
	for i = 1, #NHDATA_FILES do
		local name <const> = NHDATA_FILES[i]
		local data = read_all(src_dir .. "/" .. name)
		if not data or #data == 0 then
			return false, "Missing NetHack data file: " .. src_dir .. "/" .. name
		end
		if debug_mode and name == "sysconf" then
			data = patch_debug_sysconf(data)
		end
		local ok, err = write_all(play_dir .. "/" .. name, data)
		if not ok then
			return false, "Failed writing " .. play_dir .. "/" .. name .. ": " .. tostring(err)
		end
	end
	for i = 1, #EMPTY_RUNTIME_FILES do
		local target <const> = play_dir .. "/" .. EMPTY_RUNTIME_FILES[i]
		if not path_exists(target) then
			write_all(target, "")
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

function Loader:poll()
	if not self.is_web then
		return self.nhdata_ready
	end
	local read_local <const> = file.local_load or file.load
	self._poll_tick = self._poll_tick + 1
	if (self._poll_tick & 3) == 1 then
		local pok, source = pcall(read_local, "/progress")
		if pok and source and source ~= self._progress_raw then
			local fields <const> = self._fields
			local count = 0
			for value in string_gmatch(source, "([^\n]*)\n") do
				count = count + 1
				fields[count] = value
			end
			if count >= 7 then
				self._progress_raw = source
				local id <const> = fields[1]
				local st <const> = fields[6]
				local patch <const> = self._stage_patch
				patch.label = fields[2]
				patch.current = fields[3]
				patch.done = tonumber(fields[4]) or 0
				patch.total = tonumber(fields[5]) or 0
				patch.ready = (st == "ready")
				patch.error = (st == "failed") and fields[7] or nil
				self.tracker:update(id, patch)
				if st == "failed" and id == "nhdata" then
					self.error = fields[7] ~= "" and fields[7] or lang.t("loading.failed")
				end
			end
		end
	end
	-- Check if deferred CJK font has been atomically swapped into MEMFS.
	if not self.cjk_ready then
		local cjk_path <const> = lang.font_file("schinese")
		if cjk_path then
			local full_path <const> = "/" .. cjk_path
			if path_exists(full_path) then
				local ok, data = pcall(read_local, full_path)
				if ok and data and #data > 1024 then
					if lang.refresh_fonts("schinese") then
						self.cjk_ready = true
					end
				end
			end
		end
	end
	if self.nhdata_ready or self.error then
		return self.nhdata_ready
	end
	if path_exists("/nhdata/.ready") then
		self.nhdata_dir = "/nhdata"
		self.play_dir = resolve_playground_dir(self.args, self.debug_mode)
		local ok, err = stage_playground(self.nhdata_dir, self.play_dir, self.debug_mode)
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
	return self.nhdata_ready
end

function loader.new(args, tracker, debug_mode)
	local is_web <const> = (soluna.platform == "wasm")
	local is_dbg <const> = debug_mode == true
	local self <const> = setmetatable(table_create(0, 14), Loader)
	self.is_web = is_web
	self.debug_mode = is_dbg
	self.args = args or {}
	self.tracker = tracker
	self.nhdata_dir = nil
	self.play_dir = nil
	self.nhdata_ready = false
	self.cjk_requested = false
	self.cjk_ready = false
	self.error = nil
	self._progress_raw = nil
	self._poll_tick = 0
	self._fields = table_create(7, 0)
	self._stage_patch = table_create(0, 6)

	if is_web then
		tracker:update("nhdata", {
			label = lang.t("loading.nhdata"),
			done = 0,
			total = 0,
			ready = false,
		})
		print("[ASSET-NEED] nhdata")
		if lang.current() == "schinese" then
			self.cjk_requested = true
			print("[ASSET-NEED] font_cjk")
		else
			print("[ASSET-PREFETCH] font_cjk")
		end
	else
		local src <const> = resolve_native_nhdata(args)
		if not src then
			self.error = lang.t("error.nhdata_missing", { dir = "bin/<plat>/release/nhdata" })
			tracker:update("nhdata", {
				label = lang.t("loading.nhdata"),
				ready = false,
				error = self.error,
			})
		else
			self.nhdata_dir = src
			self.play_dir = resolve_playground_dir(args, is_dbg)
			local ok, err = stage_playground(self.nhdata_dir, self.play_dir, is_dbg)
			if not ok then
				self.error = err
				tracker:update("nhdata", {
					label = lang.t("loading.nhdata"),
					ready = false,
					error = err,
				})
			else
				self.nhdata_ready = true
				tracker:update("nhdata", {
					label = lang.t("loading.ready"),
					done = 1,
					total = 1,
					ready = true,
				})
			end
		end
		self.cjk_ready = lang.font_ready("schinese") or path_exists("asset/font/SourceHanSansSC-Regular.ttf")
	end

	return self
end

return loader
