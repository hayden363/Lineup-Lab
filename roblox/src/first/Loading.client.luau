--!strict
-- Lineup Lab loading screen. Runs from ReplicatedFirst, so it is the first
-- thing a player sees: a night stadium with sweeping light beams, the
-- Lineup Lab logo building itself, the wordmark slamming in letter by letter,
-- and a progress bar with rotating tips.
--
-- When the game has loaded and the player's character exists, it hands off
-- to the cinematic intro: it waits for the intro's black "CinematicOverlay"
-- screen, fades to black over it and removes itself, so the intro's own
-- fade-in is the next thing on screen.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local MIN_SECONDS = 3.6 -- long enough for the logo and wordmark to finish
local MAX_SECONDS = 25 -- never hold a player longer than this
local HANDOFF_WAIT_SECONDS = 6 -- how long to wait for the cinematic intro
local TIP_SECONDS = 3.4
local FAILSAFE_SECONDS = MAX_SECONDS + HANDOFF_WAIT_SECONDS + 6

local TIPS = {
	"Tip: Finish the Daily Drive once a day for a free 1-play pack.",
	"Tip: A Playbook is 10 to 16 plays: at least 1 Deep, 3 Medium, 3 Short and 3 Run.",
	"Tip: Use a play in real games to raise its Play Mastery. Coins can't buy it.",
	"Tip: After your first win, three heroes sign with you. Level them up to 99.",
	"Tip: Earn coins in Challenges, then spend 750 on a Lab Pack of three plays.",
	"Tip: Six Lab Legends run the Challenges. Beat a boss for a Rare-or-better play.",
	"Tip: Play a Friend takes you across the street to the Lot for a scrimmage.",
	"Tip: Next Game is the next week of Season 1 at Lineup Lab Stadium.",
}

-- what the label over the bar says as it fills
local STATUS = {
	{ below = 0.35, text = "WARMING UP" },
	{ below = 0.7, text = "LOADING THE FIELD" },
	{ below = 0.995, text = "SETTING THE LINEUP" },
	{ below = math.huge, text = "KICKOFF" },
}

local Color = {
	SkyTop = Color3.fromHex("#13244A"),
	SkyMid = Color3.fromHex("#070D1F"),
	SkyBottom = Color3.fromHex("#010205"),
	Turf = Color3.fromHex("#0F4A34"),
	Light = Color3.fromHex("#D3E4FF"),
	Text = Color3.fromHex("#F4F6FF"),
	TextDim = Color3.fromHex("#9AA6C4"),
	TextSoft = Color3.fromHex("#C9D3EA"),
	Gold = Color3.fromHex("#FFC83D"),
	GoldLight = Color3.fromHex("#FFE08A"),
	Green = Color3.fromHex("#1ED760"),
	Mint = Color3.fromHex("#8EF0C2"),
	Track = Color3.fromHex("#1A2440"),
	Divider = Color3.fromHex("#2A3555"),
	Ink = Color3.fromHex("#050A18"),
	Black = Color3.new(0, 0, 0),
	White = Color3.new(1, 1, 1),
}

local Fonts = {
	Display = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.Black),
	Heading = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.ExtraBold),
	Body = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Medium),
	BodyBold = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold),
}

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function newFrame(parent: Instance, name: string, color: Color3, transparency: number, z: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = transparency
	frame.BorderSizePixel = 0
	frame.ZIndex = z
	frame.Parent = parent
	return frame
end

local function newLabel(parent: Instance, name: string, text: string, font: Font, color: Color3, z: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Text = text
	label.FontFace = font
	label.TextColor3 = color
	label.ZIndex = z
	label.Parent = parent
	return label
end

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

local function gradient(
	parent: Instance,
	rotation: number,
	color: ColorSequence?,
	transparency: NumberSequence?
): UIGradient
	local g = Instance.new("UIGradient")
	g.Rotation = rotation
	if color then
		g.Color = color
	end
	if transparency then
		g.Transparency = transparency
	end
	g.Parent = parent
	return g
end

local function textLimit(label: TextLabel, minSize: number, maxSize: number)
	label.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = minSize
	limit.MaxTextSize = maxSize
	limit.Parent = label
end

local function tween(
	object: Instance,
	seconds: number,
	goal: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
): Tween
	local info = TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
	local t = TweenService:Create(object, info, goal)
	t:Play()
	return t
end

local function sequence(points: { { number } }): NumberSequence
	local keys = {}
	for _, point in points do
		table.insert(keys, NumberSequenceKeypoint.new(point[1], point[2]))
	end
	return NumberSequence.new(keys)
end

---------------------------------------------------------------------------
-- The screen, black first so nothing flashes behind it
---------------------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "LineupLabLoading"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 2000 -- above the cinematic overlay (1000) until the hand-off
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local backdrop = newFrame(gui, "Backdrop", Color3.new(1, 1, 1), 0, 0)
backdrop.Size = UDim2.fromScale(1, 1)
gradient(
	backdrop,
	90,
	ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color.SkyTop),
		ColorSequenceKeypoint.new(0.55, Color.SkyMid),
		ColorSequenceKeypoint.new(1, Color.SkyBottom),
	})
)

-- black cover on top: fades out to open the screen, back in to leave it
local cover = newFrame(gui, "Cover", Color.Black, 0, 100)
cover.Size = UDim2.fromScale(1, 1)

gui.Parent = playerGui
ReplicatedFirst:RemoveDefaultLoadingScreen()

local Logo = require((script.Parent :: Instance):WaitForChild("Logo") :: ModuleScript)

local random = Random.new()
local alive = true
local leaving = false

-- If anything goes wrong, never leave the player stuck behind this screen.
local function destroyScreen()
	alive = false
	gui:Destroy()
end
task.delay(FAILSAFE_SECONDS, function()
	if gui.Parent then
		warn("[Loading] failsafe removed the loading screen")
		destroyScreen()
	end
end)

---------------------------------------------------------------------------
-- Night stadium: turf glow, corner light banks, sweeping beams, dust, vignette
---------------------------------------------------------------------------

local turf = newFrame(gui, "TurfGlow", Color.Turf, 0, 1)
turf.Position = UDim2.fromScale(0, 0.58)
turf.Size = UDim2.fromScale(1, 0.42)
gradient(turf, 90, nil, sequence({ { 0, 1 }, { 0.55, 0.72 }, { 1, 0.5 } }))

local horizon = newFrame(gui, "Horizon", Color.Mint, 0.82, 1)
horizon.AnchorPoint = Vector2.new(0.5, 0.5)
horizon.Position = UDim2.fromScale(0.5, 0.74)
horizon.Size = UDim2.new(1, 0, 0, 1)
gradient(horizon, 0, nil, sequence({ { 0, 1 }, { 0.5, 0.2 }, { 1, 1 } }))

type Light = { group: Frame, x: number, y: number, phase: number, core: Frame }
type Beam = {
	layers: { Frame },
	x: number,
	y: number,
	base: number,
	swing: number,
	speed: number,
	phase: number,
}
type Particle = { frame: Frame, x: number, y: number, speed: number, sway: number, phase: number, base: number }

local lights: { Light } = {}
local beams: { Beam } = {}
local particles: { Particle } = {}

local beamLayer = newFrame(gui, "Beams", Color.Black, 1, 2)
beamLayer.Size = UDim2.fromScale(1, 1)

local BEAM_LAYERS = {
	{ width = 0.3, alpha = 0.9, fade = sequence({ { 0, 0 }, { 0.45, 0.55 }, { 1, 1 } }) },
	{ width = 0.65, alpha = 0.94, fade = sequence({ { 0, 1 }, { 0.18, 0.35 }, { 0.6, 0.75 }, { 1, 1 } }) },
	{ width = 1, alpha = 0.965, fade = sequence({ { 0, 1 }, { 0.3, 0.5 }, { 0.75, 0.85 }, { 1, 1 } }) },
}

local function addLight(x: number, y: number, beamAngles: { number })
	-- a soft bloom made of stacked see-through circles, with a little bank
	-- of lamps in the middle
	local group = newFrame(gui, "Light", Color.Black, 1, 2)
	group.AnchorPoint = Vector2.new(0.5, 0.5)
	group.Position = UDim2.fromScale(x, y)
	group.Size = UDim2.fromScale(0.95, 0.95)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = group
	local core: Frame = group
	for i, spec in
		{
			{ 1, 0.97 },
			{ 0.72, 0.955 },
			{ 0.48, 0.935 },
			{ 0.3, 0.9 },
			{ 0.16, 0.8 },
		}
	do
		local circle = newFrame(group, "Bloom", Color.Light, spec[2], 2 + i)
		circle.AnchorPoint = Vector2.new(0.5, 0.5)
		circle.Position = UDim2.fromScale(0.5, 0.5)
		circle.Size = UDim2.fromScale(spec[1], spec[1])
		corner(circle, UDim.new(0.5, 0))
		core = circle
	end
	for row = 0, 1 do
		for column = 0, 2 do
			local lamp = newFrame(group, "Lamp", Color.White, 0.15, 9)
			lamp.AnchorPoint = Vector2.new(0.5, 0.5)
			lamp.Position = UDim2.fromScale(0.5 + (column - 1) * 0.028, 0.5 + (row - 0.5) * 0.03)
			lamp.Size = UDim2.fromScale(0.02, 0.02)
			corner(lamp, UDim.new(0.5, 0))
		end
	end
	table.insert(lights, { group = group, x = x, y = y, phase = random:NextNumber(0, 6), core = core })

	for _, angle in beamAngles do
		local layers = {}
		for _, spec in BEAM_LAYERS do
			local layer = newFrame(beamLayer, "Beam", Color.Light, spec.alpha, 2)
			layer.AnchorPoint = Vector2.new(0.5, 0.5)
			layer:SetAttribute("Width", spec.width)
			gradient(layer, 0, nil, spec.fade)
			table.insert(layers, layer)
		end
		table.insert(beams, {
			layers = layers,
			x = x,
			y = y,
			base = angle,
			swing = random:NextNumber(5, 8),
			speed = random:NextNumber(0.28, 0.45),
			phase = random:NextNumber(0, 6),
		})
	end
end

-- angles: 0 points right, 90 straight down
addLight(-0.03, -0.05, { 47, 66 })
addLight(1.03, -0.05, { 133, 114 })

for _ = 1, 24 do
	local size = random:NextInteger(2, 4)
	local dot = newFrame(gui, "Dust", Color.Light, 0.6, 3)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Size = UDim2.fromOffset(size, size)
	corner(dot, UDim.new(0.5, 0))
	table.insert(particles, {
		frame = dot,
		x = random:NextNumber(0.05, 0.95),
		y = random:NextNumber(0, 1),
		speed = random:NextNumber(0.012, 0.035),
		sway = random:NextNumber(0.004, 0.014),
		phase = random:NextNumber(0, 6),
		base = random:NextNumber(0.45, 0.85),
	})
end

local topShade = newFrame(gui, "TopShade", Color.Black, 0, 4)
topShade.Size = UDim2.fromScale(1, 0.22)
gradient(topShade, 90, nil, sequence({ { 0, 0.45 }, { 1, 1 } }))
local bottomShade = newFrame(gui, "BottomShade", Color.Black, 0, 4)
bottomShade.AnchorPoint = Vector2.new(0, 1)
bottomShade.Position = UDim2.fromScale(0, 1)
bottomShade.Size = UDim2.fromScale(1, 0.3)
gradient(bottomShade, 90, nil, sequence({ { 0, 1 }, { 1, 0.25 } }))

---------------------------------------------------------------------------
-- Logo lockup: logo, wordmark, gold underline, tagline
---------------------------------------------------------------------------

-- Everything below the logo is sized from the logo, so the lockup keeps its
-- proportions on any screen. The anchor puts the middle of the whole group
-- (logo top to tagline bottom, 1.6 logo-heights) on the anchor line.
local lockup = newFrame(gui, "Lockup", Color.Black, 1, 10)
lockup.AnchorPoint = Vector2.new(0.5, 0.8)
lockup.Position = UDim2.fromScale(0.5, 0.46)
lockup.Size = UDim2.fromScale(0.46, 0.3)
local lockupAspect = Instance.new("UIAspectRatioConstraint")
lockupAspect.AspectRatio = 1
lockupAspect.Parent = lockup
local lockupMax = Instance.new("UISizeConstraint")
lockupMax.MaxSize = Vector2.new(300, 300)
lockupMax.Parent = lockup
local lockupScale = Instance.new("UIScale")
lockupScale.Scale = 0.94
lockupScale.Parent = lockup

local logo = Logo.build(lockup, UDim2.fromScale(1, 1))

local wordmark = newFrame(lockup, "Wordmark", Color.Black, 1, 12)
wordmark.AnchorPoint = Vector2.new(0.5, 0)
wordmark.Position = UDim2.fromScale(0.5, 1.07)
wordmark.Size = UDim2.fromScale(2.4, 0.3)
local wordmarkList = Instance.new("UIListLayout")
wordmarkList.FillDirection = Enum.FillDirection.Horizontal
wordmarkList.HorizontalAlignment = Enum.HorizontalAlignment.Center
wordmarkList.VerticalAlignment = Enum.VerticalAlignment.Center
wordmarkList.SortOrder = Enum.SortOrder.LayoutOrder
wordmarkList.Parent = wordmark

type Letter = { label: TextLabel, stroke: UIStroke, scale: UIScale }
local letters: { Letter } = {}
local spacers: { Frame } = {}

for index, char in string.split("LINEUP LAB", "") do
	if char == " " then
		local spacer = newFrame(wordmark, "Space", Color.Black, 1, 12)
		spacer.LayoutOrder = index
		table.insert(spacers, spacer)
		continue
	end
	-- each letter sits in its own slot so it can drop in without moving the
	-- others (the list layout owns the slot's position, not the letter's)
	local slot = newFrame(wordmark, "Slot", Color.Black, 1, 12)
	slot.LayoutOrder = index
	slot.AutomaticSize = Enum.AutomaticSize.X
	slot.Size = UDim2.fromScale(0, 1)
	local label = newLabel(slot, "Letter", char, Fonts.Display, Color.White, 13)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.Size = UDim2.fromScale(0, 1)
	label.TextTransparency = 1
	gradient(label, 90, ColorSequence.new(Color.White, Color3.fromHex("#C3D0F0")))
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color.Ink
	stroke.Thickness = 2
	stroke.Transparency = 1
	stroke.Parent = label
	local scale = Instance.new("UIScale")
	scale.Parent = label
	table.insert(letters, { label = label, stroke = stroke, scale = scale })
end

local underlineGlow = newFrame(lockup, "UnderlineGlow", Color.Gold, 0.82, 11)
underlineGlow.AnchorPoint = Vector2.new(0.5, 0.5)
underlineGlow.Position = UDim2.fromScale(0.5, 1.41)
underlineGlow.Size = UDim2.fromScale(0, 0.06)
corner(underlineGlow, UDim.new(0.5, 0))
gradient(underlineGlow, 0, nil, sequence({ { 0, 1 }, { 0.5, 0 }, { 1, 1 } }))

local underline = newFrame(lockup, "Underline", Color.White, 0, 12)
underline.AnchorPoint = Vector2.new(0.5, 0.5)
underline.Position = UDim2.fromScale(0.5, 1.41)
underline.Size = UDim2.fromScale(0, 0.018)
corner(underline, UDim.new(0.5, 0))
gradient(
	underline,
	0,
	ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color.Gold),
		ColorSequenceKeypoint.new(0.5, Color.GoldLight),
		ColorSequenceKeypoint.new(1, Color.Gold),
	}),
	sequence({ { 0, 1 }, { 0.12, 0 }, { 0.88, 0 }, { 1, 1 } })
)

local tagline = newLabel(
	lockup,
	"Tagline",
	"Call the plays. Build the playbook. Own the field.",
	Fonts.BodyBold,
	Color.TextSoft,
	12
)
tagline.AnchorPoint = Vector2.new(0.5, 0)
tagline.Position = UDim2.fromScale(0.5, 1.5)
tagline.Size = UDim2.fromScale(2.3, 0.12)
tagline.TextTransparency = 1
textLimit(tagline, 10, 24)

-- Letter sizes follow the logo's size, worked out from the screen (not from
-- the lockup's AbsoluteSize, which its push-in UIScale changes every frame).
local function sizeWordmark()
	local screen = gui.AbsoluteSize
	local logoSize = math.min(screen.X * 0.46, screen.Y * 0.3, 300)
	local textSize = math.max(14, math.floor(logoSize * 0.245))
	for _, letter in letters do
		letter.label.TextSize = textSize
	end
	for _, spacer in spacers do
		spacer.Size = UDim2.new(0, math.floor(textSize * 0.32), 1, 0)
	end
	wordmarkList.Padding = UDim.new(0, math.floor(textSize * 0.03))
end
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeWordmark)
sizeWordmark()

---------------------------------------------------------------------------
-- Footer: status, percent, progress bar, tips
---------------------------------------------------------------------------

local footer = newFrame(gui, "Footer", Color.Black, 1, 10)
footer.AnchorPoint = Vector2.new(0.5, 0.5)
footer.Position = UDim2.fromScale(0.5, 0.885)
footer.Size = UDim2.fromScale(0.72, 0.1)
local footerMax = Instance.new("UISizeConstraint")
footerMax.MaxSize = Vector2.new(480, 96)
footerMax.Parent = footer

local status = newLabel(footer, "Status", STATUS[1].text, Fonts.Heading, Color.TextSoft, 11)
status.Size = UDim2.fromScale(0.72, 0.26)
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextTransparency = 1
textLimit(status, 8, 13)

local percent = newLabel(footer, "Percent", "0%", Fonts.Display, Color.Gold, 11)
percent.AnchorPoint = Vector2.new(1, 0)
percent.Position = UDim2.fromScale(1, 0)
percent.Size = UDim2.fromScale(0.28, 0.26)
percent.TextXAlignment = Enum.TextXAlignment.Right
percent.TextTransparency = 1
textLimit(percent, 8, 14)

local track = newFrame(footer, "Track", Color.Track, 1, 11)
track.Position = UDim2.fromScale(0, 0.36)
track.Size = UDim2.new(1, 0, 0, 6)
corner(track, UDim.new(0.5, 0))
local trackStroke = Instance.new("UIStroke")
trackStroke.Color = Color.Divider
trackStroke.Thickness = 1
trackStroke.Transparency = 1
trackStroke.Parent = track

local fill = newFrame(track, "Fill", Color.White, 0, 12)
fill.Size = UDim2.fromScale(0, 1)
corner(fill, UDim.new(0.5, 0))
gradient(fill, 0, ColorSequence.new(Color.Green, Color.Mint))

local sheen = newFrame(fill, "Sheen", Color.White, 0, 13)
sheen.Size = UDim2.fromScale(1, 1)
corner(sheen, UDim.new(0.5, 0))
local sheenGradient = gradient(sheen, 0, nil, sequence({ { 0, 1 }, { 0.42, 1 }, { 0.5, 0.45 }, { 0.58, 1 }, { 1, 1 } }))

local headGlow = newFrame(track, "HeadGlow", Color.Mint, 1, 13)
headGlow.AnchorPoint = Vector2.new(0.5, 0.5)
headGlow.Position = UDim2.fromScale(0, 0.5)
headGlow.Size = UDim2.fromOffset(30, 30)
corner(headGlow, UDim.new(0.5, 0))
local head = newFrame(track, "Head", Color.White, 1, 14)
head.AnchorPoint = Vector2.new(0.5, 0.5)
head.Position = UDim2.fromScale(0, 0.5)
head.Size = UDim2.fromOffset(10, 10)
corner(head, UDim.new(0.5, 0))

local tip = newLabel(footer, "Tip", "", Fonts.Body, Color.TextDim, 11)
tip.AnchorPoint = Vector2.new(0.5, 0)
tip.Position = UDim2.fromScale(0.5, 0.6)
tip.Size = UDim2.fromScale(1, 0.3)
tip.TextTransparency = 1
textLimit(tip, 9, 15)

---------------------------------------------------------------------------
-- Every frame: lights, beams, dust, progress
---------------------------------------------------------------------------

local startedAt = os.clock()
local shown = 0 -- progress on screen, 0..1, never goes down
local biggestQueue = 0
local complete = false

local function progressTarget(elapsed: number): number
	if complete then
		return 1
	end
	local queue = ContentProvider.RequestQueueSize
	biggestQueue = math.max(biggestQueue, queue)
	local queueDone = if biggestQueue > 0 then 1 - queue / biggestQueue else 1
	local timeDone = 1 - math.exp(-elapsed / 4)
	-- time keeps it moving; the download queue pushes it further
	local target = 0.85 * (0.55 * timeDone + 0.45 * queueDone * math.min(1, elapsed / 1.2))
	if game:IsLoaded() then
		-- loaded: glide toward the end over the minimum display time
		local glide = 0.97 * math.clamp(elapsed / (MIN_SECONDS - 0.3), 0, 1)
		target = math.max(target, glide)
		if not player.Character then
			target = math.min(target, 0.97)
		end
	else
		target = math.min(target, 0.88)
	end
	return target
end

local function statusText(value: number): string
	for _, entry in STATUS do
		if value < entry.below then
			return entry.text
		end
	end
	return STATUS[#STATUS].text
end

local function update(dt: number)
	local elapsed = os.clock() - startedAt
	local screen = gui.AbsoluteSize
	local shortSide = math.min(screen.X, screen.Y)

	for _, light in lights do
		local drift = elapsed * 0.35 + light.phase
		light.group.Position =
			UDim2.fromScale(light.x + math.sin(drift) * 0.012, light.y + math.cos(drift * 0.8) * 0.01)
		light.core.BackgroundTransparency = 0.8 + math.sin(elapsed * 7 + light.phase) * 0.025
	end

	local length = screen.Magnitude * 1.3
	local width = shortSide * 0.24
	for _, beam in beams do
		local angle = beam.base + math.sin(elapsed * beam.speed + beam.phase) * beam.swing
		local radians = math.rad(angle)
		local origin = Vector2.new(beam.x * screen.X, beam.y * screen.Y)
		local middle = origin + Vector2.new(math.cos(radians), math.sin(radians)) * (length / 2)
		for _, layer in beam.layers do
			local share = layer:GetAttribute("Width") :: number
			layer.Position = UDim2.fromOffset(middle.X, middle.Y)
			layer.Size = UDim2.fromOffset(length, width * share)
			layer.Rotation = angle
		end
	end

	for _, dust in particles do
		dust.y -= dust.speed * dt
		if dust.y < -0.03 then
			dust.y = 1.03
			dust.x = random:NextNumber(0.05, 0.95)
		end
		local sway = math.sin(elapsed * 0.9 + dust.phase) * dust.sway
		dust.frame.Position = UDim2.fromScale(dust.x + sway, dust.y)
		dust.frame.BackgroundTransparency = dust.base + math.sin(elapsed * 2.3 + dust.phase) * 0.12
	end

	local target = progressTarget(elapsed)
	if target > shown then
		local rate = if complete then 9 else 3.2
		shown += (target - shown) * (1 - math.exp(-dt * rate))
		if complete and 1 - shown < 0.003 then
			shown = 1
		end
	end
	fill.Size = UDim2.fromScale(shown, 1)
	head.Position = UDim2.fromScale(shown, 0.5)
	headGlow.Position = UDim2.fromScale(shown, 0.5)
	percent.Text = `{math.floor(shown * 100 + 0.001)}%`
	status.Text = statusText(shown)
	sheenGradient.Offset = Vector2.new((elapsed * 0.7) % 2.4 - 1.2, 0)
end

local heartbeat = RunService.Heartbeat:Connect(function(dt)
	local ok, err = pcall(update, dt)
	if not ok then
		warn(`[Loading] {err}`)
	end
end)

---------------------------------------------------------------------------
-- The show
---------------------------------------------------------------------------

local logoDone = false
local revealDone = false
local stopIdle: (() -> ())? = nil

local function revealWordmark()
	for _, letter in letters do
		local label = letter.label
		label.Position = UDim2.fromScale(0, 0.45)
		letter.scale.Scale = 1.55
		tween(label, 0.42, { Position = UDim2.fromScale(0, 0) }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		tween(label, 0.18, { TextTransparency = 0 })
		tween(letter.stroke, 0.3, { Transparency = 0.35 })
		tween(letter.scale, 0.42, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		task.wait(0.055)
	end
	task.wait(0.2)
	-- gold underline sweeps out from the middle
	tween(underline, 0.5, { Size = UDim2.fromScale(1.15, 0.018) }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	tween(underlineGlow, 0.7, { Size = UDim2.fromScale(1.5, 0.06) }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	task.wait(0.2)
	tagline.Position = UDim2.fromScale(0.5, 1.56)
	tween(tagline, 0.5, { TextTransparency = 0, Position = UDim2.fromScale(0.5, 1.5) })
	task.wait(0.5)
	revealDone = true
end

local function revealFooter()
	tween(status, 0.4, { TextTransparency = 0 })
	tween(percent, 0.4, { TextTransparency = 0 })
	tween(track, 0.4, { BackgroundTransparency = 0.15 })
	tween(trackStroke, 0.4, { Transparency = 0.4 })
	tween(head, 0.4, { BackgroundTransparency = 0 })
	tween(headGlow, 0.4, { BackgroundTransparency = 0.8 })
	tip.Text = TIPS[random:NextInteger(1, #TIPS)]
	tween(tip, 0.5, { TextTransparency = 0 })
end

local function rotateTips()
	local index = table.find(TIPS, tip.Text) or 1
	while alive and not leaving do
		task.wait(TIP_SECONDS)
		if not alive or leaving then
			return
		end
		tween(
			tip,
			0.25,
			{ TextTransparency = 1, Position = UDim2.fromScale(0.5, 0.55) },
			Enum.EasingStyle.Quad,
			Enum.EasingDirection.In
		).Completed:Wait()
		index = index % #TIPS + 1
		tip.Text = TIPS[index]
		tip.Position = UDim2.fromScale(0.5, 0.66)
		tween(tip, 0.35, { TextTransparency = 0, Position = UDim2.fromScale(0.5, 0.6) })
	end
end

local function overlayReady(): boolean
	local overlay = playerGui:FindFirstChild("CinematicOverlay")
	return overlay ~= nil and overlay:IsA("ScreenGui") and overlay.Enabled
end

-- Fades to black, then fades the black away over whatever is underneath:
-- the intro's own black screen (seamless) or, if there is no intro, the game.
local function leave()
	leaving = true
	tween(lockupScale, 0.55, { Scale = 1.12 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	tween(cover, 0.5, { BackgroundTransparency = 0 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In).Completed:Wait()
	alive = false
	heartbeat:Disconnect()
	if stopIdle then
		stopIdle()
	end
	for _, child in gui:GetChildren() do
		if child ~= cover then
			child:Destroy()
		end
	end
	task.wait(0.1)
	tween(cover, 0.45, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out).Completed:Wait()
	gui:Destroy()
end

-- The intro hides every other ScreenGui when it starts. If that happens
-- before the logo has finished, stay up (the intro is still black under
-- us); once we are on the way out, just go.
gui:GetPropertyChangedSignal("Enabled"):Connect(function()
	if gui.Enabled or not gui.Parent then
		return
	end
	if leaving then
		destroyScreen()
	else
		gui.Enabled = true
	end
end)

local function run()
	tween(cover, 0.6, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	tween(lockupScale, 6, { Scale = 1 }, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	task.spawn(function()
		Logo.animateIn(logo)
		logoDone = true
		if alive then
			stopIdle = Logo.startIdle(logo)
		end
	end)
	task.delay(0.5, revealFooter)
	task.delay(0.6, rotateTips)
	task.delay(1.9, revealWordmark)

	-- wait for the game, the character and the show (or give up at the max)
	while true do
		local elapsed = os.clock() - startedAt
		local ready = game:IsLoaded() and player.Character ~= nil
		if elapsed >= MAX_SECONDS then
			break
		end
		if ready and elapsed >= MIN_SECONDS and logoDone and revealDone then
			break
		end
		task.wait(0.1)
	end

	-- fill the bar and hold on "KICKOFF" for a beat
	complete = true
	local filling = os.clock()
	while shown < 1 and os.clock() - filling < 1.2 do
		task.wait()
	end
	task.wait(0.35)

	-- tell the intro it can start (IntroController waits for this), then hand
	-- off once the intro has the screen covered in black
	player:SetAttribute("LineupLabLoadingDone", true)
	local waiting = os.clock()
	while not overlayReady() and os.clock() - waiting < HANDOFF_WAIT_SECONDS do
		task.wait(0.1)
	end
	leave()
end

task.spawn(function()
	local ok, err = pcall(run)
	if not ok then
		warn(`[Loading] {err}`)
		player:SetAttribute("LineupLabLoadingDone", true)
		heartbeat:Disconnect()
		destroyScreen()
	end
end)
