-- Named water presets, kept in MWSE/config/Water Adjuster.json
local config = require("tew.Water Adjuster.config")

local this = {}
local data = config.data

function this.names()
	local names = {}
	for name in pairs(data.presets) do
		table.insert(names, name)
	end
	table.sort(names)
	return names
end

-- Puts a preset in the editor
function this.load(name)
	data.activePreset = name
	data.current = config.copy(data.presets[name])
	config.save()
end

-- Saves the editor's values over the active preset
function this.save()
	if data.activePreset == config.defaultName then
		return "The default preset can't be changed. Use Save as new."
	end
	data.presets[data.activePreset] = config.copy(data.current)
	config.save()
	return data.activePreset .. " saved."
end

function this.saveAsNew()
	local n, name = 0, nil
	repeat
		n = n + 1
		name = "New preset " .. n
	until not data.presets[name]
	data.presets[name] = config.copy(data.current)
	data.activePreset = name
	config.save()
	return name .. " saved."
end

function this.rename(newName)
	local oldName = data.activePreset
	if oldName == config.defaultName then
		return "The default preset can't be renamed."
	end
	if newName == "" or newName == oldName then return nil end
	if data.presets[newName] then
		return "There is already a preset called " .. newName .. "."
	end
	data.presets[newName], data.presets[oldName] = data.presets[oldName], nil
	data.activePreset = newName
	config.save()
	return nil
end

-- Deletes the active preset and goes back to the default
function this.delete()
	if data.activePreset == config.defaultName then
		return "The default preset can't be deleted."
	end
	local name = data.activePreset
	data.presets[name] = nil
	this.load(config.defaultName)
	return name .. " deleted."
end

return this
