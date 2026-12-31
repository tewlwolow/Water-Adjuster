-- MGE XE's water shader takes no values from Lua, so the settings are written to a small shader
-- file that XE Mod Water.fx includes, and MGE XE is asked to reload its shaders.
local config = require("tew.Water Adjuster.config")
local colour = require("tew.Water Adjuster.colour")

local this = {}

local settingsName = "XE Mod Water Settings.fx"
local shaderFolders = { "Data Files\\shaders\\core-mods\\", "Data Files\\shaders\\core\\" }
local kinds = { "sea", "other" }

local function readFile(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local text = f:read("*a")
	f:close()
	return text
end

-- The folder the installed water shader is in, if it is one that reads our settings
local function shaderFolder()
	for _, folder in ipairs(shaderFolders) do
		local text = readFile(folder .. "XE Mod Water.fx")
		if text then
			if text:find(settingsName, 1, true) and text:find("seaColour", 1, true) then
				return folder
			end
			return nil, "XE Mod Water.fx is an older version without Water Adjuster support."
		end
	end
	return nil, "XE Mod Water.fx was not found."
end

local function settingsText(values)
	local lines = {
		"// XE Mod Water Settings.fx",
		"// Written by the Water Adjuster mod when you press Apply. Change settings in game, not here.",
		"",
	}
	for _, id in ipairs(kinds) do
		local c = values[id]
		table.insert(lines, string.format("static const float3 %sColour = float3(%.3f, %.3f, %.3f);",
			id, colour.of(c)))
		table.insert(lines, string.format("static const float %sClarity = %.2f;", id, math.max(c.clarity, 10) / 100))
	end
	return table.concat(lines, "\r\n") .. "\r\n"
end

-- Writes the settings and reloads the shaders if anything changed. Returns a message.
function this.apply(values)
	local folder, problem = shaderFolder()
	if not folder then return problem end
	if not mge.reloadDistantLand then
		return "This version of MWSE can't reload the shaders. Update MWSE."
	end

	local path, text = folder .. settingsName, settingsText(values)
	local previous = readFile(path)
	local function remember()
		config.data.applied = config.copy(values)
		config.save()
	end
	if previous == text then
		remember()
		return "Nothing has changed."
	end

	local f = io.open(path, "wb")
	if not f then
		return "Could not write " .. path
	end
	f:write(text)
	f:close()

	local started = os.clock()
	local ok = mge.reloadDistantLand()
	mwse.log("[Water Adjuster] shader reload %s in %.1f s", ok and "succeeded" or "failed", os.clock() - started)
	if not ok then
		return "The shaders did not reload. See mgeXE.log."
	end
	remember()
	return "Water settings applied."
end

-- Puts the saved settings back if the shader files have been reinstalled since
function this.restore()
	local folder, problem = shaderFolder()
	if not folder then
		mwse.log("[Water Adjuster] %s", problem)
	elseif readFile(folder .. settingsName) ~= settingsText(config.data.applied) then
		mwse.log("[Water Adjuster] restoring saved settings: %s", this.apply(config.data.applied))
	end
end

return this
