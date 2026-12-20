--!strict
-- Hero Up: the celebration when a hero's rating goes up.
--
-- Router overlay. params { list: { Types.HeroUp } }. The server sends that
-- list (RemoteEvent "HeroUp") after a finished game, new challenge stars or
-- a demo boost; App.client queues it like the other auto-overlays.
--
-- For each hero, in about 3 seconds:
--   1. the hero card flies up to the centre and charges (glow, light rays)
--   2. the rating counts up on the card, from `from` to `to`, with a big
--      number above it
--   3. a "+85 XP · From your game" chip slams in with the boosts it has now
--   4. a new tier (Pro, Star, Elite, Prime, Icon) gets the big moment: a
--      flash, a burst in the new frame colours and "TIER UP · STAR"
-- Tap to finish the current one, tap again for the next. Done on the last
-- one closes the overlay.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Heroes = require(Shared:WaitForChild("Heroes"))

local LineupLab = script.Parent.Parent
local ClientState = require(LineupLab.ClientState)
local Router = require(LineupLab.Router)
local Theme = require(LineupLab.UI.Theme)
local Kit = require(LineupLab.UI.Kit)
local PlayCard = require(LineupLab.UI.PlayCard)
local HeroCard = require(LineupLab.UI.HeroCard)

local CARD_HEIGHT = 0.46 -- of the screen height
local CENTER_Y = 0.5
local CENTER = UDim2.fromScale(0.5, CENTER_Y)

-- Friendly words for where the XP came from.
local SOURCE_WORDS: { [string]: string } = {
	Game = "From your game",
	Stars = "Challenge stars",
	Duplicate = "Film Room",
	Studio = "Demo boost",
}

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	return Kit.new("Frame", props, children) :: Frame
end

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

local function textStroke(thickness: number): UIStroke
	return Kit.new("UIStroke", {
		Color = Theme.Color.Black,
		Thickness = thickness,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
	})
end

local function topInset(root: Frame): number
	local inset = GuiService:GetGuiInset()
	local parentGui = root.Parent
	if parentGui and parentGui:IsA("GuiObject") then
		return math.max(0, inset.Y - parentGui.AbsolutePosition.Y)
	end
	return 0
end

local function sequence(colors: { Color3 }): ColorSequence
	if #colors <= 1 then
		return ColorSequence.new(colors[1] or Theme.Color.White)
	end
	local keys = {}
	for i, c in colors do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), c))
	end
	return ColorSequence.new(keys)
end

local function readList(params: any?): { Types.HeroUp }
	local out: { Types.HeroUp } = {}
	local list = if type(params) == "table" then params.list else nil
	if type(list) ~= "table" then
		return out
	end
	for _, item in list do
		if
			type(item) == "table"
			and type(item.heroId) == "string"
			and type(item.from) == "number"
			and type(item.to) == "number"
			and Heroes.get(item.heroId) ~= nil
		then
			local from = math.clamp(math.floor(item.from), Heroes.MIN_RATING, Heroes.MAX_RATING)
			local to = math.clamp(math.floor(item.to), from, Heroes.MAX_RATING)
			table.insert(out, {
				heroId = item.heroId,
				from = from,
				to = to,
				xpGained = if type(item.xpGained) == "number" then math.max(0, math.floor(item.xpGained)) else 0,
				source = if type(item.source) == "string" then item.source else "Game",
				newTier = if type(item.newTier) == "string" then item.newTier else nil,
			})
		end
	end
	return out
end

local function setRating(card: Frame, rating: number, xp: number?, animate: boolean)
	local ok, err = pcall(HeroCard.setRating, card, rating, xp, animate)
	if not ok then
		warn(`[LineupLab] HeroCard.setRating failed: {err}`)
	end
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local connections: { RBXScriptConnection } = {}
	local entries = readList(params)
	local low = Kit.lowGraphics()

	-- tap state: while animating a tap skips to the end; while waiting a tap
	-- moves on
	local skipping = false
	local waiting = false
	local advance = false

	local function loop(target: Instance, info: TweenInfo, goal: { [string]: any }): Tween
		local tween = TweenService:Create(target, info, goal)
		tween:Play()
		table.insert(loops, tween)
		return tween
	end

	local function dur(seconds: number): number
		return if skipping then 0.01 else seconds
	end

	local function tween(
		target: Instance,
		seconds: number,
		goal: { [string]: any },
		style: Enum.EasingStyle?,
		dir: Enum.EasingDirection?
	): Tween
		return Kit.tween(
			target,
			TweenInfo.new(dur(seconds), style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out),
			goal
		)
	end

	local function pause(seconds: number)
		local started = os.clock()
		while alive and not skipping and os.clock() - started < seconds do
			task.wait()
		end
	end

	-- Backdrop: a dark stage that takes the taps
	local backdrop = Kit.new("TextButton", {
		Name = "Backdrop",
		Size = UDim2.new(1, 800, 1, 800),
		Position = UDim2.fromOffset(-400, -400),
		BackgroundColor3 = Theme.Color.Black,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 1,
		Parent = root,
	}) :: TextButton
	Kit.tween(backdrop, Theme.Motion.PanelIn, { BackgroundTransparency = 0.12 })
	table.insert(
		connections,
		backdrop.Activated:Connect(function()
			if waiting then
				advance = true
			else
				skipping = true
			end
		end)
	)

	local stage = frame({ Name = "Stage", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	local inset = topInset(root)

	local counter = Kit.label("", "Heading", 15, {
		Name = "Counter",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8 + inset),
		Size = UDim2.new(0.6, 0, 0, 18),
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 20,
		Parent = root,
	})

	local hint = Kit.label("TAP TO CONTINUE", "Heading", 16, {
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -22),
		Size = UDim2.new(0.6, 0, 0, 22),
		TextColor3 = Theme.Color.TextDim,
		TextTransparency = 1,
		ZIndex = 20,
		Parent = root,
	})

	local done = Kit.button("DONE", "Primary", {
		Name = "Done",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.new(0.3, 0, 0, Theme.ButtonHeight),
		Visible = false,
		ZIndex = 21,
		Parent = root,
	})
	Kit.new("UISizeConstraint", { MinSize = Vector2.new(160, Theme.ButtonHeight), Parent = done })
	table.insert(
		connections,
		done.Activated:Connect(function()
			Router.closeOverlay(root)
		end)
	)

	-- Effects ------------------------------------------------------------

	local function rays(palette: { Color3 }, strong: boolean): Frame
		local container = frame({
			Name = "Rays",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = CENTER,
			Size = UDim2.fromScale(1.9, 1.9),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			ZIndex = 1,
			Parent = stage,
		})
		local count = if low then 5 elseif strong then 11 else 8
		for i = 0, count - 1 do
			local bar = frame({
				Name = "Ray",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.07, 1),
				Rotation = i * (180 / count),
				BackgroundColor3 = palette[(i % #palette) + 1],
				BackgroundTransparency = if strong then 0.45 else 0.62,
				Parent = container,
			})
			Kit.new("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.35, 0.6),
					NumberSequenceKeypoint.new(0.5, 0.2),
					NumberSequenceKeypoint.new(0.65, 0.6),
					NumberSequenceKeypoint.new(1, 1),
				}),
				Parent = bar,
			})
		end
		local scale = Kit.new("UIScale", { Scale = 0.2, Parent = container }) :: UIScale
		loop(container, TweenInfo.new(18, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), { Rotation = 360 })
		tween(scale, 0.7, { Scale = 1 }, Enum.EasingStyle.Back)
		return container
	end

	local function burst(colors: { Color3 }, count: number)
		if skipping then
			return
		end
		local n = if low then math.max(6, math.floor(count / 3)) else count
		local reach = stage.AbsoluteSize.Y * 0.5
		for i = 1, n do
			local angle = math.random() * math.pi * 2
			local distance = reach * (0.35 + math.random() * 0.75)
			local size = 5 + math.random() * 10
			local bit = frame({
				Name = "Particle",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = CENTER,
				Size = UDim2.fromOffset(size, if i % 4 == 0 then size * 2.6 else size),
				Rotation = math.random() * 180,
				BackgroundColor3 = colors[math.random(1, #colors)]:Lerp(Theme.Color.White, math.random() * 0.3),
				ZIndex = 9,
				Parent = stage,
			})
			if i % 3 == 0 then
				roundAll().Parent = bit
			end
			local out = TweenService:Create(
				bit,
				TweenInfo.new(0.7 + math.random() * 0.6, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
				{
					Position = CENTER + UDim2.fromOffset(math.cos(angle) * distance, math.sin(angle) * distance),
					Rotation = bit.Rotation + (math.random() - 0.5) * 540,
					BackgroundTransparency = 1,
					Size = UDim2.fromOffset(size * 0.4, size * 0.4),
				}
			)
			out.Completed:Once(function()
				bit:Destroy()
			end)
			out:Play()
		end
	end

	local function shake(target: GuiObject, base: UDim2, seconds: number, strength: number)
		local started = os.clock()
		while alive and not skipping and os.clock() - started < seconds do
			local k = strength * (1 - (os.clock() - started) / seconds * 0.4)
			target.Position = base + UDim2.fromOffset((math.random() - 0.5) * k, (math.random() - 0.5) * k)
			task.wait(0.03)
		end
		target.Position = base
	end

	-- One hero -----------------------------------------------------------------

	local function play(entry: Types.HeroUp, index: number, total: number)
		local def = Heroes.get(entry.heroId) :: Types.HeroDef
		local profile = ClientState.get()
		local owned: Types.OwnedHero? = if profile and profile.heroes then profile.heroes[entry.heroId] else nil
		local fromTier = Heroes.tierFor(entry.from)
		local toTier = Heroes.tierFor(entry.to)
		local tierUp = entry.newTier ~= nil
		local palette = toTier.frameColors
		local rarityColor: Color3 = Rarity.COLOR[def.rarity] or Theme.Color.White

		skipping = false
		waiting = false
		advance = false
		counter.Text = if total > 1 then `HERO UP  ·  {index} OF {total}` else "HERO UP"
		Kit.tween(hint, TweenInfo.new(0.15), { TextTransparency = 1 })

		local transients: { Instance } = {}
		local spot = PlayCard.spotlight(stage, palette[1], 1.3, CENTER, if low then 4 else 7, 0.96)
		spot.ZIndex = 1
		table.insert(transients, spot)
		local rayFrame = rays(if tierUp then palette else fromTier.frameColors, tierUp)
		table.insert(transients, rayFrame)

		-- 1. the card flies in at its old rating
		local holder = frame({
			Name = "Holder",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 1.5),
			Size = UDim2.fromScale(1, CARD_HEIGHT),
			ZIndex = 4,
			Parent = stage,
		})
		table.insert(transients, holder)
		local holderScale = Kit.new("UIScale", { Scale = 0.55, Parent = holder }) :: UIScale

		local glow = frame({
			Name = "Glow",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			Parent = holder,
		}, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
			Kit.corner(Theme.Radius.Card),
		})
		local glowNear = Kit.stroke(palette[1], 6, 1)
		glowNear.Parent = glow
		local glowFarFrame = frame({ Name = "Far", Size = UDim2.fromScale(1, 1), Parent = glow }, {
			Kit.corner(Theme.Radius.Card),
		})
		local glowFar = Kit.stroke(palette[#palette], 18, 1)
		glowFar.Parent = glowFarFrame
		local function sizeGlow()
			local h = holder.AbsoluteSize.Y
			glowNear.Thickness = math.max(3, h * 0.03)
			glowFar.Thickness = math.max(8, h * 0.1)
		end
		holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeGlow)
		sizeGlow()

		local card = HeroCard.new(def, {
			rating = entry.from,
			xp = 0,
			copies = if owned then owned.copies else 1,
			games = if owned then owned.games else 0,
		}, { showcase = true })
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.fromScale(1, 1)
		card.ZIndex = 3
		card.Parent = holder

		tween(holder, 0.5, { Position = CENTER }, Enum.EasingStyle.Back)
		tween(holderScale, 0.5, { Scale = 0.92 }, Enum.EasingStyle.Back)
		pause(0.55)

		-- landscape: the number and title sit left of the card, the chip right;
		-- portrait: the number and title above, the chip below
		local wide = stage.AbsoluteSize.X >= stage.AbsoluteSize.Y * 1.25
		local side = math.floor(holder.AbsoluteSize.Y * Theme.CardAspect / 2) + 26
		local titleTop = inset + 30

		-- the big number, in the new tier's colours
		local number = Kit.label(tostring(entry.from), "Display", 64, {
			Name = "Number",
			AnchorPoint = if wide then Vector2.new(1, 1) else Vector2.new(0.5, 0),
			Position = if wide then UDim2.new(0.5, -side, CENTER_Y, -4) else UDim2.new(0.5, 0, 0, titleTop),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 64) else UDim2.new(0.6, 0, 0.1, 0),
			TextXAlignment = if wide then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center,
			TextColor3 = Theme.Color.White,
			ZIndex = 12,
			Parent = stage,
		})
		Kit.new("UISizeConstraint", { MinSize = Vector2.new(0, 40), Parent = number })
		Kit.new("UIGradient", { Color = sequence(palette), Rotation = 90, Parent = number })
		textStroke(3).Parent = number
		table.insert(transients, number)
		local numberScale = Kit.new("UIScale", { Scale = 0, Parent = number }) :: UIScale
		tween(numberScale, 0.3, { Scale = 1 }, Enum.EasingStyle.Back)

		-- 2. charge, then the rating counts up
		tween(glowNear, 0.5, { Transparency = 0.2 })
		tween(glowFar, 0.5, { Transparency = 0.6 })
		tween(holderScale, 0.5, { Scale = 0.88 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
		shake(holder, CENTER, if skipping then 0 else 0.45, 5)

		local after = if owned and owned.rating == entry.to then owned.xp else 0
		setRating(card, entry.to, after, not skipping)
		local steps = entry.to - entry.from
		local countTime = if skipping then 0 else math.clamp(steps * 0.18, 0.35, 1.4)
		local started = os.clock()
		local shown = entry.from
		while alive and not skipping and os.clock() - started < countTime do
			local a = math.clamp((os.clock() - started) / countTime, 0, 1)
			local value = entry.from + math.floor(steps * (1 - (1 - a) ^ 2) + 0.5)
			if value ~= shown then
				shown = value
				number.Text = tostring(value)
				numberScale.Scale = 1.15
				tween(numberScale, 0.12, { Scale = 1 })
			end
			task.wait()
		end
		number.Text = tostring(entry.to)

		-- 3. the push-in (and the tier-up moment)
		holderScale.Scale = 0.88
		tween(holderScale, 0.32, { Scale = 1.08 }, Enum.EasingStyle.Back)
		local burstColors = { rarityColor, Theme.Color.White }
		for _, c in palette do
			table.insert(burstColors, c)
		end
		if tierUp and not skipping then
			local flash = frame({
				Name = "Flash",
				Size = UDim2.new(1, 800, 1, 800),
				Position = UDim2.fromOffset(-400, -400),
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.2,
				ZIndex = 15,
				Parent = root,
			})
			table.insert(transients, flash)
			tween(flash, 0.45, { BackgroundTransparency = 1 })
			glowNear.Color = palette[1]
			glowFar.Color = palette[#palette]
			burst(burstColors, 46)
			task.spawn(shake, stage, UDim2.fromScale(0, 0), 0.2, 10)
		else
			burst(burstColors, 22)
		end
		pause(0.3)
		tween(holderScale, 0.4, { Scale = 1 }, Enum.EasingStyle.Sine)
		tween(glowFar, 0.6, { Transparency = 0.75 })

		-- the title under the number
		local titleText = if tierUp then `TIER UP  ·  {string.upper(entry.newTier or toTier.name)}` else "LEVEL UP!"
		local title = Kit.label(titleText, "Display", 40, {
			Name = "Title",
			AnchorPoint = if wide then Vector2.new(1, 0) else Vector2.new(0.5, 0),
			Position = if wide then UDim2.new(0.5, -side, CENTER_Y, 4) else UDim2.new(0.5, 0, 0.1, titleTop + 2),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 36) else UDim2.new(0.9, 0, 0, 36),
			TextXAlignment = if wide then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center,
			TextColor3 = Theme.Color.White,
			TextTransparency = 1,
			ZIndex = 12,
			Parent = stage,
		})
		local titleGrad = Kit.new("UIGradient", {
			Color = sequence(if tierUp then palette else { Theme.Color.White, Theme.Color.Accent }),
			Offset = Vector2.new(-0.4, 0),
			Parent = title,
		}) :: UIGradient
		if not low then
			loop(titleGrad, TweenInfo.new(2.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
				Offset = Vector2.new(0.4, 0),
			})
		end
		local titleStroke = textStroke(3)
		titleStroke.Transparency = 1
		titleStroke.Parent = title
		table.insert(transients, title)
		local titleScale = Kit.new("UIScale", { Scale = if tierUp then 2.6 else 1.8, Parent = title }) :: UIScale
		tween(title, 0.12, { TextTransparency = 0 })
		tween(titleStroke, 0.12, { Transparency = 0.15 })
		tween(titleScale, 0.38, { Scale = 1 }, Enum.EasingStyle.Back)
		pause(0.3)

		-- 4. the XP chip and the boosts it has now
		local chip = frame({
			Name = "Chip",
			AnchorPoint = if wide then Vector2.new(0, 0.5) else Vector2.new(0.5, 0),
			Position = if wide
				then UDim2.new(0.5, side, CENTER_Y, -18)
				else UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, 12),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 44) else UDim2.new(0.62, 0, 0, 44),
			BackgroundColor3 = Theme.Color.Background,
			Rotation = -3,
			ZIndex = 12,
			Parent = stage,
		}, {
			roundAll(),
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(440, 44), MinSize = Vector2.new(230, 40) }),
		})
		table.insert(transients, chip)
		local chipStroke = Kit.stroke(Theme.Color.White, 2.5)
		Kit.new("UIGradient", { Color = sequence(palette), Parent = chipStroke })
		chipStroke.Parent = chip
		local gem = frame({
			Name = "Gem",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0, 24, 0.5, 0),
			Size = UDim2.fromOffset(18, 18),
			Rotation = 45,
			BackgroundColor3 = Theme.Color.White,
			ZIndex = 13,
			Parent = chip,
		}, { Kit.new("UIGradient", { Color = sequence(palette), Rotation = 45 }) })
		Kit.stroke(Theme.Color.White, 1, 0.3).Parent = gem
		local words = SOURCE_WORDS[entry.source] or "Hero XP"
		Kit.label(if entry.xpGained > 0 then `+{entry.xpGained} XP  ·  {words}` else words, "Heading", 20, {
			Name = "Text",
			Position = UDim2.new(0, 44, 0.18, 0),
			Size = UDim2.new(1, -58, 0.64, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.Accent:Lerp(Theme.Color.White, 0.2),
			ZIndex = 13,
			Parent = chip,
		})
		local chipScale = Kit.new("UIScale", { Scale = 0, Parent = chip }) :: UIScale
		local up = tween(chipScale, 0.16, { Scale = 1.18 })
		up.Completed:Once(function()
			Kit.tween(chipScale, TweenInfo.new(dur(0.2), Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Scale = 1,
			})
		end)

		local boostBits: { string } = {}
		for _, boost in Heroes.boostsAt(def.role, entry.to) do
			table.insert(boostBits, boost.label)
		end
		local detailText = `{def.nickname} is rated {entry.to}  ·  {table.concat(boostBits, "  ·  ")}`
		local detail = Kit.label(detailText, "BodyBold", 16, {
			Name = "Detail",
			AnchorPoint = if wide then Vector2.new(0, 0) else Vector2.new(0.5, 0),
			Position = if wide
				then UDim2.new(0.5, side + 8, CENTER_Y, 12)
				else UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, 62),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 44) else UDim2.new(0.86, 0, 0, 36),
			TextXAlignment = if wide then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Theme.Color.TextDim,
			TextTransparency = 1,
			ZIndex = 12,
			Parent = stage,
		})
		table.insert(transients, detail)
		tween(detail, 0.3, { TextTransparency = 0 })
		if tierUp and not skipping then
			burst(palette, 18)
		end

		-- wait for a tap
		skipping = false
		local last = index == total
		if last then
			done.Visible = true
			Kit.pop(done)
		else
			hint.TextTransparency = 1
			Kit.tween(hint, TweenInfo.new(0.3), { TextTransparency = 0 })
		end
		waiting = true
		advance = false
		while alive and not advance do
			task.wait()
		end
		waiting = false
		if not alive or last then
			return
		end

		-- clear for the next one: the card lifts away
		Kit.tween(hint, TweenInfo.new(0.15), { TextTransparency = 1 })
		Kit.tween(holder, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.fromScale(0.5, -0.6),
		})
		for _, inst in transients do
			if inst:IsA("TextLabel") then
				Kit.tween(inst, TweenInfo.new(0.2), { TextTransparency = 1 })
			end
		end
		task.wait(0.28)
		for _, inst in transients do
			inst:Destroy()
		end
		for _, t in loops do
			t:Cancel()
		end
		table.clear(loops)
	end

	task.spawn(function()
		if #entries == 0 then
			done.Visible = true
			return
		end
		for i, entry in entries do
			if not alive then
				return
			end
			local ok, err = pcall(play, entry, i, #entries)
			if not ok then
				warn(`[LineupLab] hero up failed: {err}`)
				done.Visible = true
				return
			end
		end
	end)

	return function()
		alive = false
		for _, t in loops do
			t:Cancel()
		end
		table.clear(loops)
		for _, c in connections do
			c:Disconnect()
		end
		table.clear(connections)
	end
end
