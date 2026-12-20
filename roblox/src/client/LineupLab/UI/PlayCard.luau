--!strict
-- The play card: a 5:7 trading card with a rarity gradient border, a
-- rarity banner that prints the tier name (so colour-blind players can read
-- it), the play name and formation, a play-type chip, the drawn play
-- diagram, level pips and an optional NEW ribbon. Epic and Legendary cards
-- get a holo shine that sweeps across every Theme.ShineEverySeconds, and
-- Legendary borders slowly rotate their foil gradient.
--
-- Also here, because the pack screens share them:
--   PlayCard.back()          the face-down card back with the Lineup Lab mark
--   PlayCard.packArt(pack)   a foil pack for the Packs tab
--   PlayCard.mark(parent)    the Lineup Lab mark itself
--   PlayCard.spotlight(...)  a soft round glow made of stacked circles
--   PlayCard.button(card)    a transparent tap target over a card
--
-- Every animation loop stops when its card is destroyed (or dropped).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Plays = require(Shared:WaitForChild("Plays"))

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)
local PlayArt = require(script.Parent.PlayArt)

local PlayCard = {}

export type CardState = "Normal" | "Locked" | "Selected"
export type Options = {
	state: CardState?,
	showLevel: boolean?,
	compact: boolean?,
	isNew: boolean?,
}

type Parts = {
	body: Frame,
	scale: UIScale,
	glow: Frame,
	shade: Frame,
	check: Frame,
	border: UIStroke,
	state: CardState,
}

local parts: { [Frame]: Parts } = setmetatable({}, { __mode = "k" }) :: any

local TYPE_SHORT: { [Types.PlayType]: string } = {
	Deep = "DEEP",
	Medium = "MEDIUM",
	Short = "SHORT",
	Run = "RUN",
}

-- Helpers ------------------------------------------------------------------

local function luminance(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

-- Readable text colour on top of `c`.
function PlayCard.inkOn(c: Color3): Color3
	return if luminance(c) > 0.55 then Theme.Color.Background else Theme.Color.White
end

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	return Kit.new("Frame", props, children) :: Frame
end

-- A card-sized label: Kit's label, allowed to shrink further on small cards.
local function label(text: string, style: Kit.LabelStyle, maxSize: number, props: { [string]: any }): TextLabel
	local l = Kit.label(text, style, maxSize, props)
	local constraint = l:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MinTextSize = math.min(6, maxSize)
	end
	return l
end

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

-- Runs `step` every `every` seconds until `owner` is destroyed or dropped
-- (unparented after it had been parented).
local function forever(owner: Instance, every: number, step: () -> ())
	local alive = true
	owner.Destroying:Once(function()
		alive = false
	end)
	task.spawn(function()
		local wasParented = false
		while alive do
			if owner.Parent then
				wasParented = true
				step()
			elseif wasParented then
				return
			end
			task.wait(every)
		end
	end)
end

-- An endless tween that is cancelled when `owner` goes away.
local function loopTween(owner: Instance, target: Instance, info: TweenInfo, goal: { [string]: any })
	local tween = TweenService:Create(target, info, goal)
	tween:Play()
	owner.Destroying:Once(function()
		tween:Cancel()
	end)
	owner.AncestryChanged:Connect(function()
		if not owner.Parent then
			tween:Cancel()
		end
	end)
end

-- Adds a holo shine that sweeps across `host` every few seconds.
function PlayCard.addShine(host: Frame, strength: number?)
	local shine = frame({
		Name = "Shine",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 40,
		Parent = host,
	})
	local peak = 1 - (strength or 0.5)
	local gradient = Kit.new("UIGradient", {
		Rotation = 25,
		Offset = Vector2.new(-1, 0),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.38, 1),
			NumberSequenceKeypoint.new(0.47, peak + 0.25),
			NumberSequenceKeypoint.new(0.5, peak),
			NumberSequenceKeypoint.new(0.53, peak + 0.25),
			NumberSequenceKeypoint.new(0.62, 1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = shine,
	}) :: UIGradient
	forever(shine, Theme.ShineEverySeconds, function()
		gradient.Offset = Vector2.new(-1, 0)
		Kit.tween(gradient, Theme.Motion.Shine, { Offset = Vector2.new(1, 0) })
	end)
end

-- A soft round glow made of stacked translucent circles (works everywhere,
-- no radial gradient needed). `size` is a Scale of the parent's height.
function PlayCard.spotlight(
	parent: Instance,
	color: Color3,
	size: number,
	position: UDim2?,
	rings: number?,
	ringTransparency: number?
): Frame
	local holder = frame({
		Name = "Spotlight",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position or UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(size, size),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		Parent = parent,
	})
	local count = rings or 6
	for i = 1, count do
		local s = i / count
		frame({
			Name = "Ring",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(s, s),
			BackgroundColor3 = color,
			BackgroundTransparency = ringTransparency or 0.9,
			Parent = holder,
		}, { roundAll() })
	end
	return holder
end

-- A transparent button over the whole card with a small press feel.
function PlayCard.button(card: Frame): TextButton
	local hit = Kit.new("TextButton", {
		Name = "Hit",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		ZIndex = 60,
		Parent = card,
	}) :: TextButton
	local p = parts[card]
	if p then
		hit.MouseButton1Down:Connect(function()
			Kit.tween(p.scale, Theme.Motion.Press, { Scale = (if p.state == "Selected" then 1.04 else 1) * 0.95 })
		end)
		local function release()
			Kit.tween(p.scale, Theme.Motion.Release, { Scale = if p.state == "Selected" then 1.04 else 1 })
		end
		hit.MouseButton1Up:Connect(release)
		hit.MouseLeave:Connect(release)
	end
	return hit
end

-- Keeps a stroke's thickness proportional to its host's width.
local function scaleStroke(host: GuiObject, strokeObj: UIStroke, fraction: number, minimum: number)
	local function apply()
		strokeObj.Thickness = math.max(minimum, host.AbsoluteSize.X * fraction)
	end
	host:GetPropertyChangedSignal("AbsoluteSize"):Connect(apply)
	apply()
end

local function aspect(): UIAspectRatioConstraint
	return Kit.new("UIAspectRatioConstraint", { Name = "Aspect", AspectRatio = Theme.CardAspect })
end

-- The Lineup Lab mark: a gold ring with "LL", chevrons and the wordmark.
function PlayCard.mark(parent: Instance, props: { [string]: any }?): Frame
	local holder = frame({
		Name = "Mark",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.7, 0.7),
	}, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 0.85 }),
	})
	if props then
		for key, value in props do
			(holder :: any)[key] = value
		end
	end
	local ring = frame({
		Name = "Ring",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(0.82, 0.7),
		BackgroundColor3 = Theme.Color.Background,
		Parent = holder,
	}, {
		roundAll(),
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
	})
	local ringStroke = Kit.stroke(Theme.Color.White, 3)
	Kit.gradient(Theme.Color.Accent, Theme.Color.Accent:Lerp(Theme.Color.Black, 0.45), 45).Parent = ringStroke
	ringStroke.Parent = ring
	scaleStroke(ring, ringStroke, 0.06, 1.5)
	-- inner disc
	frame({
		Name = "Disc",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.78, 0.78),
		BackgroundColor3 = Theme.Color.White,
		Parent = ring,
	}, {
		roundAll(),
		Kit.gradient(Theme.Color.Raised, Theme.Color.Background),
	})
	label("LL", "Display", 60, {
		Name = "Monogram",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.62, 0.42),
		TextColor3 = Theme.Color.Accent,
		ZIndex = 3,
		Parent = ring,
	})
	-- chevrons over the ring like laces
	for i = 0, 2 do
		frame({
			Name = "Lace",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.2 + i * 0.035),
			Size = UDim2.fromScale(0.16 - i * 0.03, 0.018),
			BackgroundColor3 = Theme.Color.Accent,
			BackgroundTransparency = 0.2,
			ZIndex = 3,
			Parent = ring,
		}, { roundAll() })
	end
	label("LINEUP LAB", "Display", 28, {
		Name = "Wordmark",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(1, 0.2),
		TextColor3 = Theme.Color.Text,
		Parent = holder,
	})
	holder.Parent = parent
	return holder
end

-- The card ---------------------------------------------------------------

local function buildPips(parent: Frame, level: number, color: Color3)
	local row = frame({
		Name = "Pips",
		Size = UDim2.fromScale(0.62, 0.5),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Parent = parent,
	}, {
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0.04, 0),
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})
	for i = 1, Plays.MAX_LEVEL do
		local filled = i <= level
		local pip = frame({
			Name = `Pip{i}`,
			LayoutOrder = i,
			Size = UDim2.fromScale(0.168, 1),
			BackgroundColor3 = if filled then color else Theme.Color.Divider,
			Parent = row,
		}, {
			Kit.new("UICorner", { CornerRadius = UDim.new(0.35, 0) }),
		})
		if filled then
			Kit.gradient(Theme.Color.White, Color3.fromRGB(190, 190, 190)).Parent = pip
		end
	end
end

local function buildLock(parent: Frame): Frame
	local lock = frame({
		Name = "Lock",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromScale(0.3, 0.3),
		ZIndex = 52,
		Parent = parent,
	}, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 0.82 }),
	})
	local shackle = frame({
		Name = "Shackle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(0.62, 0.62),
		ZIndex = 52,
		Parent = lock,
	}, { roundAll() })
	local shackleStroke = Kit.stroke(Theme.Color.TextDim, 3)
	shackleStroke.Parent = shackle
	scaleStroke(lock, shackleStroke, 0.12, 1.5)
	local body = frame({
		Name = "Body",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(1, 0.6),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 53,
		Parent = lock,
	}, {
		Kit.new("UICorner", { CornerRadius = UDim.new(0.18, 0) }),
		Kit.gradient(Theme.Color.TextDim, Theme.Color.Divider),
	})
	frame({
		Name = "Keyhole",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromScale(0.16, 0.26),
		BackgroundColor3 = Theme.Color.Background,
		ZIndex = 54,
		Parent = body,
	}, { roundAll() })
	return lock
end

local function buildCheck(parent: Frame): Frame
	local badge = frame({
		Name = "Check",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.9, 0.04),
		Size = UDim2.fromScale(0.24, 0.24),
		BackgroundColor3 = Theme.Color.Accent,
		ZIndex = 58,
		Visible = false,
		Parent = parent,
	}, {
		roundAll(),
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
		Kit.stroke(Theme.Color.Background, 2),
	})
	-- a tick made of two bars
	local ink = Theme.Color.Background
	frame({
		Name = "Short",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.38, 0.56),
		Size = UDim2.fromScale(0.3, 0.12),
		Rotation = 45,
		BackgroundColor3 = ink,
		ZIndex = 59,
		Parent = badge,
	}, { roundAll() })
	frame({
		Name = "Long",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.58, 0.47),
		Size = UDim2.fromScale(0.5, 0.12),
		Rotation = -50,
		BackgroundColor3 = ink,
		ZIndex = 59,
		Parent = badge,
	}, { roundAll() })
	return badge
end

-- Makes a new card. `owned` gives the level; leave it out for plays the
-- player doesn't own (pass state = "Locked" to grey it out).
function PlayCard.new(def: Types.PlayDef, owned: Types.OwnedPlay?, opts: Options?): Frame
	local options: Options = opts or {}
	local compact = options.compact == true
	local rarityColor: Color3 = Rarity.COLOR[def.rarity]
	local rarityColor2: Color3 = Rarity.COLOR_2[def.rarity]
	local typeColor: Color3 = Theme.PlayTypeColor[def.type]
	local big = Rarity.BIG_REVEAL[def.rarity] == true

	local card = frame({
		Name = `Card_{def.id}`,
		Size = UDim2.fromScale(1, 1),
	}, { aspect() })

	-- Selection glow sits behind the body
	local glow = frame({
		Name = "Glow",
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 1,
		Parent = card,
	}, { Kit.corner(Theme.Radius.Card) })
	local glowNear = Kit.stroke(Theme.Color.Accent, 4, 0.25)
	glowNear.Parent = glow
	scaleStroke(card, glowNear, 0.045, 3)
	local glowFar = frame({
		Name = "GlowFar",
		Size = UDim2.fromScale(1, 1),
		Parent = glow,
	}, { Kit.corner(Theme.Radius.Card) })
	local glowFarStroke = Kit.stroke(Theme.Color.Accent, 10, 0.72)
	glowFarStroke.Parent = glowFar
	scaleStroke(card, glowFarStroke, 0.11, 6)

	local scale = Kit.new("UIScale", { Scale = 1 }) :: UIScale
	local body = frame({
		Name = "Body",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		ClipsDescendants = true,
		ZIndex = 2,
		Parent = card,
	}, {
		Kit.corner(Theme.Radius.Card),
		Kit.gradient(Theme.Color.Raised, Theme.Color.Background),
		scale,
	})

	-- Gradient border
	local border = Kit.stroke(Theme.Color.White, Theme.Stroke.Card)
	local borderGradient = Kit.gradient(rarityColor, rarityColor2, 45)
	borderGradient.Parent = border
	border.Parent = body
	scaleStroke(card, border, if compact then 0.022 else 0.028, 1.5)
	if def.rarity == "Legendary" then
		loopTween(card, borderGradient, TweenInfo.new(5, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Rotation = 405,
		})
	end

	-- Rarity wash from the top
	local tint = frame({
		Name = "Tint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = rarityColor,
		Parent = body,
	})
	Kit.new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, if big then 0.55 else 0.72),
			NumberSequenceKeypoint.new(0.55, 1),
			NumberSequenceKeypoint.new(1, if big then 0.82 else 0.92),
		}),
		Parent = tint,
	})

	-- Banner with the tier name
	local bannerText = string.upper(def.rarity)
	if def.signature then
		bannerText ..= "  ·  SIGNATURE"
	end
	local banner = frame({
		Name = "Banner",
		Size = UDim2.fromScale(1, 0.105),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 10,
		Parent = body,
	}, {
		Kit.gradient(rarityColor, rarityColor2, 0),
	})
	label(bannerText, "Heading", 18, {
		Name = "Tier",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.84, 0.66),
		TextColor3 = PlayCard.inkOn(rarityColor:Lerp(rarityColor2, 0.5)),
		ZIndex = 11,
		Parent = banner,
	})
	-- thin highlight under the banner
	frame({
		Name = "BannerEdge",
		Position = UDim2.fromScale(0, 0.105),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Theme.Color.White,
		BackgroundTransparency = 0.6,
		ZIndex = 11,
		Parent = body,
	})

	-- The play diagram
	local artHolder = frame({
		Name = "ArtHolder",
		Position = UDim2.fromScale(0.06, 0.135),
		Size = UDim2.fromScale(0.88, if compact then 0.53 else 0.465),
		ZIndex = 5,
		Parent = body,
	})
	local artStroke = Kit.stroke(rarityColor, 1, 0.55)
	local art = PlayArt.draw(artHolder, def, { dim = options.state == "Locked" })
	artStroke.Parent = art

	-- Play-type chip over the art
	local chip = frame({
		Name = "TypeChip",
		Position = UDim2.fromScale(0.04, 0.05),
		Size = UDim2.fromScale(if compact then 0.5 else 0.4, 0.16),
		BackgroundColor3 = typeColor,
		ZIndex = 20,
		Parent = artHolder,
	}, {
		roundAll(),
		Kit.gradient(Theme.Color.White, Color3.fromRGB(205, 205, 205)),
	})
	label(TYPE_SHORT[def.type], "Heading", 14, {
		Name = "Text",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.82, 0.72),
		TextColor3 = PlayCard.inkOn(typeColor),
		ZIndex = 21,
		Parent = chip,
	})

	-- Name and formation
	label(def.name, "Heading", if compact then 18 else 24, {
		Name = "PlayName",
		Position = UDim2.fromScale(0.06, if compact then 0.69 else 0.62),
		Size = UDim2.fromScale(0.88, if compact then 0.17 else 0.115),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
		Parent = body,
	})
	if not compact then
		label(string.upper(def.formation), "BodyBold", 14, {
			Name = "Formation",
			Position = UDim2.fromScale(0.06, 0.735),
			Size = UDim2.fromScale(0.88, 0.065),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 12,
			Parent = body,
		})
		frame({
			Name = "Rule",
			Position = UDim2.fromScale(0.06, 0.825),
			Size = UDim2.new(0.88, 0, 0, 1),
			BackgroundColor3 = Theme.Color.Divider,
			ZIndex = 12,
			Parent = body,
		})
	end

	-- Footer: level pips, or the play's one-line advice
	local footer = frame({
		Name = "Footer",
		Position = UDim2.fromScale(0.06, if compact then 0.87 else 0.85),
		Size = UDim2.fromScale(0.88, if compact then 0.08 else 0.105),
		ZIndex = 12,
		Parent = body,
	})
	local level = if owned then owned.level else 0
	if options.showLevel ~= false and owned and options.state ~= "Locked" then
		buildPips(footer, level, rarityColor)
		label(`LV {level}`, "Heading", 16, {
			Name = "Level",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromScale(0.34, 0.9),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = rarityColor,
			ZIndex = 13,
			Parent = footer,
		})
	elseif not compact then
		label(def.blurb, "Body", 13, {
			Name = "Blurb",
			Size = UDim2.fromScale(1, 1),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 13,
			Parent = footer,
		})
	end

	-- A rarity-coloured edge along the bottom
	frame({
		Name = "BaseEdge",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.014),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 12,
		Parent = body,
	}, { Kit.gradient(rarityColor2, rarityColor, 0) })

	-- NEW ribbon across the top-right corner
	if options.isNew then
		local ribbon = frame({
			Name = "NewRibbon",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.86, 0.09),
			Size = UDim2.fromScale(0.62, 0.07),
			Rotation = 45,
			BackgroundColor3 = Theme.Color.Field,
			ZIndex = 45,
			Parent = body,
		}, { Kit.gradient(Theme.Color.White, Color3.fromRGB(200, 200, 200)) })
		label("NEW", "Display", 14, {
			Name = "Text",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.5, 0.8),
			TextColor3 = Theme.Color.Background,
			ZIndex = 46,
			Parent = ribbon,
		})
	end

	-- Holo shine for the big tiers
	if big then
		PlayCard.addShine(body, if def.rarity == "Legendary" then 0.6 else 0.45)
	end

	-- Locked shade (everything but the banner)
	local shade = frame({
		Name = "Shade",
		Position = UDim2.fromScale(0, 0.105),
		Size = UDim2.fromScale(1, 0.895),
		BackgroundColor3 = Theme.Color.Background,
		BackgroundTransparency = 0.22,
		ZIndex = 50,
		Visible = false,
		Parent = body,
	})
	buildLock(shade)
	label("FIND IN PACKS", "Heading", 13, {
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.62),
		Size = UDim2.fromScale(0.8, 0.07),
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 52,
		Parent = shade,
	})

	local check = buildCheck(card)

	parts[card] = {
		body = body,
		scale = scale,
		glow = glow,
		shade = shade,
		check = check,
		border = border,
		state = "Normal",
	}
	PlayCard.setState(card, options.state or "Normal", true)
	return card
end

-- Switches a card between Normal, Locked and Selected.
function PlayCard.setState(card: Frame, state: CardState, instant: boolean?)
	local p = parts[card]
	if not p then
		return
	end
	p.state = state
	p.shade.Visible = state == "Locked"
	p.glow.Visible = state == "Selected"
	p.check.Visible = state == "Selected"
	p.border.Transparency = if state == "Locked" then 0.45 else 0
	local lift = if state == "Selected" then UDim2.fromScale(0, -0.035) else UDim2.fromScale(0, 0)
	local size = if state == "Selected" then 1.04 else 1
	if instant then
		p.body.Position = lift
		p.glow.Position = lift
		p.scale.Scale = size
	else
		Kit.tween(p.body, Theme.Motion.Lift, { Position = lift })
		Kit.tween(p.glow, Theme.Motion.Lift, { Position = lift })
		Kit.tween(p.scale, Theme.Motion.Release, { Scale = size })
		if state == "Selected" then
			Kit.pop(p.check)
		end
	end
end

function PlayCard.getState(card: Frame): CardState?
	local p = parts[card]
	return if p then p.state else nil
end

-- Card back ------------------------------------------------------------------

-- The face-down card. Children by name for the pack reveal:
--   Body (Frame), Body.Border (UIStroke, tint it with .Color),
--   Body.Tint (Frame, fade it in with the rarity colour), Aspect.
function PlayCard.back(): Frame
	local card = frame({
		Name = "CardBack",
		Size = UDim2.fromScale(1, 1),
	}, { aspect() })
	local body = frame({
		Name = "Body",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		Parent = card,
	}, {
		Kit.corner(Theme.Radius.Card),
		Kit.gradient(Theme.Color.Raised, Theme.Color.Background),
	})
	local border = Kit.stroke(Theme.Color.Accent, 3)
	border.Name = "Border"
	Kit.gradient(Theme.Color.White, Color3.fromRGB(150, 150, 150), 45).Parent = border
	border.Parent = body
	scaleStroke(card, border, 0.035, 2)

	frame({
		Name = "Tint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.Accent,
		BackgroundTransparency = 1,
		ZIndex = 10,
		Parent = body,
	}, { Kit.corner(Theme.Radius.Card) })

	-- inner panel with pinstripes, inset so nothing needs clipping
	local inner = frame({
		Name = "Inner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.9),
		BackgroundColor3 = Theme.Color.Panel,
		ZIndex = 3,
		Parent = body,
	}, { Kit.corner(Theme.Radius.Button) })
	Kit.stroke(Theme.Color.Accent, 1, 0.6).Parent = inner
	for i = 1, 13 do
		frame({
			Name = "Pinstripe",
			Position = UDim2.fromScale(0.06, i / 14),
			Size = UDim2.new(0.88, 0, 0, 1),
			BackgroundColor3 = Theme.Color.Accent,
			BackgroundTransparency = 0.88,
			ZIndex = 4,
			Parent = inner,
		})
	end
	-- corner chevrons
	for _, corner in { Vector2.new(0.12, 0.08), Vector2.new(0.88, 0.92) } do
		frame({
			Name = "Diamond",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(corner.X, corner.Y),
			Size = UDim2.fromScale(0.07, 0.07),
			SizeConstraint = Enum.SizeConstraint.RelativeXX,
			Rotation = 45,
			BackgroundColor3 = Theme.Color.Accent,
			ZIndex = 5,
			Parent = inner,
		})
	end
	PlayCard.mark(inner, { Size = UDim2.fromScale(0.78, 0.6), ZIndex = 6 })
	return card
end

-- Pack art -------------------------------------------------------------------

-- A foil pack in the pack's accent colour.
function PlayCard.packArt(pack: { name: string, accent: Color3, cards: number?, fixed: { string }? }): Frame
	local accent = pack.accent
	local holder = frame({
		Name = "PackArt",
		Size = UDim2.fromScale(1, 1),
	}, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 0.7 }),
	})
	local body = frame({
		Name = "Body",
		Position = UDim2.fromScale(0, 0.04),
		Size = UDim2.fromScale(1, 0.92),
		BackgroundColor3 = Theme.Color.White,
		ClipsDescendants = true,
		Parent = holder,
	}, {
		Kit.new("UICorner", { CornerRadius = UDim.new(0.06, 0) }),
		Kit.gradient(accent, accent:Lerp(Theme.Color.Background, 0.7), 160),
	})
	Kit.stroke(accent:Lerp(Theme.Color.White, 0.35), 2).Parent = body
	-- crimped top and bottom edges
	for _, y in { 0.04, 0.96 } do
		local crimp = frame({
			Name = "Crimp",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, y),
			Size = UDim2.fromScale(1, 0.05),
			BackgroundColor3 = accent:Lerp(Theme.Color.Black, 0.35),
			ZIndex = 2,
			Parent = holder,
		}, {
			Kit.new("UICorner", { CornerRadius = UDim.new(0.3, 0) }),
		})
		for i = 0, 9 do
			frame({
				Name = "Tooth",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale((i + 0.5) / 10, 0.5),
				Size = UDim2.fromScale(0.04, 0.4),
				BackgroundColor3 = accent:Lerp(Theme.Color.White, 0.25),
				BackgroundTransparency = 0.4,
				ZIndex = 3,
				Parent = crimp,
			})
		end
	end
	-- diagonal foil bands
	for i = 0, 2 do
		frame({
			Name = "Band",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.2 + i * 0.35, 0.5),
			Size = UDim2.fromScale(0.12, 1.6),
			Rotation = 28,
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 0.92,
			ZIndex = 2,
			Parent = body,
		})
	end
	PlayCard.mark(body, {
		Position = UDim2.fromScale(0.5, 0.38),
		Size = UDim2.fromScale(0.7, 0.42),
		ZIndex = 4,
	})
	label(string.upper(pack.name), "Display", 22, {
		Name = "PackName",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.64),
		Size = UDim2.fromScale(0.86, 0.13),
		ZIndex = 5,
		Parent = body,
	})
	local count = if pack.fixed then #pack.fixed else (pack.cards or 1)
	local pill = frame({
		Name = "Count",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.8),
		Size = UDim2.fromScale(0.5, 0.08),
		BackgroundColor3 = Theme.Color.Background,
		BackgroundTransparency = 0.15,
		ZIndex = 5,
		Parent = body,
	}, { roundAll() })
	label(`{count} PLAY{if count == 1 then "" else "S"}`, "Heading", 14, {
		Name = "Text",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.85, 0.7),
		TextColor3 = accent:Lerp(Theme.Color.White, 0.4),
		ZIndex = 6,
		Parent = pill,
	})
	PlayCard.addShine(body, 0.35)
	return holder
end

return PlayCard
