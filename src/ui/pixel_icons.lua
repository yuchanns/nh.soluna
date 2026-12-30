-- Hand-pixelled 16x16 & 9x9 horizontal-RLE pixel-art icon library.
-- Draws purely via soluna.material.quad (0 extra textures, 0 extra VRAM, 0 steady-frame allocs).
-- Every icon (including close 'x', arrows, action badges, and all 18 NetHack item classes)
-- is compiled once into compact horizontal-run quads and drawn geometrically pixel-centered.
local math_floor <const> = math.floor
local require <const> = require
local string_byte <const> = string.byte
local string_sub <const> = string.sub
local table_create <const> = table.create

local matquad <const> = require "soluna.material.quad"

global <const> none

local quad <const> = matquad.quad

-- Shared Style C pixel-art palette keyed by single ASCII chars.
local PAL <const> = {
	["."] = nil,
	["k"] = 0xff080a14, -- deep ink outline
	["K"] = 0xff161c34, -- dark indigo shadow
	["w"] = 0xfff8faff, -- crisp highlight white
	["s"] = 0xffcfd8ee, -- bright silver / steel
	["S"] = 0xff8c9ab8, -- mid steel
	["d"] = 0xff5a6684, -- dark iron / stone
	["g"] = 0xffffeca2, -- bright gold highlight
	["G"] = 0xfff4ca5c, -- primary imperial gold
	["o"] = 0xffb8862e, -- antique gold / bronze
	["b"] = 0xff7c5128, -- warm wood / leather
	["B"] = 0xff4d3018, -- dark wood / bark
	["p"] = 0xfff0e2bf, -- warm parchment
	["P"] = 0xffcfb988, -- parchment shade
	["r"] = 0xffe85858, -- bright vermilion / ruby
	["R"] = 0xffa82430, -- deep crimson
	["a"] = 0xffffa644, -- amber / flame
	["y"] = 0xffffe066, -- bright yellow / lightning
	["e"] = 0xff62e0a8, -- bright jade / emerald
	["E"] = 0xff2c8c64, -- deep jade / herb
	["c"] = 0xff7ae8ff, -- bright cyan / spirit
	["C"] = 0xff3b9ec4, -- azure / mana
	["u"] = 0xff42589a, -- indigo cloth / steel blue
	["v"] = 0xffc888ff, -- bright violet / arcane
	["V"] = 0xff7c48b8, -- deep purple
	["m"] = 0xfff4a8b8, -- warm pink / flesh
	["t"] = 0xff92c864, -- leaf / apple green
}

-- Compile a 2D ASCII pixel sprite into greedy 2D maximal rectangles trimmed to its exact
-- opaque bounding box (exact 0-pixel diff vs 1D RLE, ~35-45% fewer quads, <=0.5px centering).
local function compile_sprite(rows, custom_pal)
	local h <const> = #rows
	local w <const> = h > 0 and #rows[1] or 0
	local pal <const> = custom_pal or PAL
	local grid <const> = table_create(h, 0)
	local used <const> = table_create(h, 0)
	local min_x, min_y = w + 1, h + 1
	local max_x, max_y = 0, 0
	for y = 1, h do
		local row <const> = rows[y]
		local gr <const> = table_create(w, 0)
		local ur <const> = table_create(w, 0)
		grid[y] = gr
		used[y] = ur
		for x = 1, w do
			local col <const> = pal[string_sub(row, x, x)]
			if col then
				gr[x] = col
				if x < min_x then min_x = x end
				if x > max_x then max_x = x end
				if y < min_y then min_y = y end
				if y > max_y then max_y = y end
			end
		end
	end
	local runs <const> = {}
	if max_x < min_x then
		return { w = w, h = h, runs = runs, n = 0 }
	end
	local n = 0
	for y = min_y, max_y do
		local gr <const> = grid[y]
		local ur <const> = used[y]
		for x = min_x, max_x do
			local col <const> = gr[x]
			if col and not ur[x] then
				-- Candidate A: maximize width first, then extend height
				local aw = 1
				while x + aw <= max_x and gr[x + aw] == col and not ur[x + aw] do
					aw = aw + 1
				end
				local ah = 1
				while y + ah <= max_y do
					local gr2 <const> = grid[y + ah]
					local ur2 <const> = used[y + ah]
					local ok = true
					for k = 0, aw - 1 do
						if gr2[x + k] ~= col or ur2[x + k] then
							ok = false
							break
						end
					end
					if not ok then break end
					ah = ah + 1
				end
				-- Candidate B: maximize height first, then extend width
				local bh = 1
				while y + bh <= max_y and grid[y + bh][x] == col and not used[y + bh][x] do
					bh = bh + 1
				end
				local bw = 1
				while x + bw <= max_x do
					local ok = true
					for k = 0, bh - 1 do
						if grid[y + k][x + bw] ~= col or used[y + k][x + bw] then
							ok = false
							break
						end
					end
					if not ok then break end
					bw = bw + 1
				end
				local rw <const> = (bw * bh > aw * ah) and bw or aw
				local rh <const> = (bw * bh > aw * ah) and bh or ah
				for dy = 0, rh - 1 do
					local ur2 <const> = used[y + dy]
					for dx = 0, rw - 1 do
						ur2[x + dx] = true
					end
				end
				runs[n + 1] = x - min_x
				runs[n + 2] = y - min_y
				runs[n + 3] = rw
				runs[n + 4] = rh
				runs[n + 5] = col
				n = n + 5
			end
		end
	end
	return { w = max_x - min_x + 1, h = max_y - min_y + 1, runs = runs, n = n }
end

-- Compile a monochrome mask sprite into 2D maximal rectangles trimmed to its exact opaque bbox.
local function compile_mask(rows)
	local h <const> = #rows
	local w <const> = h > 0 and #rows[1] or 0
	local grid <const> = table_create(h, 0)
	local used <const> = table_create(h, 0)
	local min_x, min_y = w + 1, h + 1
	local max_x, max_y = 0, 0
	for y = 1, h do
		local row <const> = rows[y]
		local gr <const> = table_create(w, 0)
		local ur <const> = table_create(w, 0)
		grid[y] = gr
		used[y] = ur
		for x = 1, w do
			if string_byte(row, x) ~= 46 then -- not '.'
				gr[x] = true
				if x < min_x then min_x = x end
				if x > max_x then max_x = x end
				if y < min_y then min_y = y end
				if y > max_y then max_y = y end
			end
		end
	end
	local runs <const> = {}
	if max_x < min_x then
		return { w = w, h = h, runs = runs, n = 0 }
	end
	local n = 0
	for y = min_y, max_y do
		local gr <const> = grid[y]
		local ur <const> = used[y]
		for x = min_x, max_x do
			if gr[x] and not ur[x] then
				local aw = 1
				while x + aw <= max_x and gr[x + aw] and not ur[x + aw] do
					aw = aw + 1
				end
				local ah = 1
				while y + ah <= max_y do
					local gr2 <const> = grid[y + ah]
					local ur2 <const> = used[y + ah]
					local ok = true
					for k = 0, aw - 1 do
						if not gr2[x + k] or ur2[x + k] then
							ok = false
							break
						end
					end
					if not ok then break end
					ah = ah + 1
				end
				local bh = 1
				while y + bh <= max_y and grid[y + bh][x] and not used[y + bh][x] do
					bh = bh + 1
				end
				local bw = 1
				while x + bw <= max_x do
					local ok = true
					for k = 0, bh - 1 do
						if not grid[y + k][x + bw] or used[y + k][x + bw] then
							ok = false
							break
						end
					end
					if not ok then break end
					bw = bw + 1
				end
				local rw <const> = (bw * bh > aw * ah) and bw or aw
				local rh <const> = (bw * bh > aw * ah) and bh or ah
				for dy = 0, rh - 1 do
					local ur2 <const> = used[y + dy]
					for dx = 0, rw - 1 do
						ur2[x + dx] = true
					end
				end
				runs[n + 1] = x - min_x
				runs[n + 2] = y - min_y
				runs[n + 3] = rw
				runs[n + 4] = rh
				n = n + 4
			end
		end
	end
	return { w = max_x - min_x + 1, h = max_y - min_y + 1, runs = runs, n = n }
end

-- ---------------------------------------------------------------------------
-- Monochrome geometrically pixel-centered UI micro-icons (odd sizes 7x7 / 9x9)
-- ---------------------------------------------------------------------------
local MASKS <const> = {
	close = compile_mask {
		"##.....##",
		"###...###",
		".###.###.",
		"..#####..",
		"...###...",
		"..#####..",
		".###.###.",
		"###...###",
		"##.....##",
	},
	close_sm = compile_mask {
		"##...##",
		"###.###",
		".#####.",
		"..###..",
		".#####.",
		"###.###",
		"##...##",
	},
	plus = compile_mask {
		"...#...",
		"...#...",
		"...#...",
		"#######",
		"...#...",
		"...#...",
		"...#...",
	},
	minus = compile_mask {
		".......",
		".......",
		".......",
		"#######",
		".......",
		".......",
		".......",
	},
	check = compile_mask {
		".......##",
		"......###",
		".....###.",
		"##..###..",
		"######...",
		".####....",
		"..##.....",
	},
	pause = compile_mask {
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
		".##...##.",
	},
	play = compile_mask {
		".##......",
		".####....",
		".######..",
		".#######.",
		".########",
		".#######.",
		".######..",
		".####....",
		".##......",
	},
	menu = compile_mask {
		".........",
		"#########",
		"#########",
		".........",
		"#########",
		"#########",
		".........",
		"#########",
		"#########",
	},
	arrow_up = compile_mask {
		"...#...",
		"..###..",
		".#####.",
		"#######",
		"...#...",
		"...#...",
		"...#...",
	},
	arrow_down = compile_mask {
		"...#...",
		"...#...",
		"...#...",
		"#######",
		".#####.",
		"..###..",
		"...#...",
	},
	arrow_left = compile_mask {
		"...#...",
		"..##...",
		".###...",
		"#######",
		".###...",
		"..##...",
		"...#...",
	},
	arrow_right = compile_mask {
		"...#...",
		"...##..",
		"...###.",
		"#######",
		"...###.",
		"...##..",
		"...#...",
	},
	arrow_nw = compile_mask {
		"#####..",
		"####...",
		"###....",
		"##.#...",
		"#...#..",
		".....#.",
		"......#",
	},
	arrow_ne = compile_mask {
		"..#####",
		"...####",
		"....###",
		"...#.##",
		"..#...#",
		".#.....",
		"#......",
	},
	arrow_sw = compile_mask {
		"......#",
		".....#.",
		"#...#..",
		"##.#...",
		"###....",
		"####...",
		"#####..",
	},
	arrow_se = compile_mask {
		"#......",
		".#.....",
		"..#...#",
		"...#.##",
		"....###",
		"...####",
		"..#####",
	},
	tri_up = compile_mask {
		"....#....",
		"...###...",
		"..#####..",
		".#######.",
		"#########",
	},
	tri_down = compile_mask {
		"#########",
		".#######.",
		"..#####..",
		"...###...",
		"....#....",
	},
	tri_left = compile_mask {
		"....#",
		"...##",
		"..###",
		".####",
		"#####",
		".####",
		"..###",
		"...##",
		"....#",
	},
	tri_right = compile_mask {
		"#....",
		"##...",
		"###..",
		"####.",
		"#####",
		"####.",
		"###..",
		"##...",
		"#....",
	},
	heart = compile_mask {
		".##.##.",
		"#######",
		"#######",
		".#####.",
		"..###..",
		"...#...",
	},
	dot = compile_mask {
		".###.",
		"#####",
		"#####",
		"#####",
		".###.",
	},
	edit = compile_mask {
		"......##.",
		".....####",
		"....####.",
		"...####..",
		"..####...",
		".####....",
		"####.....",
		"###......",
		"##.......",
	},
	pin = compile_mask {
		"..#####..",
		"...###...",
		"...###...",
		".#######.",
		"....#....",
		"....#....",
		"....#....",
	},
	lock = compile_mask {
		"..#####..",
		".##...##.",
		".##...##.",
		"#########",
		"####.####",
		"####.####",
		"#########",
	},
}

-- ---------------------------------------------------------------------------
-- 16x16 full-color pixel-art icons (all 18 item classes + HUD + world + spells)
-- ---------------------------------------------------------------------------
local SPRITES <const> = {
	-- 1. Weapon (')' sword)
	weapon = compile_sprite {
		".............kk.",
		"............kwk.",
		"...........kwsdk",
		"..........kwsdk.",
		".........kwsdk..",
		"........kwsdk...",
		".......kwsdk....",
		"......kwsdk.....",
		"..kk.kwsdk......",
		".kGgkwsdk.......",
		"..kGggdk........",
		"...kGgk.........",
		"..kbkgGk........",
		".kbBk.kGk.......",
		".kGk...k........",
		"..k.............",
	},
	-- 2. Armor ('[' breastplate / robe)
	armor = compile_sprite {
		"....kkk..kkk....",
		"...kSsskkssSk...",
		"..kSssGggGssSk..",
		".kSsdssGGssdsSk.",
		".kSsdssssssdsSk.",
		"..kkdssssssdkk..",
		"...kdssGGssdk...",
		"...kdssGGssdk...",
		"...kdsGggGsdk...",
		"...kdsGooGsdk...",
		"...kdssssssdk...",
		"...kdssddssdk...",
		"...kddddddddk...",
		"....kGggggGk....",
		".....kkkkkk.....",
		"................",
	},
	-- 3. Ring ('=')
	ring = compile_sprite {
		"......kkkk......",
		".....kcccck.....",
		"....kcwwwcck....",
		"....kccCccck....",
		"....kGggggGk....",
		"...kGgk..kgGk...",
		"..kGgk....kgGk..",
		"..kGok....koGk..",
		"..kGok....koGk..",
		"..kGok....koGk..",
		"...koGk..kGok...",
		"...kGoGkkGoGk...",
		"....kGooooGk....",
		".....kkkkkk.....",
		"................",
		"................",
	},
	-- 4. Amulet ('"')
	amulet = compile_sprite {
		".....kkkkkk.....",
		"....kGgkkgGk....",
		"...kGgk..kgGk...",
		"...kGk....kGk...",
		"...kGk....kGk...",
		"....kGk..kGk....",
		".....kGkkGk.....",
		"....kGggggGk....",
		"...kGgrrrrgGk...",
		"...kGgrwwrgGk...",
		"...kGgrRRrgGk...",
		"...kGgrRRrgGk...",
		"....kGgrrgGk....",
		".....kGooGk.....",
		"......kkkk......",
		"................",
	},
	-- 5. Tool ('(' lantern / key / gear)
	tool = compile_sprite {
		".....kkkkkk.....",
		"....kGggggGk....",
		".....kGooGk.....",
		"...kkGGGGGGkk...",
		"..kGokyyyykoGk..",
		"..kGkywwwwykGk..",
		"..kGkywaawykGk..",
		"..kGkyyaayykGk..",
		"..kGokaaaakoGk..",
		"..kGokyyyykoGk..",
		"..kGokaaaakoGk..",
		"...kkGGGGGGkk...",
		"...kGooooooGk...",
		"....kGggggGk....",
		".....kkkkkk.....",
		"................",
	},
	-- 6. Food ('%' ration / fruit / dumpling)
	food = compile_sprite {
		".......kk.......",
		"......kBtk......",
		".......ktk......",
		"....kkkttkkk....",
		"...krraaaarrk...",
		"..krwwraaaarrk..",
		"..krwraaaaarrk..",
		"..kraaaaaaaRRk..",
		"..kraaaaaaaRRk..",
		"..krrraaaaRRRk..",
		"..krrraaaRRRRk..",
		"...krrrRRRRRk...",
		"....kRRRRRRk....",
		".....kkkkkk.....",
		"................",
		"................",
	},
	-- 7. Potion ('!')
	potion = compile_sprite {
		"......kkkk......",
		".....kbbbbk.....",
		"......kBBk......",
		".....kssssk.....",
		"......kssk......",
		".....kswwsk.....",
		"....ksrwwrsk....",
		"...ksrrwwrrsk...",
		"..ksrrrrrrrrsk..",
		"..ksrrrrrrRRsk..",
		"..ksrrrrrRRRsk..",
		"..ksrrrrRRRRsk..",
		"...ksrRRRRRsk...",
		"....kssssssk....",
		".....kkkkkk.....",
		"................",
	},
	-- 8. Scroll ('?')
	scroll = compile_sprite {
		"...kkkkkkkkkk...",
		"..kGgpPPPPpgGk..",
		"..kGoppppppoGk..",
		"...kkpddddpkk...",
		"....kpppppPk....",
		"....kpddddPk....",
		"....kpppppPk....",
		"....kppddpPk....",
		"....kpppppPk....",
		"....kpprrpPk....",
		"....kpprrpPk....",
		"...kkpppppPkk...",
		"..kGgpPPPPpgGk..",
		"..kGooooooooGk..",
		"...kkkkkkkkkk...",
		"................",
	},
	-- 9. Spellbook ('+')
	spellbook = compile_sprite {
		"...kkkkkkkkkk...",
		"..kVVVVVVVVVGk..",
		".kVvvvvvvvvGgk..",
		".kVvvGggggvGok..",
		".kVvvGvvvGvGok..",
		".kVvvGvcvGvGok..",
		".kVvvGvvvGvGok..",
		".kVvvGggggvGok..",
		".kVvvvvvvvvGok..",
		".kVvvvccccvGok..",
		".kVvvvvvvvvGok..",
		".kVVVVVVVVVGok..",
		"..kppPPPPPPpok..",
		"..kpppppppppok..",
		"...kkkkkkkkkkk..",
		"................",
	},
	-- 10. Wand ('/')
	wand = compile_sprite {
		"...........kck..",
		"..........kcwck.",
		".........kcwcck.",
		".........kccGgk.",
		"........kGgoGk..",
		".......kGgoGk...",
		"......kbbok.....",
		".....kbBbk......",
		"....kbBbk.......",
		"...kbBbk........",
		"..kbBbk.........",
		".kGgoGk.........",
		".kGok...........",
		"..kk............",
		"................",
		"................",
	},
	-- 11. Coin ('$')
	coin = compile_sprite {
		"....kkkkkkkk....",
		"...kGggggggGk...",
		"..kGgGooooGgGk..",
		".kGgGokkkkoGgGk.",
		".kGgGkGGGGkGgGk.",
		".kGgGkGkkGkGgGk.",
		".kGgGkGkkGkGgGk.",
		".kGgGkGGGGkGgGk.",
		".kGgGokkkkoGgGk.",
		"..kGgGooooGgGk..",
		"...kGooooooGk...",
		"....kkkkkkkk....",
		"................",
		"................",
		"................",
		"................",
	},
	-- 12. Gem ('*')
	gem = compile_sprite {
		"................",
		".....kkkkkk.....",
		"....kceeeeck....",
		"...kcwweeeeck...",
		"..kcwweeeeeEck..",
		".kcweeeeeeeEEck.",
		".kceeeeeeeeEEck.",
		"..kceeeeeeEEck..",
		"...kceeeeEEck...",
		"....kceeEEck....",
		".....kceEck.....",
		"......kEEk......",
		".......kk.......",
		"................",
		"................",
		"................",
	},
	-- 13. Rock / Boulder ('`')
	rock = compile_sprite {
		"................",
		".....kkkkkk.....",
		"...kkssSSSSkk...",
		"..kssSSSSSSddk..",
		".kssSSSSSSddddk.",
		".ksSSSSSSddddddk",
		".kSSSSSSdddddkdk",
		".kSSSSdddddddddk",
		"..kSSdddddddddk.",
		"..kddddddddddk..",
		"...kkddddddkk...",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
	},
	-- 14. Iron Ball ('0')
	ball = compile_sprite {
		"....kkkkkkkk....",
		"...kddSSSSddk...",
		"..kdSSswwsSSdk..",
		".kdSSswwwwsSSdk.",
		".kdSSssSSssSSdk.",
		".kdSSSSSSSSSSdk.",
		".kddSSSSSSSSddk.",
		".kdddSSSSSSdddk.",
		"..kddddSSddddk..",
		"...kddddddddk...",
		"....kkkkkkkk....",
		"......kSSk......",
		".....kSddSk.....",
		"......kkkk......",
		"................",
		"................",
	},
	-- 15. Chain ('_')
	chain = compile_sprite {
		"................",
		".........kkkk...",
		"........kSssSk..",
		".......kSdkkSsk.",
		"......kSsk..kSk.",
		"....kkkSdk..kSk.",
		"...kSssSkkkkSk..",
		"..kSdkkSssSkk...",
		"..kSk..kSdk.....",
		".kkSkkkSsk......",
		"kSssSkSdk.......",
		"kSdkkSsk........",
		"kSssSdk.........",
		".kkkkk..........",
		"................",
		"................",
	},
	-- 16. Venom ('.')
	venom = compile_sprite {
		".......kk.......",
		"......kttk......",
		".....kteetk.....",
		"....ktewwetk....",
		"...ktewweetEk...",
		"..kteeeeeeEEtk..",
		"..kteeeeeEEEtk..",
		"..keeeeeEEEEtk..",
		"..keeeeEEEEEtk..",
		"...keEEEEEEtk...",
		"....kEEEEEEk....",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
	},
	-- Container / Chest
	chest = compile_sprite {
		"................",
		"..kkkkkkkkkkkk..",
		".kGbbbbbbbbbbGk.",
		".kGboooooooobGk.",
		".kGbbbbbbbbbbGk.",
		".kGGGGGGGGGGGGk.",
		".kGbbbkGgkbbbGk.",
		".kGbbbkGokbbbGk.",
		".kGbbbkkkkbbbGk.",
		".kGbbbbbbbbbbGk.",
		".kGBBBBBBBBBBGk.",
		".kGooooooooooGk.",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
		"................",
	},
	-- Corpse
	corpse = compile_sprite {
		"................",
		"....kkkkkkkk....",
		"...kppppppppk...",
		"..kppwwppppppk..",
		"..kppkkppkkppk..",
		"..kppkkppkkppk..",
		"..kppppppppppk..",
		"...kpppkkpppk...",
		"....kppppppk....",
		"....kpPkPppk....",
		".....kkkkkk.....",
		"..kk........kk..",
		".kppkkkkkkkkppk.",
		"..kk........kk..",
		"................",
		"................",
	},
	-- Statue
	statue = compile_sprite {
		"......kkkk......",
		".....kssssk.....",
		".....ksSSsk.....",
		"......kSSk......",
		"....kksssskk....",
		"...kssSSSSssk...",
		"...ksSSSSSSsk...",
		"....kSSddSSk....",
		"....kSSddSSk....",
		"....kSSddSSk....",
		"...kkddddddkk...",
		"..kssSSSSSSssk..",
		"..kddddddddddk..",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
	},
	-- Bag / Backpack
	bag = compile_sprite {
		".....kkkkkk.....",
		"....kGggggGk....",
		"...kbbkkkkbbk...",
		"..kbbbGGGGbbbk..",
		".kbbbbbbbbbbbbk.",
		".kbbboGggGobbbk.",
		".kbbboGooGobbbk.",
		".kbbbboooobbbbk.",
		".kbbbbbbbbbbbbk.",
		".kbbBbbbbbbBbbk.",
		".kbbBBBBBBBBbbk.",
		"..kBBBBBBBBBBk..",
		"...kkkkkkkkkk...",
		"................",
		"................",
		"................",
	},
	-- Spell / Arcane Spark
	spell = compile_sprite {
		".......kk.......",
		"......kcck......",
		"......kcwk......",
		".....kcvwck.....",
		"....kcvwwvck....",
		"..kkcvwwwwvckk..",
		".kccvwwwwwwvcck.",
		"kcwwwwwwwwwwwwck",
		".kccvwwwwwwvcck.",
		"..kkcvwwwwvckk..",
		"....kcvwwvck....",
		".....kcvwck.....",
		"......kcwk......",
		"......kcck......",
		".......kk.......",
		"................",
	},
	-- Actions / Lightning Bolt
	action = compile_sprite {
		"........kkk.....",
		".......kggk.....",
		"......kgyyk.....",
		".....kgyyyk.....",
		"....kgyyyk......",
		"...kgyyyyk......",
		"..kgyyyyyykkk...",
		"..kgggaayyyyk...",
		".......kgyyk....",
		"......kgyyk.....",
		".....kgyyk......",
		"....kgyyk.......",
		"...kggyk........",
		"...kggk.........",
		"....kk..........",
		"................",
	},
	-- Hero / Character Sheet
	hero = compile_sprite {
		".....kkkkkk.....",
		"....kGggggGk....",
		"...kmmmmmmmmk...",
		"...kmmkmmkmmk...",
		"...kmmmmmmmmk...",
		"....kmmmmmmk....",
		"...kkuuuuuukk...",
		"..kuuuGggGuuuk..",
		"..kuuuGooGuuuk..",
		"..kuuuuuuuuuuk..",
		"...kKKuuuuKKk...",
		"...kKKk..kKKk...",
		"...kbbk..kbbk...",
		"...kkkk..kkkk...",
		"................",
		"................",
	},
	-- Search / Magnifying Glass
	search = compile_sprite {
		"....kkkkkk......",
		"..kkGggggGkk....",
		".kGgkcwwcckGk...",
		".kGkccwwwcckGk..",
		"kGkcwwccccckGk..",
		"kGkcccccccckGk..",
		"kGkcccccccckGk..",
		".kGkcccccckGk...",
		".kGgkcccckgGk...",
		"..kkGggggGkk....",
		"....kkkkkGgk....",
		".........kGgk...",
		"..........kbbk..",
		"...........kBbk.",
		"............kkk.",
		"................",
	},
	-- Wait / Hourglass
	wait = compile_sprite {
		"..kkkkkkkkkkkk..",
		"..kGggggggggGk..",
		"...kGooooooGk...",
		"....kscwwcsk....",
		"....kscyycsk....",
		".....kcyyck.....",
		"......kcck......",
		"......kcck......",
		".....kcggck.....",
		"....kscggcsk....",
		"....kscyycsk....",
		"...kGooooooGk...",
		"..kGggggggggGk..",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
	},
	-- Swap Weapon (dual crossed arrows + sword)
	swap = compile_sprite {
		"..........kk....",
		".........kggk...",
		"....kkkkkggggk..",
		"...kggggggggggk.",
		"....kkkkkggggk..",
		".........kggk...",
		"..........kk....",
		"................",
		"....kk..........",
		"...kcck.........",
		"..kcccckkkkk....",
		".kcccccccccck...",
		"..kcccckkkkk....",
		"...kcck.........",
		"....kk..........",
		"................",
	},
	-- Map / Minimap
	map = compile_sprite {
		"................",
		"..kkkk....kkkk..",
		".kppppkkkkppppk.",
		".kppPppppppPppk.",
		".kppPprrppEPppk.",
		".kppPprrppEPppk.",
		".kppPpppppEPppk.",
		".kppPppccppPppk.",
		".kppPppccppPppk.",
		".kppPppppppPppk.",
		".kppPptttppPppk.",
		".kppppkkkkppppk.",
		"..kkkk....kkkk..",
		"................",
		"................",
		"................",
	},
	-- Eye / Inspect / Look
	eye = compile_sprite {
		"................",
		"................",
		".....kkkkkk.....",
		"...kkwwwwwwkk...",
		"..kwwccCCccwwk..",
		".kwwcCCkkCCcwwk.",
		"kwwcCCkwwkCCcwwk",
		"kwwcCCkkgkCCcwwk",
		".kwwcCCkkCCcwwk.",
		"..kwwccCCccwwk..",
		"...kkwwwwwwkk...",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
	},
	-- Sun (day TOD)
	sun = compile_sprite {
		".......kk.......",
		".......gg.......",
		"..k...kggk...k..",
		"...g..kggk..g...",
		"....kkggggkk....",
		"...kggyyyyggk...",
		".kkgayywwyagkk..",
		"gggyywwwwyygggg.",
		".kkgayywwyagkk..",
		"...kggyyyyggk...",
		"....kkggggkk....",
		"...g..kggk..g...",
		"..k...kggk...k..",
		".......gg.......",
		".......kk.......",
		"................",
	},
	-- Dusk / Sunset
	dusk = compile_sprite {
		"................",
		".......kk.......",
		".....kkaakk.....",
		"....kaayyaak....",
		"...kaaywwyaak...",
		"...karrwwrrak...",
		"..krrrrrrrrrrk..",
		".kGGGGGGGGGGGGk.",
		"..kVVVVVVVVVVk..",
		"...kuuuuuuuuk...",
		"....kcccccck....",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
	},
	-- Moon (night TOD)
	moon = compile_sprite {
		"......kkkk......",
		"....kkggggkk....",
		"...kggyyyygkk...",
		"..kgyyggkkk.....",
		".kgyygkk........",
		".kgygk..........",
		".kgygk....kk....",
		".kgygk...kggk...",
		".kgygk....kk....",
		".kgyygkk........",
		"..kgyyggkkk.....",
		"...kggyyyygkk...",
		"....kkggggkk....",
		"......kkkk......",
		"................",
		"................",
	},
	-- Pet (feline / kitten / dog)
	pet = compile_sprite {
		"................",
		"..kk........kk..",
		".kggk......kggk.",
		".kggGkkkkkkGggk.",
		".kGGGGGGGGGGGGk.",
		".kGGgGGGGGGgGGk.",
		".kGGeGmmmmGeGGk.",
		".kGGkGmmmmGkGGk.",
		".kGGGGgmmgGGGGk.",
		"..kGGggggggGGk..",
		"...kGggggggGk...",
		"...kGGeeeeGGk...",
		"...kGGeeeeGGk...",
		"....kGooooGk....",
		".....kkkkkk.....",
		"................",
	},
	-- Dog / Canine pet
	dog = compile_sprite {
		"................",
		".kkk........kkk.",
		"kbbbk......kbbbk",
		"kbbGkkkkkkkkGbbk",
		"kbbGbbbbbbbbGbbk",
		".kbbGbbkbbkbGbk.",
		".kbbbGbbbbbbGbk.",
		"..kbbbbmmmmbbk..",
		"..kbbbbkmmkbbk..",
		"...kbbbbbbbbk...",
		"...kGeeeeeeGk...",
		"...kbbGGGGbbk...",
		"....kbb..bbk....",
		"....kkk..kkk....",
		"................",
		"................",
	},
	-- Horse / Steed
	horse = compile_sprite {
		".........kk.....",
		"........kbbk....",
		".......kbbbbk...",
		"......kbbkbbbk..",
		".....kbbbbbbbbk.",
		"....kBbbbbbbBGk.",
		"...kBbbbbbbkk...",
		"..kBbbbbbbbk....",
		"..kbbbbbbbbk....",
		"..kbbGGGGbbk....",
		"..kbbbbbbbbk....",
		"..kbbk..kbbk....",
		"..kbbk..kbbk....",
		"..kkkk..kkkk....",
		"................",
		"................",
	},
	-- Hostile Monster
	monster = compile_sprite {
		"..kk........kk..",
		".krrk......krrk.",
		"..krRkkkkkkRrk..",
		"..kRRRRRRRRRRk..",
		".kRRrRRRRRRrRRk.",
		".kRRyRkkkkRyRRk.",
		".kRRkRRRRRRkRRk.",
		".kRRRRRRRRRRRRk.",
		"..kRRwkwkwkRRk..",
		"..kRRkkkkkkRRk..",
		"...kRRRRRRRRk...",
		"..kRRrRRRRrRRk..",
		"..kRRk....kRRk..",
		"...kk......kk...",
		"................",
		"................",
	},
	-- Peaceful NPC / Priest / Oracle
	npc = compile_sprite {
		".....kkkkkk.....",
		"....kcccccck....",
		"...kccmmmmcck...",
		"...kcmkmmkmck...",
		"...kcmmmmmmck...",
		"....kmmmmmmk....",
		"...kGggggggGk...",
		"..kGgccwwccgGk..",
		"..kGgccwwccgGk..",
		"..kGgccccggGGk..",
		"...kccccuccck...",
		"...kccckkccck...",
		"....kkk..kkk....",
		"................",
		"................",
		"................",
	},
	-- Shopkeeper
	shopkeeper = compile_sprite {
		"....kkkkkkkk....",
		"...kGggggggGk...",
		"..kGooooooooGk..",
		"...kmmmmmmmmk...",
		"...kmmkmmkmmk...",
		"...kmmmmmmmmk...",
		"...kGggggggGk...",
		"..kGrrGggGrrGk..",
		"..kGrrGyyGrrGk..",
		"..kGrrGggGrrGk..",
		"...krrrrrrrrk...",
		"...krrk..krrk...",
		"....kk....kk....",
		"................",
		"................",
		"................",
	},
	-- Unknown / Telepathy monster
	unknown = compile_sprite {
		".....kkkkkk.....",
		"...kkvvvvvvkk...",
		"..kvvVVVVVVvvk..",
		"..kvvVVwwVVvvk..",
		"..kvvVwVVwVvvk..",
		"..kvvVVVVwVvvk..",
		"...kvvVVwVvvk...",
		"....kvvVwVvk....",
		".....kvVVvk.....",
		".....kvwwvk.....",
		".....kvVVvk.....",
		"......kkkk......",
		"................",
		"................",
		"................",
		"................",
	},
	-- Trap ('^')
	trap = compile_sprite {
		"................",
		".......kk.......",
		"......kaak......",
		".....kawwak.....",
		"....kaawwaak....",
		"...kaaawwaaak...",
		"..kaaaawwaaaak..",
		".kaaaaawwaaaaak.",
		".kaaaaaaaaaaaak.",
		"kaaaaaakkaaaaaak",
		"kaaaaaakkaaaaaak",
		".kaaaaaaaaaaaak.",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
		"................",
	},
	-- Door
	door = compile_sprite {
		"...kkkkkkkkkk...",
		"..kGbbbbbbbbGk..",
		"..kGbBBBBBBbGk..",
		"..kGbBbbbbBbGk..",
		"..kGbBbbbbBbGk..",
		"..kGbBbbbbBbGk..",
		"..kGbBbbgGBbGk..",
		"..kGbBbbgoBbGk..",
		"..kGbBbbbbBbGk..",
		"..kGbBbbbbBbGk..",
		"..kGbBBBBBBbGk..",
		"..kGbbbbbbbbGk..",
		"..kGooooooooGk..",
		"...kkkkkkkkkk...",
		"................",
		"................",
	},
	-- Stairs Down
	stairs_down = compile_sprite {
		"..kkkkkkkkkkkk..",
		".ksssssddddddddk",
		".kssssskdddddddk",
		".kdddddkssssdddk",
		".kddddddkssskddk",
		".kdddddddksskddk",
		".kddddddddkssddk",
		".kdddddddddkssdk",
		".kdddddddaakssdk",
		".kddddddaaakdddk",
		".kdddddaaaakdddk",
		".kdddddaaakddddk",
		".kddddddakdddddk",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
	},
	-- Stairs Up
	stairs_up = compile_sprite {
		"..kkkkkkkkkkkk..",
		".kddddddddsssssk",
		".kdddddddksssssk",
		".kdddsssskdddddk",
		".kddkssskddddddk",
		".kddksskdddddddk",
		".kddsskddddddddk",
		".kdsskdddddddddk",
		".kdsskeekddddddk",
		".kdddkeeekdddddk",
		".kdddkeeeekddddk",
		".kddddkeeekddddk",
		".kdddddkekdddddk",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
	},
	-- Fountain
	fountain = compile_sprite {
		".......kk.......",
		"......kcck......",
		"....kkcwwckk....",
		"...kcwwccwwck...",
		"..kcckcccckcck..",
		"...kk.kcck.kk...",
		"..kkkkcccckkkk..",
		".kssSSccccSSssk.",
		".kssSScwwcSSssk.",
		"..kddSSccSSddk..",
		"...kddddddddk...",
		"....kssSSssk....",
		"...kddddddddk...",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
	},
	-- Altar
	altar = compile_sprite {
		"......kkkk......",
		".....kggggk.....",
		"....kgywwygk....",
		".....kggggk.....",
		"..kkkkkkkkkkkk..",
		".kssSSSSSSSSssk.",
		".kssGGGGGGGGssk.",
		"..kddddddddddk..",
		"...kddGggGddk...",
		"...kddGooGddk...",
		"...kddddddddk...",
		"..kssSSSSSSssk..",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
		"................",
	},
	-- Gear / Options
	gear = compile_sprite {
		"......kkkk......",
		".....kGggGk.....",
		"..kk.kGooGk.kk..",
		".kGgkGggggGkGgk.",
		"..kGggGkkGggGk..",
		".kkGgksssskGgk..",
		"kGggksKKKKskggGk",
		"kGooksKKKKskooGk",
		".kkGgksssskGgk..",
		"..kGggGkkGggGk..",
		".kGgkGggggGkGgk.",
		"..kk.kGooGk.kk..",
		".....kGooGk.....",
		"......kkkk......",
		"................",
		"................",
	},
	-- Globe / Language
	globe = compile_sprite {
		"....kkkkkkkk....",
		"...kccCkkCcck...",
		"..kccCeeeeCcck..",
		".kcCCeetteeCCck.",
		".kccCttttttCcck.",
		".kCCCCCCCCCCCCk.",
		".kccCttCeeeCcck.",
		".kcCCCcCeeeCCck.",
		"..kccCccCCccck..",
		"...kccCkkCcck...",
		"....kkkkkkkk....",
		"......kGgk......",
		"....kkGggGkk....",
		"....kkkkkkkk....",
		"................",
		"................",
	},
	-- Bug / Debug
	bug = compile_sprite {
		"....kk....kk....",
		".....k....k.....",
		".....kkkkkk.....",
		"..k.kRRRRRRk.k..",
		"...kRRrkkrrRk...",
		".kkRRRRkkRRRRkk.",
		"...kRRrkkrrRk...",
		".kkRRRRkkRRRRkk.",
		"...kRRrkkrrRk...",
		"..k.kRRRRRRk.k..",
		".....kRRRRk.....",
		"......kkkk......",
		"................",
		"................",
		"................",
		"................",
	},
	-- Skull / Death / Grave
	skull = compile_sprite {
		"....kkkkkkkk....",
		"...kssssssssk...",
		"..ksswwwwssssk..",
		".ksswsssssssssk.",
		".ksskksssskkssk.",
		".ksskksssskkssk.",
		".kssssssssssssk.",
		"..ksssskkssssk..",
		"...kssssssssk...",
		"...kskskskskk...",
		"...kssssssssk...",
		"....kkkkkkkk....",
		"................",
		"................",
		"................",
		"................",
	},
	-- Trophy / Ascension
	trophy = compile_sprite {
		"..kkkkkkkkkkkk..",
		".kGgkGggggGkGgk.",
		".kGkGgywwygGkGk.",
		".kGkGgyyyygGkGk.",
		"..kGGggggggGGk..",
		"...kkGggggGkk...",
		".....kGooGk.....",
		"......kGGk......",
		"......kGGk......",
		"....kkGggGkk....",
		"...kGooooooGk...",
		"...kkkkkkkkkk...",
		"................",
		"................",
		"................",
		"................",
	},
	-- Save / Scroll Seal
	save = compile_sprite {
		"..kkkkkkkkkkkk..",
		".kGggggggggggGk.",
		".kGguuuuuuuugGk.",
		".kGguppppppugGk.",
		".kGgupddddpugGk.",
		".kGguppppppugGk.",
		".kGguuuuuuuugGk.",
		".kGgGrrrrrrGgGk.",
		".kGgGrwwwwrGgGk.",
		".kGgGrrrrrrGgGk.",
		".kGooooooooooGk.",
		"..kkkkkkkkkkkk..",
		"................",
		"................",
		"................",
		"................",
	},
	-- Help / Book
	help = compile_sprite {
		"....kkkkkkkk....",
		"..kkGggggggGkk..",
		".kGguuuuuuuugGk.",
		".kGuuwwwwwwuuGk.",
		".kGuwwuuuuwwuGk.",
		".kGuuuuuuuwwuGk.",
		".kGuuuuuwwuuuGk.",
		".kGuuuuwwuuuuGk.",
		".kGuuuuuuuuuuGk.",
		".kGuuuuwwuuuuGk.",
		".kGguuuuuuuugGk.",
		"..kkGooooooGkk..",
		"....kkkkkkkk....",
		"................",
		"................",
		"................",
	},
	-- Fire spell
	spell_fire = compile_sprite {
		".......kk.......",
		"......krrk......",
		".....krark......",
		"....kraaark.....",
		"...kraayyark....",
		"..kraaywwyark...",
		"..kraaywwyark...",
		"..krraayyaark...",
		"..krrrryyrrrk...",
		"...krrrrrrrk....",
		"....kRRRRRk.....",
		".....kkkkk......",
		"................",
		"................",
		"................",
		"................",
	},
	-- Heal spell
	spell_heal = compile_sprite {
		".....kkkkkk.....",
		".....keeeeK.....",
		".....kewwek.....",
		"..kkkkewwekkkk..",
		".keeeeewweeeeek.",
		".kewwwwwwwwwwEk.",
		".kewwwwwwwwwwEk.",
		".keeeeewweEEEek.",
		"..kkkkewwekkkk..",
		".....kewwek.....",
		".....keEEEk.....",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
	},
	-- Shield / Protection spell
	spell_shield = compile_sprite {
		"..kkkkkkkkkkkk..",
		".kGggggggggggGk.",
		".kGgccccccggGGk.",
		".kGgcwwcccggGGk.",
		".kGgcwccccggGGk.",
		".kGgccccccggGGk.",
		"..kGgccccggGGk..",
		"..kGgccccggGGk..",
		"...kGgccggGGk...",
		"....kGgggGGk....",
		".....kGggGk.....",
		"......kGGk......",
		".......kk.......",
		"................",
		"................",
		"................",
	},
	-- Attack / Magic Missile spell
	spell_attack = compile_sprite {
		"...........kkk..",
		"..........kccck.",
		".........kcwwwck",
		"........kcwwcck.",
		".......kcvwcck..",
		"......kcvvvck...",
		"....kkcvvvck....",
		"...kccvvvck.....",
		"..kcvvvvck......",
		".kcvvvck........",
		"kvvvck..........",
		".kkk............",
		"................",
		"................",
		"................",
		"................",
	},
	-- Divination / Detect spell
	spell_div = compile_sprite {
		".......kk.......",
		".....kkggkk.....",
		"...kkggvvggkk...",
		"..kggvvwwvvggk..",
		".kgvvwwccwwvvgk.",
		".kgvvwwkkwwvvgk.",
		".kgvvwwccwwvvgk.",
		"..kggvvwwvvggk..",
		"...kkggvvggkk...",
		".....kkggkk.....",
		".......kk.......",
		"................",
		"................",
		"................",
		"................",
		"................",
	},
	-- Matter / Knock / Dig spell
	spell_matter = compile_sprite {
		".....kkkkkk.....",
		"....kGggggGk....",
		"...kGgbbbbgGk...",
		"..kGgbGggGbgGk..",
		".kGggbGyyGbgGGk.",
		".kGggbGyyGbgGGk.",
		"..kGgbGggGbgGk..",
		"...kGgbbbbgGk...",
		"....kGooooGk....",
		".....kkkkkk.....",
		"................",
		"................",
		"................",
		"................",
		"................",
		"................",
	},
}

-- NetHack oclass byte -> sprite icon key (all 18 item classes from objclass.h).
local OCLASS_ICON <const> = {
	[1]  = "unknown",    -- RANDOM_CLASS
	[2]  = "weapon",     -- WEAPON_CLASS
	[3]  = "armor",      -- ARMOR_CLASS
	[4]  = "ring",       -- RING_CLASS
	[5]  = "amulet",     -- AMULET_CLASS
	[6]  = "tool",       -- TOOL_CLASS
	[7]  = "food",       -- FOOD_CLASS
	[8]  = "potion",     -- POTION_CLASS
	[9]  = "scroll",     -- SCROLL_CLASS
	[10] = "spellbook",  -- SPBOOK_CLASS
	[11] = "wand",       -- WAND_CLASS
	[12] = "coin",       -- COIN_CLASS
	[13] = "gem",        -- GEM_CLASS
	[14] = "rock",       -- ROCK_CLASS
	[15] = "ball",       -- BALL_CLASS
	[16] = "chain",      -- CHAIN_CLASS
	[17] = "venom",      -- VENOM_CLASS
}

local SYM_ICON <const> = {
	[41] = "weapon",     -- ')'
	[91] = "armor",      -- '['
	[61] = "ring",       -- '='
	[34] = "amulet",     -- '"'
	[40] = "tool",       -- '('
	[37] = "food",       -- '%'
	[33] = "potion",     -- '!'
	[63] = "scroll",     -- '?'
	[43] = "spellbook",  -- '+'
	[47] = "wand",       -- '/'
	[36] = "coin",       -- '$'
	[42] = "gem",        -- '*'
	[96] = "rock",       -- '`'
	[48] = "ball",       -- '0'
	[95] = "chain",      -- '_'
	[46] = "venom",      -- '.'
	[94] = "trap",       -- '^'
}

local SCHOOL_ICON <const> = {
	attack = "spell_attack",
	healing = "spell_heal",
	divination = "spell_div",
	enchantment = "spell_shield",
	clerical = "spell_shield",
	escape = "spell",
	matter = "spell_matter",
	[28] = "spell_attack",
	[29] = "spell_heal",
	[30] = "spell_div",
	[31] = "spell_shield",
	[32] = "spell_shield",
	[33] = "spell",
	[34] = "spell_matter",
}

local icons <const> = {}

function icons.oclass_key(oclass, flags)
	if flags then
		if (flags & 4) ~= 0 then return "chest" end
		if (flags & 8) ~= 0 then return "corpse" end
		if (flags & 16) ~= 0 then return "statue" end
	end
	return OCLASS_ICON[oclass] or "tool"
end

function icons.sym_key(ch_byte)
	return SYM_ICON[ch_byte] or "tool"
end

function icons.school_key(school)
	return SCHOOL_ICON[school] or "spell"
end

function icons.pet_key(ch_byte)
	if ch_byte == 100 then return "dog" end    -- 'd'
	if ch_byte == 117 then return "horse" end  -- 'u'
	return "pet"                                -- 'f' or other pet
end

-- Draw a full-color 16x16 sprite geometrically centered inside (x, y, w, h).
-- `scale` defaults to integer pixel scale 1 (16px) or 2 (32px).
function icons.draw(batch, name, x, y, w, h, scale, dim_alpha)
	local sp <const> = SPRITES[name] or SPRITES.tool
	local s <const> = scale or 1
	local sw <const> = sp.w * s
	local sh <const> = sp.h * s
	local ox <const> = math_floor(x + (w - sw) * 0.5)
	local oy <const> = math_floor(y + (h - sh) * 0.5)
	local runs <const> = sp.runs
	local n <const> = sp.n
	if dim_alpha then
		local amask <const> = (dim_alpha << 24)
		for i = 1, n, 5 do
			local col <const> = (runs[i + 4] & 0x00ffffff) | amask
			batch:add(quad(runs[i + 2] * s, runs[i + 3] * s, col), ox + runs[i] * s, oy + runs[i + 1] * s)
		end
	else
		for i = 1, n, 5 do
			batch:add(quad(runs[i + 2] * s, runs[i + 3] * s, runs[i + 4]), ox + runs[i] * s, oy + runs[i + 1] * s)
		end
	end
end

-- Draw a monochrome mask icon (e.g., close 'x', plus, minus, pause, play, arrows)
-- geometrically pixel-centered inside (x, y, w, h) with optional 1px drop shadow.
function icons.draw_mask(batch, name, x, y, w, h, color, shadow, scale)
	local m <const> = MASKS[name]
	if not m then return end
	local s <const> = scale or 1
	local sw <const> = m.w * s
	local sh <const> = m.h * s
	local ox <const> = math_floor(x + (w - sw) * 0.5)
	local oy <const> = math_floor(y + (h - sh) * 0.5)
	local runs <const> = m.runs
	local n <const> = m.n
	if shadow then
		for i = 1, n, 4 do
			batch:add(quad(runs[i + 2] * s, runs[i + 3] * s, shadow), ox + runs[i] * s, oy + runs[i + 1] * s + s)
		end
	end
	for i = 1, n, 4 do
		batch:add(quad(runs[i + 2] * s, runs[i + 3] * s, color), ox + runs[i] * s, oy + runs[i + 1] * s)
	end
end

return icons
