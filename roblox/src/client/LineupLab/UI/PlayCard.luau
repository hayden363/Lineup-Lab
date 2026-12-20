--!strict
-- The play card: a 5:7 trading card with a rarity gradient border, a
-- rarity banner that prints the rarity name (so colour-blind players can read
-- it), the play name and formation, a play-type chip, the drawn play
-- diagram, a Mastery footer (tier badge and boost chip) and an optional NEW
-- ribbon. Epic and Legendary cards get a holo shine that sweeps across every
-- Theme.ShineEverySeconds, and Legendary borders slowly rotate their foil.
--
-- Play Mastery (owned.tier, 0 to 5) is drawn as the OUTER frame material so
-- it never fights the rarity colours, which stay on the banner and an inner
-- border:
--   1 Scouted     brushed-steel frame with a slow light sweep
--   2 Drilled     the play art breaks the frame; the play-type chip glows
--   3 Chrome      chrome frame with a moving highlight band; in showcase,
--                 a slow parallax drift and sparks in the rarity colour
--   4 Gold        gold frame, warmer art; embers orbit the border (showcase)
--                 or glint in the corners (grid)
--   5 Lab Legend  a rotating prism frame, holo border and art, nameplate
--                 shine, a crest stamp with the trait, and a comet trail
--                 (showcase). owned.finish (Foil, Prism, Ink, Gold Leaf,
--                 Aurora) tints the prism.
-- Grid cards get the light versions; opts.showcase = true adds particles.
--
-- Also here, because the pack screens share them:
--   PlayCard.back()          the face-down card back with the Lineup Lab mark
--   PlayCard.packArt(pack)   a foil pack for the Packs tab
--   PlayCard.mark(parent)    the Lineup Lab mark itself
--   PlayCard.spotlight(...)  a soft round glow made of stacked circles
--   PlayCard.button(card)    a transparent tap target over a card
--   PlayCard.setTier(card, tier, finish?)  rebuilds a card's Mastery look
--   PlayCard.tierPalette(tier, finish?)    the frame colours for a tier
--   PlayCard.tierSequence(tier, finish?)   the same as a ColorSequence
--
-- Every animation loop stops when its card is destroyed (or dropped).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Mastery = require(Shared:WaitForChild("Mastery"))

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
	-- full Mastery effects (particles, parallax); for big single cards
	showcase: boolean?,
}

type Parts = {
	card: Frame,
	body: Frame,
	scale: UIScale,
	glow: Frame,
	shade: Frame,
	check: Frame,
	border: UIStroke,
	state: CardState,
	-- Mastery
	def: Types.PlayDef,
	compact: boolean,
	showcase: boolean,
	showFooter: boolean,
	artHolder: Frame,
	artPosition: UDim2,
	artSize: UDim2,
	artStroke: UIStroke,
	chip: Frame,
	bannerLabel: TextLabel,
	footer: Frame,
	tier: number,
	finish: string?,
	overlay: Frame?,
	overlayScale: UIScale?,
	tierBits: { Instance },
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
			-- low graphics: the same effect, half as often
			task.wait(if Kit.lowGraphics() then every * 2 else every)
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
			local s = (if p.state == "Selected" then 1.04 else 1) * 0.95
			Kit.tween(p.scale, Theme.Motion.Press, { Scale = s })
			if p.overlayScale then
				Kit.tween(p.overlayScale, Theme.Motion.Press, { Scale = s })
			end
		end)
		local function release()
			local s = if p.state == "Selected" then 1.04 else 1
			Kit.tween(p.scale, Theme.Motion.Release, { Scale = s })
			if p.overlayScale then
				Kit.tween(p.overlayScale, Theme.Motion.Release, { Scale = s })
			end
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

-- Mastery tiers ----------------------------------------------------------------

local HEX = Color3.fromHex

-- Frame colours per material, brighter and busier than Mastery.TIERS'
-- two-stop frameColors so metal reads as metal on a small card.
local MATERIAL: { [string]: { Color3 } } = {
	Steel = {
		HEX("#6B7686"),
		HEX("#C9D1DE"),
		HEX("#8C96A6"),
		HEX("#E3E8EF"),
		HEX("#7B8698"),
		HEX("#C9D1DE"),
		HEX("#5E6878"),
	},
	Breakout = { HEX("#94A3B8"), HEX("#E2E8F0"), HEX("#B8C4D4"), HEX("#F8FAFC"), HEX("#94A3B8"), HEX("#E2E8F0") },
	Chrome = {
		HEX("#2B3342"),
		HEX("#F8FAFC"),
		HEX("#64748B"),
		HEX("#FFFFFF"),
		HEX("#334155"),
		HEX("#CBD5E1"),
		HEX("#64748B"),
	},
	Gold = {
		HEX("#7A4E0E"),
		HEX("#FFE27A"),
		HEX("#B7791F"),
		HEX("#FFF6C8"),
		HEX("#B7791F"),
		HEX("#FFE27A"),
		HEX("#8A5A12"),
	},
	Prism = { HEX("#7CF7D4"), HEX("#60A5FA"), HEX("#C084FC"), HEX("#F472B6"), HEX("#FDE68A"), HEX("#7CF7D4") },
}

-- Cosmetic finishes (after tier 5) re-tint the prism.
local FINISH: { [string]: { Color3 } } = {
	Foil = { HEX("#E5E7EB"), HEX("#FFFFFF"), HEX("#A5F3FC"), HEX("#E0E7FF"), HEX("#F5F5F5"), HEX("#E5E7EB") },
	Prism = {
		HEX("#FF5F6D"),
		HEX("#FFC371"),
		HEX("#FDE047"),
		HEX("#4ADE80"),
		HEX("#38BDF8"),
		HEX("#A78BFA"),
		HEX("#FF5F6D"),
	},
	Ink = {
		HEX("#0B1020"),
		HEX("#3B82F6"),
		HEX("#111827"),
		HEX("#A855F7"),
		HEX("#0B1020"),
		HEX("#E5E7EB"),
		HEX("#0B1020"),
	},
	["Gold Leaf"] = { HEX("#FFF7D6"), HEX("#FFD54A"), HEX("#B7791F"), HEX("#FFFFFF"), HEX("#E0A526"), HEX("#FFF7D6") },
	Aurora = { HEX("#34D399"), HEX("#22D3EE"), HEX("#818CF8"), HEX("#E879F9"), HEX("#34D399") },
}

local function sequence(colors: { Color3 }): ColorSequence
	local keypoints = {}
	local n = #colors
	if n == 1 then
		return ColorSequence.new(colors[1])
	end
	for i, c in colors do
		table.insert(keypoints, ColorSequenceKeypoint.new((i - 1) / (n - 1), c))
	end
	return ColorSequence.new(keypoints)
end

-- The frame colours for a Mastery tier (1 to 5), tinted by a finish at 5.
function PlayCard.tierPalette(tier: number, finish: string?): { Color3 }
	local def = Mastery.tierDef(math.clamp(math.floor(tier), 1, Mastery.MAX_TIER))
	if not def then
		return { Theme.Color.Divider, Theme.Color.Raised }
	end
	if def.material == "Prism" and finish and FINISH[finish] then
		return FINISH[finish]
	end
	return MATERIAL[def.material] or def.frameColors
end

function PlayCard.tierSequence(tier: number, finish: string?): ColorSequence
	return sequence(PlayCard.tierPalette(tier, finish))
end

-- The average of a palette, for picking readable text on top of it.
local function paletteMid(colors: { Color3 }): Color3
	local r, g, b = 0, 0, 0
	for _, c in colors do
		r += c.R
		g += c.G
		b += c.B
	end
	local n = math.max(1, #colors)
	return Color3.new(r / n, g / n, b / n)
end

function PlayCard.tierInk(tier: number, finish: string?): Color3
	return PlayCard.inkOn(paletteMid(PlayCard.tierPalette(tier, finish)))
end

-- Runs `step` every `every` seconds while `owner` is on screen. Stops for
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
				step()
			elseif wasShown then
				return
			end
			task.wait(if Kit.lowGraphics() then every * 2 else every)
		end
	end)
end

-- Calls `fn(dt)` every frame while `owner` is on screen.
local function everyFrame(owner: Instance, fn: (number) -> ())
	local conn: RBXScriptConnection? = nil
	local wasShown = false
	conn = RunService.Heartbeat:Connect(function(dt: number)
		if owner:IsDescendantOf(game) then
			wasShown = true
			fn(dt)
		elseif wasShown and conn then
			conn:Disconnect()
		end
	end)
	owner.Destroying:Once(function()
		if conn then
			conn:Disconnect()
		end
	end)
end

-- A point on the card's edge, `t` from 0 to 1 clockwise from the top-left,
-- and the outward direction there. `aspect` is width / height.
local function edgePoint(t: number, ratio: number): (Vector2, Vector2)
	local total = 2 * (ratio + 1)
	local d = (t % 1) * total
	if d < ratio then
		return Vector2.new(d / ratio, 0), Vector2.new(0, -1)
	end
	d -= ratio
	if d < 1 then
		return Vector2.new(1, d), Vector2.new(1, 0)
	end
	d -= 1
	if d < ratio then
		return Vector2.new(1 - d / ratio, 1), Vector2.new(0, 1)
	end
	d -= ratio
	return Vector2.new(0, 1 - d), Vector2.new(-1, 0)
end

local function sampleSequence(colors: { Color3 }, t: number): Color3
	local n = #colors
	if n <= 1 then
		return colors[1] or Theme.Color.White
	end
	local x = (t % 1) * (n - 1)
	local i = math.floor(x)
	return colors[i + 1]:Lerp(colors[math.min(i + 2, n)], x - i)
end

-- A white band that sweeps along a stroke or frame via its gradient.
local function glintGradient(peak: number, double: boolean?): UIGradient
	local keys = if double
		then {
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.26, 1),
			NumberSequenceKeypoint.new(0.32, peak),
			NumberSequenceKeypoint.new(0.38, 1),
			NumberSequenceKeypoint.new(0.58, 1),
			NumberSequenceKeypoint.new(0.66, peak * 0.6),
			NumberSequenceKeypoint.new(0.74, 1),
			NumberSequenceKeypoint.new(1, 1),
		}
		else {
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.4, 1),
			NumberSequenceKeypoint.new(0.48, math.min(1, peak + 0.3)),
			NumberSequenceKeypoint.new(0.5, peak),
			NumberSequenceKeypoint.new(0.52, math.min(1, peak + 0.3)),
			NumberSequenceKeypoint.new(0.6, 1),
			NumberSequenceKeypoint.new(1, 1),
		}
	return Kit.new("UIGradient", {
		Rotation = 30,
		Offset = Vector2.new(-1, 0),
		Transparency = NumberSequence.new(keys),
	}) :: UIGradient
end

local function sweep(owner: Instance, gradient: UIGradient, every: number, duration: number)
	whileShown(owner, every, function()
		gradient.Offset = Vector2.new(-1, 0)
		TweenService:Create(gradient, TweenInfo.new(duration, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			Offset = Vector2.new(1, 0),
		}):Play()
	end)
end

local TIER_GLINT: { [number]: { every: number, duration: number, peak: number, double: boolean } } = {
	[1] = { every = 5, duration = 2.6, peak = 0.35, double = false },
	[2] = { every = 4, duration = 2, peak = 0.3, double = false },
	[3] = { every = 2.2, duration = 1.3, peak = 0.05, double = true },
	[4] = { every = 3, duration = 1.6, peak = 0.15, double = false },
	[5] = { every = 3.4, duration = 1.8, peak = 0.2, double = true },
}

local BREAKOUT_TOP = 0.082 -- where the art starts once it breaks the frame

local function buildFooter(p: Parts)
	for _, child in p.footer:GetChildren() do
		child:Destroy()
	end
	if not p.showFooter then
		if not p.compact then
			label(p.def.blurb, "Body", 13, {
				Name = "Blurb",
				Size = UDim2.fromScale(1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				ZIndex = 13,
				Parent = p.footer,
			})
		end
		return
	end
	local tier = p.tier
	local badge = frame({
		Name = "TierBadge",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromScale(if tier > 0 then 0.6 else 0.56, 0.86),
		BackgroundColor3 = if tier > 0 then Theme.Color.White else Theme.Color.Raised,
		ZIndex = 13,
		Parent = p.footer,
	}, { roundAll() })
	if tier > 0 then
		Kit.new("UIGradient", { Color = PlayCard.tierSequence(tier, p.finish), Rotation = 0, Parent = badge })
		Kit.stroke(Theme.Color.White, 1, 0.55).Parent = badge
	else
		Kit.stroke(Theme.Color.Divider, 1).Parent = badge
	end
	local tierDef = Mastery.tierDef(tier)
	label(if tierDef then string.upper(tierDef.name) else "UNRANKED", "Heading", 14, {
		Name = "Text",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.7),
		TextColor3 = if tier > 0 then PlayCard.tierInk(tier, p.finish) else Theme.Color.TextDim,
		ZIndex = 14,
		Parent = badge,
	})
	local pct = math.floor(Mastery.totalBoost({ count = 1, level = 1, xp = 0, tier = tier }) * 100 + 0.5)
	local boostChip = frame({
		Name = "BoostChip",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromScale(0.36, 0.86),
		BackgroundColor3 = if pct > 0 then Theme.Color.Field:Lerp(Theme.Color.Black, 0.62) else Theme.Color.Panel,
		ZIndex = 13,
		Parent = p.footer,
	}, {
		roundAll(),
		Kit.stroke(if pct > 0 then Theme.Color.Field else Theme.Color.Divider, 1, if pct > 0 then 0.25 else 0),
	})
	label(if p.showcase then `+{pct}% BOOST` else `+{pct}%`, "Heading", 14, {
		Name = "Text",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.84, 0.7),
		TextColor3 = if pct > 0 then Theme.Color.Field:Lerp(Theme.Color.White, 0.35) else Theme.Color.TextDim,
		ZIndex = 14,
		Parent = boostChip,
	})
end

-- Puts the card back to its plain (tier 0) look.
local function clearTier(p: Parts)
	for _, inst in p.tierBits do
		inst:Destroy()
	end
	table.clear(p.tierBits)
	p.artHolder.Parent = p.body
	local overlay = p.overlay
	p.overlay = nil
	p.overlayScale = nil
	if overlay then
		overlay:Destroy()
	end
	p.artHolder.Position = p.artPosition
	p.artHolder.Size = p.artSize
	p.artHolder.ZIndex = 5
	p.artStroke.Enabled = true
	p.bannerLabel.Position = UDim2.fromScale(0.5, 0.52)
	p.bannerLabel.Size = UDim2.fromScale(0.84, 0.66)
end

local function keep(p: Parts, inst: Instance): Instance
	table.insert(p.tierBits, inst)
	return inst
end

local function spawnSpark(fx: Frame, color: Color3)
	if Kit.lowGraphics() then
		return -- sparks are new instances every few frames; skip them on low-end devices
	end
	local x = 0.04 + math.random() * 0.92
	local size = 0.018 + math.random() * 0.022
	local spark = frame({
		Name = "Spark",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(x, 1.02),
		Size = UDim2.fromScale(size, size),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		Rotation = 45,
		BackgroundColor3 = color:Lerp(Theme.Color.White, math.random() * 0.5),
		BackgroundTransparency = 0.05,
		Parent = fx,
	})
	local life = 1.3 + math.random() * 0.9
	local tween = TweenService:Create(spark, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.fromScale(x + (math.random() - 0.5) * 0.16, 0.25 + math.random() * 0.45),
		BackgroundTransparency = 1,
		Rotation = 45 + (math.random() - 0.5) * 120,
	})
	tween.Completed:Once(function()
		spark:Destroy()
	end)
	tween:Play()
end

-- Builds the Mastery look for `tier` (0 to 5) on a card.
local function applyTier(p: Parts, tier: number, finish: string?)
	clearTier(p)
	p.tier = math.clamp(math.floor(tier), 0, Mastery.MAX_TIER)
	p.finish = finish
	buildFooter(p)
	tier = p.tier
	if tier <= 0 then
		return
	end
	-- particles and parallax only on big single cards, and not on low graphics
	local full = p.showcase and not Kit.lowGraphics()
	local def = p.def
	local rarityColor: Color3 = Rarity.COLOR[def.rarity]
	local rarityColor2: Color3 = Rarity.COLOR_2[def.rarity]
	local palette = PlayCard.tierPalette(tier, finish)
	local glint = TIER_GLINT[tier]
	local strokeShare = if p.compact then 0.034 else 0.042

	-- The frame lives in an overlay over the body (the body clips, so the
	-- frame and the art that breaks out of it can't live inside it).
	local overlayScale = Kit.new("UIScale", { Scale = p.scale.Scale }) :: UIScale
	local overlay = frame({
		Name = "TierFrame",
		Size = UDim2.fromScale(1, 1),
		Position = p.body.Position,
		ZIndex = 3,
	}, { Kit.corner(Theme.Radius.Card), overlayScale })
	p.overlay = overlay
	p.overlayScale = overlayScale

	local material = Kit.stroke(Theme.Color.White, 3)
	material.Name = "Material"
	local materialGradient = Kit.new("UIGradient", {
		Color = sequence(palette),
		Rotation = if tier == 1 then 35 else 45,
		Parent = material,
	}) :: UIGradient
	material.Parent = overlay

	-- dark outer rim and a bright inner lip make the frame read as bevelled
	local rim = frame({
		Name = "Rim",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = overlay,
	})
	local rimCorner = Kit.corner(Theme.Radius.Card)
	rimCorner.Parent = rim
	Kit.stroke(Theme.Color.Black, 1, 0.45).Parent = rim
	local lip = frame({ Name = "Lip", Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = overlay }, {
		Kit.corner(Theme.Radius.Card),
	})
	local lipStroke = Kit.stroke(Theme.Color.White, 1, 0.5)
	lipStroke.Parent = lip

	-- the sweeping light band
	local glintFrame = frame({ Name = "Glint", Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = overlay }, {
		Kit.corner(Theme.Radius.Card),
	})
	local glintStroke = Kit.stroke(Theme.Color.White, 3)
	glintStroke.Parent = glintFrame
	local glintGrad = glintGradient(glint.peak, glint.double)
	glintGrad.Parent = glintStroke
	sweep(overlay, glintGrad, glint.every, glint.duration)

	-- holo border at tier 5: a thin rainbow line turning the other way
	local holoStroke: UIStroke? = nil
	if tier >= 5 then
		local holo = frame({ Name = "Holo", Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = overlay }, {
			Kit.corner(Theme.Radius.Card),
		})
		local hs = Kit.stroke(Theme.Color.White, 1, 0.1)
		local holoGrad = Kit.new("UIGradient", { Color = sequence(FINISH.Prism), Parent = hs }) :: UIGradient
		hs.Parent = holo
		holoStroke = hs
		loopTween(
			overlay,
			materialGradient,
			TweenInfo.new(6, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
			{
				Rotation = 405,
			}
		)
		holoGrad.Rotation = 360
		loopTween(overlay, holoGrad, TweenInfo.new(4, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Rotation = 0,
		})
	end

	-- the rarity colour stays on as an inner border inside the frame
	local inner = keep(
		p,
		frame({
			Name = "InnerBorder",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			ZIndex = 30,
			Parent = p.body,
		})
	) :: Frame
	local innerCorner = Kit.corner(Theme.Radius.Card)
	innerCorner.Parent = inner
	local innerStroke = Kit.stroke(Theme.Color.White, 1.5)
	Kit.gradient(rarityColor, rarityColor2, 45).Parent = innerStroke
	innerStroke.Parent = inner

	local function resize()
		local w = overlay.AbsoluteSize.X
		if w < 2 then
			return
		end
		local t = math.max(2, w * strokeShare)
		material.Thickness = t
		glintStroke.Thickness = t
		rim.Size = UDim2.new(1, math.floor(t * 2), 1, math.floor(t * 2))
		rimCorner.CornerRadius = UDim.new(0, Theme.Radius.Card + t)
		lipStroke.Thickness = math.max(1, t * 0.18)
		if holoStroke then
			holoStroke.Thickness = math.max(1, t * 0.34)
		end
		local k = math.max(1, w * 0.012)
		inner.Size = UDim2.new(1, -math.floor(k * 2), 1, -math.floor(k * 2))
		innerCorner.CornerRadius = UDim.new(0, math.max(2, Theme.Radius.Card - k))
		innerStroke.Thickness = k
	end
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)

	-- Tier 2+: the art breaks the frame -----------------------------------
	if tier >= 2 then
		local artPos = UDim2.fromScale(-0.012, BREAKOUT_TOP)
		local artSize = UDim2.fromScale(1.024, p.artSize.Y.Scale + (p.artPosition.Y.Scale - BREAKOUT_TOP))
		frame({
			Name = "ArtShadow",
			Position = artPos + UDim2.fromOffset(0, 4),
			Size = artSize,
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 0.5,
			ZIndex = 2,
			Parent = overlay,
		}, { Kit.corner(Theme.Radius.Button) })
		p.artHolder.Parent = overlay
		p.artHolder.ZIndex = 3
		p.artHolder.Position = artPos
		p.artHolder.Size = artSize
		local edge = Kit.stroke(Theme.Color.White, 1, 0.35)
		edge.Name = "BreakoutEdge"
		Kit.new("UIGradient", { Color = sequence(palette), Rotation = 90, Parent = edge })
		p.artStroke.Enabled = false
		edge.Parent = p.artStroke.Parent
		keep(p, edge)
		p.bannerLabel.Position = UDim2.fromScale(0.5, 0.39)
		p.bannerLabel.Size = UDim2.fromScale(0.84, 0.62)

		local typeColor: Color3 = Theme.PlayTypeColor[def.type]
		local chipGlow = Kit.stroke(typeColor:Lerp(Theme.Color.White, 0.25), 2, 0.35)
		chipGlow.Name = "ChipGlow"
		chipGlow.Parent = p.chip
		keep(p, chipGlow)
		local pulse = TweenService:Create(
			chipGlow,
			TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Transparency = 0.8, Thickness = 3.5 }
		)
		pulse:Play()
		chipGlow.Destroying:Once(function()
			pulse:Cancel()
		end)

		-- tier tints on the art
		if tier == 4 or tier == 5 then
			local tint = frame({
				Name = "TierTint",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = if tier == 4 then HEX("#FFB347") else Theme.Color.White,
				BackgroundTransparency = if tier == 4 then 0.84 else 0.86,
				ZIndex = 15,
				Parent = p.artHolder,
			}, { Kit.corner(Theme.Radius.Button - 2) })
			keep(p, tint)
			if tier == 5 then
				local holoGrad = Kit.new("UIGradient", {
					Color = sequence(palette),
					Rotation = 35,
					Parent = tint,
				}) :: UIGradient
				loopTween(
					tint,
					holoGrad,
					TweenInfo.new(3.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
					{ Offset = Vector2.new(0.5, 0) }
				)
				holoGrad.Offset = Vector2.new(-0.5, 0)
			end
		end

		-- showcase: a slow parallax drift, the art against the frame
		if full and tier >= 3 then
			loopTween(
				overlay,
				p.artHolder,
				TweenInfo.new(2.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Position = artPos + UDim2.fromScale(0.012, -0.006) }
			)
			p.artHolder.Position = artPos - UDim2.fromScale(0.012, -0.006)
			local shadow = keep(
				p,
				frame({
					Name = "TierShadow",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.53),
					Size = UDim2.fromScale(0.96, 0.98),
					BackgroundColor3 = Theme.Color.Black,
					BackgroundTransparency = 0.55,
					ZIndex = 0,
					Parent = p.card,
				}, { Kit.corner(Theme.Radius.Card) })
			) :: Frame
			loopTween(
				shadow,
				shadow,
				TweenInfo.new(2.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Position = UDim2.fromScale(0.47, 0.54) }
			)
			shadow.Position = UDim2.fromScale(0.53, 0.54)
		end
	end

	-- Effects layer above the art
	local fx = frame({ Name = "Fx", Size = UDim2.fromScale(1, 1), ZIndex = 8, Parent = overlay })

	if tier == 3 and full then
		whileShown(fx, 0.16, function()
			spawnSpark(fx, rarityColor)
		end)
	end

	if tier == 4 then
		if full then
			local embers: { Frame } = {}
			for i = 1, 7 do
				local ember = frame({
					Name = "Ember",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Size = UDim2.fromScale(0.05, 0.05),
					SizeConstraint = Enum.SizeConstraint.RelativeXX,
					BackgroundColor3 = HEX("#FFB347"),
					BackgroundTransparency = 0.55,
					Parent = fx,
				}, { roundAll() })
				frame({
					Name = "Core",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.45, 0.45),
					BackgroundColor3 = HEX("#FFF3B0"),
					Parent = ember,
				}, { roundAll() })
				embers[i] = ember
			end
			local clock = 0
			everyFrame(fx, function(dt)
				clock += dt
				local w = overlay.AbsoluteSize.X
				local h = math.max(1, overlay.AbsoluteSize.Y)
				local out = math.max(2, w * strokeShare) * 0.5
				for i, ember in embers do
					local pos, normal = edgePoint(clock * 0.07 + i / #embers, w / h)
					ember.Position = UDim2.new(pos.X, normal.X * out, pos.Y, normal.Y * out)
					ember.BackgroundTransparency = 0.45 + 0.25 * math.sin(clock * 5 + i * 1.7)
				end
			end)
			whileShown(fx, 0.28, function()
				spawnSpark(fx, HEX("#FFB347"))
			end)
		else
			for i, corner in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(1, 1), Vector2.new(0, 1) } do
				local glintDot = frame({
					Name = "CornerGlint",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(corner.X, corner.Y),
					Size = UDim2.fromScale(0.07, 0.07),
					SizeConstraint = Enum.SizeConstraint.RelativeXX,
					Rotation = 45,
					BackgroundColor3 = HEX("#FFF6C8"),
					BackgroundTransparency = 1,
					Parent = fx,
				})
				task.delay(i * 0.45, function()
					if glintDot.Parent then
						loopTween(
							fx,
							glintDot,
							TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true, 0.8),
							{ BackgroundTransparency = 0.1 }
						)
					end
				end)
			end
		end
	end

	if tier >= 5 then
		-- nameplate shine
		local plate = keep(
			p,
			frame({
				Name = "NameplateShine",
				Position = UDim2.fromScale(0.03, if p.compact then 0.68 else 0.615),
				Size = UDim2.fromScale(0.94, if p.compact then 0.19 else 0.13),
				BackgroundColor3 = Theme.Color.White,
				ZIndex = 14,
				Parent = p.body,
			}, { Kit.corner(Theme.Radius.Button) })
		) :: Frame
		local plateGrad = glintGradient(0.45)
		plateGrad.Rotation = 15
		plateGrad.Parent = plate
		sweep(plate, plateGrad, 3, 1.1)

		-- a faint holo wash over the whole body
		local wash = keep(
			p,
			frame({
				Name = "HoloWash",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.9,
				ZIndex = 3,
				Parent = p.body,
			})
		) :: Frame
		local washGrad = Kit.new("UIGradient", { Color = sequence(palette), Parent = wash }) :: UIGradient
		loopTween(wash, washGrad, TweenInfo.new(14, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Rotation = 360,
		})

		-- the crest stamp with the trait name
		local trait = Mastery.TRAITS[def.type]
		local artBottom = p.artPosition.Y.Scale + p.artSize.Y.Scale
		local stamp = frame({
			Name = "Crest",
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.fromScale(0.97, artBottom - 0.012),
			Size = UDim2.fromScale(if p.compact then 0.5 else 0.46, if p.compact then 0.085 else 0.075),
			Rotation = -6,
			BackgroundColor3 = Theme.Color.Background,
			ZIndex = 9,
			Parent = overlay,
		}, { roundAll() })
		local stampStroke = Kit.stroke(Theme.Color.White, 1.5)
		Kit.new("UIGradient", { Color = sequence(palette), Parent = stampStroke })
		stampStroke.Parent = stamp
		local gem = frame({
			Name = "Gem",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.13, 0.5),
			Size = UDim2.fromScale(0.62, 0.62),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			Rotation = 45,
			BackgroundColor3 = Theme.Color.White,
			ZIndex = 10,
			Parent = stamp,
		}, { Kit.new("UIGradient", { Color = sequence(palette), Rotation = 45 }) })
		Kit.stroke(Theme.Color.White, 1, 0.3).Parent = gem
		label(if trait then string.upper(trait.name) else "LAB LEGEND", "Heading", 14, {
			Name = "Trait",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0.25, 0.5),
			Size = UDim2.fromScale(0.7, 0.66),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.White,
			ZIndex = 10,
			Parent = stamp,
		})

		if full then
			-- two comets circle the frame, leaving a prism trail
			local clock = 0
			local spawnClock = 0
			local heads: { Frame } = {}
			for i = 1, 2 do
				heads[i] = frame({
					Name = "Comet",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Size = UDim2.fromScale(0.045, 0.045),
					SizeConstraint = Enum.SizeConstraint.RelativeXX,
					BackgroundColor3 = Theme.Color.White,
					ZIndex = 2,
					Parent = fx,
				}, { roundAll() })
			end
			everyFrame(fx, function(dt)
				clock += dt
				spawnClock += dt
				local w = overlay.AbsoluteSize.X
				local h = math.max(1, overlay.AbsoluteSize.Y)
				local out = math.max(2, w * strokeShare) * 0.5
				local drop = spawnClock >= 0.045
				if drop then
					spawnClock = 0
				end
				for i, head in heads do
					local t = clock / 5 + (i - 1) * 0.5
					local pos, normal = edgePoint(t, w / h)
					local at = UDim2.new(pos.X, normal.X * out, pos.Y, normal.Y * out)
					head.Position = at
					if drop then
						local dot = frame({
							Name = "Trail",
							AnchorPoint = Vector2.new(0.5, 0.5),
							Position = at,
							Size = UDim2.fromScale(0.034, 0.034),
							SizeConstraint = Enum.SizeConstraint.RelativeXX,
							BackgroundColor3 = sampleSequence(palette, t * 2),
							BackgroundTransparency = 0.15,
							ZIndex = 1,
							Parent = fx,
						}, { roundAll() })
						local fade = TweenService:Create(dot, TweenInfo.new(0.7, Enum.EasingStyle.Quad), {
							BackgroundTransparency = 1,
							Size = UDim2.fromScale(0.006, 0.006),
						})
						fade.Completed:Once(function()
							dot:Destroy()
						end)
						fade:Play()
					end
				end
			end)
			whileShown(fx, 0.22, function()
				spawnSpark(fx, sampleSequence(palette, math.random()))
			end)
		end
	end

	overlay.Parent = p.card
	resize()
end

-- Rebuilds a card's Mastery look, e.g. mid-celebration. `finish` tints a
-- tier 5 prism.
function PlayCard.setTier(card: Frame, tier: number, finish: string?)
	local p = parts[card]
	if p then
		applyTier(p, tier, finish)
	end
end

function PlayCard.getTier(card: Frame): number
	local p = parts[card]
	return if p then p.tier else 0
end

-- Makes a new card. `owned` gives the Mastery tier and finish; leave it out
-- for plays the player doesn't own (pass state = "Locked" to grey it out).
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
	local bannerLabel = label(bannerText, "Heading", 18, {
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
	local artPosition = UDim2.fromScale(0.06, 0.135)
	local artSize = UDim2.fromScale(0.88, if compact then 0.53 else 0.465)
	local artHolder = frame({
		Name = "ArtHolder",
		Position = artPosition,
		Size = artSize,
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

	-- Footer: Mastery tier badge and boost chip, or the one-line advice
	local footer = frame({
		Name = "Footer",
		Position = UDim2.fromScale(0.06, if compact then 0.87 else 0.85),
		Size = UDim2.fromScale(0.88, if compact then 0.08 else 0.105),
		ZIndex = 12,
		Parent = body,
	})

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

	local p: Parts = {
		card = card,
		body = body,
		scale = scale,
		glow = glow,
		shade = shade,
		check = check,
		border = border,
		state = "Normal",
		def = def,
		compact = compact,
		showcase = options.showcase == true,
		showFooter = options.showLevel ~= false and owned ~= nil and options.state ~= "Locked",
		artHolder = artHolder,
		artPosition = artPosition,
		artSize = artSize,
		artStroke = artStroke,
		chip = chip,
		bannerLabel = bannerLabel,
		footer = footer,
		tier = 0,
		finish = nil,
		overlay = nil,
		overlayScale = nil,
		tierBits = {},
	}
	parts[card] = p
	-- `p` holds the card, so the weak key alone would never let it go
	card.Destroying:Once(function()
		parts[card] = nil
	end)
	if owned and options.state ~= "Locked" then
		applyTier(p, Mastery.tierOf(owned), owned.finish)
	else
		buildFooter(p)
	end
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
	local overlay, overlayScale = p.overlay, p.overlayScale
	if instant then
		p.body.Position = lift
		p.glow.Position = lift
		p.scale.Scale = size
		if overlay and overlayScale then
			overlay.Position = lift
			overlayScale.Scale = size
		end
	else
		Kit.tween(p.body, Theme.Motion.Lift, { Position = lift })
		Kit.tween(p.glow, Theme.Motion.Lift, { Position = lift })
		Kit.tween(p.scale, Theme.Motion.Release, { Scale = size })
		if overlay and overlayScale then
			Kit.tween(overlay, Theme.Motion.Lift, { Position = lift })
			Kit.tween(overlayScale, Theme.Motion.Release, { Scale = size })
		end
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
