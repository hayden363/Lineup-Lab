--!strict
-- Film colour grade for cutscenes: slightly warm, higher contrast, soft
-- background blur and gentle bloom. Only this player sees it, and it is
-- removed when the cutscene ends. If the game already has its own Lighting
-- effects, they are left alone.

local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local FilmLook = {}

local PREFIX = "Cinematic_"

local GRADE = {
	Brightness = 0.02,
	Contrast = 0.18,
	Saturation = -0.08,
	TintColor = Color3.fromRGB(255, 244, 230),
}

local DEPTH = {
	FarIntensity = 0.35,
	FocusDistance = 18,
	InFocusRadius = 22,
	NearIntensity = 0.15,
}

local BLOOM = {
	Intensity = 0.35,
	Size = 28,
	Threshold = 1.6,
}

local function effect<T>(className: string): T
	local name = PREFIX .. className
	local existing = Lighting:FindFirstChild(name)
	if existing then
		return (existing :: any) :: T
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = Lighting
	return (created :: any) :: T
end

function FilmLook.on(time: number)
	local grade = effect("ColorCorrectionEffect") :: ColorCorrectionEffect
	local depth = effect("DepthOfFieldEffect") :: DepthOfFieldEffect
	local bloom = effect("BloomEffect") :: BloomEffect

	if time <= 0 then
		for key, value in GRADE do
			(grade :: any)[key] = value
		end
		for key, value in DEPTH do
			(depth :: any)[key] = value
		end
		for key, value in BLOOM do
			(bloom :: any)[key] = value
		end
		return
	end

	grade.Contrast, grade.Saturation, grade.Brightness = 0, 0, 0
	grade.TintColor = Color3.new(1, 1, 1)
	depth.FarIntensity, depth.NearIntensity = 0, 0
	depth.FocusDistance, depth.InFocusRadius = DEPTH.FocusDistance, DEPTH.InFocusRadius
	bloom.Intensity, bloom.Size, bloom.Threshold = 0, BLOOM.Size, BLOOM.Threshold

	local info = TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	TweenService:Create(grade, info, GRADE):Play()
	TweenService:Create(depth, info, { FarIntensity = DEPTH.FarIntensity, NearIntensity = DEPTH.NearIntensity }):Play()
	TweenService:Create(bloom, info, { Intensity = BLOOM.Intensity }):Play()
end

-- Keeps the subject sharp and lets the background soften, like a camera
-- operator pulling focus. Called every frame while the camera moves.
function FilmLook.setFocusDistance(distance: number)
	local depth = Lighting:FindFirstChild(PREFIX .. "DepthOfFieldEffect")
	if depth and depth:IsA("DepthOfFieldEffect") then
		depth.FocusDistance = math.clamp(distance, 2, 200)
		depth.InFocusRadius = math.clamp(distance * 0.35, 4, 30)
	end
end

function FilmLook.off(time: number)
	local effects: { Instance } = {}
	for _, child in Lighting:GetChildren() do
		if string.sub(child.Name, 1, #PREFIX) == PREFIX then
			table.insert(effects, child)
		end
	end
	if time <= 0 then
		for _, child in effects do
			child:Destroy()
		end
		return
	end

	local info = TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	for _, child in effects do
		-- rename so a new cutscene starting during the fade gets fresh effects
		child.Name = "CinematicFadingOut"
		if child:IsA("ColorCorrectionEffect") then
			TweenService:Create(child, info, {
				Contrast = 0,
				Saturation = 0,
				Brightness = 0,
				TintColor = Color3.new(1, 1, 1),
			}):Play()
		elseif child:IsA("DepthOfFieldEffect") then
			TweenService:Create(child, info, { FarIntensity = 0, NearIntensity = 0 }):Play()
		elseif child:IsA("BloomEffect") then
			TweenService:Create(child, info, { Intensity = 0 }):Play()
		end
	end
	task.delay(time, function()
		for _, child in effects do
			child:Destroy()
		end
	end)
end

return FilmLook
