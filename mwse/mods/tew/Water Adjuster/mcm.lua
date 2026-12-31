local config = require("tew.Water Adjuster.config")
local shore = require("tew.Water Adjuster.shore")

local function register()
	local template = mwse.mcm.createTemplate({ name = config.id })
	template:saveOnClose(config.id, config.data)

	local page = template:createPage({ label = "Settings" })
	page:createInfo({ text = "Press the key below while playing to open the water editor." })
	page:createKeyBinder({
		label = "Open the water editor",
		allowCombinations = true,
		variable = mwse.mcm.createTableVariable({ id = "keybind", table = config.data }),
	})

	local map = template:createPage({ label = "Shore Map" })
	map:createInfo({ text = "The shore map tells the water where the coast is. A new one takes effect after a restart." })
	map:createYesNoButton({
		label = "High detail map (finer coastlines, uses about 35 MB more memory)",
		variable = mwse.mcm.createTableVariable({ id = "highDetail", table = config.data.shore }),
	})
	map:createYesNoButton({
		label = "Bake at startup when the map is missing, or the load order or distant land changed",
		variable = mwse.mcm.createTableVariable({ id = "autoBake", table = config.data.shore }),
	})
	map:createButton({ label = "Bake the map from the current load order (takes a while)", buttonText = "Bake", callback = function()
		if shore.bakeNow() then
			shore.showNotice()
		else
			tes3.messageBox("The shore map is already up to date.")
		end
	end })
	map:createButton({ label = "Restore the original water texture", buttonText = "Restore", callback = shore.restore })

	template:register()
end

event.register(tes3.event.modConfigReady, register)
