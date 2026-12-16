-- Staged resource loader supporting both:
--   - Native (macOS/Linux/Windows): instant local nhdata + bundled fonts + persistent playground
--   - WebAssembly (GitHub Pages): fast entry into Soluna after engine + boot scripts,
--     then streaming nhdata and CJK font in-game via atomic placeholder->ready swaps in MEMFS.
local soluna = require "soluna"
local lfs = require "soluna.lfs"
local file = require "soluna.file"
local lang = require "core.language"

global io, os, print, pcall, ipairs, tostring, tonumber, string, table

local loader = {}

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
	local f = io.open(p, "rb")
	if f then
		f:close()
		return true
	end
	return false
end

local function read_all(p)
	local f = io.open(p, "rb")
	if not f then
		return nil
	end
	local data = f:read "a"
	f:close()
	return data
end

local function write_all(p, data)
	local f, err = io.open(p, "wb")
	if not f then
		return nil, err
	end
	f:write(data)
	f:close()
	return true
end

local function ensure_dir(dir)
	if not dir or dir == "" then
		return
	end
	if lfs and lfs.mkdir then
		-- Create parent segments best-effort.
		local prefix = dir:sub(1, 1) == "/" and "/" or ""
		local cur = prefix
		for seg in dir:gmatch("[^/\\]+") do
			if cur == "" or cur == "/" then
				cur = cur .. seg
			else
				cur = cur .. "/" .. seg
			end
			pcall(lfs.mkdir, cur)
		end
	end
end

local function resolve_native_nhdata(args)
	local candidates = {}
	if args and args.nhdata and args.nhdata ~= "" then
		candidates[#candidates + 1] = args.nhdata
	end
	local plat = soluna.platform or "macos"
	candidates[#candidates + 1] = ("bin/%s/release/nhdata"):format(plat)
	candidates[#candidates + 1] = ("bin/%s/debug/nhdata"):format(plat)
	candidates[#candidates + 1] = "bin/macos/release/nhdata"
	candidates[#candidates + 1] = "bin/linux/release/nhdata"
	candidates[#candidates + 1] = "bin/msvc/release/nhdata"
	candidates[#candidates + 1] = "bin/mingw/release/nhdata"
	candidates[#candidates + 1] = "nhdata"
	for _, dir in ipairs(candidates) do
		if path_exists(dir .. "/nhdat") and path_exists(dir .. "/sysconf") then
			if lfs and lfs.realpath then
				local ok, real = pcall(lfs.realpath, dir)
				if ok and real then
					return real
				end
			end
			return dir
		end
	end
	return nil
end

local function resolve_playground_dir(args)
	if soluna.platform == "wasm" then
		return "/run"
	end
	if args and args.nhdir and args.nhdir ~= "" then
		ensure_dir(args.nhdir)
		if lfs and lfs.realpath then
			local ok, real = pcall(lfs.realpath, args.nhdir)
			if ok and real then
				return real
			end
		end
		return args.nhdir
	end
	local home = os.getenv("HOME") or os.getenv("USERPROFILE")
	local base
	if home and home ~= "" then
		base = home .. "/.local/share/nh.soluna"
	else
		base = "bin/run"
	end
	ensure_dir(base)
	if lfs and lfs.realpath then
		local ok, real = pcall(lfs.realpath, base)
		if ok and real then
			return real
		end
	end
	return base
end

local function stage_playground(src_dir, play_dir)
	ensure_dir(play_dir)
	ensure_dir(play_dir .. "/save")
	for _, name in ipairs(NHDATA_FILES) do
		local data = read_all(src_dir .. "/" .. name)
		if not data or #data == 0 then
			return false, "Missing NetHack data file: " .. src_dir .. "/" .. name
		end
		local ok, err = write_all(play_dir .. "/" .. name, data)
		if not ok then
			return false, "Failed writing " .. play_dir .. "/" .. name .. ": " .. tostring(err)
		end
	end
	for _, name in ipairs(EMPTY_RUNTIME_FILES) do
		local target = play_dir .. "/" .. name
		if not path_exists(target) then
			write_all(target, "")
		end
	end
	return true
end

function loader.new(args, tracker)
	local is_web = (soluna.platform == "wasm")
	local self = {
		is_web = is_web,
		args = args or {},
		tracker = tracker,
		nhdata_dir = nil,
		play_dir = nil,
		nhdata_ready = false,
		cjk_requested = false,
		cjk_ready = false,
		error = nil,
		_progress_raw = nil,
		_poll_tick = 0,
	}

	if is_web then
		tracker:update("nhdata", {
			label = lang.t("loading.nhdata"),
			done = 0,
			total = 0,
			ready = false,
		})
		-- Request nhdata tier immediately from the web shell.
		print("[ASSET-NEED] nhdata")
		if lang.current() == "schinese" then
			self.cjk_requested = true
			print("[ASSET-NEED] font_cjk")
		else
			print("[ASSET-PREFETCH] font_cjk")
		end
	else
		local src = resolve_native_nhdata(args)
		if not src then
			self.error = lang.t("error.nhdata_missing", { dir = "bin/<plat>/release/nhdata" })
			tracker:update("nhdata", {
				label = lang.t("loading.nhdata"),
				ready = false,
				error = self.error,
			})
		else
			self.nhdata_dir = src
			self.play_dir = resolve_playground_dir(args)
			local ok, err = stage_playground(self.nhdata_dir, self.play_dir)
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
		-- Native already has bundled CJK font on disk.
		self.cjk_ready = lang.font_ready("schinese") or path_exists("asset/font/SourceHanSansSC-Regular.ttf")
	end

	function self:request_cjk()
		if self.cjk_ready or not self.is_web then
			return
		end
		if not self.cjk_requested then
			self.cjk_requested = true
			print("[ASSET-NEED] font_cjk")
		end
	end

	function self:poll()
		if not self.is_web then
			return self.nhdata_ready
		end
		-- Poll atomic /progress snapshot written by Web shell (tmp -> rename).
		local read_local = file.local_load or file.load
		self._poll_tick = self._poll_tick + 1
		if (self._poll_tick % 4) == 1 then
			local pok, source = pcall(read_local, "/progress")
			if pok and source and source ~= self._progress_raw then
				local fields = {}
				for value in source:gmatch("([^\n]*)\n") do
					fields[#fields + 1] = value
				end
				if #fields >= 7 then
					self._progress_raw = source
					local id = fields[1]
					local state = fields[6]
					self.tracker:update(id, {
						label = fields[2],
						current = fields[3],
						done = tonumber(fields[4]) or 0,
						total = tonumber(fields[5]) or 0,
						ready = state == "ready",
						error = state == "failed" and fields[7] or nil,
					})
					if state == "failed" and id == "nhdata" then
						self.error = fields[7] ~= "" and fields[7] or lang.t("loading.failed")
					end
				end
			end
		end
		-- Check if deferred CJK font has been atomically swapped into MEMFS.
		if not self.cjk_ready then
			local cjk_path = lang.font_file("schinese")
			if cjk_path and path_exists("/" .. cjk_path) then
				-- Also verify it is non-empty (not a 0-byte placeholder).
				local ok, data = pcall(read_local, "/" .. cjk_path)
				if ok and data and #data > 1024 then
					if lang.refresh_fonts("schinese") then
						self.cjk_ready = true
					end
				end
			end
		end
		if self.nhdata_ready or self.error then
			return self.nhdata_ready
		end
		-- Check if JS atomically swapped /nhdata/.ready marker (written after all 4 files).
		if path_exists("/nhdata/.ready") then
			self.nhdata_dir = "/nhdata"
			self.play_dir = resolve_playground_dir(self.args)
			local ok, err = stage_playground(self.nhdata_dir, self.play_dir)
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

	return self
end

return loader
