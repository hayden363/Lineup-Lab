--!strict
-- On-field polish that makes players look and feel cooler, built to run on
-- phones. Everything here is local to this client (nothing replicates).
--
--   FieldFX.setBallCarrier(model)        -- team-colour outline + glow ring
--   FieldFX.setControlled(model)         -- your cursor ring + chevron
--   FieldFX.enableSpeedTrails(models)    -- streaks only at top speed
--   FieldFX.burst("BigHit", position)    -- sparks, shockwave, camera shake
--   FieldFX.hotStreak(model, true)       -- flame aura, like a zone ability
--   FieldFX.setQuality("Low")            -- fewer particles, no trails
--   FieldFX.clear()                      -- end of game: remove everything
--
-- Burst rigs are pooled and reused, the outline is one Highlight that is
-- moved between players (cheaper than creating new ones), and every per-player
-- effect is removed when the player's model leaves the game.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.Parent.LineupLab.UI.Theme)
local CinematicGate = require(script.Parent.CinematicGate)

local FieldFX = {}

export type Quality = "Low" | "High"
export type BurstKind = "Juke" | "Catch" | "BigHit" | "Touchdown" | "Interception"

local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local FIRE = "rbxasset://textures/particles/fire_main.dds"

-- NumberRange is a Roblox global that this repo's lint config doesn't list.
-- selene: allow(undefined_variable)
local Range = NumberRange

local MAX_TRAILS = 22
local MAX_STREAKS = 6
local RIG_COUNT = 4
local TRAIL_ON = 0.85 -- share of WalkSpeed that turns a trail on
local TRAIL_OFF = 0.75 -- and off again (a little lower, so it doesn't flicker)
local TRAIL_CHECK = 0.1 -- seconds between speed checks
local BUDGET = { High = 260, Low = 90 } -- most burst particles alive at once
local BUDGET_WINDOW = 1.5

local FLAME = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromHex("#FFE27A")),
	ColorSequenceKeypoint.new(0.45, Color3.fromHex("#FF8A1F")),
	ColorSequenceKeypoint.new(1, Color3.fromHex("#E8261A")),
})
local FLAME_RING = Color3.fromHex("#FF8A1F")
local CONTROLLED = Theme.Color.Text
local TURF_DUST = Color3.fromHex("#C9D2B8")
local FADE_IN = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type BurstConfig = {
	sparks: number,
	dust: number,
	confetti: number,
	ring: number, -- shockwave radius in studs
	ringTime: number,
	shake: number,
	shakeTime: number,
	flash: number,
	pillar: boolean,
	color: Color3,
}

local BURSTS: { [string]: BurstConfig } = {
	Juke = {
		sparks = 10,
		dust = 8,
		confetti = 0,
		ring = 5,
		ringTime = 0.3,
		shake = 0,
		shakeTime = 0,
		flash = 0,
		pillar = false,
		color = Theme.Color.White,
	},
	Catch = {
		sparks = 16,
		dust = 0,
		confetti = 0,
		ring = 4.5,
		ringTime = 0.35,
		shake = 0,
		shakeTime = 0,
		flash = 2,
		pillar = false,
		color = Theme.Color.Accent,
	},
	BigHit = {
		sparks = 26,
		dust = 14,
		confetti = 0,
		ring = 9,
		ringTime = 0.4,
		shake = 0.7,
		shakeTime = 0.35,
		flash = 4,
		pillar = false,
		color = Color3.fromHex("#FFB347"),
	},
	Touchdown = {
		sparks = 30,
		dust = 0,
		confetti = 40,
		ring = 14,
		ringTime = 0.6,
		shake = 0.25,
		shakeTime = 0.3,
		flash = 5,
		pillar = true,
		color = Theme.Color.Accent,
	},
	Interception = {
		sparks = 20,
		dust = 6,
		confetti = 0,
		ring = 8,
		ringTime = 0.45,
		shake = 0.35,
		shakeTime = 0.25,
		flash = 3,
		pillar = true,
		color = Theme.Color.Danger,
	},
}

-- Helpers -------------------------------------------------------------------

local function detectQuality(): Quality
	local ok, level = pcall(function()
		-- selene: allow(undefined_variable)
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	if ok and typeof(level) == "EnumItem" and level ~= Enum.SavedQualitySetting.Automatic then
		return if level.Value <= 4 then "Low" else "High"
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Low"
	end
	return "High"
end

local quality: Quality = detectQuality()

local folder: Folder? = nil
local function root(): Folder
	if folder and folder.Parent then
		return folder
	end
	local created = Instance.new("Folder")
	created.Name = "LineupLabFieldFX"
	created.Parent = Workspace
	folder = created
	return created
end

local function rootPart(model: Model): BasePart?
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	if model.PrimaryPart then
		return model.PrimaryPart
	end
	return model:FindFirstChildWhichIsA("BasePart")
end

local function torsoPart(model: Model): BasePart?
	for _, name in { "UpperTorso", "Torso" } do
		local part = model:FindFirstChild(name)
		if part and part:IsA("BasePart") then
			return part
		end
	end
	return rootPart(model)
end

-- Height from the root part's centre down to the ground under the feet.
local function feetDrop(model: Model, part: BasePart): number
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		if humanoid.RigType == Enum.HumanoidRigType.R6 then
			return part.Size.Y / 2 + 2
		end
		return humanoid.HipHeight + part.Size.Y / 2
	end
	return part.Size.Y / 2 + 2
end

local function teamColor(model: Model): Color3
	local attribute = model:GetAttribute("TeamColor")
	if typeof(attribute) == "Color3" then
		return attribute
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player and player.Team then
		return player.Team.TeamColor.Color
	end
	return Theme.Color.Accent
end

local function ring(
	name: string,
	radius: number,
	inner: number,
	color: Color3,
	transparency: number
): CylinderHandleAdornment
	local adornment = Instance.new("CylinderHandleAdornment")
	adornment.Name = name
	adornment.Radius = radius
	adornment.InnerRadius = inner
	adornment.Height = 0.08
	adornment.Color3 = color
	adornment.Transparency = transparency
	adornment.AlwaysOnTop = false
	adornment.ZIndex = 1
	adornment.Parent = root()
	return adornment
end

-- A cylinder adornment's axis is its Z, so turn it to lie flat at the feet.
local function feetCFrame(model: Model, part: BasePart): CFrame
	return CFrame.new(0, -feetDrop(model, part) + 0.06, 0) * CFrame.Angles(math.rad(90), 0, 0)
end

local function sequence(a: number, b: number): NumberSequence
	return NumberSequence.new(a, b)
end

local function onModelGone(model: Model, callback: () -> ()): RBXScriptConnection
	return model.AncestryChanged:Connect(function()
		if not model:IsDescendantOf(game) then
			callback()
		end
	end)
end

local function reducedMotion(): boolean
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

-- Ball carrier ----------------------------------------------------------------

-- True while a cutscene is on screen: overlays are hidden, trails and
-- camera shake pause, and everything comes back when it ends.
local suspended = CinematicGate.isActive()
local applySuspended: () -> ()

local carrierHighlight: Highlight? = nil
local carrierOuter: CylinderHandleAdornment? = nil
local carrierInner: CylinderHandleAdornment? = nil
local carrierHalo: CylinderHandleAdornment? = nil -- High quality only
local carrierTweens: { Tween } = {}
local carrierModel: Model? = nil
local carrierColor: Color3? = nil

local function stopAll(list: { Tween })
	for _, tween in list do
		tween:Cancel()
	end
	table.clear(list)
end

-- Outlines the ball carrier in their team colour (AlwaysOnTop, so you can
-- find the ball in a pile; it fades in rather than popping when the ball
-- changes hands) with a pulsing glow ring under their feet and, on High
-- quality, a faint wider halo. color is optional: the model's "TeamColor"
-- attribute or the player's team is used, else Lineup Lab gold.
function FieldFX.setBallCarrier(model: Model?, color: Color3?)
	stopAll(carrierTweens)
	carrierModel = model
	carrierColor = color
	local part = if model then rootPart(model) else nil

	if not model or not part then
		if carrierHighlight then
			carrierHighlight.Enabled = false
			carrierHighlight.Adornee = nil
		end
		for _, adornment in { carrierOuter, carrierInner, carrierHalo } do
			if adornment then
				adornment.Adornee = nil
			end
		end
		return
	end

	local tint = color or teamColor(model)

	local highlight = carrierHighlight
	if not highlight then
		local created = Instance.new("Highlight")
		created.Name = "BallCarrier"
		created.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		created.OutlineTransparency = 0
		created.Parent = root()
		carrierHighlight = created
		highlight = created
	end
	assert(highlight, "highlight")
	highlight.FillColor = tint
	highlight.OutlineColor = tint:Lerp(Theme.Color.White, 0.25)
	local fill = if quality == "High" then 0.82 else 0.9
	local handedOff = highlight.Adornee ~= model
	highlight.Adornee = model
	highlight.Enabled = not suspended
	if handedOff then
		highlight.OutlineTransparency = 1
		highlight.FillTransparency = 1
		local fadeIn = TweenService:Create(highlight, FADE_IN, { OutlineTransparency = 0, FillTransparency = fill })
		table.insert(carrierTweens, fadeIn)
		fadeIn:Play()
	else
		highlight.OutlineTransparency = 0
		highlight.FillTransparency = fill
	end

	local outer = carrierOuter or ring("CarrierRing", 2.7, 2.35, tint, 0.2)
	local inner = carrierInner or ring("CarrierGlow", 2.35, 0, tint, 0.85)
	carrierOuter = outer
	carrierInner = inner
	local cf = feetCFrame(model, part)
	for _, adornment in { outer, inner } do
		adornment.Color3 = tint
		adornment.CFrame = cf
		adornment.Adornee = part
	end

	-- Pop in, then breathe.
	outer.Radius = 1.2
	outer.InnerRadius = 0.9
	local popIn = TweenService:Create(
		outer,
		TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Radius = 2.7, InnerRadius = 2.35 }
	)
	local breathe = TweenService:Create(
		outer,
		TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Transparency = 0.6 }
	)
	outer.Transparency = 0.15
	table.insert(carrierTweens, popIn)
	table.insert(carrierTweens, breathe)
	popIn:Play()
	breathe:Play()

	-- A faint, slow halo outside the ring (High only), breathing out of step.
	if quality == "High" then
		local halo = carrierHalo or ring("CarrierHalo", 3.6, 2.8, tint, 0.86)
		carrierHalo = halo
		halo.Color3 = tint
		halo.CFrame = cf
		halo.Adornee = part
		halo.Radius = 3.6
		halo.Transparency = 0.86
		local haloBreathe = TweenService:Create(
			halo,
			TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Radius = 3.95, Transparency = 0.95 }
		)
		table.insert(carrierTweens, haloBreathe)
		haloBreathe:Play()
	elseif carrierHalo then
		carrierHalo.Adornee = nil
	end
	if suspended then
		applySuspended()
	end
end

-- Controlled player ---------------------------------------------------------

local controlledRing: CylinderHandleAdornment? = nil
local controlledChevron: { BoxHandleAdornment } = {}
local controlledTweens: { Tween } = {}

-- Draws your cursor under the player you control: a thin ring and a gold
-- chevron pointing the way they face (fading in when you switch players).
-- Pass nil to hide it.
function FieldFX.setControlled(model: Model?)
	stopAll(controlledTweens)
	local part = if model then rootPart(model) else nil
	local ringAdornment = controlledRing or ring("ControlledRing", 2.0, 1.72, CONTROLLED, 0.1)
	controlledRing = ringAdornment

	if #controlledChevron == 0 then
		for side = -1, 1, 2 do
			local box = Instance.new("BoxHandleAdornment")
			box.Name = "ControlledChevron"
			box.Size = Vector3.new(0.22, 0.06, 0.9)
			box.Color3 = Theme.Color.Accent
			box.Transparency = 0.05
			box.ZIndex = 2
			box:SetAttribute("Side", side)
			box.Parent = root()
			table.insert(controlledChevron, box)
		end
	end

	if not model or not part then
		ringAdornment.Adornee = nil
		for _, box in controlledChevron do
			box.Adornee = nil
		end
		return
	end

	local drop = -feetDrop(model, part) + 0.08
	local switched = ringAdornment.Adornee ~= part
	ringAdornment.CFrame = feetCFrame(model, part)
	ringAdornment.Adornee = part
	ringAdornment.Transparency = if switched then 1 else 0.1
	if switched then
		local fadeIn = TweenService:Create(ringAdornment, FADE_IN, { Transparency = 0.1 })
		table.insert(controlledTweens, fadeIn)
		fadeIn:Play()
	end
	-- Two bars meeting in a point just in front of the ring (-Z is forward).
	for _, box in controlledChevron do
		local side = box:GetAttribute("Side") :: number
		box.CFrame = CFrame.new(side * 0.28, drop, -2.55) * CFrame.Angles(0, math.rad(side * -38), 0)
		box.Adornee = part
		box.Transparency = if switched then 1 else 0.05
		if switched then
			local fadeIn = TweenService:Create(box, FADE_IN, { Transparency = 0.05 })
			table.insert(controlledTweens, fadeIn)
			fadeIn:Play()
		end
	end
	if suspended then
		applySuspended()
	end
end

-- Speed trails ----------------------------------------------------------------

type TrailRecord = {
	model: Model,
	root: BasePart,
	humanoid: Humanoid?,
	a0: Attachment?,
	a1: Attachment?,
	trail: Trail?,
	on: boolean,
	conn: RBXScriptConnection,
}

local trails: { [Model]: TrailRecord } = {}
local trailLoop: RBXScriptConnection? = nil
local trailClock = 0

local function dropTrailVisuals(record: TrailRecord)
	if record.trail then
		record.trail:Destroy()
		record.trail = nil
	end
	if record.a0 then
		record.a0:Destroy()
		record.a0 = nil
	end
	if record.a1 then
		record.a1:Destroy()
		record.a1 = nil
	end
	record.on = false
end

local function buildTrailVisuals(record: TrailRecord)
	if quality ~= "High" or record.trail then
		return
	end
	local torso = torsoPart(record.model)
	if not torso then
		return
	end
	local tint = teamColor(record.model)
	local a0 = Instance.new("Attachment")
	a0.Name = "FieldFX_TrailTop"
	a0.Position = Vector3.new(0, 0.7, 0.35)
	a0.Parent = torso
	local a1 = Instance.new("Attachment")
	a1.Name = "FieldFX_TrailBottom"
	a1.Position = Vector3.new(0, -0.7, 0.35)
	a1.Parent = torso

	local trail = Instance.new("Trail")
	trail.Name = "FieldFX_SpeedTrail"
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = 0.28
	trail.MinLength = 0.15
	trail.FaceCamera = true
	trail.LightEmission = 0.8
	trail.LightInfluence = 0
	trail.Brightness = 2
	trail.Color = ColorSequence.new(Theme.Color.White, tint)
	-- A soft start at the runner, brightest just behind them, then a long
	-- fade and taper: reads as speed without a hard edge.
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.12, 0.28),
		NumberSequenceKeypoint.new(0.6, 0.75),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0.55),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	trail.Enabled = false
	trail.Parent = torso

	record.a0 = a0
	record.a1 = a1
	record.trail = trail
end

local function removeTrail(model: Model)
	local record = trails[model]
	if not record then
		return
	end
	trails[model] = nil
	record.conn:Disconnect()
	dropTrailVisuals(record)
end

local function trailStep(dt: number)
	if suspended then
		return
	end
	trailClock += dt
	if trailClock < TRAIL_CHECK then
		return
	end
	trailClock = 0
	for _, record in trails do
		local trail = record.trail
		if trail then
			local humanoid = record.humanoid
			local top = if humanoid then humanoid.WalkSpeed else 16
			local velocity = record.root.AssemblyLinearVelocity
			local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
			local share = if top > 0 then speed / top else 0
			local on = if record.on then share >= TRAIL_OFF else share >= TRAIL_ON
			if on ~= record.on then
				record.on = on
				trail.Enabled = on
			end
		end
	end
end

-- Turns on speed trails for exactly these players (replacing any earlier
-- list). A trail only shows while the player runs above ~85% of WalkSpeed.
-- On Low quality nothing is drawn, but the list is kept for High.
function FieldFX.enableSpeedTrails(models: { Model })
	FieldFX.disableSpeedTrails()
	local count = 0
	for _, model in models do
		if count >= MAX_TRAILS then
			break
		end
		local part = rootPart(model)
		if part and not trails[model] then
			count += 1
			local record: TrailRecord = {
				model = model,
				root = part,
				humanoid = model:FindFirstChildOfClass("Humanoid"),
				a0 = nil,
				a1 = nil,
				trail = nil,
				on = false,
				conn = onModelGone(model, function()
					removeTrail(model)
				end),
			}
			trails[model] = record
			buildTrailVisuals(record)
		end
	end
	if count > 0 and not trailLoop then
		trailLoop = RunService.Heartbeat:Connect(trailStep)
	end
end

function FieldFX.disableSpeedTrails()
	local models: { Model } = {}
	for model in trails do
		table.insert(models, model)
	end
	for _, model in models do
		removeTrail(model)
	end
	if trailLoop then
		trailLoop:Disconnect()
		trailLoop = nil
	end
end

-- Hot streak aura -------------------------------------------------------------

type StreakRecord = {
	model: Model,
	root: BasePart,
	parts: { Instance },
	flames: ParticleEmitter?,
	embers: ParticleEmitter?,
	ring: CylinderHandleAdornment?,
	tweens: { Tween },
	conn: RBXScriptConnection,
}

local streaks: { [Model]: StreakRecord } = {}
local streakCount = 0

local function dropStreakVisuals(record: StreakRecord)
	stopAll(record.tweens)
	for _, instance in record.parts do
		instance:Destroy()
	end
	table.clear(record.parts)
	record.flames = nil
	record.embers = nil
	record.ring = nil
end

local function buildStreakVisuals(record: StreakRecord)
	local part = record.root
	local high = quality == "High"

	-- Flames rise off the whole body.
	local flames = Instance.new("ParticleEmitter")
	flames.Name = "FieldFX_StreakFlames"
	flames.Texture = FIRE
	flames.Color = FLAME
	flames.LightEmission = 1
	flames.LightInfluence = 0
	flames.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.5),
		NumberSequenceKeypoint.new(1, 0.2),
	})
	flames.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.7, 0.65),
		NumberSequenceKeypoint.new(1, 1),
	})
	flames.Lifetime = Range.new(0.45, 0.75)
	flames.Rate = if high then 22 else 8
	flames.Speed = Range.new(2.5, 4.5)
	flames.EmissionDirection = Enum.NormalId.Top
	flames.SpreadAngle = Vector2.new(20, 20)
	flames.Acceleration = Vector3.new(0, 5, 0)
	flames.Rotation = Range.new(0, 360)
	flames.RotSpeed = Range.new(-90, 90)
	flames.Shape = Enum.ParticleEmitterShape.Box
	flames.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	flames.Parent = part
	record.flames = flames
	table.insert(record.parts, flames)

	if high then
		local embers = Instance.new("ParticleEmitter")
		embers.Name = "FieldFX_StreakEmbers"
		embers.Texture = SPARKLE
		embers.Color = ColorSequence.new(Color3.fromHex("#FFE27A"), FLAME_RING)
		embers.LightEmission = 1
		embers.LightInfluence = 0
		embers.Size = sequence(0.3, 0)
		embers.Lifetime = Range.new(0.6, 1)
		embers.Rate = 10
		embers.Speed = Range.new(4, 7)
		embers.SpreadAngle = Vector2.new(35, 35)
		embers.EmissionDirection = Enum.NormalId.Top
		embers.Drag = 1.5
		embers.Parent = part
		record.embers = embers
		table.insert(record.parts, embers)

		local light = Instance.new("PointLight")
		light.Name = "FieldFX_StreakLight"
		light.Color = FLAME_RING
		light.Range = 9
		light.Brightness = 1.2
		light.Shadows = false
		light.Parent = part
		table.insert(record.parts, light)
	end

	local flameRing = ring("StreakRing", 2.4, 2.05, FLAME_RING, 0.2)
	flameRing.CFrame = feetCFrame(record.model, part)
	flameRing.Adornee = part
	record.ring = flameRing
	table.insert(record.parts, flameRing)

	local throb = TweenService:Create(
		flameRing,
		TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Radius = 2.75, Transparency = 0.5 }
	)
	table.insert(record.tweens, throb)
	throb:Play()

	local embers = record.embers
	if embers and not suspended then
		embers:Emit(18)
	end
	if suspended then
		applySuspended()
	end
end

local function removeStreak(model: Model)
	local record = streaks[model]
	if not record then
		return
	end
	streaks[model] = nil
	streakCount -= 1
	record.conn:Disconnect()
	dropStreakVisuals(record)
end

-- Turns a flame aura on or off for a player on a hot streak, like a zone
-- ability. At most 6 players at once.
function FieldFX.hotStreak(model: Model, on: boolean)
	if not on then
		removeStreak(model)
		return
	end
	if streaks[model] or streakCount >= MAX_STREAKS then
		return
	end
	local part = rootPart(model)
	if not part then
		return
	end
	local record: StreakRecord = {
		model = model,
		root = part,
		parts = {},
		flames = nil,
		embers = nil,
		ring = nil,
		tweens = {},
		conn = onModelGone(model, function()
			removeStreak(model)
		end),
	}
	streaks[model] = record
	streakCount += 1
	buildStreakVisuals(record)
end

-- Camera shake ----------------------------------------------------------------

local SHAKE_UNDO = "LineupLabFieldFX_ShakeUndo"
local SHAKE_APPLY = "LineupLabFieldFX_ShakeApply"
local shakeAmp = 0
local shakeTime = 0
local shakeStart = 0
local shakeLast = CFrame.identity
local shakeBound = false
local shakeSeed = math.random() * 100

local function shakeNow(): number
	if shakeTime <= 0 then
		return 0
	end
	local t = (os.clock() - shakeStart) / shakeTime
	if t >= 1 then
		return 0
	end
	return shakeAmp * (1 - t) * (1 - t)
end

local function unbindShake()
	if not shakeBound then
		return
	end
	shakeBound = false
	RunService:UnbindFromRenderStep(SHAKE_UNDO)
	RunService:UnbindFromRenderStep(SHAKE_APPLY)
	local camera = Workspace.CurrentCamera
	if camera and shakeLast ~= CFrame.identity then
		camera.CFrame = camera.CFrame * shakeLast:Inverse()
	end
	shakeLast = CFrame.identity
	shakeAmp = 0
end

-- Undo last frame's offset before the camera scripts run, add a new one after,
-- so the shake never builds up on a scripted camera.
local function bindShake()
	if shakeBound then
		return
	end
	shakeBound = true
	RunService:BindToRenderStep(SHAKE_UNDO, Enum.RenderPriority.First.Value, function()
		local camera = Workspace.CurrentCamera
		if camera and shakeLast ~= CFrame.identity then
			camera.CFrame = camera.CFrame * shakeLast:Inverse()
		end
		shakeLast = CFrame.identity
	end)
	RunService:BindToRenderStep(SHAKE_APPLY, Enum.RenderPriority.Camera.Value + 1, function()
		local amp = shakeNow()
		local camera = Workspace.CurrentCamera
		if amp <= 0.001 or not camera then
			unbindShake()
			return
		end
		local now = os.clock() * 24
		local nx = math.noise(now, shakeSeed, 0)
		local ny = math.noise(shakeSeed, now, 1)
		local nz = math.noise(0, shakeSeed, now)
		local offset = CFrame.new(nx * amp * 0.3, ny * amp * 0.3, 0)
			* CFrame.Angles(math.rad(ny * amp * 1.6), math.rad(nx * amp * 1.2), math.rad(nz * amp * 1.0))
		camera.CFrame = camera.CFrame * offset
		shakeLast = offset
	end)
end

local function shake(amp: number, duration: number)
	if amp <= 0 or duration <= 0 or suspended or reducedMotion() then
		return
	end
	if amp >= shakeNow() then
		shakeAmp = amp
		shakeTime = duration
		shakeStart = os.clock()
	end
	bindShake()
end

-- Burst rigs (pooled) -------------------------------------------------------

type Rig = {
	part: Part,
	sparks: ParticleEmitter,
	dust: ParticleEmitter,
	confetti: { ParticleEmitter },
	ring: CylinderHandleAdornment,
	light: PointLight,
	pillar: Part,
	tweens: { Tween },
}

local rigs: { Rig } = {}
local nextRig = 1
local budget: { { t: number, n: number } } = {}

local function emitter(parent: Instance, name: string): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Enabled = false
	e.Rate = 0
	e.LightInfluence = 0
	e.Parent = parent
	return e
end

local function newRig(index: number): Rig
	local part = Instance.new("Part")
	part.Name = "BurstRig" .. index
	part.Size = Vector3.new(1, 1, 1)
	part.Transparency = 1
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Parent = root()

	local sparks = emitter(part, "Sparks")
	sparks.Texture = SPARKLE
	sparks.LightEmission = 1
	sparks.Size = sequence(0.9, 0)
	sparks.Lifetime = Range.new(0.3, 0.55)
	sparks.Speed = Range.new(16, 28)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Drag = 5
	sparks.Acceleration = Vector3.new(0, -12, 0)
	sparks.Orientation = Enum.ParticleOrientation.VelocityParallel

	local dust = emitter(part, "Dust")
	dust.Texture = SMOKE
	dust.Color = ColorSequence.new(TURF_DUST)
	dust.LightInfluence = 1
	dust.Size = sequence(1.2, 3.5)
	dust.Transparency = sequence(0.45, 1)
	dust.Lifetime = Range.new(0.6, 1)
	dust.Speed = Range.new(5, 9)
	dust.SpreadAngle = Vector2.new(70, 70)
	dust.EmissionDirection = Enum.NormalId.Top
	dust.Drag = 3
	dust.Acceleration = Vector3.new(0, 1, 0)
	dust.Rotation = Range.new(0, 360)
	dust.RotSpeed = Range.new(-40, 40)

	local confetti: { ParticleEmitter } = {}
	for i = 1, 3 do
		local c = emitter(part, "Confetti" .. i)
		c.Texture = SPARKLE
		c.LightEmission = 0.3
		c.Size = NumberSequence.new(0.55)
		c.Lifetime = Range.new(2, 3)
		c.Speed = Range.new(26, 40)
		c.SpreadAngle = Vector2.new(35, 35)
		c.EmissionDirection = Enum.NormalId.Top
		c.Acceleration = Vector3.new(0, -24, 0)
		c.Drag = 1.6
		c.Rotation = Range.new(0, 360)
		c.RotSpeed = Range.new(-360, 360)
		c.Orientation = Enum.ParticleOrientation.VelocityPerpendicular
		c.Squash = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.25, 0.7),
			NumberSequenceKeypoint.new(0.5, -0.7),
			NumberSequenceKeypoint.new(0.75, 0.7),
			NumberSequenceKeypoint.new(1, -0.7),
		})
		c.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.85, 0),
			NumberSequenceKeypoint.new(1, 1),
		})
		table.insert(confetti, c)
	end

	local shock = Instance.new("CylinderHandleAdornment")
	shock.Name = "Shockwave"
	shock.Height = 0.15
	shock.Radius = 0.5
	shock.InnerRadius = 0.2
	shock.Transparency = 1
	shock.CFrame = CFrame.Angles(math.rad(90), 0, 0)
	shock.Adornee = part
	shock.Parent = part

	local light = Instance.new("PointLight")
	light.Brightness = 0
	light.Range = 16
	light.Shadows = false
	light.Parent = part

	local pillar = Instance.new("Part")
	pillar.Name = "Pillar" .. index
	pillar.Shape = Enum.PartType.Cylinder
	pillar.Material = Enum.Material.Neon
	pillar.Transparency = 1
	pillar.Anchored = true
	pillar.CanCollide = false
	pillar.CanQuery = false
	pillar.CanTouch = false
	pillar.CastShadow = false
	pillar.Size = Vector3.new(40, 2, 2)
	pillar.Parent = root()

	return {
		part = part,
		sparks = sparks,
		dust = dust,
		confetti = confetti,
		ring = shock,
		light = light,
		pillar = pillar,
		tweens = {},
	}
end

local function takeRig(): Rig
	if #rigs < RIG_COUNT then
		local rig = newRig(#rigs + 1)
		table.insert(rigs, rig)
		return rig
	end
	local index = nextRig
	nextRig = nextRig % RIG_COUNT + 1
	local rig = rigs[index]
	if not rig.part.Parent or not rig.pillar.Parent then
		-- Something else removed the folder; rebuild this slot.
		rig.part:Destroy()
		rig.pillar:Destroy()
		rig = newRig(index)
		rigs[index] = rig
	end
	return rig
end

-- Scales a request down so the burst particles alive at once stay capped.
local function allow(requested: number): number
	local now = os.clock()
	local alive = 0
	for i = #budget, 1, -1 do
		local entry = budget[i]
		if now - entry.t > BUDGET_WINDOW then
			table.remove(budget, i)
		else
			alive += entry.n
		end
	end
	local room = math.max(0, BUDGET[quality] - alive)
	local granted = math.min(requested, room)
	if granted > 0 then
		table.insert(budget, { t = now, n = granted })
	end
	return granted
end

local function groundBelow(position: Vector3): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = { root() }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(exclude, player.Character)
		end
	end
	params.FilterDescendantsInstances = exclude
	for _ = 1, 3 do
		local hit = Workspace:Raycast(position + Vector3.new(0, 1, 0), Vector3.new(0, -10, 0), params)
		if not hit then
			return position
		end
		local model = hit.Instance:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then
			-- Hit an NPC body; look past it.
			table.insert(exclude, model)
			params.FilterDescendantsInstances = exclude
		else
			return hit.Position
		end
	end
	return position
end

-- A one-shot effect at a spot on the field. position can be a player's
-- position: the shockwave ring is laid on the ground below it.
function FieldFX.burst(kind: BurstKind, position: Vector3, color: Color3?)
	local config = BURSTS[kind]
	if not config then
		return
	end
	local tint = color or config.color
	local high = quality == "High"
	local scale = if high then 1 else 0.4

	local rig = takeRig()
	stopAll(rig.tweens)
	rig.part.CFrame = CFrame.new(position)

	-- Particles
	local sparks = allow(math.floor(config.sparks * scale + 0.5))
	if sparks > 0 then
		rig.sparks.Color = ColorSequence.new(Theme.Color.White, tint)
		rig.sparks:Emit(sparks)
	end
	local dust = allow(math.floor(config.dust * scale + 0.5))
	if dust > 0 then
		rig.dust:Emit(dust)
	end
	if config.confetti > 0 then
		local colors = { tint, Theme.Color.White, Color3.fromHex("#4FD1C5") }
		local perColor = math.floor(config.confetti * (if high then 1 else 0.35) + 0.5)
		for i, c in rig.confetti do
			local n = allow(perColor)
			if n > 0 then
				c.Color = ColorSequence.new(colors[i])
				c:Emit(n)
			end
		end
		if high then
			-- A second pop a beat later sells the celebration.
			task.delay(0.35, function()
				for _, c in rig.confetti do
					local n = allow(math.floor(perColor * 0.5))
					if n > 0 then
						c:Emit(n)
					end
				end
			end)
		end
	end

	-- Shockwave ring on the ground.
	local ground = groundBelow(position)
	local shock = rig.ring
	shock.CFrame = CFrame.new(0, ground.Y - position.Y + 0.08, 0) * CFrame.Angles(math.rad(90), 0, 0)
	shock.Color3 = tint
	shock.Radius = 0.5
	shock.InnerRadius = 0.2
	shock.Transparency = 0.05
	local grow = TweenService:Create(
		shock,
		TweenInfo.new(config.ringTime, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
		{ Radius = config.ring, InnerRadius = config.ring * 0.85, Transparency = 1 }
	)
	table.insert(rig.tweens, grow)
	grow:Play()

	-- Flash of light (High only: lights cost a lot on phones).
	if high and config.flash > 0 then
		rig.light.Color = tint
		rig.light.Brightness = config.flash
		local fade = TweenService:Create(rig.light, TweenInfo.new(0.3, Enum.EasingStyle.Quad), { Brightness = 0 })
		table.insert(rig.tweens, fade)
		fade:Play()
	else
		rig.light.Brightness = 0
	end

	-- A column of light for the big moments (High only).
	if high and config.pillar then
		local pillar = rig.pillar
		pillar.Color = tint
		pillar.Size = Vector3.new(40, 3, 3)
		pillar.CFrame = CFrame.new(ground + Vector3.new(0, 20, 0)) * CFrame.Angles(0, 0, math.rad(90))
		pillar.Transparency = 0.35
		local thin = TweenService:Create(
			pillar,
			TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Size = Vector3.new(48, 0.4, 0.4), Transparency = 1 }
		)
		table.insert(rig.tweens, thin)
		thin:Play()
	else
		rig.pillar.Transparency = 1
	end

	shake(config.shake, config.shakeTime)
end

-- Cutscenes ------------------------------------------------------------------

-- Shows or hides every lasting overlay to match `suspended`. Bursts already
-- in the air finish on their own.
applySuspended = function()
	local show = not suspended
	if carrierHighlight then
		carrierHighlight.Enabled = show and carrierHighlight.Adornee ~= nil
	end
	for _, adornment in { carrierOuter, carrierInner, carrierHalo, controlledRing } do
		if adornment then
			adornment.Visible = show
		end
	end
	for _, box in controlledChevron do
		box.Visible = show
	end
	for _, record in trails do
		local trail = record.trail
		if trail and not show then
			trail.Enabled = false
			record.on = false
		end
	end
	for _, record in streaks do
		for _, instance in record.parts do
			if instance:IsA("ParticleEmitter") or instance:IsA("Light") then
				(instance :: any).Enabled = show
			elseif instance:IsA("HandleAdornment") then
				instance.Visible = show
			end
		end
	end
	if not show then
		unbindShake()
	end
end

-- Hides the field overlays while a cutscene plays and brings them back
-- after. Called automatically when PlayerGui.CinematicOverlay is enabled or
-- disabled; the game can also call it.
function FieldFX.setSuspended(on: boolean)
	if on == suspended then
		return
	end
	suspended = on
	applySuspended()
end

function FieldFX.isSuspended(): boolean
	return suspended
end

CinematicGate.onChange(FieldFX.setSuspended)

-- Quality -------------------------------------------------------------------

-- "Low" for phones: fewer particles, no trails, no lights or light pillars.
-- The default comes from the player's graphics setting, else the device.
function FieldFX.setQuality(level: Quality)
	if level ~= "Low" and level ~= "High" then
		return
	end
	if level == quality then
		return
	end
	quality = level
	for _, record in trails do
		if quality == "High" then
			buildTrailVisuals(record)
		else
			dropTrailVisuals(record)
		end
	end
	for _, record in streaks do
		dropStreakVisuals(record)
		buildStreakVisuals(record)
	end
	-- Re-apply the carrier so the halo and fill match the new quality.
	local carrier = carrierModel
	if carrier and carrier:IsDescendantOf(game) then
		FieldFX.setBallCarrier(carrier, carrierColor)
	elseif carrierHighlight then
		carrierHighlight.FillTransparency = if quality == "High" then 0.82 else 0.9
	end
end

function FieldFX.getQuality(): Quality
	return quality
end

-- Removes every effect (call when a game ends). Pooled rigs are kept.
function FieldFX.clear()
	FieldFX.setBallCarrier(nil)
	FieldFX.setControlled(nil)
	FieldFX.disableSpeedTrails()
	local models: { Model } = {}
	for model in streaks do
		table.insert(models, model)
	end
	for _, model in models do
		removeStreak(model)
	end
	unbindShake()
	for _, rig in rigs do
		stopAll(rig.tweens)
		rig.ring.Transparency = 1
		rig.light.Brightness = 0
		rig.pillar.Transparency = 1
		rig.sparks:Clear()
		rig.dust:Clear()
		for _, c in rig.confetti do
			c:Clear()
		end
	end
end

-- The current ball carrier, if any.
function FieldFX.getBallCarrier(): Model?
	return carrierModel
end

return FieldFX
