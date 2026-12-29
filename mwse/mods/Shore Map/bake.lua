-- Bakes a shore distance map into the alpha channel of MGE XE's water_NRM.dds.
-- Terrain heights are read straight from the LAND records of the given plugins.
local ffi = require("ffi")
local bit = require("bit")

local bake = {}

local CELL = 8192
local TILE, COLS, ROWS = 256, 5, 6
local MAP_W, MAP_H = COLS * (TILE - 2), ROWS * (TILE - 2)
local SLICES, HEADER = 32, 128
local MARGIN = 2 -- cells of open sea added around the land

bake.riverRadius = 1200 -- water narrower than twice this counts as river or inlet

local convert = ffi.new("union { uint8_t b[4]; uint32_t u; int32_t i; float f; }")
local function word(s, at)
	ffi.copy(convert.b, s:sub(at, at + 3), 4)
	return convert
end

-- Later plugins override earlier ones, as in game
local function readLand(files)
	local lands = {}
	for _, path in ipairs(files) do
		local f = io.open(path, "rb")
		if f then
			while true do
				local head = f:read(16)
				if not head or #head < 16 then break end
				local size = word(head, 5).u
				if head:sub(1, 4) == "LAND" then
					local body = f:read(size)
					local at, x, y, heights = 1, nil, nil, nil
					while at + 7 <= #body do
						local tag, len = body:sub(at, at + 3), word(body, at + 4).u
						if tag == "INTV" then
							x = word(body, at + 8).i
							y = word(body, at + 12).i
						elseif tag == "VHGT" then
							heights = body:sub(at + 8, at + 8 + len - 1)
						end
						at = at + 8 + len
					end
					if x then
						lands[x .. "," .. y] = { x = x, y = y, vhgt = heights }
					end
				else
					f:seek("cur", size)
				end
			end
			f:close()
		end
	end
	return lands
end

-- Which points of a cell stand above sea level, from the delta encoded VHGT data.
-- Every second vertex is kept (256 units), so large load orders fit in memory.
-- Returns nil for a cell that is entirely under water.
local function decode(vhgt)
	local out = ffi.new("uint8_t[?]", 33 * 33)
	local above = false
	local rowStart = word(vhgt, 1).f
	for y = 0, 64 do
		local value = 0
		for x = 0, 64 do
			local d = vhgt:byte(5 + y * 65 + x)
			if d > 127 then d = d - 256 end
			if x == 0 then
				rowStart = rowStart + d
				value = rowStart
			else
				value = value + d
			end
			if value >= 0 and x % 2 == 0 and y % 2 == 0 then
				out[y / 2 * 33 + x / 2] = 1
				above = true
			end
		end
	end
	if above then return out end
end

-- Distance in world units from every pixel to the nearest pixel where seed is set
local function distanceTo(seed, sx, sy)
	local W, H = MAP_W, MAP_H
	local d = ffi.new("float[?]", W * H)
	for i = 0, W * H - 1 do d[i] = seed[i] ~= 0 and 0 or 1e9 end
	local diag = math.sqrt(sx * sx + sy * sy)
	local function relax(i, j, dir)
		local k = j * W + i
		local v = d[k]
		local pi, pj = i - dir, j - dir
		if pi >= 0 and pi < W and d[k - dir] + sx < v then v = d[k - dir] + sx end
		if pj >= 0 and pj < H then
			local up = k - dir * W
			if d[up] + sy < v then v = d[up] + sy end
			if pi >= 0 and pi < W and d[up - dir] + diag < v then v = d[up - dir] + diag end
			local ni = i + dir
			if ni >= 0 and ni < W and d[up + dir] + diag < v then v = d[up + dir] + diag end
		end
		d[k] = v
	end
	for j = 0, H - 1 do for i = 0, W - 1 do relax(i, j, 1) end end
	for j = H - 1, 0, -1 do for i = W - 1, 0, -1 do relax(i, j, -1) end end
	return d
end

-- Returns the alpha map and its placement
function bake.buildMap(files)
	local lands = readLand(files)
	local minX, minY, maxX, maxY
	for _, l in pairs(lands) do
		-- Only cells with something above sea level affect the extent
		if l.vhgt then
			l.mask = decode(l.vhgt)
			l.vhgt = nil
			if l.mask then
				minX, maxX = math.min(minX or l.x, l.x), math.max(maxX or l.x, l.x)
				minY, maxY = math.min(minY or l.y, l.y), math.max(maxY or l.y, l.y)
			end
		end
	end
	assert(minX, "No land found in the given plugins")

	local originX, originY = minX - MARGIN, minY - MARGIN
	local cellsX, cellsY = maxX - minX + 1 + 2 * MARGIN, maxY - minY + 1 + 2 * MARGIN
	assert(originX >= -32768 and originY >= -32768 and cellsX <= 65535 and cellsY <= 65535, "Land area is too large for the map")

	local W, H = MAP_W, MAP_H
	local sx, sy = cellsX * CELL / W, cellsY * CELL / H

	local land = ffi.new("uint8_t[?]", W * H)
	for j = 0, H - 1 do
		local wy = originY * CELL + (j + 0.5) * sy
		local cy = math.floor(wy / CELL)
		local vy = math.floor((wy - cy * CELL) / 256 + 0.5)
		for i = 0, W - 1 do
			local wx = originX * CELL + (i + 0.5) * sx
			local cx = math.floor(wx / CELL)
			local l = lands[cx .. "," .. cy]
			if l and l.mask then
				local vx = math.floor((wx - cx * CELL) / 256 + 0.5)
				land[j * W + i] = l.mask[vy * 33 + vx]
			end
		end
	end

	-- Open sea: water wider than a river that connects to the edge of the map
	local toLand = distanceTo(land, sx, sy)
	local core = ffi.new("uint8_t[?]", W * H)
	local stack, top = ffi.new("int32_t[?]", W * H), 0
	local function push(i, j)
		if i < 0 or j < 0 or i >= W or j >= H then return end
		local k = j * W + i
		if core[k] == 0 and toLand[k] > bake.riverRadius then
			core[k] = 1
			stack[top] = k
			top = top + 1
		end
	end
	for i = 0, W - 1 do push(i, 0) push(i, H - 1) end
	for j = 0, H - 1 do push(0, j) push(W - 1, j) end
	while top > 0 do
		top = top - 1
		local k = stack[top]
		local i, j = k % W, math.floor(k / W)
		push(i - 1, j) push(i + 1, j) push(i, j - 1) push(i, j + 1)
	end

	-- Grow the core back out to the coast it was trimmed from
	local toCore = distanceTo(core, sx, sy)
	local reach = bake.riverRadius + math.max(sx, sy)

	local map = ffi.new("uint8_t[?]", W * H)
	for k = 0, W * H - 1 do
		if land[k] == 0 and toCore[k] <= reach then
			local coast = math.max(0, toLand[k] - 0.5 * math.min(sx, sy))
			map[k] = 32 + math.floor(math.min(223, coast / 40) + 0.5)
		end
	end

	-- Smooth the wave fronts
	for _ = 1, 2 do
		local copy = ffi.new("uint8_t[?]", W * H)
		ffi.copy(copy, map, W * H)
		for j = 1, H - 2 do
			for i = 1, W - 2 do
				local k = j * W + i
				if copy[k] > 32 then
					local sum, n = 0, 0
					for dj = -1, 1 do
						for di = -1, 1 do
							local v = copy[k + dj * W + di]
							if v >= 32 then sum, n = sum + v, n + 1 end
						end
					end
					map[k] = math.floor(sum / n + 0.5)
				end
			end
		end
	end

	-- Carry the coast value two pixels onto land, so filtering stays clean at the waterline
	for _ = 1, 2 do
		local copy = ffi.new("uint8_t[?]", W * H)
		ffi.copy(copy, map, W * H)
		for j = 1, H - 2 do
			for i = 1, W - 2 do
				local k = j * W + i
				if land[k] == 1 and copy[k] == 0
					and (copy[k - 1] > 0 or copy[k + 1] > 0 or copy[k - W] > 0 or copy[k + W] > 0) then
					map[k] = 32
				end
			end
		end
	end

	return map, { originX = originX, originY = originY, cellsX = cellsX, cellsY = cellsY }
end

local function readFile(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read("*a")
	f:close()
	return data
end

local function writeFile(path, data)
	local f = assert(io.open(path, "wb"))
	assert(f:write(data))
	f:close()
end

local function checkTexture(data)
	assert(data and data:sub(1, 4) == "DDS ", "water_NRM.dds is missing or not a DDS file")
	assert(word(data, 13).u == TILE and word(data, 17).u == TILE and word(data, 25).u == SLICES
		and word(data, 89).u == 32 and #data >= HEADER + TILE * TILE * SLICES * 4,
		"water_NRM.dds is not the standard 256x256x32 uncompressed texture")
end

function bake.run(files, texturePath, backupPath)
	local data = readFile(texturePath)
	checkTexture(data)
	if not readFile(backupPath) then
		writeFile(backupPath, data)
	end

	local map, place = bake.buildMap(files)

	local pixels = ffi.new("uint8_t[?]", #data)
	ffi.copy(pixels, data, #data)
	local function setAlpha(x, y, slice, value)
		pixels[HEADER + ((slice * TILE + y) * TILE + x) * 4 + 3] = value
	end

	for slice = 0, COLS * ROWS - 1 do
		local tx, ty = slice % COLS, math.floor(slice / COLS)
		for y = 0, TILE - 1 do
			local j = math.min(math.max(ty * (TILE - 2) + y - 1, 0), MAP_H - 1)
			for x = 0, TILE - 1 do
				local i = math.min(math.max(tx * (TILE - 2) + x - 1, 0), MAP_W - 1)
				setAlpha(x, y, slice, map[j * MAP_W + i])
			end
		end
	end

	-- Placement, read back by the shaders from the last slice
	local header = { 173, 83 }
	for _, value in ipairs({ place.originX + 32768, place.originY + 32768, place.cellsX, place.cellsY }) do
		table.insert(header, value % 256)
		table.insert(header, math.floor(value / 256))
	end
	for x, value in ipairs(header) do
		setAlpha(x - 1, 0, SLICES - 1, value)
	end

	writeFile(texturePath, ffi.string(pixels, #data))
	return place
end

function bake.restore(texturePath, backupPath)
	local data = readFile(backupPath)
	checkTexture(data)
	writeFile(texturePath, data)
end

return bake
