local bake = require("Shore Map.bake")

local texturePath = "Data Files\\textures\\MGE\\water_NRM.dds"
local backupPath = "Data Files\\textures\\MGE\\water_NRM.original.dds"

local config = mwse.loadConfig("Shore Map", { loadOrder = "" })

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

local function bakeNow()
	local files, loadOrder = pluginFiles()
	local started = os.clock()
	local ok, result = pcall(bake.run, files, texturePath, backupPath)
	if ok then
		config.loadOrder = loadOrder
		mwse.saveConfig("Shore Map", config)
		mwse.log("[Shore Map] baked %dx%d cells from (%d, %d) in %.1f s",
			result.cellsX, result.cellsY, result.originX, result.originY, os.clock() - started)
		tes3.messageBox("Shore map baked: %d x %d cells, about %d units per pixel. Restart Morrowind to see it.",
			result.cellsX, result.cellsY, math.max(result.cellsX * 8192 / 1270, result.cellsY * 8192 / 1524))
	else
		mwse.log("[Shore Map] bake failed: %s", result)
		tes3.messageBox("Shore map bake failed. See MWSE.log.")
	end
end

local function restore()
	local ok, err = pcall(bake.restore, texturePath, backupPath)
	if ok then
		config.loadOrder = ""
		mwse.saveConfig("Shore Map", config)
		tes3.messageBox("Original water texture restored. Restart Morrowind.")
	else
		mwse.log("[Shore Map] restore failed: %s", err)
		tes3.messageBox("Restore failed. See MWSE.log.")
	end
end

event.register(tes3.event.loaded, function()
	local _, loadOrder = pluginFiles()
	if config.loadOrder ~= "" and config.loadOrder ~= loadOrder then
		tes3.messageBox("Your load order changed. Rebake the shore map in Mod Config.")
	end
end)

event.register(tes3.event.modConfigReady, function()
	local template = mwse.mcm.createTemplate({ name = "Shore Map" })
	local page = template:createPage({ label = "Shore Map" })
	page:createButton({ label = "Bake the map from the current load order (takes a while)", buttonText = "Bake", callback = bakeNow })
	page:createButton({ label = "Restore the original water texture", buttonText = "Restore", callback = restore })
	template:register()
end)
