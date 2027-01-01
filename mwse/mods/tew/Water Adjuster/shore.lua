-- Keeps the shore map, which the water shader reads, up to date
local ffi = require("ffi")
local bit = require("bit")
local bake = require("tew.Water Adjuster.bake")
local config = require("tew.Water Adjuster.config")

local this = {}
local settings = config.data.shore

local texturePath = "Data Files\\textures\\MGE\\water_NRM.dds"
local backupPath = "Data Files\\textures\\MGE\\water_NRM.original.dds"
-- Written by distant land generation, which MGE XE reruns when the game files or load order change
local terrainPath = "Data Files\\distantland\\terrain.bin"

-- Message waiting for a moment when the game can show a box
local notice

local function pluginFiles()
	local files, names = {}, {}
	for _, mod in ipairs(tes3.dataHandler.nonDynamicData.activeMods) do
		local name = mod.filename
		local ext = name:lower():sub(-4)
		if ext == ".esm" or ext == ".esp" then
			table.insert(files, "Data Files\\" .. name)
			table.insert(names, name:lower())
		end
	end
	return files, table.concat(names, "|")
end

-- Everything that makes a baked map out of date when it changes
local function stamp(loadOrder)
	return string.format("%s|v4|%s", loadOrder, tostring(settings.highDetail))
end

-- Hash of a whole file, or nil if it can't be read
local function hashFile(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local hash, size = 0, 0
	while true do
		local chunk = f:read(1048576)
		if not chunk then break end
		size = size + #chunk
		local words = ffi.cast("const int32_t*", chunk)
		for i = 0, math.floor(#chunk / 4) - 1 do
			hash = bit.tobit(hash * 31 + words[i])
		end
		for i = #chunk - #chunk % 4 + 1, #chunk do
			hash = bit.tobit(hash * 31 + chunk:byte(i))
		end
	end
	f:close()
	return string.format("%d:%s", size, bit.tohex(hash))
end

-- Signature of the distant terrain: its size and contents. It is only hashed again when the
-- file's size or date has moved, so checking on every load costs nothing.
local function landSignature()
	local info = lfs.attributes(terrainPath)
	if not info then return nil end
	local file = string.format("%d:%d", info.size, info.modification)
	if settings.landFile == file and settings.landScanned then
		return settings.landScanned
	end
	local hash = hashFile(terrainPath)
	if hash then
		settings.landFile, settings.landScanned = file, hash
		config.save()
	end
	return hash
end

-- A box that stays until it is answered
function this.showNotice()
	if not notice then return end
	local message = notice
	notice = nil
	tes3ui.showMessageMenu({
		header = "Shore Map",
		message = message,
		-- Stay in the main menu or MCM if that's where we are
		leaveMenuMode = not tes3ui.menuMode(),
		buttons = {
			{ text = "OK" },
			{ text = "Quit Morrowind", callback = function() os.exit() end },
		},
	})
end

function this.showNoticeSoon()
	timer.delayOneFrame(this.showNotice, timer.real)
end

function this.bakeNow()
	local files, loadOrder = pluginFiles()
	local land = landSignature()
	local before = hashFile(texturePath)
	local started = os.clock()
	local ok, result = pcall(bake.run, files, texturePath, backupPath, settings.highDetail)
	if ok then
		settings.loadOrder = stamp(loadOrder)
		settings.land = land or settings.land
		config.save()
		mwse.log("[Shore Map] baked %dx%d cells from (%d, %d) in %.1f s",
			result.cellsX, result.cellsY, result.originX, result.originY, os.clock() - started)
		mwse.log("[Shore Map] %d x %d units per pixel", result.unitsX, result.unitsY)
		-- Distant land can be regenerated without the coastline moving
		if hashFile(texturePath) == before then
			mwse.log("[Shore Map] the map is unchanged, no restart needed")
			return false
		end
		notice = "The shore map has been updated.\n\nRestart Morrowind to apply it."
	else
		mwse.log("[Shore Map] bake failed: %s", result)
		notice = "The shore map could not be updated. See MWSE.log."
	end
	return true
end

-- Bakes if the map is missing, or the load order or distant land has changed since it was made
function this.check()
	local _, loadOrder = pluginFiles()
	local baked = bake.isBaked(texturePath)
	local current = baked and settings.loadOrder == stamp(loadOrder)
	local land = landSignature()
	if current and land and land ~= settings.land then
		if settings.land then
			current = false
		else
			-- A map from before distant land was tracked: take it as matching
			settings.land = land
			config.save()
		end
	end
	if settings.autoBake and not current then
		mwse.log("[Shore Map] map is %s, baking", baked and "out of date" or "missing")
		this.bakeNow()
	end
end

function this.restore()
	local ok, err = pcall(bake.restore, texturePath, backupPath)
	if ok then
		settings.loadOrder = ""
		settings.autoBake = false
		config.save()
		tes3.messageBox("Original water texture restored and automatic baking turned off. Restart Morrowind.")
	else
		mwse.log("[Shore Map] restore failed: %s", err)
		tes3.messageBox("Restore failed. See MWSE.log.")
	end
end

return this
