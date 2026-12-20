--!strict
-- How much the cutscenes may move and how heavy their effects may be on this
-- device. Read from the player's own settings, never stored.
--
--   Quality.motionScale()  1 normally; 0 when the player has Reduced Motion
--                          on, so handheld shake and zoom kicks are dropped
--   Quality.lowGraphics()  true when the graphics quality is set low (1 to 3
--                          of 10): depth of field and bloom are skipped
--
-- The same low-graphics rule as the Lineup Lab menu (Kit.lowGraphics), kept
-- here so the cinematic system needs nothing from the menu's modules.

local GuiService = game:GetService("GuiService")

local Quality = {}

function Quality.reducedMotion(): boolean
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

function Quality.motionScale(): number
	return if Quality.reducedMotion() then 0 else 1
end

function Quality.lowGraphics(): boolean
	local ok, level = pcall(function()
		-- selene: allow(undefined_variable)
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	if ok and typeof(level) == "EnumItem" and level ~= Enum.SavedQualitySetting.Automatic then
		return level.Value <= 3
	end
	return false
end

return Quality
