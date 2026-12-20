--!strict
-- The Lineup Lab logo, rebuilt from plain UI (Frames, UICorner, UIGradient) so
-- it is on screen from the very first frame: an uploaded image would have to
-- download before it shows, and the loading screen is the one place that
-- can't wait for that.
--
--   Logo.build(parent, size)  adds the finished logo and returns its Frame
--   Logo.animateIn(logo)      plays the build-up and returns when it is done
--   Logo.startIdle(logo)      soft glow pulse and a shine now and then;
--                             returns a function that stops it
--
-- It matches static/icons/source2.png: a dark green rounded tile, a white
-- outlined football tilted up to the right, and a mint bar chart with a
-- rising arrow inside the ball. All shapes are worked out in "tile units"
-- (0 to 1 across the square tile), so it stays sharp at any size.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

-- Leave empty to use the logo rebuilt below.
-- To show the real PNG instead: upload static/icons/source2.png in
-- Creator Hub > Development Items > Images (or Studio's Asset Manager >
-- Import), copy its id and paste it here, e.g. "rbxassetid://1234567890".
-- The image then shows (with the same pop-in and shine) once it downloads.
local LOGO_IMAGE_ID = ""

local Logo = {}

local WHITE = Color3.new(1, 1, 1)
local MINT = Color3.fromHex("#8EF0C2")
local MINT_LIGHT = Color3.fromHex("#B8F9DA")
local MINT_DEEP = Color3.fromHex("#62DCA4")
local GLOW = Color3.fromHex("#3FE0A0")
local TILE_TOP = Color3.fromHex("#2F6B5E")
local TILE_BOTTOM = Color3.fromHex("#163A30")

local TILE_CORNER = 0.225

-- The football, in tile units
local BALL_X, BALL_Y = 0.5, 0.475
local BALL_ANGLE = math.rad(-20) -- negative tilts the right end up
local BALL_HALF_LENGTH = 0.375
local BALL_HALF_WIDTH = 0.205
local BALL_POINTINESS = 0.72 -- 0.5 is a plain ellipse, 1 a sharp lens
local OUTLINE_SEGMENTS = 56 -- even; half go over the top, half underneath
local OUTLINE_THICKNESS = 0.024
local INNER_THICKNESS = 0.014
local STRIPE_THICKNESS = 0.048
local LACE_THICKNESS = 0.017
local LACE_HALF_LENGTH = 0.031

-- The chart, in tile units (not tilted)
local BAR_BOTTOM = 0.632
local BARS = {
	{ left = 0.381, right = 0.438, top = 0.560 },
	{ left = 0.474, right = 0.530, top = 0.510 },
	{ left = 0.569, right = 0.626, top = 0.412 },
}
local LINE_POINTS = { Vector2.new(0.363, 0.556), Vector2.new(0.471, 0.452), Vector2.new(0.542, 0.478) }
local ARROW_TIP = Vector2.new(0.662, 0.326)
local ARROW_LENGTH = 0.066
local ARROW_HALF_WIDTH = 0.036
local LINE_THICKNESS = 0.019

type Segment = {
	frame: Frame,
	from: Vector2,
	to: Vector2,
	thickness: number,
}

type Bar = {
	frame: Frame,
	height: number,
}

type Fade = {
	object: GuiObject,
	base: number,
}

type Parts = {
	root: Frame,
	scale: UIScale,
	fades: { Fade },
	glows: { Fade },
	shine: Frame,
	shineGradient: UIGradient,
	outlineTop: { Segment },
	outlineBottom: { Segment },
	inner: { Segment },
	stripes: { Segment },
	laces: { Segment },
	bars: { Bar },
	line: { Segment },
	arrow: Frame?,
	arrowScale: UIScale?,
}

local registry: { [Frame]: Parts } = setmetatable({}, { __mode = "k" }) :: any

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

-- Runs `step` every frame for `duration` seconds with an eased 0..1 value,
-- and returns when it is done. Wrap in task.spawn to run it alongside others.
local function animate(duration: number, style: Enum.EasingStyle, direction: Enum.EasingDirection, step: (number) -> ())
	local started = os.clock()
	step(0)
	while true do
		RunService.Heartbeat:Wait()
		local t = math.min((os.clock() - started) / duration, 1)
		step(TweenService:GetValue(t, style, direction))
		if t >= 1 then
			return
		end
	end
end
Logo.animate = animate

local function tween(
	object: Instance,
	seconds: number,
	goal: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
)
	local info = TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, direction or Enum.EasingDirection.Out)
	local t = TweenService:Create(object, info, goal)
	t:Play()
	return t
end

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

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

-- Puts a rounded bar from `a` to `b` (in its parent's 0..1 space; the parent
-- must be square). The rounded caps are centred on the end points, so
-- segments that share a point join without a gap.
local function place(frame: Frame, a: Vector2, b: Vector2, thickness: number)
	local delta = b - a
	local middle = (a + b) / 2
	frame.Position = UDim2.fromScale(middle.X, middle.Y)
	frame.Size = UDim2.fromScale(delta.Magnitude + thickness, thickness)
	frame.Rotation = math.deg(math.atan2(delta.Y, delta.X))
end

local function newSegment(
	parent: Instance,
	a: Vector2,
	b: Vector2,
	thickness: number,
	color: Color3,
	transparency: number,
	z: number
): Segment
	local frame = newFrame(parent, "Segment", color, transparency, z)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	corner(frame, UDim.new(0.5, 0))
	place(frame, a, b, thickness)
	return { frame = frame, from = a, to = b, thickness = thickness }
end

-- Shows the part of a segment between fractions `startAt` and `endAt`.
local function drawPart(segment: Segment, startAt: number, endAt: number)
	if endAt <= startAt then
		segment.frame.Visible = false
		return
	end
	segment.frame.Visible = true
	local a = segment.from:Lerp(segment.to, startAt)
	local b = segment.from:Lerp(segment.to, endAt)
	place(segment.frame, a, b, segment.thickness)
end

-- Draws a list of segments one after another, like a pen, over `seconds`.
local function drawPath(segments: { Segment }, seconds: number, style: Enum.EasingStyle?)
	local count = #segments
	if count == 0 then
		return
	end
	animate(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, function(alpha)
		local reached = alpha * count
		for index, segment in segments do
			drawPart(segment, 0, math.clamp(reached - (index - 1), 0, 1))
		end
	end)
end

-- Grows a segment out from its middle (with the easing's overshoot).
local function popSegment(segment: Segment, seconds: number)
	animate(seconds, Enum.EasingStyle.Back, Enum.EasingDirection.Out, function(alpha)
		local half = alpha / 2
		drawPart(segment, 0.5 - half, 0.5 + half)
	end)
end

---------------------------------------------------------------------------
-- Geometry
---------------------------------------------------------------------------

-- Ball-local (u along the ball, v across it) to tile units.
local function ballPoint(u: number, v: number): Vector2
	local c, s = math.cos(BALL_ANGLE), math.sin(BALL_ANGLE)
	return Vector2.new(BALL_X + u * c - v * s, BALL_Y + u * s + v * c)
end

-- A point on the ball's edge. t = pi is the left tip, t = 0 the right tip;
-- pi..2pi runs over the top, 0..pi underneath.
local function edge(t: number): (number, number)
	local sinT = math.sin(t)
	local u = BALL_HALF_LENGTH * math.cos(t)
	local v = BALL_HALF_WIDTH * math.sign(sinT) * math.abs(sinT) ^ (2 * BALL_POINTINESS)
	return u, v
end

-- How far the edge is from the centre line at a given u.
local function edgeHalfWidth(u: number): number
	local k = math.max(0, 1 - (u / BALL_HALF_LENGTH) ^ 2)
	return BALL_HALF_WIDTH * k ^ BALL_POINTINESS
end

-- An arc inside the ball, shrunk by (su, sv), from t0 to t1.
local function innerArc(
	parent: Instance,
	su: number,
	sv: number,
	t0: number,
	t1: number,
	pieces: number,
	z: number
): { Segment }
	local list = {}
	for i = 0, pieces - 1 do
		local ua, va = edge(t0 + (t1 - t0) * i / pieces)
		local ub, vb = edge(t0 + (t1 - t0) * (i + 1) / pieces)
		local a = ballPoint(ua * su, va * sv)
		local b = ballPoint(ub * su, vb * sv)
		table.insert(list, newSegment(parent, a, b, INNER_THICKNESS, WHITE, 0.08, z))
	end
	return list
end

---------------------------------------------------------------------------
-- Building
---------------------------------------------------------------------------

local function addGlowAndShadow(root: Frame, parts: Parts)
	-- soft mint halo behind the tile (stacked see-through circles)
	for i, size in { 1.7, 1.45, 1.25 } do
		local glow = newFrame(root, "Glow", GLOW, 0.955 - i * 0.012, 1)
		glow.AnchorPoint = Vector2.new(0.5, 0.5)
		glow.Position = UDim2.fromScale(0.5, 0.5)
		glow.Size = UDim2.fromScale(size, size)
		corner(glow, UDim.new(0.5, 0))
		table.insert(parts.glows, { object = glow, base = glow.BackgroundTransparency })
	end
	-- drop shadow, two soft layers
	for i, spec in { { size = 1.08, alpha = 0.86 }, { size = 1.02, alpha = 0.66 } } do
		local shadow = newFrame(root, "Shadow", Color3.new(0, 0, 0), spec.alpha, 1 + i)
		shadow.AnchorPoint = Vector2.new(0.5, 0.5)
		shadow.Position = UDim2.fromScale(0.5, 0.535)
		shadow.Size = UDim2.fromScale(spec.size, spec.size)
		corner(shadow, UDim.new(TILE_CORNER, 0))
		table.insert(parts.fades, { object = shadow, base = shadow.BackgroundTransparency })
	end
end

local function addShine(tile: GuiObject, parts: Parts)
	local shine = newFrame(tile, "Shine", WHITE, 0, 20)
	shine.Size = UDim2.fromScale(1, 1)
	shine.Visible = false
	corner(shine, UDim.new(TILE_CORNER, 0))
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 24
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.4, 1),
		NumberSequenceKeypoint.new(0.47, 0.72),
		NumberSequenceKeypoint.new(0.5, 0.45),
		NumberSequenceKeypoint.new(0.53, 0.72),
		NumberSequenceKeypoint.new(0.6, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Offset = Vector2.new(-1, 0)
	gradient.Parent = shine
	parts.shine = shine
	parts.shineGradient = gradient
end

local function buildTile(root: Frame, parts: Parts): Frame
	local tile = newFrame(root, "Tile", WHITE, 0, 4)
	tile.AnchorPoint = Vector2.new(0.5, 0.5)
	tile.Position = UDim2.fromScale(0.5, 0.5)
	tile.Size = UDim2.fromScale(1, 1)
	corner(tile, UDim.new(TILE_CORNER, 0))
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Color = ColorSequence.new(TILE_TOP, TILE_BOTTOM)
	gradient.Parent = tile
	local rim = Instance.new("UIStroke")
	rim.Color = WHITE
	rim.Transparency = 0.86
	rim.Thickness = 1.5
	rim.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	rim.Parent = tile
	table.insert(parts.fades, { object = tile, base = 0 })

	-- glassy light across the top half
	local gloss = newFrame(tile, "Gloss", WHITE, 0.9, 1)
	gloss.Size = UDim2.fromScale(1, 0.55)
	corner(gloss, UDim.new(TILE_CORNER, 0))
	local glossGradient = Instance.new("UIGradient")
	glossGradient.Rotation = 90
	glossGradient.Transparency = NumberSequence.new(0, 1)
	glossGradient.Parent = gloss
	table.insert(parts.fades, { object = gloss, base = 0.9 })
	return tile
end

local function buildBall(tile: Frame, parts: Parts)
	-- outline: two halves from the left tip, so it can draw like a pincer
	local half = OUTLINE_SEGMENTS // 2
	for i = 0, half - 1 do
		local overTop = math.pi + math.pi * i / half
		local overTopNext = math.pi + math.pi * (i + 1) / half
		local under = math.pi - math.pi * i / half
		local underNext = math.pi - math.pi * (i + 1) / half
		local ua, va = edge(overTop)
		local ub, vb = edge(overTopNext)
		table.insert(
			parts.outlineTop,
			newSegment(tile, ballPoint(ua, va), ballPoint(ub, vb), OUTLINE_THICKNESS, WHITE, 0, 3)
		)
		ua, va = edge(under)
		ub, vb = edge(underNext)
		table.insert(
			parts.outlineBottom,
			newSegment(tile, ballPoint(ua, va), ballPoint(ub, vb), OUTLINE_THICKNESS, WHITE, 0, 3)
		)
	end

	-- the second, inner line of the hand-drawn look: the lace seam over the
	-- top and a panel line underneath, both running stripe to stripe
	for _, segment in innerArc(tile, 0.92, 0.68, math.pi + 0.78, 2 * math.pi - 0.78, 12, 2) do
		table.insert(parts.inner, segment)
	end
	for _, segment in innerArc(tile, 0.92, 0.86, math.pi - 0.78, 0.78, 12, 2) do
		table.insert(parts.inner, segment)
	end

	-- the two stripes near the ends
	for _, side in { -1, 1 } do
		local u = side * 0.7 * BALL_HALF_LENGTH
		local reach = edgeHalfWidth(u) - STRIPE_THICKNESS * 0.42
		table.insert(
			parts.stripes,
			newSegment(tile, ballPoint(u, -reach), ballPoint(u, reach), STRIPE_THICKNESS, WHITE, 0, 4)
		)
	end

	-- five laces sitting on the seam
	for i = 0, 4 do
		local u = (-0.28 + 0.125 * i) * BALL_HALF_LENGTH
		local t = 2 * math.pi - math.acos(math.clamp(u / (0.92 * BALL_HALF_LENGTH), -1, 1))
		local eu, ev = edge(t)
		local cu, cv = eu * 0.92, ev * 0.68
		table.insert(
			parts.laces,
			newSegment(
				tile,
				ballPoint(cu, cv - LACE_HALF_LENGTH),
				ballPoint(cu, cv + LACE_HALF_LENGTH),
				LACE_THICKNESS,
				WHITE,
				0,
				4
			)
		)
	end
end

local function buildChart(tile: Frame, parts: Parts)
	for i, spec in BARS do
		local bar = newFrame(tile, `Bar{i}`, WHITE, 0, 5)
		bar.AnchorPoint = Vector2.new(0, 1)
		bar.Position = UDim2.fromScale(spec.left, BAR_BOTTOM)
		local height = BAR_BOTTOM - spec.top
		bar.Size = UDim2.fromScale(spec.right - spec.left, height)
		corner(bar, UDim.new(0.08, 0))
		local gradient = Instance.new("UIGradient")
		gradient.Rotation = 90
		gradient.Color = ColorSequence.new(MINT_LIGHT, MINT_DEEP)
		gradient.Parent = bar
		table.insert(parts.bars, { frame = bar, height = height })
	end

	-- rising line: ends at the base of the arrowhead
	local direction = (ARROW_TIP - LINE_POINTS[#LINE_POINTS]).Unit
	local arrowBase = ARROW_TIP - direction * ARROW_LENGTH
	local points = table.clone(LINE_POINTS)
	table.insert(points, arrowBase)
	for i = 1, #points - 1 do
		table.insert(parts.line, newSegment(tile, points[i], points[i + 1], LINE_THICKNESS, MINT, 0, 6))
	end

	-- arrowhead: a filled triangle made of short bars, in its own square box
	-- so it can pop around its centre
	local box = 0.14
	local centre = arrowBase + direction * (ARROW_LENGTH / 3)
	local origin = centre - Vector2.new(box / 2, box / 2)
	local arrow = newFrame(tile, "Arrow", WHITE, 1, 6)
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Position = UDim2.fromScale(centre.X, centre.Y)
	arrow.Size = UDim2.fromScale(box, box)
	local arrowScale = Instance.new("UIScale")
	arrowScale.Parent = arrow
	local across = Vector2.new(-direction.Y, direction.X)
	local rows = 9
	for k = 1, rows do
		local along = (k - 0.5) / rows
		local middle = arrowBase + direction * (ARROW_LENGTH * along)
		local halfWidth = ARROW_HALF_WIDTH * (1 - along) + 0.003
		local a = (middle - across * halfWidth - origin) / box
		local b = (middle + across * halfWidth - origin) / box
		local seg = newSegment(arrow, a, b, ARROW_LENGTH / rows * 1.5 / box, MINT, 0, 6)
		seg.frame.Name = "ArrowRow"
	end
	parts.arrow = arrow
	parts.arrowScale = arrowScale
end

function Logo.build(parent: GuiObject, size: UDim2): Frame
	local root = Instance.new("Frame")
	root.Name = "LineupLabLogo"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = size
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = root
	local scale = Instance.new("UIScale")
	scale.Parent = root

	local parts: Parts = {
		root = root,
		scale = scale,
		fades = {},
		glows = {},
		shine = root, -- replaced by addShine
		shineGradient = Instance.new("UIGradient"), -- replaced by addShine
		outlineTop = {},
		outlineBottom = {},
		inner = {},
		stripes = {},
		laces = {},
		bars = {},
		line = {},
		arrow = nil,
		arrowScale = nil,
	}

	addGlowAndShadow(root, parts)
	if LOGO_IMAGE_ID ~= "" then
		local image = Instance.new("ImageLabel")
		image.Name = "Tile"
		image.BackgroundTransparency = 1
		image.Image = LOGO_IMAGE_ID
		image.ScaleType = Enum.ScaleType.Fit
		image.AnchorPoint = Vector2.new(0.5, 0.5)
		image.Position = UDim2.fromScale(0.5, 0.5)
		image.Size = UDim2.fromScale(1, 1)
		image.ZIndex = 4
		image.Parent = root
		addShine(image, parts)
	else
		local tile = buildTile(root, parts)
		buildBall(tile, parts)
		buildChart(tile, parts)
		addShine(tile, parts)
	end

	root.Parent = parent
	registry[root] = parts
	return root
end

---------------------------------------------------------------------------
-- Animation
---------------------------------------------------------------------------

local function sweepShine(parts: Parts, seconds: number)
	parts.shine.Visible = true
	parts.shineGradient.Offset = Vector2.new(-1, 0)
	local t = tween(
		parts.shineGradient,
		seconds,
		{ Offset = Vector2.new(1, 0) },
		Enum.EasingStyle.Sine,
		Enum.EasingDirection.InOut
	)
	t.Completed:Wait()
	parts.shine.Visible = false
end

local function hideAll(parts: Parts)
	parts.scale.Scale = 0.35
	for _, fade in parts.fades do
		fade.object.BackgroundTransparency = 1
	end
	for _, glow in parts.glows do
		glow.object.BackgroundTransparency = 1
	end
	local image = parts.root:FindFirstChild("Tile")
	if image and image:IsA("ImageLabel") then
		image.ImageTransparency = 1
	end
	for _, list in { parts.outlineTop, parts.outlineBottom, parts.inner, parts.stripes, parts.laces, parts.line } do
		for _, segment in list do
			segment.frame.Visible = false
		end
	end
	for _, bar in parts.bars do
		bar.frame.Size = UDim2.fromScale(bar.frame.Size.X.Scale, 0)
	end
	if parts.arrow and parts.arrowScale then
		parts.arrow.Visible = false
		parts.arrowScale.Scale = 0
	end
	parts.shine.Visible = false
end

-- Builds the logo up piece by piece. Returns when finished (about 3 s).
function Logo.animateIn(logo: Frame)
	local parts = registry[logo]
	if not parts then
		return
	end
	hideAll(parts)

	-- the tile lands with a soft overshoot
	tween(parts.scale, 0.65, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	for _, fade in parts.fades do
		tween(fade.object, 0.35, { BackgroundTransparency = fade.base })
	end
	for _, glow in parts.glows do
		tween(glow.object, 0.9, { BackgroundTransparency = glow.base })
	end
	local image = logo:FindFirstChild("Tile")
	if image and image:IsA("ImageLabel") then
		tween(image, 0.35, { ImageTransparency = 0 })
		task.wait(0.9)
		sweepShine(parts, 0.8)
		return
	end
	task.wait(0.3)

	-- the ball's outline draws in from the left tip, over and under at once
	task.spawn(drawPath, parts.outlineTop, 0.6)
	task.spawn(drawPath, parts.outlineBottom, 0.6)
	task.wait(0.42)
	task.spawn(drawPath, parts.inner, 0.45)
	task.wait(0.18)

	-- stripes, then the laces tick in one by one
	for _, stripe in parts.stripes do
		task.spawn(popSegment, stripe, 0.24)
		task.wait(0.08)
	end
	task.wait(0.08)
	for _, lace in parts.laces do
		task.spawn(popSegment, lace, 0.2)
		task.wait(0.065)
	end

	-- bars grow up from the bottom
	for _, bar in parts.bars do
		local frame = bar.frame
		tween(
			frame,
			0.42,
			{ Size = UDim2.fromScale(frame.Size.X.Scale, bar.height) },
			Enum.EasingStyle.Back,
			Enum.EasingDirection.Out
		)
		task.wait(0.1)
	end
	task.wait(0.18)

	-- the line draws segment by segment, then the arrow pops
	for _, segment in parts.line do
		drawPath({ segment }, 0.12, Enum.EasingStyle.Linear)
	end
	local arrow, arrowScale = parts.arrow, parts.arrowScale
	if arrow and arrowScale then
		arrow.Visible = true
		tween(arrowScale, 0.34, { Scale = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	end
	task.wait(0.22)

	-- a light sweep to finish
	sweepShine(parts, 0.75)
end

-- Gentle "alive" loop for while the logo sits on screen. Returns stop().
function Logo.startIdle(logo: Frame): () -> ()
	local parts = registry[logo]
	if not parts then
		return function() end
	end
	local running = true
	local started = os.clock()
	local pulse = RunService.Heartbeat:Connect(function()
		local wave = (math.sin((os.clock() - started) * 2.2) + 1) / 2
		for _, glow in parts.glows do
			glow.object.BackgroundTransparency = glow.base + 0.025 - wave * 0.03
		end
	end)
	task.spawn(function()
		while running and logo.Parent do
			task.wait(3.2)
			if running and logo.Parent then
				sweepShine(parts, 0.85)
			end
		end
	end)
	return function()
		running = false
		pulse:Disconnect()
	end
end

return Logo
