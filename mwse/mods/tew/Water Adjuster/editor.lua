-- The in-game water editor window
local config = require("tew.Water Adjuster.config")
local colour = require("tew.Water Adjuster.colour")
local shader = require("tew.Water Adjuster.shader")
local presets = require("tew.Water Adjuster.presets")

local this = {}

local kinds = { { id = "sea", title = "Sea" }, { id = "other", title = "Lakes, rivers and swamps" } }
local channels = {
	{ id = "hue", title = "Hue", max = 360 },
	{ id = "saturation", title = "Saturation", max = 100 },
	{ id = "brightness", title = "Brightness", max = 100 },
}

local menuId
local tab = "editor"

local function closeMenu()
	local menu = tes3ui.findMenu(menuId)
	if menu then
		tes3ui.acquireTextInput(nil)
		menu:destroy()
		tes3ui.leaveMenuMode()
		config.save()
	end
end

local textures = {}
local pixels = {}

-- Paints the three gradient bars: each shows what moving along it does
local function paintBars(kind)
	local c = config.data.current[kind]
	local offset = 0
	for row = 1, 4 do
		for i = 0, 255 do
			local t = i / 255
			local r, g, b
			if row == 1 then
				r, g, b = colour.toRGB(360 * t, 0.7, 0.75) -- dark water colours would hide the hues
			elseif row == 2 then
				r, g, b = colour.toRGB(c.hue, t, 0.6)
			else
				r, g, b = colour.toRGB(c.hue, c.saturation / 100, t)
			end
			pixels[offset + 1], pixels[offset + 2], pixels[offset + 3], pixels[offset + 4] = r, g, b, 1
			offset = offset + 4
		end
	end
	textures[kind].pixelData:setPixelsFloat(pixels)
end

local function createPicker(menu, kind)
	local values = config.data.current[kind.id]

	local heading = menu:createBlock({})
	heading.widthProportional = 1.0
	heading.autoHeight = true
	heading.childAlignY = 0.5
	heading.borderTop = 8
	heading.borderBottom = 4

	local swatch = heading:createRect({ color = { colour.of(values) } })
	swatch.width = 90
	swatch.height = 28
	swatch.borderRight = 10
	local title = heading:createLabel({ text = kind.title })
	title.color = tes3ui.getPalette(tes3.palette.header_color)

	local row = menu:createBlock({})
	row.widthProportional = 1.0
	row.autoHeight = true

	local names = row:createBlock({})
	names.flowDirection = tes3.flowDirection.topToBottom
	names.width = 90
	names.height = 72
	for _, channel in ipairs(channels) do
		local label = names:createLabel({ text = channel.title })
		label.height = 24
	end

	local picker = row:createRect({ color = { 1, 1, 1 } })
	picker.width = 361
	picker.height = 72
	picker.imageScaleX = picker.width / 256
	picker.imageScaleY = picker.height / 3
	picker.texture = textures[kind.id]

	local markers = {}
	for i, channel in ipairs(channels) do
		local marker = picker:createRect({ color = { 1, 1, 1 } })
		marker.width = 2
		marker.height = 10
		marker.absolutePosAlignX = values[channel.id] / channel.max
		marker.absolutePosAlignY = 0.5 * (i - 1)
		marker.consumeMouseEvents = false
		markers[i] = marker
	end

	local function refresh()
		for i, channel in ipairs(channels) do
			markers[i].absolutePosAlignX = values[channel.id] / channel.max
		end
		swatch.color = { colour.of(values) }
		paintBars(kind.id)
		menu:updateLayout()
		picker.imageFilter = false -- only takes effect once the layout exists
	end

	picker:register(tes3.uiEvent.mouseDown, function()
		tes3ui.captureMouseDrag(true)
	end)
	picker:register(tes3.uiEvent.mouseRelease, function()
		tes3ui.captureMouseDrag(false)
	end)
	picker:register(tes3.uiEvent.mouseStillPressed, function(e)
		local x = math.max(0, math.min(1, e.relativeX / picker.width))
		local y = math.max(0, math.min(1, e.relativeY / picker.height))
		local channel = channels[math.min(3, 1 + math.floor(3 * y))]
		values[channel.id] = math.floor(x * channel.max + 0.5)
		refresh()
	end)

	local clarity = menu:createBlock({})
	clarity.widthProportional = 1.0
	clarity.autoHeight = true
	clarity.borderTop = 4
	local label = clarity:createLabel({})
	label.minWidth = 120
	local function show()
		label.text = string.format("Clarity: %d%%", values.clarity)
	end
	show()
	local slider = clarity:createSlider({ current = values.clarity, min = 0, max = 300, step = 1, jump = 10 })
	slider.widthProportional = 1.0
	slider:register(tes3.uiEvent.partScrollBarChanged, function(e)
		values.clarity = math.max(e.source.widget.current, 10)
		show()
	end)

	refresh()
end

local showTab

local function button(parent, text, onClick)
	parent:createButton({ text = text }):register(tes3.uiEvent.mouseClick, onClick)
end

local function toolbar(parent)
	local block = parent:createBlock({})
	block.widthProportional = 1.0
	block.autoHeight = true
	block.borderTop = 8
	return block
end

local function apply()
	tes3.messageBox(shader.apply(config.data.current))
end

local function editorTab(page)
	for _, kind in ipairs(kinds) do
		createPicker(page, kind)
	end

	local buttons = toolbar(page)
	button(buttons, "Apply", apply)
	button(buttons, "Revert", function()
		presets.load(config.data.activePreset)
		showTab("editor")
		apply()
	end)
	button(buttons, "Save preset", function()
		tes3.messageBox(presets.save())
	end)
	button(buttons, "Save as new", function()
		tes3.messageBox(presets.saveAsNew())
		showTab("editor")
	end)
end

local function presetsTab(page)
	local buttons = toolbar(page)
	local nameBox, nameInput

	button(buttons, "Rename", function()
		if config.data.activePreset == config.defaultName then
			tes3.messageBox("The default preset can't be renamed.")
			return
		end
		nameBox.visible = true
		nameInput.text = config.data.activePreset
		tes3ui.acquireTextInput(nameInput)
		page:getTopLevelMenu():updateLayout()
	end)
	button(buttons, "Delete", function()
		local input = tes3.worldController.inputController
		if not (input:isKeyDown(tes3.scanCode.lShift) or input:isKeyDown(tes3.scanCode.rShift)) then
			tes3.messageBox("Shift-click Delete to confirm.")
			return
		end
		tes3.messageBox(presets.delete())
		showTab("presets")
		apply()
	end)

	nameBox = page:createThinBorder({})
	nameBox.visible = false
	nameBox.widthProportional = 1.0
	nameBox.height = 30
	nameBox.paddingLeft = 4
	nameBox.childAlignY = 0.5
	nameInput = nameBox:createTextInput({})
	nameInput:register(tes3.uiEvent.keyEnter, function()
		local problem = presets.rename((nameInput.text:gsub("|", "")))
		tes3ui.acquireTextInput(nil)
		if problem then
			tes3.messageBox(problem)
		end
		showTab("presets")
	end)

	local list = page:createVerticalScrollPane({})
	list.borderTop = 4
	for _, name in ipairs(presets.names()) do
		local item = list:createTextSelect({ text = name })
		if name == config.data.activePreset then
			item.widget.state = tes3.uiState.active
		end
		item:register(tes3.uiEvent.mouseClick, function()
			presets.load(name)
			showTab("presets")
			apply()
		end)
	end
end

function showTab(name)
	tab = name
	local menu = tes3ui.findMenu(menuId)
	local page = menu:findChild("WaterAdjuster:Page")
	tes3ui.acquireTextInput(nil)
	page:destroyChildren()
	menu:findChild("WaterAdjuster:Active").text = "Active: " .. config.data.activePreset
	if name == "presets" then
		presetsTab(page)
	else
		editorTab(page)
	end
	menu:updateLayout()
end

local function createMenu()
	local menu = tes3ui.createMenu({ id = menuId, dragFrame = true })
	menu.text = "Water Adjuster"
	menu.width = 490
	menu.height = 540
	menu.positionX = menu.maxWidth / 2 - menu.width
	menu.positionY = menu.height / 2

	local top = menu:createBlock({})
	top.widthProportional = 1.0
	top.autoHeight = true
	top.childAlignY = 0.5
	local active = top:createLabel({ id = "WaterAdjuster:Active", text = "" })
	active.minWidth = 230
	button(top, "Presets", function() showTab("presets") end)
	button(top, "Editor", function() showTab("editor") end)
	button(top, "Close", closeMenu)

	local page = menu:createBlock({ id = "WaterAdjuster:Page" })
	page.flowDirection = tes3.flowDirection.topToBottom
	page.widthProportional = 1.0
	page.heightProportional = 1.0

	showTab(tab)
end

local function onKeyDown(e)
	local key = config.data.keybind
	if e.keyCode ~= key.keyCode or e.isShiftDown ~= key.isShiftDown
		or e.isAltDown ~= key.isAltDown or e.isControlDown ~= key.isControlDown then
		return
	end
	if tes3ui.findMenu(menuId) then
		closeMenu()
	elseif not tes3ui.menuMode() then
		createMenu()
		tes3ui.enterMenuMode(menuId)
	end
end

-- Needs the game's UI, so call it once initialized
function this.init()
	menuId = tes3ui.registerID("WaterAdjuster:Menu")
	for _, kind in ipairs(kinds) do
		textures[kind.id] = niPixelData.new(256, 4):createSourceTexture()
		textures[kind.id].isStatic = false
	end
	for i = 1, 256 * 4 * 4 do
		pixels[i] = 0
	end
	event.register(tes3.event.keyDown, onKeyDown)
end

return this
