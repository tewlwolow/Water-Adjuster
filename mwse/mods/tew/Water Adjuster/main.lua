--[[
    Water Adjuster: in-game water colour and clarity, and the shore map the water shader uses.
]]

local shader = require("tew.Water Adjuster.shader")
local shore = require("tew.Water Adjuster.shore")
local editor = require("tew.Water Adjuster.editor")
require("tew.Water Adjuster.mcm")

event.register(tes3.event.initialized, function()
	editor.init()
	shader.restore()
	-- MGE XE has already loaded the map by now, so a bake here shows from the next launch
	shore.check()
end)

-- The main menu appears after initialization, and can hold a message box
event.register(tes3.event.uiActivated, shore.showNoticeSoon, { filter = "MenuOptions" })

-- Checked again with a game loaded, in case distant land was still being generated at startup
event.register(tes3.event.loaded, function()
	shore.check()
	shore.showNoticeSoon()
end)
