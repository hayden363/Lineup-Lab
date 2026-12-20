--!strict
-- The hero card: a 5:7 trading card that sits beside the play cards. A
-- frame in the hero's tier colours (Rookie grey up to the Icon prism) with a
-- glow that grows with the tier, the portrait from HeroArt in the top 62%,
-- a big rating in the top-left like a sports card's overall, the role under
-- it, a rarity bar with a gem, the nickname large and the full name small,
-- the tier name and the rarity name (so colour-blind players can read
-- both), and an optional XP bar along the bottom.
--
--   HeroCard.new(def, owned?, opts?)            a card that fills its parent
--   HeroCard.setRating(card, rating, xp?, animate?)
--                                                updates it in place; with
--                                                animate the number counts up
--                                                and the card pops
--   HeroCard.button(card)                        a transparent tap target
--   HeroCard.back(accent)                        the face-down hero card
--   HeroCard.packArt(pack)                       a foil hero pack
--   HeroCard.tierColors(rating)                  the tier's two frame colours
--
-- Options:
--   mini      a thumbnail for 70 to 90 px wide slots: rating, portrait, role
--   showXp    a thin XP bar: owned.xp / Heroes.xpToNext(rating), full at 99
--   isNew     a NEW ribbon across the top-right corner
--   showcase  big single cards: a holo shine, a pulsing glow and, from Elite
--             up, sparks rising around the card
--
-- Prime and Icon frames turn their foil slowly. Every loop stops when the
-- card is destroyed (or dropped), and loops are skipped on low graphics.
--
-- ZIndex: the card uses 1 to 60 inside itself, like PlayCard (the portrait
-- 4 to 24, card text 25 to 30, sparks 38, shine 40, ribbon 45, tap target
-- 60). The card clips its body, so don't rotate a card or its parents
-- (scale it instead); rotated frames don't clip in Roblox.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Heroes = require(Shared:WaitForChild("Heroes"))

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)
local PlayCard = require(script.Parent.PlayCard)
local HeroArt = require(script.Parent.HeroArt)

local HeroCard = {}

export type Options = {
	mini: boolean?,
	showXp: boolean?,
	isNew: boolean?,
	showcase: boolean?,
}

local HEX = Color3.fromHex
local V = Vector2.new
local WHITE = Theme.Color.White
local BLACK = Theme.Color.Black
local INK = Theme.Color.Background

local ROLE_COLOR: { [Types.HeroRole]: Color3 } = {
	QB = HEX("#FFC83D"),
	WR = HEX("#FF6B9A"),
	RB = HEX("#1ED760"),
	TE = HEX("#4FD1C5"),
}

local TIER_RANK: { [string]: number } = {
	Rookie = 1,
	Pro = 2,
	Star = 3,
	Elite = 4,
	Prime = 5,
	Icon = 6,
}

-- Z layers on the card
local Z = {
	Glow = 1,
	Body = 2,
	Tint = 3,
	Art = 4, -- the portrait inside uses 4 to 24
	Scrim = 25,
	Text = 26,
	TextTop = 27,
	TextTopper = 28,
	Sparks = 38,
	Flash = 39,
	Ribbon = 45,
	Hit = 60,
}

type Parts = {
	card: Frame,
	body: Frame,
	scale: UIScale,
	glowScale: UIScale,
	def: Types.HeroDef,
	mini: boolean,
	showcase: boolean,
	rating: number,
	xp: number,
	tierName: string,
	ratingLabel: TextLabel,
	ratingGradient: UIGradient,
	borderGradient: UIGradient,
	borderSpin: Tween?,
	glow: Frame,
	glowNear: UIStroke,
	glowFar: UIStroke,
	glowPulse: Tween?,
	artHolder: Frame,
	artStroke: UIStroke,
	portrait: Frame?,
	tint: Frame,
	tierChipGradient: UIGradient?,
	tierLabel: TextLabel?,
	xpFill: Frame?,
	fx: Frame?,
	countTween: Tween?,
	countId: number,
}

local parts: { [Frame]: Parts } = setmetatable({}, { __mode = "k" }) :: any

-- Helpers --------------------------------------------------------------------------

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	return Kit.new("Frame", props, children) :: Frame
end

-- Kit's label, allowed to shrink further on small cards.
local function label(text: string, style: Kit.LabelStyle, maxSize: number, props: { [string]: any }): TextLabel
	local l = Kit.label(text, style, maxSize, props)
	local constraint = l:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MinTextSize = math.min(6, maxSize)
	end
	return l
end

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }) :: UICorner
end

local function aspect(): UIAspectRatioConstraint
	return Kit.new(
			"UIAspectRatioConstraint",
			{ Name = "Aspect", AspectRatio = Theme.CardAspect }
		) :: UIAspectRatioConstraint
end

-- Keeps a stroke's thickness proportional to its host's width.
local function scaleStroke(host: GuiObject, strokeObj: UIStroke, fraction: number, minimum: number)
	local function apply()
		strokeObj.Thickness = math.max(minimum, host.AbsoluteSize.X * fraction)
	end
	host:GetPropertyChangedSignal("AbsoluteSize"):Connect(apply)
	apply()
end

local function sequence(colors: { Color3 }): ColorSequence
	if #colors == 1 then
		return ColorSequence.new(colors[1])
	end
	local keys = {}
	for i, c in colors do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), c))
	end
	return ColorSequence.new(keys)
end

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

-- Calls `fn` once when `owner` is unparented, or leaves the game after it
-- had been in it (a screen dropped it, or one of its parents, without
-- destroying it).
local function onDropped(owner: Instance, fn: () -> ())
	local shown = owner:IsDescendantOf(game)
	local conn: RBXScriptConnection? = nil
	conn = owner.AncestryChanged:Connect(function()
		if owner:IsDescendantOf(game) then
			shown = true
		elseif shown or not owner.Parent then
			if conn then
				conn:Disconnect()
			end
			fn()
		end
	end)
end

-- An endless tween, cancelled when `owner` is destroyed or dropped.
local function loopTween(owner: Instance, target: Instance, info: TweenInfo, goal: { [string]: any })
	local tween = TweenService:Create(target, info, goal)
	tween:Play()
	owner.Destroying:Once(function()
		tween:Cancel()
	end)
	onDropped(owner, function()
		tween:Cancel()
	end)
end

local function xpFraction(rating: number, xp: number): number
	local need = Heroes.xpToNext(rating)
	if not need then
		return 1
	end
	return math.clamp(xp / need, 0, 1)
end

-- A spark rising from the bottom of `fx` and fading out.
local function spawnSpark(fx: Frame, color: Color3)
	local x = 0.05 + math.random() * 0.9
	local size = 0.02 + math.random() * 0.025
	local spark = frame({
		Name = "Spark",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(x, 1.02),
		Size = UDim2.fromScale(size, size),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		Rotation = 45,
		BackgroundColor3 = color:Lerp(WHITE, math.random() * 0.5),
		BackgroundTransparency = 0.05,
		ZIndex = Z.Sparks,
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

-- Tier look -------------------------------------------------------------------------

local function setXpFill(p: Parts, fraction: number)
	local fill = p.xpFill
	if fill then
		fill.Size = UDim2.fromScale(fraction, 1)
	end
end

-- Colours, glow, tier name; rebuilds the portrait and loops when the tier
-- itself changes.
local function applyTier(p: Parts, rating: number)
	local tier = Heroes.tierFor(rating)
	local c1, c2 = tier.frameColors[1], tier.frameColors[2]
	local low = Kit.lowGraphics()

	p.borderGradient.Color = ColorSequence.new(c1, c2)
	p.artStroke.Color = c1
	p.tint.BackgroundColor3 = c1
	p.ratingGradient.Color = ColorSequence.new(WHITE, c1:Lerp(WHITE, 0.35))
	p.glow.Visible = tier.glow > 0
	p.glowNear.Color = c1
	p.glowFar.Color = c2
	local nearTransparency = 1 - 0.72 * tier.glow
	p.glowNear.Transparency = nearTransparency
	p.glowFar.Transparency = 1 - 0.4 * tier.glow
	local chipGradient = p.tierChipGradient
	if chipGradient then
		chipGradient.Color = ColorSequence.new(c1, c2)
	end
	local tierLabel = p.tierLabel
	if tierLabel then
		tierLabel.Text = string.upper(tier.name)
		tierLabel.TextColor3 = PlayCard.inkOn(c1:Lerp(c2, 0.5))
	end

	if tier.name == p.tierName then
		return
	end
	p.tierName = tier.name
	local rank = TIER_RANK[tier.name] or 1

	-- the portrait carries the tier's flair (thumbnails stay still)
	local old = p.portrait
	if old then
		old:Destroy()
	end
	local portrait = HeroArt.portrait(p.def, if p.mini then nil else tier.name)
	portrait.Parent = p.artHolder
	p.portrait = portrait

	-- Prime and Icon frames turn their foil
	local spin = p.borderSpin
	if spin then
		spin:Cancel()
		p.borderSpin = nil
	end
	p.borderGradient.Rotation = 45
	if rank >= 5 and not low then
		local newSpin = TweenService:Create(
			p.borderGradient,
			TweenInfo.new(if rank >= 6 then 4 else 6, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
			{ Rotation = 405 }
		)
		newSpin:Play()
		p.borderSpin = newSpin
	end

	-- showcase: the glow breathes
	local pulse = p.glowPulse
	if pulse then
		pulse:Cancel()
		p.glowPulse = nil
	end
	if p.showcase and tier.glow > 0 and not low then
		local newPulse = TweenService:Create(
			p.glowNear,
			TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Transparency = math.min(1, nearTransparency + 0.25) }
		)
		newPulse:Play()
		p.glowPulse = newPulse
	end

	-- showcase, Elite and up: sparks rising around the card
	local oldFx = p.fx
	if oldFx then
		oldFx:Destroy()
		p.fx = nil
	end
	if p.showcase and rank >= 4 then
		local fx = frame({ Name = "TierSparks", Size = UDim2.fromScale(1, 1), ZIndex = Z.Sparks, Parent = p.body })
		p.fx = fx
		local every = if rank >= 6 then 0.14 elseif rank == 5 then 0.18 else 0.26
		whileShown(fx, every, function()
			spawnSpark(fx, if math.random() < 0.5 then c1 else c2)
		end)
	end
end

-- A quick white flash over the card, for reaching a new tier.
local function flash(p: Parts)
	local f = frame({
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.25,
		ZIndex = Z.Flash,
		Parent = p.body,
	})
	local tween = TweenService:Create(f, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
	tween.Completed:Once(function()
		f:Destroy()
	end)
	tween:Play()
end

-- The card ---------------------------------------------------------------------------

-- Makes a hero card. Leave `owned` out for a hero the player doesn't have:
-- the card shows its starting rating for its rarity.
function HeroCard.new(def: Types.HeroDef, owned: Types.OwnedHero?, opts: Options?): Frame
	local options: Options = opts or {}
	local mini = options.mini == true
	local rating = if owned then owned.rating else Heroes.START_RATING[def.rarity]
	local xp = if owned then owned.xp else 0
	local rarityColor: Color3 = Rarity.COLOR[def.rarity]
	local rarityColor2: Color3 = Rarity.COLOR_2[def.rarity]
	local roleColor = ROLE_COLOR[def.role]

	local card = frame({
		Name = `Hero_{def.id}`,
		Size = UDim2.fromScale(1, 1),
	}, { aspect() })

	-- the tier glow behind the body
	local glowScale = Kit.new("UIScale", { Scale = 1 }) :: UIScale
	local glow = frame({
		Name = "Glow",
		Size = UDim2.fromScale(1, 1),
		ZIndex = Z.Glow,
		Parent = card,
	}, { Kit.corner(Theme.Radius.Card), glowScale })
	local glowNear = Kit.stroke(WHITE, 3, 1)
	glowNear.Parent = glow
	scaleStroke(card, glowNear, 0.04, 2)
	local glowFarFrame = frame({ Name = "GlowFar", Size = UDim2.fromScale(1, 1), ZIndex = Z.Glow, Parent = glow }, {
		Kit.corner(Theme.Radius.Card),
	})
	local glowFar = Kit.stroke(WHITE, 8, 1)
	glowFar.Parent = glowFarFrame
	scaleStroke(card, glowFar, 0.1, 4)

	local scale = Kit.new("UIScale", { Scale = 1 }) :: UIScale
	local body = frame({
		Name = "Body",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		ClipsDescendants = true,
		ZIndex = Z.Body,
		Parent = card,
	}, {
		Kit.corner(Theme.Radius.Card),
		Kit.gradient(Theme.Color.Raised, INK),
		scale,
	})

	-- the tier frame
	local border = Kit.stroke(WHITE, Theme.Stroke.Card)
	border.Name = "Border"
	local borderGradient = Kit.new("UIGradient", { Rotation = 45, Parent = border }) :: UIGradient
	border.Parent = body
	scaleStroke(card, border, if mini then 0.04 else 0.032, 1.5)

	-- a wash of the tier colour up from the bottom
	local tint = frame({
		Name = "TierTint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		ZIndex = Z.Tint,
		Parent = body,
	})
	Kit.new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.6, 1),
			NumberSequenceKeypoint.new(1, 0.8),
		}),
		Parent = tint,
	})

	-- the portrait window
	local artPosition = if mini then UDim2.fromScale(0.06, 0.045) else UDim2.fromScale(0.045, 0.032)
	local artSize = if mini then UDim2.fromScale(0.88, 0.7) else UDim2.fromScale(0.91, 0.6)
	local artHolder = frame({
		Name = "ArtHolder",
		Position = artPosition,
		Size = artSize,
		BackgroundColor3 = INK,
		ZIndex = Z.Art,
		Parent = body,
	})
	local artStroke = Kit.stroke(WHITE, 1, 0.35)
	artStroke.Parent = artHolder
	scaleStroke(card, artStroke, 0.008, 1)

	-- darken the top-left so the rating always reads
	local scrim = frame({
		Name = "Scrim",
		Size = UDim2.fromScale(if mini then 0.75 else 0.6, if mini then 0.5 else 0.5),
		BackgroundColor3 = BLACK,
		ZIndex = Z.Scrim,
		Parent = artHolder,
	})
	Kit.new("UIGradient", {
		Rotation = 35,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(0.55, 0.85),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = scrim,
	})

	-- the big rating
	local ratingLabel = label(tostring(rating), "Display", if mini then 40 else 64, {
		Name = "Rating",
		AnchorPoint = V(0.5, 0),
		Position = if mini then UDim2.fromScale(0.28, 0.05) else UDim2.fromScale(0.225, 0.045),
		Size = if mini then UDim2.fromScale(0.4, 0.19) else UDim2.fromScale(0.3, 0.135),
		TextColor3 = WHITE,
		TextStrokeColor3 = BLACK,
		TextStrokeTransparency = 0.45,
		TextWrapped = false,
		ZIndex = Z.Text,
		Parent = body,
	})
	local ratingGradient = Kit.new("UIGradient", { Rotation = 90, Parent = ratingLabel }) :: UIGradient

	-- the role
	if mini then
		local pill = frame({
			Name = "Role",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.85),
			Size = UDim2.fromScale(0.56, 0.13),
			BackgroundColor3 = roleColor,
			ZIndex = Z.Text,
			Parent = body,
		}, { roundAll(), Kit.gradient(WHITE, Color3.fromRGB(210, 210, 210)) })
		label(def.role, "Display", 24, {
			Name = "Text",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.8, 0.78),
			TextColor3 = PlayCard.inkOn(roleColor),
			ZIndex = Z.TextTop,
			Parent = pill,
		})
	else
		local pill = frame({
			Name = "Role",
			AnchorPoint = V(0.5, 0),
			Position = UDim2.fromScale(0.225, 0.183),
			Size = UDim2.fromScale(0.22, 0.058),
			BackgroundColor3 = INK,
			BackgroundTransparency = 0.15,
			ZIndex = Z.Text,
			Parent = body,
		}, { roundAll() })
		local pillStroke = Kit.stroke(roleColor, 1.5)
		pillStroke.Parent = pill
		scaleStroke(card, pillStroke, 0.009, 1)
		label(def.role, "Heading", 18, {
			Name = "Text",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.78, 0.74),
			TextColor3 = roleColor,
			ZIndex = Z.TextTop,
			Parent = pill,
		})
	end

	-- the rarity bar, with a gem set into it on full cards
	local barY = if mini then 0.745 else 0.632
	frame({
		Name = "RarityBar",
		Position = UDim2.fromScale(artPosition.X.Scale, barY),
		Size = UDim2.fromScale(artSize.X.Scale, if mini then 0.018 else 0.012),
		BackgroundColor3 = WHITE,
		ZIndex = Z.Text,
		Parent = body,
	}, { Kit.gradient(rarityColor2, rarityColor, 0) })
	if not mini then
		local gem = frame({
			Name = "RarityGem",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, barY + 0.006),
			Size = UDim2.fromScale(0.064, 0.064),
			SizeConstraint = Enum.SizeConstraint.RelativeXX,
			Rotation = 45,
			BackgroundColor3 = WHITE,
			ZIndex = Z.TextTop,
			Parent = body,
		}, {
			Kit.new("UICorner", { CornerRadius = UDim.new(0.15, 0) }),
			Kit.gradient(rarityColor:Lerp(WHITE, 0.3), rarityColor2, 0),
		})
		Kit.stroke(WHITE, 1, 0.2).Parent = gem
		frame({
			Name = "Facet",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.38, 0.38),
			Size = UDim2.fromScale(0.34, 0.34),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 0.35,
			ZIndex = Z.TextTopper,
			Parent = gem,
		}, { Kit.new("UICorner", { CornerRadius = UDim.new(0.2, 0) }) })
	end

	-- names, tier and rarity
	local tierChipGradient: UIGradient? = nil
	local tierLabel: TextLabel? = nil
	if not mini then
		label(string.upper(def.nickname), "Display", 28, {
			Name = "Nickname",
			Position = UDim2.fromScale(0.06, 0.674),
			Size = UDim2.fromScale(0.88, 0.102),
			ZIndex = Z.Text,
			Parent = body,
		})
		label(def.name, "BodyBold", 15, {
			Name = "FullName",
			Position = UDim2.fromScale(0.06, 0.779),
			Size = UDim2.fromScale(0.88, 0.054),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = Z.Text,
			Parent = body,
		})
		local chip = frame({
			Name = "TierChip",
			Position = UDim2.fromScale(0.06, 0.852),
			Size = UDim2.fromScale(0.44, 0.07),
			BackgroundColor3 = WHITE,
			ZIndex = Z.Text,
			Parent = body,
		}, { roundAll() })
		tierChipGradient = Kit.new("UIGradient", { Rotation = 0, Parent = chip }) :: UIGradient
		Kit.stroke(WHITE, 1, 0.55).Parent = chip
		tierLabel = label("", "Heading", 15, {
			Name = "Text",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.84, 0.7),
			ZIndex = Z.TextTop,
			Parent = chip,
		})
		label(string.upper(def.rarity), "Heading", 14, {
			Name = "Rarity",
			Position = UDim2.fromScale(0.52, 0.852),
			Size = UDim2.fromScale(0.42, 0.07),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = rarityColor:Lerp(WHITE, 0.2),
			ZIndex = Z.Text,
			Parent = body,
		})
	end

	-- the XP bar
	local xpFill: Frame? = nil
	if options.showXp then
		local track = frame({
			Name = "XpBar",
			Position = if mini then UDim2.fromScale(0.12, 0.935) else UDim2.fromScale(0.06, 0.946),
			Size = if mini then UDim2.fromScale(0.76, 0.03) else UDim2.fromScale(0.88, 0.022),
			BackgroundColor3 = Theme.Color.Panel,
			ClipsDescendants = true,
			ZIndex = Z.Text,
			Parent = body,
		}, { roundAll() })
		Kit.stroke(Theme.Color.Divider, 1).Parent = track
		xpFill = frame({
			Name = "Fill",
			Size = UDim2.fromScale(0, 1),
			BackgroundColor3 = WHITE,
			ZIndex = Z.TextTop,
			Parent = track,
		}, {
			roundAll(),
			Kit.gradient(Theme.Color.Accent:Lerp(WHITE, 0.25), Theme.Color.Accent, 0),
		})
	end

	-- NEW ribbon across the top-right corner
	if options.isNew then
		local ribbon = frame({
			Name = "NewRibbon",
			AnchorPoint = V(0.5, 0.5),
			Position = if mini then UDim2.fromScale(0.84, 0.1) else UDim2.fromScale(0.86, 0.09),
			Size = if mini then UDim2.fromScale(0.72, 0.1) else UDim2.fromScale(0.62, 0.07),
			Rotation = 45,
			BackgroundColor3 = Theme.Color.Field,
			ZIndex = Z.Ribbon,
			Parent = body,
		}, { Kit.gradient(WHITE, Color3.fromRGB(200, 200, 200)) })
		label("NEW", "Display", 14, {
			Name = "Text",
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.5, 0.8),
			TextColor3 = INK,
			ZIndex = Z.Ribbon + 1,
			Parent = ribbon,
		})
	end

	if options.showcase then
		PlayCard.addShine(body, 0.45)
	end

	local p: Parts = {
		card = card,
		body = body,
		scale = scale,
		glowScale = glowScale,
		def = def,
		mini = mini,
		showcase = options.showcase == true,
		rating = rating,
		xp = xp,
		tierName = "",
		ratingLabel = ratingLabel,
		ratingGradient = ratingGradient,
		borderGradient = borderGradient,
		borderSpin = nil,
		glow = glow,
		glowNear = glowNear,
		glowFar = glowFar,
		glowPulse = nil,
		artHolder = artHolder,
		artStroke = artStroke,
		portrait = nil,
		tint = tint,
		tierChipGradient = tierChipGradient,
		tierLabel = tierLabel,
		xpFill = xpFill,
		fx = nil,
		countTween = nil,
		countId = 0,
	}
	parts[card] = p

	-- stop the loops this card owns when it goes
	local function stopLoops()
		local spin, pulse, count = p.borderSpin, p.glowPulse, p.countTween
		if spin then
			spin:Cancel()
		end
		if pulse then
			pulse:Cancel()
		end
		if count then
			count:Cancel()
		end
	end
	card.Destroying:Once(function()
		stopLoops()
		parts[card] = nil -- `p` holds the card, so the weak key alone never lets it go
	end)
	onDropped(card, stopLoops)

	applyTier(p, rating)
	setXpFill(p, xpFraction(rating, xp))
	return card
end

-- Updates a card's rating, tier look and XP bar in place. Leave `xp` out to
-- keep the bar where it is (or empty it if the rating changed). With
-- `animate`, the number counts up, the bar fills, and the card pops (and
-- flashes on a new tier) when it lands.
function HeroCard.setRating(card: Frame, rating: number, xp: number?, animate: boolean?)
	local p = parts[card]
	if not p then
		return
	end
	local target = math.clamp(math.floor(rating + 0.5), 0, Heroes.MAX_RATING)
	local from = p.rating
	local newXp = if xp ~= nil then math.max(0, xp) elseif target == from then p.xp else 0
	p.rating = target
	p.xp = newXp
	p.countId += 1
	local id = p.countId
	local running = p.countTween
	if running then
		running:Cancel()
		p.countTween = nil
	end
	local fraction = xpFraction(target, newXp)

	if not animate then
		p.ratingLabel.Text = tostring(target)
		setXpFill(p, fraction)
		applyTier(p, target)
		return
	end

	local steps = math.abs(target - from)
	local duration = if steps == 0 then 0.35 else math.clamp(0.35 + steps * 0.08, 0.45, 1.6)
	local info = TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	local fill = p.xpFill
	if fill then
		if target > from then
			fill.Size = UDim2.fromScale(0, 1)
		end
		Kit.tween(fill, info, { Size = UDim2.fromScale(fraction, 1) })
	end

	local counter = Instance.new("NumberValue")
	counter.Value = from
	counter.Changed:Connect(function()
		if p.countId == id then
			p.ratingLabel.Text = tostring(math.floor(counter.Value + 0.5))
		end
	end)
	local tween = TweenService:Create(counter, info, { Value = target })
	p.countTween = tween
	tween.Completed:Once(function(state: Enum.PlaybackState)
		counter:Destroy()
		if state ~= Enum.PlaybackState.Completed or p.countId ~= id then
			return -- cancelled: a newer call took over, or the card went
		end
		p.countTween = nil
		p.ratingLabel.Text = tostring(target)
		local before = p.tierName
		applyTier(p, target)
		if p.tierName ~= before then
			flash(p)
		end
		Kit.pop(card)
	end)
	tween:Play()
end

-- A transparent button over the whole card with a small press feel.
function HeroCard.button(card: Frame): TextButton
	local hit = Kit.new("TextButton", {
		Name = "Hit",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		ZIndex = Z.Hit,
		Parent = card,
	}) :: TextButton
	-- the hit area itself is invisible; the press shows on the body below
	Kit.pressable(hit)
	local p = parts[card]
	if p then
		local function press(s: number, info: TweenInfo)
			Kit.tween(p.scale, info, { Scale = s })
			Kit.tween(p.glowScale, info, { Scale = s })
		end
		hit.MouseButton1Down:Connect(function()
			if hit.Active then
				press(0.95, Theme.Motion.Press)
			end
		end)
		local function release()
			press(1, Theme.Motion.Release)
		end
		hit.MouseButton1Up:Connect(release)
		hit.MouseLeave:Connect(release)
		hit.SelectionLost:Connect(release)
	end
	return hit
end

-- The two frame colours for a rating's tier.
function HeroCard.tierColors(rating: number): { Color3 }
	return Heroes.tierFor(rating).frameColors
end

-- Helmet drawings shared by the back and the pack ---------------------------------

-- A side-on helmet silhouette in `color`, facing right, in a square holder.
local function helmetSide(
	parent: Instance,
	color: Color3,
	maskColor: Color3,
	z: number,
	props: { [string]: any }
): Frame
	local holder = frame({
		Name = "Helmet",
		AnchorPoint = V(0.5, 0.5),
		ZIndex = z,
	}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
	for key, value in props do
		(holder :: any)[key] = value
	end
	local function shape(
		center: Vector2,
		w: number,
		h: number,
		c: Color3,
		zz: number,
		cornerScale: number,
		rot: number?
	)
		return frame({
			AnchorPoint = V(0.5, 0.5),
			Position = UDim2.fromScale(center.X, center.Y),
			Size = UDim2.fromScale(w, h),
			Rotation = rot or 0,
			BackgroundColor3 = c,
			ZIndex = zz,
			Parent = holder,
		}, { Kit.new("UICorner", { CornerRadius = UDim.new(cornerScale, 0) }) })
	end
	local function rod(a: Vector2, b: Vector2, thickness: number)
		local d = b - a
		shape((a + b) / 2, d.Magnitude + thickness, thickness, maskColor, z + 2, 0.5, math.deg(math.atan2(d.Y, d.X)))
	end
	-- dome, jaw guard and the back of the shell
	local dome = shape(V(0.44, 0.44), 0.74, 0.7, color, z, 0.5)
	dome.Name = "Dome"
	shape(V(0.6, 0.68), 0.34, 0.24, color, z, 0.4)
	shape(V(0.2, 0.62), 0.26, 0.3, color, z, 0.45)
	-- a stripe over the top, the ear hole and the face opening
	shape(V(0.44, 0.15), 0.26, 0.06, color:Lerp(WHITE, 0.45), z + 1, 0.5, -4)
	shape(V(0.46, 0.5), 0.09, 0.09, INK, z + 1, 0.5)
	shape(V(0.74, 0.52), 0.12, 0.22, INK:Lerp(color, 0.25), z + 1, 0.4)
	-- the facemask
	rod(V(0.72, 0.6), V(0.96, 0.6), 0.04)
	rod(V(0.7, 0.72), V(0.93, 0.72), 0.04)
	rod(V(0.95, 0.56), V(0.93, 0.76), 0.04)
	rod(V(0.68, 0.48), V(0.83, 0.6), 0.035)
	-- gloss
	shape(V(0.28, 0.27), 0.16, 0.07, WHITE, z + 1, 0.5, -35).BackgroundTransparency = 0.55
	holder.Parent = parent
	return holder
end

-- Card back ------------------------------------------------------------------------------

-- The face-down hero card, same shape as the card. Children by name match
-- PlayCard.back() for the pack reveal:
--   Body (Frame), Body.Border (UIStroke, tint it with .Color),
--   Body.Tint (Frame, fade it in with the rarity colour), Aspect.
function HeroCard.back(accent: Color3): Frame
	local card = frame({
		Name = "HeroCardBack",
		Size = UDim2.fromScale(1, 1),
	}, { aspect() })
	local body = frame({
		Name = "Body",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		Parent = card,
	}, {
		Kit.corner(Theme.Radius.Card),
		Kit.gradient(accent:Lerp(INK, 0.55), INK, 160),
	})
	local border = Kit.stroke(WHITE, 3)
	border.Name = "Border"
	Kit.gradient(accent:Lerp(WHITE, 0.4), accent:Lerp(INK, 0.3), 45).Parent = border
	border.Parent = body
	scaleStroke(card, border, 0.035, 2)

	frame({
		Name = "Tint",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = accent,
		BackgroundTransparency = 1,
		ZIndex = 10,
	}, { Kit.corner(Theme.Radius.Card) }).Parent =
		body

	-- inner panel, inset so nothing needs clipping
	local inner = frame({
		Name = "Inner",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.9),
		BackgroundColor3 = Theme.Color.Panel,
		ZIndex = 3,
		Parent = body,
	}, { Kit.corner(Theme.Radius.Button) })
	Kit.stroke(accent, 1, 0.5).Parent = inner
	-- two jersey stripes down the middle
	for _, x in { 0.4, 0.6 } do
		frame({
			Name = "JerseyStripe",
			AnchorPoint = V(0.5, 0),
			Position = UDim2.fromScale(x, 0),
			Size = UDim2.fromScale(0.07, 1),
			BackgroundColor3 = accent,
			BackgroundTransparency = 0.82,
			ZIndex = 4,
			Parent = inner,
		})
	end
	-- a soft glow behind the helmet
	PlayCard.spotlight(inner, accent, 0.62, UDim2.fromScale(0.5, 0.38), 5, 0.9).ZIndex = 4
	helmetSide(inner, accent, WHITE, 5, {
		Position = UDim2.fromScale(0.5, 0.38),
		Size = UDim2.fromScale(0.7, 0.5),
	})
	local word = label("HERO", "Display", 48, {
		Name = "Wordmark",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.74),
		Size = UDim2.fromScale(0.84, 0.15),
		TextColor3 = WHITE,
		TextWrapped = false,
		ZIndex = 8,
		Parent = inner,
	})
	Kit.gradient(WHITE, accent:Lerp(WHITE, 0.3), 90).Parent = word
	label("LINEUP LAB", "Heading", 14, {
		Name = "Sub",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.855),
		Size = UDim2.fromScale(0.6, 0.05),
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 8,
		Parent = inner,
	})
	-- four-point sparkles in two corners
	for _, at in { V(0.13, 0.07), V(0.87, 0.93) } do
		for _, rot in { 0, 90 } do
			frame({
				Name = "Sparkle",
				AnchorPoint = V(0.5, 0.5),
				Position = UDim2.fromScale(at.X, at.Y),
				Size = UDim2.fromScale(0.11, 0.022),
				SizeConstraint = Enum.SizeConstraint.RelativeXX,
				Rotation = rot,
				BackgroundColor3 = accent:Lerp(WHITE, 0.3),
				ZIndex = 6,
				Parent = inner,
			}, { roundAll() })
		end
	end
	return card
end

-- Pack art --------------------------------------------------------------------------------

local HOLO = {
	HEX("#7CF7D4"),
	HEX("#60A5FA"),
	HEX("#C084FC"),
	HEX("#F472B6"),
	HEX("#FDE68A"),
	HEX("#7CF7D4"),
}

-- A holo-foil hero pack: a starburst behind a helmet badge, a HEROES
-- ribbon, the pack name and, if given, its description.
function HeroCard.packArt(pack: { name: string, accent: Color3, description: string? }): Frame
	local accent = pack.accent
	local holder = frame({
		Name = "HeroPackArt",
		Size = UDim2.fromScale(1, 1),
	}, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 0.7 }),
	})
	local body = frame({
		Name = "Body",
		Position = UDim2.fromScale(0, 0.04),
		Size = UDim2.fromScale(1, 0.92),
		BackgroundColor3 = WHITE,
		ClipsDescendants = true,
		Parent = holder,
	}, {
		Kit.new("UICorner", { CornerRadius = UDim.new(0.06, 0) }),
		Kit.new("UIGradient", {
			Color = sequence({ accent:Lerp(WHITE, 0.15), accent:Lerp(INK, 0.45), INK }),
			Rotation = 120,
		}),
	})
	Kit.stroke(accent:Lerp(WHITE, 0.45), 2).Parent = body

	-- holo foil: a rainbow sheen that drifts round
	local foil = frame({
		Name = "Foil",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.72,
		ZIndex = 2,
		Parent = body,
	})
	local foilGradient = Kit.new("UIGradient", {
		Color = sequence(HOLO),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(0.5, 0.75),
			NumberSequenceKeypoint.new(1, 0.2),
		}),
		Rotation = 30,
		Parent = foil,
	}) :: UIGradient
	if not Kit.lowGraphics() then
		loopTween(holder, foilGradient, TweenInfo.new(18, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
			Rotation = 390,
		})
	end

	-- a comic starburst behind the badge
	local burstCenter = UDim2.fromScale(0.5, 0.36)
	for i = 0, 2 do
		frame({
			Name = "Burst",
			AnchorPoint = V(0.5, 0.5),
			Position = burstCenter,
			Size = UDim2.fromScale(0.9, 0.9),
			SizeConstraint = Enum.SizeConstraint.RelativeXX,
			Rotation = i * 30,
			BackgroundColor3 = accent:Lerp(WHITE, 0.35),
			BackgroundTransparency = 0.72,
			ZIndex = 3,
			Parent = body,
		})
	end
	-- the badge: a ring with a helmet in it
	local badge = frame({
		Name = "Badge",
		AnchorPoint = V(0.5, 0.5),
		Position = burstCenter,
		Size = UDim2.fromScale(0.58, 0.58),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		BackgroundColor3 = WHITE,
		ZIndex = 4,
		Parent = body,
	}, {
		roundAll(),
		Kit.gradient(Theme.Color.Raised, INK),
	})
	local ring = Kit.stroke(WHITE, 3)
	Kit.gradient(accent:Lerp(WHITE, 0.5), accent:Lerp(INK, 0.2), 45).Parent = ring
	ring.Parent = badge
	scaleStroke(badge, ring, 0.06, 2)
	helmetSide(badge, accent, WHITE, 5, {
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.72, 0.72),
	})

	-- the HEROES ribbon across the badge
	local ribbon = frame({
		Name = "Ribbon",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.56),
		Size = UDim2.fromScale(1.1, 0.1),
		Rotation = -6,
		BackgroundColor3 = WHITE,
		ZIndex = 9,
		Parent = body,
	}, { Kit.gradient(accent:Lerp(WHITE, 0.3), accent, 90) })
	Kit.stroke(INK, 1, 0.4).Parent = ribbon
	label("HEROES", "Display", 26, {
		Name = "Text",
		AnchorPoint = V(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.6, 0.78),
		TextColor3 = PlayCard.inkOn(accent),
		TextWrapped = false,
		ZIndex = 10,
		Parent = ribbon,
	})

	-- the name and description
	local hasDescription = pack.description ~= nil and pack.description ~= ""
	label(string.upper(pack.name), "Display", 22, {
		Name = "PackName",
		AnchorPoint = V(0.5, 0),
		Position = UDim2.fromScale(0.5, if hasDescription then 0.66 else 0.7),
		Size = UDim2.fromScale(0.86, 0.11),
		ZIndex = 9,
		Parent = body,
	})
	if hasDescription then
		label(pack.description or "", "BodyBold", 12, {
			Name = "Description",
			AnchorPoint = V(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.78),
			Size = UDim2.fromScale(0.84, 0.15),
			TextColor3 = WHITE:Lerp(accent, 0.15),
			TextTransparency = 0.1,
			ZIndex = 9,
			Parent = body,
		})
	end

	-- zigzag crimps top and bottom
	for _, y in { 0.04, 0.96 } do
		local crimp = frame({
			Name = "Crimp",
			AnchorPoint = V(0, 0.5),
			Position = UDim2.fromScale(0, y),
			Size = UDim2.fromScale(1, 0.05),
			BackgroundColor3 = accent:Lerp(INK, 0.4),
			ZIndex = 11,
			Parent = holder,
		}, {
			Kit.new("UICorner", { CornerRadius = UDim.new(0.3, 0) }),
		})
		for i = 0, 11 do
			frame({
				Name = "Tooth",
				AnchorPoint = V(0.5, 0.5),
				Position = UDim2.fromScale((i + 0.5) / 12, 0.5),
				Size = UDim2.fromScale(0.5, 0.5),
				SizeConstraint = Enum.SizeConstraint.RelativeYY,
				Rotation = 45,
				BackgroundColor3 = accent:Lerp(WHITE, 0.35),
				BackgroundTransparency = 0.25,
				ZIndex = 12,
				Parent = crimp,
			})
		end
	end

	PlayCard.addShine(body, 0.4)
	return holder
end

return HeroCard
