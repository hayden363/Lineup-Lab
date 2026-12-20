--!strict
-- HeroArt: a hero's card portrait, drawn only from Frames, UICorner,
-- UIGradient, UIStroke and TextLabels so it is on screen at once (no image
-- has to download) and stays sharp at any size.
--
--   HeroArt.portrait(def, tierName?)  a Frame that fills its parent
--
-- Layers, back to front:
--   Base       a gradient in the hero's accent and jersey colours
--   Backdrop   one of six patterns: Rays, Grid (a neon floor), Stripes,
--              Halftone, Burst (a comic starburst) or Aurora
--   Aurora     Elite and up: a slowly turning tier-coloured glow
--   Motif      a big emblem behind the player's shoulder: Bolt, Star,
--              Flame, Comet, Crown, Wave, Gear, Moon, Rocket or Waffle
--   Bust       a chest-up cartoon player: a shaded jersey with a faint
--              pinstripe weave, sleeve stripes and the number, shoulder pads
--              with trim, a helmet in one of six styles (Classic cage, Visor,
--              Stripe, Wings, Flame decals, Retro single bar) with shading, a
--              gloss and a rim light in the accent colour, a face (Grin,
--              Focus, Shades, Beard, Mustache, Wink), a soft shadow under the
--              chin and a metal-sheen face mask that casts a faint shadow
--   Sweep      Star and up: a light sweep every few seconds
--   Sparkles   Elite and up: a few sparkles drifting up
--
-- If def.art.imageId is set, that image is drawn instead of the bust (the
-- backdrop and motif stay).
--
-- The motif and the bust are laid out in a square "stage" anchored to the
-- bottom-centre of the portrait, in stage units (0 to 1 both ways), so
-- rotated bars keep their shape whatever the portrait's proportions.
--
-- ZIndex: the portrait uses 4 to 24 (see Z below). Put card text over it at
-- 25 or more. Animations are skipped when Kit.lowGraphics() is true, and
-- every loop stops when the portrait is destroyed or taken off screen.
--
-- Every hero is an original character; none is based on a real person.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Heroes = require(Shared:WaitForChild("Heroes"))

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)

local HeroArt = {}

local HEX = Color3.fromHex
local V = Vector2.new
local WHITE = Theme.Color.White
local BLACK = Theme.Color.Black
local INK = Theme.Color.Background
local PUPIL = HEX("#111827")
local MOUTH = HEX("#4A1420")
local TONGUE = HEX("#F87171")
local BLUSH = HEX("#FF7A8A")
local LENS = HEX("#05070D")
local BUTTER = HEX("#FFE9A8")
local FIRE = HEX("#FFB020")

-- ZIndex layers. Children are always above their parents too, so this works
-- with both Sibling and Global ZIndexBehavior.
local Z = {
	Base = 4,
	Pattern = 5,
	Fade = 6,
	Aurora = 7,
	Glow = 8,
	Motif = 9, -- the motif uses 9 to 12
	Jersey = 12,
	Pads = 13,
	Trim = 14,
	Number = 15,
	Shell = 16,
	Decal = 17,
	Face = 18,
	Feature = 19,
	Detail = 20,
	Mask = 21,
	Glint = 22,
	Sweep = 23,
	Sparkle = 24,
}
HeroArt.TOP_Z = Z.Sparkle

local TIER_RANK: { [string]: number } = {
	Rookie = 1,
	Pro = 2,
	Star = 3,
	Elite = 4,
	Prime = 5,
	Icon = 6,
}

-- Helpers --------------------------------------------------------------------

local function box(parent: Instance, props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	props.Parent = parent
	return Kit.new("Frame", props, children) :: Frame
end

local function corner(scale: number): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(scale, 0) }) :: UICorner
end

local function fade(points: { { number } }, rotation: number?): UIGradient
	local keys = {}
	for _, point in points do
		table.insert(keys, NumberSequenceKeypoint.new(point[1], point[2]))
	end
	return Kit.new("UIGradient", {
		Transparency = NumberSequence.new(keys),
		Rotation = rotation or 0,
	}) :: UIGradient
end

local function colorSequence(colors: { Color3 }): ColorSequence
	if #colors == 1 then
		return ColorSequence.new(colors[1])
	end
	local keys = {}
	for i, c in colors do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), c))
	end
	return ColorSequence.new(keys)
end

type ShapeOpts = { corner: number?, rotation: number?, transparency: number?, name: string? }

-- A rectangle centred on `center`, in the parent's scale units.
local function rect(
	parent: Instance,
	center: Vector2,
	w: number,
	h: number,
	color: Color3,
	z: number,
	opts: ShapeOpts?
): Frame
	local o: ShapeOpts = opts or {}
	local children: { Instance } = {}
	if o.corner then
		table.insert(children, corner(o.corner))
	end
	return box(parent, {
		Name = o.name or "Shape",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(center.X, center.Y),
		Size = UDim2.fromScale(w, h),
		Rotation = o.rotation or 0,
		BackgroundColor3 = color,
		BackgroundTransparency = o.transparency or 0,
		ZIndex = z,
	}, children)
end

local function disc(
	parent: Instance,
	center: Vector2,
	w: number,
	h: number,
	color: Color3,
	z: number,
	transparency: number?
): Frame
	return rect(parent, center, w, h, color, z, { corner = 0.5, transparency = transparency, name = "Disc" })
end

-- A rounded bar from `a` to `b`. Only for SQUARE parents: scale units must
-- mean the same number of pixels both ways for the angle to be right. The
-- bar's own x axis runs from `a` to `b`, so a UIGradient with Rotation 0
-- goes from `a` (offset 0) to `b` (offset 1).
local function bar(
	parent: Instance,
	a: Vector2,
	b: Vector2,
	thickness: number,
	color: Color3,
	z: number,
	transparency: number?
): Frame
	local d = b - a
	return rect(parent, (a + b) / 2, d.Magnitude + thickness, thickness, color, z, {
		corner = 0.5,
		rotation = math.deg(math.atan2(d.Y, d.X)),
		transparency = transparency,
		name = "Bar",
	})
end

-- A square group (for a square parent), e.g. to rotate a drawing as one.
local function group(parent: Instance, center: Vector2, size: number, z: number, rotation: number?): Frame
	return box(parent, {
		Name = "Group",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(center.X, center.Y),
		Size = UDim2.fromScale(size, size),
		Rotation = rotation or 0,
		ZIndex = z,
	})
end

-- A teardrop pointing up (rotate it to point elsewhere), `size` across.
-- A circle and a square turned 45 degrees whose sides meet the circle
-- exactly where its corners are, so the outline is smooth.
local function teardrop(parent: Instance, center: Vector2, size: number, rotation: number, color: Color3, z: number)
	local g = group(parent, center, size, z, rotation)
	g.Name = "Teardrop"
	disc(g, V(0.5, 0.62), 0.72, 0.72, color, z)
	rect(g, V(0.5, 0.365), 0.36, 0.36, color, z, { rotation = 45, corner = 0.12 })
end

-- A four-point twinkle (square parents only).
local function twinkle(parent: Instance, center: Vector2, size: number, color: Color3, z: number)
	rect(parent, center, size, size * 0.2, color, z, { corner = 0.5, name = "Twinkle" })
	rect(parent, center, size * 0.2, size, color, z, { corner = 0.5, name = "Twinkle" })
end

-- Keeps strokes proportional to `host`'s width, with one listener for all.
type Outline = (stroke: UIStroke, fraction: number, minimum: number?) -> UIStroke
local function strokeScaler(host: GuiObject): Outline
	local list: { { stroke: UIStroke, fraction: number, minimum: number } } = {}
	host:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local w = host.AbsoluteSize.X
		for _, spec in list do
			spec.stroke.Thickness = math.max(spec.minimum, w * spec.fraction)
		end
	end)
	return function(stroke: UIStroke, fraction: number, minimum: number?): UIStroke
		local spec = { stroke = stroke, fraction = fraction, minimum = minimum or 1 }
		table.insert(list, spec)
		stroke.Thickness = math.max(spec.minimum, host.AbsoluteSize.X * fraction)
		return stroke
	end
end

-- The same layout every time for the same hero.
local function seedFor(id: string): number
	local seed = 7
	for i = 1, #id do
		seed = (seed * 31 + string.byte(id, i)) % 2147483647
	end
	return seed
end

-- Animation loops (the same rules as PlayCard) ---------------------------------

-- Runs `step` every `every` seconds while `owner` is on screen; stops for
-- good when it is destroyed or taken out of the game after being shown.
local function whileShown(owner: Instance, every: number, step: () -> ())
	local alive = true
	owner.Destroying:Once(function()
		alive = false
	end)
	task.spawn(function()
		local wasShown = false
		while alive do
			if owner:IsDescendantOf(game) then
				wasShown = true
				if not Kit.lowGraphics() then
					step()
				end
			elseif wasShown then
				return
			end
			task.wait(every)
		end
	end)
end

-- An endless tween, cancelled when `owner` is destroyed, unparented, or
-- leaves the game after it had been in it (a screen dropped the card, or one
-- of its parents, without destroying it).
local function loopTween(owner: Instance, target: Instance, info: TweenInfo, goal: { [string]: any })
	local tween = TweenService:Create(target, info, goal)
	tween:Play()
	owner.Destroying:Once(function()
		tween:Cancel()
	end)
	local shown = owner:IsDescendantOf(game)
	local conn: RBXScriptConnection? = nil
	conn = owner.AncestryChanged:Connect(function()
		if owner:IsDescendantOf(game) then
			shown = true
		elseif shown or not owner.Parent then
			if conn then
				conn:Disconnect()
			end
			tween:Cancel()
		end
	end)
end

-- Backdrops ----------------------------------------------------------------------
-- Drawn in `bg`, a square a bit bigger than the portrait, centred on it.

type Palette = {
	primary: Color3,
	secondary: Color3,
	accent: Color3,
	skin: Color3,
}

local function rays(bg: Frame, pal: Palette)
	local c = V(0.5, 0.39)
	for i = 0, 8 do
		local even = i % 2 == 0
		local ray =
			rect(bg, c, 1.7, if even then 0.12 else 0.06, if even then pal.accent else pal.secondary, Z.Pattern, {
				rotation = i * 20,
				name = "Ray",
			})
		local mid = if even then 0.45 else 0.72
		fade({ { 0, 0.94 }, { 0.5, mid }, { 1, 0.94 } }).Parent = ray
	end
end

-- A neon floor running to a horizon, with faint lines in the sky.
local function grid(bg: Frame, pal: Palette)
	local horizon = 0.54
	rect(bg, V(0.5, horizon), 1, 0.09, pal.accent, Z.Pattern, { transparency = 0.82, name = "HorizonGlow" })
	rect(bg, V(0.5, horizon), 1, 0.012, pal.accent:Lerp(WHITE, 0.3), Z.Pattern, {
		transparency = 0.15,
		name = "Horizon",
	})
	for i = 1, 5 do
		local y = horizon + (1 - horizon) * (i / 5) ^ 1.6
		rect(bg, V(0.5, y), 1, 0.007, pal.accent, Z.Pattern, { transparency = 0.45, name = "FloorLine" })
	end
	for i = -3, 3 do
		bar(bg, V(0.5 + i * 0.05, horizon), V(0.5 + i * 0.34, 1.05), 0.007, pal.accent, Z.Pattern, 0.5)
	end
	for i = 1, 5 do
		rect(bg, V(i / 6, horizon / 2), 0.005, horizon, pal.secondary, Z.Pattern, {
			transparency = 0.88,
			name = "SkyLine",
		})
	end
end

local function stripes(bg: Frame, pal: Palette)
	for i = 0, 4 do
		local x = 0.08 + i * 0.21
		rect(bg, V(x, 0.5), 0.13, 2, if i % 2 == 0 then pal.accent else pal.secondary, Z.Pattern, {
			rotation = 32,
			transparency = if i % 2 == 0 then 0.68 else 0.84,
			name = "Stripe",
		})
		rect(bg, V(x + 0.105, 0.5), 0.022, 2, pal.secondary, Z.Pattern, {
			rotation = 32,
			transparency = 0.78,
			name = "Pinstripe",
		})
	end
end

-- Comic-print dots, big in the lower left and fading to the upper right.
local function halftone(bg: Frame, pal: Palette)
	for row = 0, 4 do
		for col = 0, 4 do
			local x = 0.1 + col * 0.2 + (row % 2) * 0.1
			local y = 0.12 + row * 0.19
			local t = math.clamp(((1 - x) + y) / 2, 0, 1)
			local s = 0.025 + 0.11 * t
			disc(bg, V(x, y), s, s, pal.accent, Z.Pattern, 0.35 + 0.35 * (1 - t))
		end
	end
end

-- A comic "pow" burst behind the player with speed lines around it.
local function burst(bg: Frame, pal: Palette)
	local c = V(0.5, 0.39)
	for i = 0, 2 do
		rect(bg, c, 0.8, 0.8, pal.accent, Z.Pattern, { rotation = i * 30, transparency = 0.6, name = "BurstOuter" })
	end
	for i = 0, 2 do
		rect(bg, c, 0.52, 0.52, pal.secondary, Z.Pattern, {
			rotation = 15 + i * 30,
			transparency = 0.7,
			name = "BurstInner",
		})
	end
	for i = 0, 7 do
		local a = math.rad(22.5 + i * 45)
		local dir = V(math.cos(a), math.sin(a))
		bar(bg, c + dir * 0.48, c + dir * 0.66, 0.014, pal.secondary, Z.Pattern, 0.45)
	end
end

local function aurora(bg: Frame, pal: Palette, rng: Random)
	local bands = {
		{ y = 0.27, rotation = -12, color = pal.accent },
		{ y = 0.42, rotation = 8, color = pal.secondary },
		{ y = 0.57, rotation = -5, color = pal.accent:Lerp(pal.primary, 0.4) },
	}
	for _, spec in bands do
		local band = rect(bg, V(0.5, spec.y), 1.5, 0.17, WHITE, Z.Pattern, {
			corner = 0.5,
			rotation = spec.rotation,
			name = "Band",
		})
		Kit.new("UIGradient", {
			Color = colorSequence({ spec.color, spec.color:Lerp(WHITE, 0.35), spec.color }),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 0.5),
				NumberSequenceKeypoint.new(0.7, 0.6),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = band,
		})
	end
	for _ = 1, 7 do
		local s = 0.01 + rng:NextNumber() * 0.012
		disc(bg, V(0.1 + rng:NextNumber() * 0.8, 0.08 + rng:NextNumber() * 0.4), s, s, WHITE, Z.Pattern, 0.2)
	end
end

local function drawBackdrop(root: Frame, art: Types.HeroArt, pal: Palette, rng: Random)
	local top = pal.accent:Lerp(INK, 0.5)
	local bottom = pal.primary:Lerp(INK, 0.72)
	box(root, {
		Name = "Base",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		ZIndex = Z.Base,
	}, { Kit.gradient(top, bottom, 90) })
	local bg = box(root, {
		Name = "Backdrop",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1.25, 1.25),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		ZIndex = Z.Pattern,
	})
	local kind = art.backdrop
	if kind == "Rays" then
		rays(bg, pal)
	elseif kind == "Grid" then
		grid(bg, pal)
	elseif kind == "Stripes" then
		stripes(bg, pal)
	elseif kind == "Halftone" then
		halftone(bg, pal)
	elseif kind == "Burst" then
		burst(bg, pal)
	else
		aurora(bg, pal, rng)
	end
	-- the bottom fades to ink so the shoulders sit on something
	local floor = box(root, {
		Name = "FloorFade",
		AnchorPoint = V(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.42),
		BackgroundColor3 = INK,
		ZIndex = Z.Fade,
	})
	fade({ { 0, 1 }, { 1, 0.3 } }, 90).Parent = floor
end

-- Motifs --------------------------------------------------------------------------
-- Drawn in `g`, a square frame; `main` is the emblem colour, `detail` the
-- second colour and `dark` a deep shade for holes and craters.

type MotifColors = { main: Color3, detail: Color3, dark: Color3 }

local function boltMotif(g: Frame, c: MotifColors, z: number)
	local r = group(g, V(0.5, 0.5), 1, z, 10)
	local path = { V(0.66, 0.05), V(0.37, 0.5), V(0.66, 0.5), V(0.36, 0.95) }
	for i = 1, 3 do
		bar(r, path[i], path[i + 1], 0.17, c.main, z)
	end
	for i = 1, 3 do
		bar(r, path[i], path[i + 1], 0.055, c.detail, z + 1)
	end
end

-- A sheriff-style star: five tapered arms with a ball on each tip.
local function starMotif(g: Frame, c: MotifColors, z: number)
	local center = V(0.5, 0.52)
	for k = 0, 4 do
		local a = math.rad(-90 + k * 72)
		local dir = V(math.cos(a), math.sin(a))
		bar(g, center, center + dir * 0.26, 0.24, c.main, z)
		bar(g, center, center + dir * 0.41, 0.12, c.main, z)
		disc(g, center + dir * 0.43, 0.12, 0.12, c.detail, z + 1)
	end
	disc(g, center, 0.38, 0.38, c.main, z)
	disc(g, center, 0.17, 0.17, c.detail, z + 1)
end

local function flameMotif(g: Frame, c: MotifColors, z: number)
	local core = c.detail:Lerp(HEX("#FFE27A"), 0.5)
	teardrop(g, V(0.27, 0.64), 0.5, -28, c.main, z)
	teardrop(g, V(0.73, 0.64), 0.5, 28, c.main, z)
	teardrop(g, V(0.5, 0.52), 0.92, 0, c.main, z)
	teardrop(g, V(0.5, 0.66), 0.5, 0, core, z + 1)
end

local function cometMotif(g: Frame, c: MotifColors, z: number)
	local head = V(0.68, 0.32)
	local dir = (V(0.1, 0.88) - head).Unit
	local perp = V(-dir.Y, dir.X)
	local tail = bar(g, head, head + dir * 0.78, 0.3, c.main, z)
	fade({ { 0, 0.05 }, { 0.55, 0.55 }, { 1, 1 } }).Parent = tail
	for _, side in { 1, -1 } do
		local start = head + perp * (0.12 * side)
		local streak = bar(g, start, start + dir * 0.62, 0.07, c.detail, z + 1)
		fade({ { 0, 0.1 }, { 1, 1 } }).Parent = streak
	end
	disc(g, head, 0.52, 0.52, c.main, z, 0.72)
	disc(g, head, 0.34, 0.34, c.main, z + 1)
	disc(g, head + V(-0.04, -0.04), 0.13, 0.13, c.detail, z + 2)
end

local function crownMotif(g: Frame, c: MotifColors, z: number)
	-- diamonds whose lower halves hide behind the band, so only points show
	rect(g, V(0.25, 0.6), 0.3, 0.3, c.main, z, { rotation = 45, corner = 0.08 })
	rect(g, V(0.75, 0.6), 0.3, 0.3, c.main, z, { rotation = 45, corner = 0.08 })
	rect(g, V(0.5, 0.6), 0.42, 0.42, c.main, z, { rotation = 45, corner = 0.08 })
	rect(g, V(0.5, 0.745), 0.94, 0.31, c.main, z + 1, { corner = 0.2, name = "Band" })
	rect(g, V(0.5, 0.65), 0.86, 0.03, c.dark, z + 2, { corner = 0.5, transparency = 0.3, name = "BandTrim" })
	for _, tip in { V(0.25, 0.39), V(0.75, 0.39), V(0.5, 0.3) } do
		disc(g, tip, 0.11, 0.11, c.detail, z + 1)
	end
	for _, x in { 0.27, 0.5, 0.73 } do
		disc(g, V(x, 0.77), 0.1, 0.1, c.detail, z + 2)
	end
end

-- Rows of half circles: a scalloped wave.
local function waveMotif(g: Frame, c: MotifColors, z: number, outline: Outline)
	local rows = {
		{ y = 0.3, xs = { 0.2, 0.5, 0.8 }, color = c.main },
		{ y = 0.52, xs = { 0.35, 0.65 }, color = c.detail },
		{ y = 0.74, xs = { 0.2, 0.5, 0.8 }, color = c.main },
	}
	for _, row in rows do
		for _, x in row.xs do
			local ring = disc(g, V(x, row.y), 0.24, 0.24, WHITE, z, 1)
			ring.Name = "Arc"
			local s = outline(Kit.stroke(row.color, 2), 0.06 * 0.56, 1.5)
			fade({ { 0, 0 }, { 0.5, 0 }, { 0.53, 1 }, { 1, 1 } }, 90).Parent = s
			s.Parent = ring
		end
	end
end

local function gearMotif(g: Frame, c: MotifColors, z: number)
	local center = V(0.5, 0.5)
	for k = 0, 7 do
		local a = math.rad(k * 45)
		rect(g, center + V(math.cos(a), math.sin(a)) * 0.37, 0.17, 0.2, c.main, z, {
			rotation = k * 45 + 90,
			corner = 0.18,
			name = "Tooth",
		})
	end
	disc(g, center, 0.66, 0.66, c.main, z)
	disc(g, center, 0.4, 0.4, c.detail, z + 1)
	disc(g, center, 0.22, 0.22, c.dark, z + 2)
end

-- A crescent: a thick ring with its upper-right half faded out.
local function moonMotif(g: Frame, c: MotifColors, z: number, outline: Outline)
	local ring = disc(g, V(0.5, 0.5), 0.6, 0.6, WHITE, z, 1)
	ring.Name = "Crescent"
	local s = outline(Kit.stroke(c.main, 4), 0.16 * 0.56, 2)
	fade({ { 0, 1 }, { 0.42, 1 }, { 0.54, 0 }, { 1, 0 } }, 135).Parent = s
	s.Parent = ring
	disc(g, V(0.23, 0.77), 0.075, 0.075, c.dark, z + 1, 0.35)
	disc(g, V(0.14, 0.38), 0.055, 0.055, c.dark, z + 1, 0.35)
	twinkle(g, V(0.66, 0.36), 0.2, c.detail, z + 1)
	twinkle(g, V(0.82, 0.6), 0.12, c.detail, z + 1)
end

local function rocketMotif(g: Frame, c: MotifColors, z: number)
	local r = group(g, V(0.5, 0.5), 1, z, 38)
	rect(r, V(0.33, 0.7), 0.16, 0.26, c.detail, z, { rotation = 22, corner = 0.4, name = "Fin" })
	rect(r, V(0.67, 0.7), 0.16, 0.26, c.detail, z, { rotation = -22, corner = 0.4, name = "Fin" })
	teardrop(r, V(0.5, 0.9), 0.26, 180, FIRE, z)
	teardrop(r, V(0.5, 0.88), 0.14, 180, HEX("#FFF3B0"), z)
	rect(r, V(0.5, 0.47), 0.3, 0.66, c.main, z + 1, { corner = 0.5, name = "Body" })
	rect(r, V(0.5, 0.33), 0.3, 0.05, c.detail, z + 2, { name = "Band" })
	disc(r, V(0.5, 0.5), 0.17, 0.17, c.detail, z + 2)
	disc(r, V(0.5, 0.5), 0.11, 0.11, c.dark, z + 3)
end

local function waffleMotif(g: Frame, c: MotifColors, z: number)
	local w = group(g, V(0.5, 0.5), 1, z, -8)
	rect(w, V(0.5, 0.5), 0.84, 0.84, c.main, z, { corner = 0.2, name = "Waffle" })
	local pocket = c.main:Lerp(INK, 0.38)
	for i = 0, 2 do
		for j = 0, 2 do
			rect(w, V(0.25 + i * 0.25, 0.25 + j * 0.25), 0.17, 0.17, pocket, z + 1, { corner = 0.22, name = "Pocket" })
		end
	end
	rect(w, V(0.56, 0.42), 0.26, 0.2, BUTTER, z + 2, { corner = 0.22, rotation = 12, name = "Butter" })
end

local function drawMotif(stage: Frame, art: Types.HeroArt, pal: Palette, outline: Outline)
	local colors: MotifColors = {
		main = pal.accent:Lerp(WHITE, 0.1),
		detail = pal.secondary,
		dark = pal.accent:Lerp(INK, 0.6),
	}
	local center = V(0.76, 0.27)
	-- a soft glow so the emblem reads against any backdrop
	disc(stage, center, 0.7, 0.7, pal.accent, Z.Glow, 0.82)
	local g = group(stage, center, 0.56, Z.Motif, -8)
	g.Name = `Motif_{art.motif}`
	local z = Z.Motif
	local kind = art.motif
	if kind == "Bolt" then
		boltMotif(g, colors, z)
	elseif kind == "Star" then
		starMotif(g, colors, z)
	elseif kind == "Flame" then
		flameMotif(g, colors, z)
	elseif kind == "Comet" then
		cometMotif(g, colors, z)
	elseif kind == "Crown" then
		crownMotif(g, colors, z)
	elseif kind == "Wave" then
		waveMotif(g, colors, z, outline)
	elseif kind == "Gear" then
		gearMotif(g, colors, z)
	elseif kind == "Moon" then
		moonMotif(g, colors, z, outline)
	elseif kind == "Rocket" then
		rocketMotif(g, colors, z)
	else
		waffleMotif(g, colors, z)
	end
end

-- The bust ------------------------------------------------------------------------
-- In stage units: the helmet is centred at (0.5, 0.35), the face at
-- (0.5, 0.43), the shoulders start at about 0.62 and run off the bottom.

local EYE_L = V(0.445, 0.392)
local EYE_R = V(0.555, 0.392)

local function eye(stage: Frame, center: Vector2, height: number)
	rect(stage, center, 0.056, height, WHITE, Z.Feature, { corner = 0.5, name = "Eye" })
	local p = math.min(0.03, height * 0.85)
	disc(stage, center + V(0, 0.004), 0.03, p, PUPIL, Z.Detail)
end

-- A "D" smile: an ellipse with its top half covered in skin colour (no
-- clipping, so it still draws right if a screen rotates the card).
local function grinMouth(parent: Frame, skin: Color3, center: Vector2, scale: number)
	local w, h = 0.13 * scale, 0.064 * scale
	disc(parent, center, w, h, MOUTH, Z.Feature)
	box(parent, {
		Name = "MouthCover",
		AnchorPoint = V(0.5, 1),
		Position = UDim2.fromScale(center.X, center.Y),
		Size = UDim2.fromScale(w * 1.04, h / 2 + 0.002),
		BackgroundColor3 = skin,
		ZIndex = Z.Detail,
	})
	box(parent, {
		Name = "Teeth",
		AnchorPoint = V(0.5, 0),
		Position = UDim2.fromScale(center.X, center.Y),
		Size = UDim2.fromScale(w * 0.76, h * 0.2),
		BackgroundColor3 = WHITE,
		ZIndex = Z.Detail,
	}, { corner(0.3) })
	disc(parent, center + V(0, h * 0.36), w * 0.38, h * 0.25, TONGUE, Z.Detail)
end

local function drawFace(stage: Frame, art: Types.HeroArt, pal: Palette)
	local skin = pal.skin
	local hair = skin:Lerp(HEX("#1C120C"), 0.8)
	local face = art.face

	-- the nose sits above everything on the face, including mouth covers
	disc(stage, V(0.5, 0.432), 0.036, 0.026, skin:Lerp(BLACK, 0.2), Z.Glint)

	if face == "Grin" then
		eye(stage, EYE_L, 0.06)
		eye(stage, EYE_R, 0.06)
		bar(stage, V(0.418, 0.346), V(0.47, 0.337), 0.016, hair, Z.Feature)
		bar(stage, V(0.53, 0.337), V(0.582, 0.346), 0.016, hair, Z.Feature)
		grinMouth(stage, skin, V(0.5, 0.478), 1)
		disc(stage, V(0.405, 0.448), 0.05, 0.03, BLUSH, Z.Feature, 0.55)
		disc(stage, V(0.595, 0.448), 0.05, 0.03, BLUSH, Z.Feature, 0.55)
	elseif face == "Focus" then
		eye(stage, EYE_L, 0.036)
		eye(stage, EYE_R, 0.036)
		-- brows angled down to the middle, and eye black
		bar(stage, V(0.414, 0.344), V(0.476, 0.366), 0.02, hair, Z.Feature)
		bar(stage, V(0.524, 0.366), V(0.586, 0.344), 0.02, hair, Z.Feature)
		rect(stage, V(0.445, 0.428), 0.052, 0.014, INK, Z.Feature, { corner = 0.5, name = "EyeBlack" })
		rect(stage, V(0.555, 0.428), 0.052, 0.014, INK, Z.Feature, { corner = 0.5, name = "EyeBlack" })
		bar(stage, V(0.466, 0.49), V(0.534, 0.487), 0.014, MOUTH, Z.Feature)
	elseif face == "Shades" then
		for _, center in { EYE_L, EYE_R } do
			local lens = rect(stage, center + V(0, -0.002), 0.092, 0.058, WHITE, Z.Feature, {
				corner = 0.35,
				name = "Lens",
			})
			Kit.gradient(pal.accent:Lerp(INK, 0.5), LENS, 90).Parent = lens
			bar(stage, center + V(-0.024, 0.012), center + V(-0.004, -0.012), 0.01, WHITE, Z.Detail, 0.35)
		end
		bar(stage, V(0.485, 0.385), V(0.515, 0.385), 0.012, LENS, Z.Feature)
		bar(stage, V(0.418, 0.336), V(0.47, 0.333), 0.015, hair, Z.Feature)
		bar(stage, V(0.53, 0.333), V(0.582, 0.336), 0.015, hair, Z.Feature)
		bar(stage, V(0.468, 0.491), V(0.535, 0.482), 0.015, MOUTH, Z.Feature)
	elseif face == "Beard" then
		eye(stage, EYE_L, 0.055)
		eye(stage, EYE_R, 0.055)
		bar(stage, V(0.416, 0.344), V(0.472, 0.341), 0.022, hair, Z.Feature)
		bar(stage, V(0.528, 0.341), V(0.584, 0.344), 0.022, hair, Z.Feature)
		rect(stage, V(0.5, 0.515), 0.31, 0.13, hair, Z.Feature, { corner = 0.45, name = "Beard" })
		rect(stage, V(0.5, 0.484), 0.07, 0.024, MOUTH, Z.Detail, { corner = 0.5, name = "Mouth" })
		rect(stage, V(0.5, 0.479), 0.048, 0.008, WHITE, Z.Mask, { corner = 0.5, name = "Teeth" })
	elseif face == "Mustache" then
		eye(stage, EYE_L, 0.055)
		eye(stage, EYE_R, 0.055)
		bar(stage, V(0.418, 0.343), V(0.47, 0.34), 0.016, hair, Z.Feature)
		bar(stage, V(0.53, 0.34), V(0.582, 0.343), 0.016, hair, Z.Feature)
		bar(stage, V(0.5, 0.46), V(0.442, 0.452), 0.026, hair, Z.Feature)
		bar(stage, V(0.5, 0.46), V(0.558, 0.452), 0.026, hair, Z.Feature)
		disc(stage, V(0.428, 0.441), 0.022, 0.022, hair, Z.Feature)
		disc(stage, V(0.572, 0.441), 0.022, 0.022, hair, Z.Feature)
		bar(stage, V(0.478, 0.492), V(0.522, 0.492), 0.014, MOUTH, Z.Feature)
	else -- Wink
		eye(stage, EYE_L, 0.06)
		bar(stage, V(0.53, 0.396), V(0.578, 0.39), 0.013, INK, Z.Feature)
		bar(stage, V(0.578, 0.39), V(0.59, 0.377), 0.01, INK, Z.Feature)
		bar(stage, V(0.418, 0.342), V(0.47, 0.334), 0.016, hair, Z.Feature)
		bar(stage, V(0.53, 0.352), V(0.582, 0.354), 0.016, hair, Z.Feature)
		-- a lopsided grin: the whole mouth tilts as one group
		local mouth = box(stage, {
			Name = "Smirk",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.508, 0.478),
			Size = UDim2.fromScale(1, 1),
			Rotation = -7,
			ZIndex = Z.Feature,
		})
		grinMouth(mouth, skin, V(0.5, 0.5), 0.95)
		disc(stage, V(0.398, 0.448), 0.05, 0.03, BLUSH, Z.Feature, 0.55)
		disc(stage, V(0.602, 0.448), 0.05, 0.03, BLUSH, Z.Feature, 0.55)
		twinkle(stage, V(0.62, 0.338), 0.05, WHITE, Z.Detail)
	end
end

local MASK_COLOR: { [string]: Color3 } = {
	Classic = HEX("#E5E7EB"),
	Visor = HEX("#1F2937"),
	Wings = HEX("#F8FAFC"),
	Retro = HEX("#9CA3AF"),
}

local function drawHelmet(stage: Frame, art: Types.HeroArt, pal: Palette, outline: Outline)
	local style = art.helmet
	local maskColor = MASK_COLOR[style]
		or (if style == "Stripe" then pal.secondary:Lerp(WHITE, 0.2) else pal.accent:Lerp(WHITE, 0.2))

	-- Wings sit behind the shell so their roots tuck in
	if style == "Wings" then
		local wing = pal.secondary:Lerp(WHITE, 0.15)
		local tips = { V(0.06, 0.14), V(0.03, 0.23), V(0.06, 0.32) }
		for i, tip in tips do
			for _, side in { 1, -1 } do
				local root = V(0.5 - side * 0.23, 0.3 + i * 0.025)
				local t = V(if side == 1 then tip.X else 1 - tip.X, tip.Y)
				local feather = bar(stage, root, t, 0.06 - i * 0.006, wing, Z.Number)
				feather.Name = "Feather"
				outline(Kit.stroke(INK, 1), 0.01).Parent = feather
				Kit.gradient(WHITE, pal.accent:Lerp(WHITE, 0.4), 0).Parent = feather
			end
		end
	end

	local shell = disc(stage, V(0.5, 0.35), 0.54, 0.52, pal.primary, Z.Shell)
	shell.Name = "Shell"
	Kit.gradient(WHITE, Color3.fromRGB(165, 165, 182), 120).Parent = shell
	outline(Kit.stroke(INK, 1), 0.014).Parent = shell
	-- the shell darkens toward the lower right, and an accent-coloured rim
	-- light catches its upper-right edge (both drawn inside the shell)
	local shellShade = box(shell, {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		ZIndex = Z.Shell,
	}, { corner(0.5) })
	fade({ { 0, 1 }, { 0.5, 1 }, { 1, 0.62 } }, 45).Parent = shellShade
	local rim = box(shell, { Name = "RimLight", Size = UDim2.fromScale(1, 1), ZIndex = Z.Shell }, { corner(0.5) })
	local rimStroke = outline(Kit.stroke(pal.accent:Lerp(WHITE, 0.35), 2), 0.016, 1.5)
	fade({ { 0, 1 }, { 0.6, 1 }, { 0.8, 0.1 }, { 1, 0 } }, -25).Parent = rimStroke
	rimStroke.Parent = rim
	rect(stage, V(0.37, 0.17), 0.15, 0.06, WHITE, Z.Decal, {
		corner = 0.5,
		rotation = -28,
		transparency = 0.5,
		name = "Gloss",
	})
	disc(stage, V(0.452, 0.142), 0.032, 0.032, WHITE, Z.Decal, 0.4).Name = "Glint"

	if style == "Stripe" then
		box(stage, {
			Name = "Stripe",
			AnchorPoint = V(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.094),
			Size = UDim2.fromScale(0.075, 0.172),
			BackgroundColor3 = pal.secondary,
			ZIndex = Z.Decal,
		}, { corner(0.3) })
		for _, x in { 0.445, 0.555 } do
			box(stage, {
				Name = "Pinstripe",
				AnchorPoint = V(0.5, 0),
				Position = UDim2.fromScale(x, 0.1),
				Size = UDim2.fromScale(0.014, 0.166),
				BackgroundColor3 = pal.accent,
				ZIndex = Z.Decal,
			}, { corner(0.5) })
		end
	elseif style == "Flame" then
		for _, side in { 1, -1 } do
			local function sx(x: number): number
				return if side == 1 then x else 1 - x
			end
			teardrop(stage, V(sx(0.335), 0.2), 0.09, -25 * side, pal.accent, Z.Decal)
			teardrop(stage, V(sx(0.29), 0.3), 0.07, -35 * side, pal.secondary, Z.Decal)
		end
	elseif style == "Retro" then
		for _, x in { 0.44, 0.5, 0.56 } do
			bar(stage, V(x, 0.11), V(x, 0.255), 0.012, INK, Z.Decal, 0.55)
		end
	end

	-- the opening, ear holes and the face inside
	rect(stage, V(0.5, 0.435), 0.35, 0.335, INK:Lerp(pal.primary, 0.25), Z.Decal, { corner = 0.4, name = "Liner" })
	disc(stage, V(0.272, 0.43), 0.036, 0.036, INK, Z.Decal)
	disc(stage, V(0.728, 0.43), 0.036, 0.036, INK, Z.Decal)
	local face = rect(stage, V(0.5, 0.43), 0.3, 0.3, pal.skin, Z.Face, { corner = 0.42, name = "Face" })
	outline(Kit.stroke(INK, 1, 0.3), 0.008).Parent = face
	rect(stage, V(0.5, 0.292), 0.27, 0.035, BLACK, Z.Feature, {
		corner = 0.5,
		transparency = 0.75,
		name = "BrimShadow",
	})

	drawFace(stage, art, pal)

	-- the facemask: every bar has a metal sheen, and the cross bars cast a
	-- faint shadow just below them on the face
	local sheenDark = maskColor:Lerp(INK, 0.35)
	local function maskBar(a: Vector2, b: Vector2, thickness: number)
		Kit.gradient(maskColor:Lerp(WHITE, 0.45), sheenDark, 90).Parent = bar(stage, a, b, thickness, WHITE, Z.Mask)
	end
	local function maskShadow(y: number, x0: number, x1: number)
		bar(stage, V(x0, y + 0.014), V(x1, y + 0.014), 0.018, BLACK, Z.Detail, 0.72).Name = "MaskShadow"
	end
	if style == "Retro" then
		maskShadow(0.535, 0.35, 0.65)
		maskBar(V(0.345, 0.535), V(0.655, 0.535), 0.026)
		maskBar(V(0.345, 0.485), V(0.345, 0.535), 0.02)
		maskBar(V(0.655, 0.485), V(0.655, 0.535), 0.02)
	else
		maskShadow(0.525, 0.35, 0.65)
		maskShadow(0.567, 0.377, 0.623)
		maskBar(V(0.345, 0.525), V(0.655, 0.525), 0.022)
		maskBar(V(0.372, 0.567), V(0.628, 0.567), 0.022)
		maskBar(V(0.345, 0.47), V(0.357, 0.567), 0.02)
		maskBar(V(0.655, 0.47), V(0.643, 0.567), 0.02)
		maskBar(V(0.5, 0.525), V(0.5, 0.567), 0.02)
	end

	if style == "Visor" then
		local visor = rect(stage, V(0.5, 0.385), 0.33, 0.085, WHITE, Z.Mask, { corner = 0.35, name = "Visor" })
		visor.BackgroundTransparency = 0.3
		Kit.gradient(pal.accent:Lerp(WHITE, 0.2), pal.accent:Lerp(INK, 0.35), 90).Parent = visor
		bar(stage, V(0.4, 0.405), V(0.44, 0.365), 0.012, WHITE, Z.Glint, 0.3)
		bar(stage, V(0.6, 0.405), V(0.615, 0.39), 0.01, WHITE, Z.Glint, 0.45)
	end
end

local function drawBust(stage: Frame, def: Types.HeroDef, pal: Palette, outline: Outline)
	local art = def.art
	local skin = pal.skin

	-- jersey
	local jersey = box(stage, {
		Name = "Jersey",
		AnchorPoint = V(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.665),
		Size = UDim2.fromScale(0.86, 0.5),
		BackgroundColor3 = pal.primary,
		ZIndex = Z.Jersey,
	}, { corner(0.3), Kit.gradient(WHITE, Color3.fromRGB(185, 185, 198), 90) })
	outline(Kit.stroke(INK, 1), 0.014).Parent = jersey
	-- darker toward both sides so the chest reads as round, and a faint
	-- pinstripe weave (both drawn inside the jersey)
	local jerseyShade = box(jersey, {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = BLACK,
		ZIndex = Z.Jersey,
	}, { corner(0.3) })
	fade({ { 0, 0.55 }, { 0.24, 1 }, { 0.76, 1 }, { 1, 0.55 } }).Parent = jerseyShade
	local weaveKeys = { { 0, 1 } }
	for _, x in { 0.2, 0.4, 0.6, 0.8 } do
		table.insert(weaveKeys, { x - 0.012, 1 })
		table.insert(weaveKeys, { x - 0.005, 0.9 })
		table.insert(weaveKeys, { x + 0.005, 0.9 })
		table.insert(weaveKeys, { x + 0.012, 1 })
	end
	table.insert(weaveKeys, { 1, 1 })
	local weave = box(jersey, {
		Name = "Weave",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		ZIndex = Z.Jersey,
	}, { corner(0.3) })
	fade(weaveKeys).Parent = weave

	-- team-style stripes round each sleeve, below the pads
	for _, side in { 1, -1 } do
		local x = if side == 1 then 0.14 else 0.86
		rect(stage, V(x, 0.858), 0.11, 0.026, pal.secondary, Z.Trim, { name = "SleeveStripe" })
		rect(stage, V(x, 0.881), 0.11, 0.009, pal.accent, Z.Trim, { name = "SleeveStripe" })
	end

	-- collar behind the neck, then the neck
	rect(stage, V(0.5, 0.672), 0.24, 0.07, pal.secondary, Z.Pads, { corner = 0.5, name = "Collar" })
	rect(stage, V(0.5, 0.632), 0.17, 0.11, skin, Z.Trim, { corner = 0.25, name = "Neck" })
	rect(stage, V(0.5, 0.6), 0.17, 0.04, skin:Lerp(BLACK, 0.3), Z.Number, { name = "NeckShade" })
	-- a soft shadow under the chin, fading down the neck
	local chin = rect(stage, V(0.5, 0.615), 0.19, 0.045, BLACK, Z.Number, { corner = 0.5, name = "ChinShadow" })
	fade({ { 0, 0.45 }, { 1, 1 } }, 90).Parent = chin

	-- shoulder pads with two trim stripes each
	local pad = pal.primary:Lerp(WHITE, 0.12)
	for _, side in { 1, -1 } do
		local function sx(x: number): number
			return if side == 1 then x else 1 - x
		end
		local p = disc(stage, V(sx(0.2), 0.715), 0.38, 0.2, pad, Z.Pads)
		p.Name = "Pad"
		Kit.gradient(WHITE, Color3.fromRGB(190, 190, 205), 100).Parent = p
		outline(Kit.stroke(INK, 1), 0.014).Parent = p
		if side == -1 then
			-- the same accent rim light as the helmet, on the far shoulder
			local padRim = box(p, { Name = "RimLight", Size = UDim2.fromScale(1, 1), ZIndex = Z.Pads }, { corner(0.5) })
			local padStroke = outline(Kit.stroke(pal.accent:Lerp(WHITE, 0.35), 2), 0.014, 1.5)
			fade({ { 0, 1 }, { 0.55, 1 }, { 0.8, 0.15 }, { 1, 0 } }, -45).Parent = padStroke
			padStroke.Parent = padRim
		end
		bar(stage, V(sx(0.07), 0.715), V(sx(0.31), 0.69), 0.022, pal.secondary, Z.Trim)
		bar(stage, V(sx(0.08), 0.755), V(sx(0.31), 0.73), 0.022, pal.secondary, Z.Trim)
	end

	-- the number on the chest
	Kit.new("TextLabel", {
		Name = "Number",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.87),
		Size = UDim2.fromScale(0.34, 0.18),
		BackgroundTransparency = 1,
		Text = tostring(def.number),
		FontFace = Theme.Font.Display,
		TextColor3 = pal.secondary,
		TextStrokeColor3 = pal.primary:Lerp(BLACK, 0.55),
		TextStrokeTransparency = 0.2,
		TextScaled = true,
		TextWrapped = false,
		ZIndex = Z.Number,
		Parent = stage,
	}, {
		Kit.new("UITextSizeConstraint", { MaxTextSize = 96, MinTextSize = 4 }),
	})

	drawHelmet(stage, art, pal, outline)
end

-- Tier flair ------------------------------------------------------------------------

local function tierColors(tierName: string): { Color3 }
	for _, tier in Heroes.TIERS do
		if tier.name == tierName then
			return tier.frameColors
		end
	end
	return Heroes.TIERS[1].frameColors
end

local function addFlair(root: Frame, pal: Palette, tierName: string?, rng: Random)
	local rank = if tierName then (TIER_RANK[tierName] or 0) else 0
	if rank < 3 or not tierName then
		return
	end
	local animate = not Kit.lowGraphics()
	local colors = tierColors(tierName)

	if rank >= 4 then
		-- a tier-coloured aurora turning slowly behind the player
		local glow = box(root, {
			Name = "TierAurora",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 0.45,
			ZIndex = Z.Aurora,
		})
		local gradient = Kit.new("UIGradient", {
			Color = colorSequence({ colors[1], pal.accent, colors[2], colors[1] }),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.35),
				NumberSequenceKeypoint.new(0.5, 0.85),
				NumberSequenceKeypoint.new(1, 0.35),
			}),
			Parent = glow,
		}) :: UIGradient
		if animate then
			local period = if rank >= 6 then 9 elseif rank == 5 then 12 else 16
			loopTween(root, gradient, TweenInfo.new(period, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
				Rotation = 360,
			})
		end

		-- sparkles drifting up
		local count = if rank >= 6 then 7 elseif rank == 5 then 5 else 4
		for i = 1, count do
			local x = 0.08 + rng:NextNumber() * 0.84
			local y = 0.45 + rng:NextNumber() * 0.45
			local s = 0.025 + rng:NextNumber() * 0.02
			local sparkle = box(root, {
				Name = "Sparkle",
				AnchorPoint = V(0.5, 0.5),
				Position = UDim2.fromScale(x, y),
				Size = UDim2.fromScale(s, s),
				SizeConstraint = Enum.SizeConstraint.RelativeXX,
				Rotation = 45,
				BackgroundColor3 = colors[(i % 2) + 1]:Lerp(WHITE, 0.55),
				BackgroundTransparency = if animate then 1 else 0.35,
				ZIndex = Z.Sparkle,
			})
			if animate then
				local life = 2.6 + rng:NextNumber() * 1.8
				loopTween(
					root,
					sparkle,
					TweenInfo.new(life, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
					{ Position = UDim2.fromScale(x + (rng:NextNumber() - 0.5) * 0.12, y - 0.42) }
				)
				loopTween(
					root,
					sparkle,
					TweenInfo.new(life / 2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
					{ BackgroundTransparency = 0.05 }
				)
			end
		end
	end

	-- a light sweep across the portrait every few seconds
	if animate then
		local sweep = box(root, {
			Name = "Sweep",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = WHITE,
			ZIndex = Z.Sweep,
		})
		local peak = if rank >= 5 then 0.5 else 0.62
		local gradient = Kit.new("UIGradient", {
			Rotation = 22,
			Offset = V(-1, 0),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.4, 1),
				NumberSequenceKeypoint.new(0.48, math.min(1, peak + 0.25)),
				NumberSequenceKeypoint.new(0.5, peak),
				NumberSequenceKeypoint.new(0.52, math.min(1, peak + 0.25)),
				NumberSequenceKeypoint.new(0.6, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = sweep,
		}) :: UIGradient
		local every = if rank >= 5 then 2.6 else 3.4
		whileShown(sweep, every, function()
			gradient.Offset = V(-1, 0)
			Kit.tween(gradient, TweenInfo.new(1.15, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
				Offset = V(1, 0),
			})
		end)
	end
end

-- The portrait ------------------------------------------------------------------------

-- A hero's portrait: a Frame that fills its parent and clips to it.
-- `tierName` ("Rookie" ... "Icon", from Heroes.tierFor(rating).name) adds
-- the tier's flair: Star and up a light sweep; Elite, Prime and Icon a
-- turning aurora and drifting sparkles.
function HeroArt.portrait(def: Types.HeroDef, tierName: string?): Frame
	local art = def.art
	local pal: Palette = {
		primary = art.primary,
		secondary = art.secondary,
		accent = art.accent,
		skin = art.skin,
	}
	local rng = Random.new(seedFor(def.id))

	local root = Kit.new("Frame", {
		Name = `HeroPortrait_{def.id}`,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = Z.Base,
	}) :: Frame

	drawBackdrop(root, art, pal, rng)

	-- a square stage on the bottom edge: the motif and the player
	local stage = box(root, {
		Name = "Stage",
		AnchorPoint = V(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(1, 1),
		ZIndex = Z.Glow,
	}, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
	})
	local outline = strokeScaler(stage)

	drawMotif(stage, art, pal, outline)

	-- a soft halo behind the head
	for i, size in { 0.95, 0.76, 0.58 } do
		disc(stage, V(0.5, 0.36), size, size, pal.accent:Lerp(WHITE, 0.25), Z.Glow, 0.9 - i * 0.01)
	end

	local imageId = art.imageId
	if imageId and imageId ~= "" then
		Kit.new("ImageLabel", {
			Name = "Image",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = imageId,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = Z.Jersey,
			Parent = stage,
		})
	else
		drawBust(stage, def, pal, outline)
	end

	addFlair(root, pal, tierName, rng)
	return root
end

return HeroArt
