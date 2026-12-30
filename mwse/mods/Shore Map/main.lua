local bake = require("Shore Map.bake")

local texturePath = "Data Files\\textures\\MGE\\water_NRM.dds"
local backupPath = "Data Files\\textures\\MGE\\water_NRM.original.dds"

local config = mwse.loadConfig("Shore Map", { loadOrder = "", highDetail = true, autoBake = true })

-- Shown once a save is loaded, as messages are easy to miss during startup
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

local function bakeNow()
	local files, loadOrder = pluginFiles()
	local started = os.clock()
	local ok, result = pcall(bake.run, files, texturePath, backupPath, config.highDetail)
	if ok then
		config.loadOrder = stamp(loadOrder)
		mwse.saveConfig("Shore Map", config)
		mwse.log("[Shore Map] baked %dx%d cells from (%d, %d) in %.1f s",
			result.cellsX, result.cellsY, result.originX, result.originY, os.clock() - started)
		mwse.log("[Shore Map] %d x %d units per pixel", result.unitsX, result.unitsY)
		notice = string.format("Shore map baked: %d x %d units per pixel. Restart Morrowind to see it.", result.unitsX, result.unitsY)
		tes3.messageBox(notice)
	else
		mwse.log("[Shore Map] bake failed: %s", result)
		notice = "Shore map bake failed. See MWSE.log."
		tes3.messageBox(notice)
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
event.register(tes3.event.initialized, function()
	local _, loadOrder = pluginFiles()
	local baked = bake.isBaked(texturePath)
	local current = baked and config.loadOrder == stamp(loadOrder)
	mwse.log("[Shore Map] map at launch: %s", current and "present" or baked and "out of date" or "missing")
	if config.autoBake and not current then
		bakeNow()
	end
end)

event.register(tes3.event.loaded, function()
	if notice then
		tes3.messageBox(notice)
		notice = nil
	end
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
		label = "Bake at startup when the map is missing or the load order changed",
		variable = mwse.mcm.createTableVariable({ id = "autoBake", table = config }),
		callback = function() mwse.saveConfig("Shore Map", config) end,
	})
	page:createButton({ label = "Bake the map from the current load order (takes a while)", buttonText = "Bake", callback = bakeNow })
	page:createButton({ label = "Restore the original water texture", buttonText = "Restore", callback = restore })
	template:register()
end)
