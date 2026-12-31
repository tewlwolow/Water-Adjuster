-- Colour conversion shared by the editor and the shader settings
local this = {}

-- Hue in degrees, saturation and value from 0 to 1
function this.toRGB(h, s, v)
	local function channel(n)
		local k = (n + h / 60) % 6
		return v - v * s * math.max(0, math.min(k, 4 - k, 1))
	end
	return channel(5), channel(3), channel(1)
end

-- A saved water colour as red, green, blue
function this.of(c)
	return this.toRGB(c.hue, c.saturation / 100, c.brightness / 100)
end

return this
