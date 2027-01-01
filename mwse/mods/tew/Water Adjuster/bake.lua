-- Bakes a shore distance map into the alpha channel of MGE XE's water_NRM.dds.
-- Terrain heights are read straight from the LAND records of the given plugins.
local ffi = require("ffi")
local bit = require("bit")

local bake = {}

local CELL = 8192
local SOURCE, SLICES, HEADER = 256, 32, 128
local TILES = 15 -- per map: slices 0-14 hold the shore distance, 15-29 the wave distance
-- Set for each bake: tile size in texels, tiles across and down, map size in pixels
local TILE, COLS, ROWS, MAP_W, MAP_H
local MARGIN = 2 -- cells of open sea added around the land

bake.riverRadius = 1200 -- water narrower than twice this counts as river or inlet
bake.isletArea = 4e7    -- land smaller than this (about 6300 x 6300 units) draws no waves
bake.seaBlend = 3000    -- how far sea and inland water fade into each other
bake.swellAngle = 37    -- drift direction of noise and streaks, degrees from east toward north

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

-- Clears patches of land too small to matter to a long swell
local function removeIslets(land, sx, sy)
	local W, H = MAP_W, MAP_H
	local seen = ffi.new("uint8_t[?]", W * H)
	local list = ffi.new("int32_t[?]", W * H)
	local limit = bake.isletArea / (sx * sy)
	for start = 0, W * H - 1 do
		if land[start] == 1 and seen[start] == 0 then
			seen[start] = 1
			list[0] = start
			local count, at = 1, 0
			while at < count do
				local k = list[at]
				at = at + 1
				local i, j = k % W, math.floor(k / W)
				for dj = -1, 1 do
					for di = -1, 1 do
						local x, y = i + di, j + dj
						if x >= 0 and y >= 0 and x < W and y < H then
							local n = y * W + x
							if land[n] == 1 and seen[n] == 0 then
								seen[n] = 1
								list[count] = n
								count = count + 1
							end
						end
					end
				end
			end
			if count < limit then
				for n = 0, count - 1 do land[list[n]] = 0 end
			end
		end
	end
end

-- Signed distance to the coast (negative on land), smoothed more the further out it is so that
-- distant wave fronts are long sweeping curves instead of tracing every inlet
local function waveDistance(land, toLand, sx, sy)
	local W, H = MAP_W, MAP_H
	local sea = ffi.new("uint8_t[?]", W * H)
	for k = 0, W * H - 1 do sea[k] = 1 - land[k] end
	local toSea = distanceTo(sea, sx, sy)

	local D = ffi.new("float[?]", W * H)
	for k = 0, W * H - 1 do D[k] = toLand[k] - toSea[k] end

	local copy = ffi.new("float[?]", W * H)
	for pass = 1, 16 do
		local step = pass <= 8 and 3 or 1
		ffi.copy(copy, D, 4 * W * H)
		for j = step, H - 1 - step do
			for i = step, W - 1 - step do
				local k = j * W + i
				if copy[k] > (pass <= 8 and 5000 or 2000) then
					D[k] = (copy[k] + copy[k - step] + copy[k + step] + copy[k - step * W] + copy[k + step * W]) / 5
				end
			end
		end
	end

	local out = ffi.new("uint8_t[?]", W * H)
	for k = 0, W * H - 1 do
		out[k] = math.floor(math.min(math.max((D[k] + 2000) / 160, 0), 255) + 0.5)
	end
	return out
end

-- Sum of the values within r pixels, along rows then columns
local function boxBlur(v, rx, ry)
	local W, H = MAP_W, MAP_H
	local line = ffi.new("float[?]", math.max(W, H))
	local function pass(first, step, count, r)
		for i = 0, count - 1 do line[i] = v[first + i * step] end
		local sum = 0
		for i = -r, r do sum = sum + line[math.min(math.max(i, 0), count - 1)] end
		for i = 0, count - 1 do
			v[first + i * step] = sum / (2 * r + 1)
			sum = sum + line[math.min(i + r + 1, count - 1)] - line[math.max(i - r, 0)]
		end
	end
	for j = 0, H - 1 do pass(j * W, 1, W, rx) end
	for i = 0, W - 1 do pass(i, W, H, ry) end
end

-- How much of the water around each pixel is open sea, 0 to 1. Land doesn't count either way.
local function seaShare(map, land, sx, sy)
	local W, H = MAP_W, MAP_H
	local sea, water = ffi.new("float[?]", W * H), ffi.new("float[?]", W * H)
	for k = 0, W * H - 1 do
		sea[k] = map[k] >= 32 and land[k] == 0 and 1 or 0
		water[k] = land[k] == 0 and 1 or 0
	end
	-- Three box blurs make a smooth, bell shaped one
	local rx = math.max(1, math.floor(bake.seaBlend / sx / 1.5 + 0.5))
	local ry = math.max(1, math.floor(bake.seaBlend / sy / 1.5 + 0.5))
	for _ = 1, 3 do
		boxBlur(sea, rx, ry)
		boxBlur(water, rx, ry)
	end
	for k = 0, W * H - 1 do
		sea[k] = water[k] > 0.001 and math.min(sea[k] / water[k], 1) or 0
	end
	return sea
end

-- Returns the shore distance map, its placement and the wave distance map
function bake.buildMap(files, tile)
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

	-- Lay the tiles out to suit the shape of the land
	TILE = tile or SOURCE
	COLS = 3
	local function coarsest(cols)
		return math.max(cellsX / cols, cellsY / (TILES / cols))
	end
	if coarsest(5) < coarsest(3) then COLS = 5 end
	ROWS = TILES / COLS
	MAP_W, MAP_H = COLS * (TILE - 2), ROWS * (TILE - 2)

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

	removeIslets(land, sx, sy)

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

	return map, {
		swellAngle = bake.swellAngle,
		originX = originX, originY = originY, cellsX = cellsX, cellsY = cellsY,
		tile = TILE, cols = COLS, width = W, height = H, unitsX = sx, unitsY = sy,
	}, waveDistance(land, toLand, sx, sy), seaShare(map, land, sx, sy)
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
	assert(word(data, 13).u == SOURCE and word(data, 17).u == SOURCE and word(data, 25).u == SLICES
		and word(data, 89).u == 32 and #data >= HEADER + SOURCE * SOURCE * SLICES * 4,
		"water_NRM.dds is not the standard 256x256x32 uncompressed texture")
end

-- The DDS header for a tile x tile x 32 texture. MGE XE builds the mipmaps on load.
local function makeHeader(data, tile)
	local head = ffi.new("uint8_t[?]", HEADER)
	ffi.copy(head, data, HEADER)
	local function put(at, value)
		convert.u = value
		ffi.copy(head + at, convert.b, 4)
	end
	if tile ~= SOURCE then
		put(12, tile) -- height
		put(16, tile) -- width
		put(20, tile * 4) -- pitch
		put(28, 1) -- mip levels stored in the file
	end
	return ffi.string(head, HEADER)
end

-- Copies one slice of the source colours into out, doubling the size if tile is twice the source
local function fillSlice(out, source, slice, tile)
	local base = source + HEADER + slice * SOURCE * SOURCE * 4
	if tile == SOURCE then
		ffi.copy(out, base, SOURCE * SOURCE * 4)
		return
	end
	for y = 0, tile - 1 do
		local v = y / 2 - 0.25
		local y0 = math.floor(v)
		local fy = v - y0
		local row0, row1 = (y0 % SOURCE) * SOURCE, ((y0 + 1) % SOURCE) * SOURCE
		for x = 0, tile - 1 do
			local u = x / 2 - 0.25
			local x0 = math.floor(u)
			local fx = u - x0
			local a, b = x0 % SOURCE, (x0 + 1) % SOURCE
			local at = (y * tile + x) * 4
			for c = 0, 2 do
				local top = base[(row0 + a) * 4 + c] * (1 - fx) + base[(row0 + b) * 4 + c] * fx
				local bottom = base[(row1 + a) * 4 + c] * (1 - fx) + base[(row1 + b) * 4 + c] * fx
				out[at + c] = top * (1 - fy) + bottom * fy + 0.5
			end
		end
	end
end

function bake.run(files, texturePath, backupPath, highDetail)
	-- Always build from the untouched texture, so rebaking never compounds
	local data = readFile(backupPath)
	if not data then
		data = readFile(texturePath)
		checkTexture(data)
		writeFile(backupPath, data)
	end
	checkTexture(data)

	local tile = highDetail and 2 * SOURCE or SOURCE
	local map, place, delay, share = bake.buildMap(files, tile)

	local source = ffi.new("uint8_t[?]", #data)
	ffi.copy(source, data, #data)

	-- Placement, read back by the shaders from the last slice
	local header = { 173, 86 }
	local function put(value)
		table.insert(header, value % 256)
		table.insert(header, math.floor(value / 256))
	end
	put(place.originX + 32768)
	put(place.originY + 32768)
	put(place.cellsX)
	put(place.cellsY)
	table.insert(header, COLS)
	table.insert(header, ROWS)
	table.insert(header, tile / SOURCE)
	put(math.floor((bake.swellAngle % 360) / 360 * 65536 + 0.5) % 65536)
	table.insert(header, 1) -- the sea blend is in slice 30

	-- Written one slice at a time to keep memory use low
	local f = assert(io.open(texturePath, "wb"))
	f:write(makeHeader(data, tile))
	local out = ffi.new("uint8_t[?]", tile * tile * 4)
	for slice = 0, SLICES - 1 do
		fillSlice(out, source, slice, tile)
		if slice < 2 * TILES then
			local field, index = map, slice
			if slice >= TILES then field, index = delay, slice - TILES end
			local tx, ty = index % COLS, math.floor(index / COLS)
			for y = 0, tile - 1 do
				local j = math.min(math.max(ty * (tile - 2) + y - 1, 0), MAP_H - 1)
				for x = 0, tile - 1 do
					local i = math.min(math.max(tx * (tile - 2) + x - 1, 0), MAP_W - 1)
					out[(y * tile + x) * 4 + 3] = field[j * MAP_W + i]
				end
			end
		elseif slice == 2 * TILES then
			-- The sea blend is so smooth that one slice holds the whole map
			local inner = tile - 2
			for y = 0, tile - 1 do
				local v = math.min(math.max(y - 1, 0), inner - 1)
				local j0, j1 = math.floor(v * MAP_H / inner), math.ceil((v + 1) * MAP_H / inner) - 1
				for x = 0, tile - 1 do
					local u = math.min(math.max(x - 1, 0), inner - 1)
					local i0, i1 = math.floor(u * MAP_W / inner), math.ceil((u + 1) * MAP_W / inner) - 1
					local sum = 0
					for j = j0, j1 do
						for i = i0, i1 do sum = sum + share[j * MAP_W + i] end
					end
					out[(y * tile + x) * 4 + 3] = math.floor(255 * sum / ((i1 - i0 + 1) * (j1 - j0 + 1)) + 0.5)
				end
			end
		elseif slice == SLICES - 1 then
			-- Each value fills a block, so the shader reads it the same way at either size
			local block = tile / SOURCE
			for k, value in ipairs(header) do
				for y = 0, block - 1 do
					for x = 0, block - 1 do
						out[(y * tile + (k - 1) * block + x) * 4 + 3] = value
					end
				end
			end
		end
		assert(f:write(ffi.string(out, tile * tile * 4)))
	end
	f:close()
	return place
end

-- True when the texture already carries a shore map. Reads only a few bytes.
function bake.isBaked(texturePath)
	local f = io.open(texturePath, "rb")
	if not f then return false end
	local head = f:read(HEADER)
	local found = false
	if head and #head == HEADER and head:sub(1, 4) == "DDS " then
		local tile = word(head, 17).u
		local block = math.floor(tile / SOURCE)
		f:seek("set", HEADER + (SLICES - 1) * tile * tile * 4)
		local first = f:read(2 * block * 4)
		found = first ~= nil and #first == 2 * block * 4
			and first:byte(4) == 173 and first:byte(block * 4 + 4) == 86
	end
	f:close()
	return found
end

function bake.restore(texturePath, backupPath)
	local data = readFile(backupPath)
	checkTexture(data)
	writeFile(texturePath, data)
end

return bake
