local bake = require("Shore Map.bake")
local ffi = require("ffi")
local bit = require("bit")

local texturePath = "Data Files\\textures\\MGE\\water_NRM.dds"
local backupPath = "Data Files\\textures\\MGE\\water_NRM.original.dds"
-- Written by distant land generation, which MGE XE reruns when the game files or load order change
local terrainPath = "Data Files\\distantland\\terrain.bin"

local config = mwse.loadConfig("Shore Map", { loadOrder = "", highDetail = true, autoBake = true })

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
	return string.format("%s|v3|%s", loadOrder, tostring(config.highDetail))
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
	if config.landFile == file and config.landScanned then
		return config.landScanned
	end
	local hash = hashFile(terrainPath)
	if hash then
		config.landFile, config.landScanned = file, hash
		mwse.saveConfig("Shore Map", config)
	end
	return hash
end

-- A box that stays until it is answered
local function showNotice()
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

local function showNoticeSoon()
	timer.delayOneFrame(showNotice, timer.real)
end

local function bakeNow()
	local files, loadOrder = pluginFiles()
	local land = landSignature()
	local before = hashFile(texturePath)
	local started = os.clock()
	local ok, result = pcall(bake.run, files, texturePath, backupPath, config.highDetail)
	if ok then
		config.loadOrder = stamp(loadOrder)
		config.land = land or config.land
		mwse.saveConfig("Shore Map", config)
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
local function check()
	local _, loadOrder = pluginFiles()
	local baked = bake.isBaked(texturePath)
	local current = baked and config.loadOrder == stamp(loadOrder)
	local land = landSignature()
	if current and land and land ~= config.land then
		if config.land then
			current = false
		else
			-- A map from before distant land was tracked: take it as matching
			config.land = land
			mwse.saveConfig("Shore Map", config)
		end
	end
	if config.autoBake and not current then
		mwse.log("[Shore Map] map is %s, baking", baked and "out of date" or "missing")
		bakeNow()
	end
end

local function restore()
	local ok, err = pcall(bake.restore, texturePath, backupPath)
	if ok then
		config.loadOrder = ""
		config.autoBake = false
		mwse.saveConfig("Shore Map", config)
		tes3.messageBox("Original water texture restored and automatic baking turned off. Restart Morrowind.")
	else
		mwse.log("[Shore Map] restore failed: %s", err)
		tes3.messageBox("Restore failed. See MWSE.log.")
	end
end

-- MGE XE has already loaded the texture by now, so a bake here shows from the next launch
event.register(tes3.event.initialized, check)

-- The main menu appears after initialization, and can hold a message box
event.register(tes3.event.uiActivated, showNoticeSoon, { filter = "MenuOptions" })

-- Checked again with a game loaded, in case distant land was still being generated at startup
event.register(tes3.event.loaded, function()
	check()
	showNoticeSoon()
end)

event.register(tes3.event.modConfigReady, function()
	local template = mwse.mcm.createTemplate({ name = "Shore Map" })
	local page = template:createPage({ label = "Shore Map" })
	page:createYesNoButton({
		label = "High detail map (finer coastlines, uses about 35 MB more memory)",
		variable = mwse.mcm.createTableVariable({ id = "highDetail", table = config }),
		callback = function() mwse.saveConfig("Shore Map", config) end,
	})
	page:createYesNoButton({
		label = "Bake at startup when the map is missing, or the load order or distant land changed",
		variable = mwse.mcm.createTableVariable({ id = "autoBake", table = config }),
		callback = function() mwse.saveConfig("Shore Map", config) end,
	})
	page:createButton({ label = "Bake the map from the current load order (takes a while)", buttonText = "Bake", callback = function()
		if bakeNow() then
			showNotice()
		else
			tes3.messageBox("The shore map is already up to date.")
		end
	end })
	page:createButton({ label = "Restore the original water texture", buttonText = "Restore", callback = restore })
	template:register()
end)
