--!strict
-- Film colour grade for cutscenes: a colour grade per scene, soft background
-- blur that follows the subject like a focus puller, and gentle bloom. Only
-- this player sees it, and it is removed when the cutscene ends. If the game
-- already has its own Lighting effects, they are left alone.
--
-- Grades (pick one with { kind = "Look", grade = "Night" }):
--   Warm      the default: slightly warm, a little more contrast
--   Night     cool blue stadium night
--   Tunnel    darker and warmer, like the lamps under the stands
--   Electric  punchy and saturated, for kickoff
--   Gold      warm and bright, for celebrations
--
-- On low graphics settings only the colour grade is used (no blur or bloom).

local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local Quality = require(script.Parent.Quality)

local FilmLook = {}

local PREFIX = "Cinematic_"
-- how quickly focus catches up with the subject (higher = snappier pulls)
local FOCUS_SPEED = 5

type Grade = {
	brightness: number,
	contrast: number,
	saturation: number,
	tint: Color3,
	bloom: number, -- bloom intensity
	blur: number, -- background blur (DepthOfField far intensity)
}

local GRADES: { [string]: Grade } = {
	Warm = {
		brightness = 0.02,
		contrast = 0.18,
		saturation = -0.08,
		tint = Color3.fromRGB(255, 244, 230),
		bloom = 0.35,
		blur = 0.35,
	},
	Night = {
		brightness = -0.01,
		contrast = 0.22,
		saturation = -0.12,
		tint = Color3.fromRGB(226, 236, 255),
		bloom = 0.45,
		blur = 0.3,
	},
	Tunnel = {
		brightness = -0.04,
		contrast = 0.28,
		saturation = -0.18,
		tint = Color3.fromRGB(255, 232, 206),
		bloom = 0.55,
		blur = 0.45,
	},
	Electric = {
		brightness = 0.02,
		contrast = 0.24,
		saturation = 0.12,
		tint = Color3.fromRGB(240, 246, 255),
		bloom = 0.4,
		blur = 0.3,
	},
	Gold = {
		brightness = 0.04,
		contrast = 0.2,
		saturation = 0.08,
		tint = Color3.fromRGB(255, 238, 206),
		bloom = 0.55,
		blur = 0.32,
	},
}

local NEAR_BLUR = 0.12
local START_FOCUS = 18
local START_RADIUS = 22
local BLOOM_SIZE = 28
local BLOOM_THRESHOLD = 1.6

local currentFocus: number? = nil
local lastFocusClock = 0

local function gradeOf(name: string?): Grade
	return GRADES[name or "Warm"] or GRADES.Warm
end

local function existing(className: string): Instance?
	return Lighting:FindFirstChild(PREFIX .. className)
end

local function effect<T>(className: string): T
	local found = existing(className)
	if found then
		return (found :: any) :: T
	end
	local created = Instance.new(className)
	created.Name = PREFIX .. className
	created.Parent = Lighting
	return (created :: any) :: T
end

-- Tweens the effects to `grade` (or sets them right away when time is 0).
local function apply(grade: Grade, time: number)
	local info = TweenInfo.new(math.max(time, 0), Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	local function to(instance: Instance?, goal: { [string]: any })
		if not instance then
			return
		end
		if time <= 0 then
			for key, value in goal do
				(instance :: any)[key] = value
			end
		else
			TweenService:Create(instance, info, goal):Play()
		end
	end
	to(existing("ColorCorrectionEffect"), {
		Brightness = grade.brightness,
		Contrast = grade.contrast,
		Saturation = grade.saturation,
		TintColor = grade.tint,
	})
	to(existing("DepthOfFieldEffect"), { FarIntensity = grade.blur, NearIntensity = NEAR_BLUR })
	to(existing("BloomEffect"), { Intensity = grade.bloom })
end

function FilmLook.on(time: number, gradeName: string?)
	local grade = gradeOf(gradeName)
	local low = Quality.lowGraphics()
	currentFocus = nil

	local correction = effect("ColorCorrectionEffect") :: ColorCorrectionEffect
	local depth: DepthOfFieldEffect? = nil
	local bloom: BloomEffect? = nil
	if not low then
		depth = effect("DepthOfFieldEffect") :: DepthOfFieldEffect
		bloom = effect("BloomEffect") :: BloomEffect
	end

	if time > 0 then
		-- start from neutral so the look fades in
		correction.Contrast, correction.Saturation, correction.Brightness = 0, 0, 0
		correction.TintColor = Color3.new(1, 1, 1)
		if depth then
			depth.FarIntensity, depth.NearIntensity = 0, 0
		end
		if bloom then
			bloom.Intensity = 0
		end
	end
	if depth then
		depth.FocusDistance, depth.InFocusRadius = START_FOCUS, START_RADIUS
	end
	if bloom then
		bloom.Size, bloom.Threshold = BLOOM_SIZE, BLOOM_THRESHOLD
	end
	apply(grade, time)
end

-- Changes the grade mid-cutscene (for example darker in the tunnel).
function FilmLook.grade(gradeName: string?, time: number)
	if not existing("ColorCorrectionEffect") then
		FilmLook.on(time, gradeName)
		return
	end
	apply(gradeOf(gradeName), time)
end

-- Keeps the subject sharp and lets the background soften, like a camera
-- operator pulling focus. Called every frame while the camera moves; the
-- focus glides to the new distance instead of jumping, so a cut to a new
-- shot gets a short, natural focus pull.
function FilmLook.setFocusDistance(distance: number)
	local depth = existing("DepthOfFieldEffect")
	if not depth or not depth:IsA("DepthOfFieldEffect") then
		return
	end
	local target = math.clamp(distance, 2, 250)
	local now = os.clock()
	local focus = currentFocus
	if focus == nil or now - lastFocusClock > 0.5 then
		focus = target
	else
		local dt = math.clamp(now - lastFocusClock, 0, 0.1)
		focus += (target - focus) * (1 - math.exp(-dt * FOCUS_SPEED))
	end
	local settled = focus :: number
	currentFocus = settled
	lastFocusClock = now
	depth.FocusDistance = settled
	depth.InFocusRadius = math.clamp(settled * 0.35, 4, 40)
end

function FilmLook.off(time: number)
	currentFocus = nil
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
