-- Saved settings for the whole mod
local this = {}

this.id = "Water Adjuster"

-- Hue in degrees, the rest in percent. The colour is how deep water looks at midday.
function this.defaults(kind)
	if kind == "sea" then
		return { hue = 213, saturation = 53, brightness = 27, clarity = 100 }
	end
	return { hue = 169, saturation = 22, brightness = 18, clarity = 100 }
end

function this.copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, v in pairs(value) do
		result[key] = this.copy(v)
	end
	return result
end

-- The built in look. It can be loaded at any time but not saved over.
this.defaultName = "default"
function this.defaultPreset()
	return { sea = this.defaults("sea"), other = this.defaults("other") }
end

local data = mwse.loadConfig(this.id, {
	keybind = { keyCode = tes3.scanCode.F6, isShiftDown = true, isAltDown = false, isControlDown = false },
	presets = {},
	shore = {},
})
data.presets = data.presets or {}
data.presets[this.defaultName] = this.defaultPreset()

local function fill(preset)
	for _, id in ipairs({ "sea", "other" }) do
		preset[id] = preset[id] or {}
		for key, value in pairs(this.defaults(id)) do
			preset[id][key] = preset[id][key] or value
		end
	end
	return preset
end
for _, preset in pairs(data.presets) do
	fill(preset)
end

-- Colours saved before there were presets become a preset of their own
if data.sea or data.other then
	local old = fill({ sea = data.sea, other = data.other })
	local changed = false
	for _, id in ipairs({ "sea", "other" }) do
		for key, value in pairs(this.defaults(id)) do
			changed = changed or old[id][key] ~= value
		end
	end
	if changed then
		data.presets["My water"] = this.copy(old)
		data.activePreset = "My water"
		data.current, data.applied = this.copy(old), this.copy(old)
	end
	data.sea, data.other = nil, nil
end

if not data.presets[data.activePreset] then
	data.activePreset = this.defaultName
end
-- current: what the editor shows. applied: what the shader is using.
data.current = fill(data.current or this.copy(data.presets[data.activePreset]))
data.applied = fill(data.applied or this.copy(data.current))

-- Shore Map used to be a mod of its own: take its settings over, so that it doesn't bake again
data.shore = data.shore or {}
if data.shore.loadOrder == nil then
	local old = mwse.loadConfig("Shore Map") or {}
	for key, value in pairs(old) do
		data.shore[key] = value
	end
	data.shore.loadOrder = data.shore.loadOrder or ""
end
if data.shore.highDetail == nil then data.shore.highDetail = true end
if data.shore.autoBake == nil then data.shore.autoBake = true end

this.data = data

function this.save()
	mwse.saveConfig(this.id, data)
end

return this
