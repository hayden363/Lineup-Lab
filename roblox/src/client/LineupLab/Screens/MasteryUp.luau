--!strict
-- Mastery Up: the celebration when a play card reaches a new Mastery tier.
--
-- Router overlay. params { list: { { playId: string, newTier: number,
-- boostLabel: string?, traitName: string? } } }. The server sends that list
-- (RemoteEvent "MasteryUp") after a finished game; App.client queues it like
-- the other auto-overlays.
--
-- For each upgrade, in about 3 seconds:
--   1. the card (still in its old frame) flies up to the centre
--   2. it charges: a shake, light rays and a glow in the new tier's colours
--   3. the old frame cracks and breaks into shards, with a white flash
--   4. a quick push-in while the new tier's material sweeps across
--   5. a burst of rarity-tinted particles
--   6. "MASTERY UP · GOLD" slams in, then the new boost (or trait) chip
-- Tap to finish the current upgrade, tap again for the next one. Done on
-- the last one closes the overlay.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Plays = require(Shared:WaitForChild("Plays"))
local Mastery = require(Shared:WaitForChild("Mastery"))

local LineupLab = script.Parent.Parent
local ClientState = require(LineupLab.ClientState)
local Router = require(LineupLab.Router)
local Theme = require(LineupLab.UI.Theme)
local Kit = require(LineupLab.UI.Kit)
local PlayCard = require(LineupLab.UI.PlayCard)

type Entry = { playId: string, newTier: number, boostLabel: string?, traitName: string? }

local CARD_HEIGHT = 0.5 -- of the screen height
local CENTER_Y = 0.47
local CENTER = UDim2.fromScale(0.5, CENTER_Y)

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

local function sample(colors: { Color3 }, t: number): Color3
	local n = #colors
	if n <= 1 then
		return colors[1] or Theme.Color.White
	end
	local x = (t % 1) * (n - 1)
	local i = math.floor(x)
	return colors[i + 1]:Lerp(colors[math.min(i + 2, n)], x - i)
end

local function readList(params: any?): { Entry }
	local out: { Entry } = {}
	local list = if type(params) == "table" then params.list else nil
	if type(list) ~= "table" then
		return out
	end
	for _, item in list do
		if
			type(item) == "table"
			and type(item.playId) == "string"
			and type(item.newTier) == "number"
			and Plays.get(item.playId) ~= nil
		then
			table.insert(out, {
				playId = item.playId,
				newTier = math.clamp(math.floor(item.newTier), 1, Mastery.MAX_TIER),
				boostLabel = if type(item.boostLabel) == "string" then item.boostLabel else nil,
				traitName = if type(item.traitName) == "string" then item.traitName else nil,
			})
		end
	end
	return out
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local entries = readList(params)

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
	backdrop.Activated:Connect(function()
		if waiting then
			advance = true
		else
			skipping = true
		end
	end)

	local stage = frame({ Name = "Stage", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	local inset = topInset(root)

	local counter = Kit.label("", "Heading", 15, {
		Name = "Counter",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10 + inset),
		Size = UDim2.new(0.6, 0, 0, 20),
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
	done.Activated:Connect(function()
		Router.closeOverlay(root)
	end)

	-- Effects ------------------------------------------------------------

	-- Light rays behind the card in the tier's colours.
	local function rays(palette: { Color3 }): Frame
		local container = frame({
			Name = "Rays",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = CENTER,
			Size = UDim2.fromScale(1.9, 1.9),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			ZIndex = 1,
			Parent = stage,
		})
		local count = 9
		for i = 0, count - 1 do
			local bar = frame({
				Name = "Ray",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.07, 1),
				Rotation = i * (180 / count),
				BackgroundColor3 = sample(palette, i / count),
				BackgroundTransparency = 0.55,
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

	-- Particles flying out from the centre of the card.
	local function burst(colors: { Color3 }, count: number)
		if skipping then
			return
		end
		local reach = stage.AbsoluteSize.Y * 0.5
		for i = 1, count do
			local angle = math.random() * math.pi * 2
			local distance = reach * (0.35 + math.random() * 0.75)
			local size = 5 + math.random() * 11
			local bit = frame({
				Name = "Particle",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = CENTER,
				Size = UDim2.fromOffset(size, if i % 4 == 0 then size * 2.6 else size),
				Rotation = math.random() * 180,
				BackgroundColor3 = colors[math.random(1, #colors)]:Lerp(Theme.Color.White, math.random() * 0.35),
				ZIndex = 9,
				Parent = stage,
			})
			if i % 3 == 0 then
				roundAll().Parent = bit
			end
			local life = 0.7 + math.random() * 0.6
			local out =
				TweenService:Create(bit, TweenInfo.new(life, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
					Position = CENTER + UDim2.fromOffset(math.cos(angle) * distance, math.sin(angle) * distance),
					Rotation = bit.Rotation + (math.random() - 0.5) * 540,
					BackgroundTransparency = 1,
					Size = UDim2.fromOffset(size * 0.4, size * 0.4),
				})
			out.Completed:Once(function()
				bit:Destroy()
			end)
			out:Play()
		end
	end

	-- The old frame cracks, then flies apart in shards.
	local function shatter(card: Frame, palette: { Color3 })
		local w = card.AbsoluteSize.X
		local h = card.AbsoluteSize.Y
		if w < 4 or skipping then
			return
		end
		local origin = card.AbsolutePosition - stage.AbsolutePosition
		local function edge(t: number): (Vector2, Vector2)
			local total = 2 * (w + h)
			local d = (t % 1) * total
			if d < w then
				return Vector2.new(d, 0), Vector2.new(0, -1)
			end
			d -= w
			if d < h then
				return Vector2.new(w, d), Vector2.new(1, 0)
			end
			d -= h
			if d < w then
				return Vector2.new(w - d, h), Vector2.new(0, 1)
			end
			d -= w
			return Vector2.new(0, h - d), Vector2.new(-1, 0)
		end

		-- crack lines first
		local cracks: { Frame } = {}
		for i = 1, 9 do
			local at, normal = edge(i / 9 + math.random() * 0.04)
			local length = (0.1 + math.random() * 0.12) * w
			local inward = -normal
			local angle = math.deg(math.atan2(inward.Y, inward.X)) + (math.random() - 0.5) * 50
			local crack = frame({
				Name = "Crack",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.fromOffset(origin.X + at.X, origin.Y + at.Y),
				Size = UDim2.fromOffset(length, 2),
				Rotation = angle,
				BackgroundColor3 = Theme.Color.White,
				ZIndex = 8,
				Parent = stage,
			})
			table.insert(cracks, crack)
		end
		pause(0.16)
		for _, crack in cracks do
			crack:Destroy()
		end

		-- then the shards
		for i = 1, 26 do
			local t = (i + math.random()) / 26
			local at, normal = edge(t)
			local sw = 6 + math.random() * 14
			local sh = 3 + math.random() * 6
			local shard = frame({
				Name = "Shard",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(origin.X + at.X, origin.Y + at.Y),
				Size = UDim2.fromOffset(sw, sh),
				Rotation = math.random() * 180,
				BackgroundColor3 = sample(palette, math.random()),
				ZIndex = 8,
				Parent = stage,
			}, { Kit.stroke(Theme.Color.White, 1, 0.5) })
			local distance = 60 + math.random() * 140
			local spread = Vector2.new((math.random() - 0.5) * 0.8, (math.random() - 0.5) * 0.8)
			local dir = (normal + spread).Unit
			local fly = TweenService:Create(
				shard,
				TweenInfo.new(0.55 + math.random() * 0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{
					Position = UDim2.fromOffset(
						origin.X + at.X + dir.X * distance,
						origin.Y + at.Y + dir.Y * distance + 30
					),
					Rotation = shard.Rotation + (math.random() - 0.5) * 720,
					BackgroundTransparency = 1,
				}
			)
			fly.Completed:Once(function()
				shard:Destroy()
			end)
			fly:Play()
		end
	end

	-- A band of the new material sweeping across the card.
	local function sweepOn(card: Frame, palette: { Color3 })
		local band = frame({
			Name = "SweepOn",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Theme.Color.White,
			ZIndex = 66,
			Parent = card,
		}, { Kit.corner(Theme.Radius.Card) })
		local keys = {}
		for i, c in palette do
			table.insert(keys, ColorSequenceKeypoint.new((i - 1) / math.max(1, #palette - 1), c))
		end
		local gradient = Kit.new("UIGradient", {
			Color = ColorSequence.new(keys),
			Rotation = 25,
			Offset = Vector2.new(-1, 0),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.3, 1),
				NumberSequenceKeypoint.new(0.45, 0.25),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.55, 0.25),
				NumberSequenceKeypoint.new(0.7, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = band,
		}) :: UIGradient
		local move =
			tween(gradient, 0.55, { Offset = Vector2.new(1, 0) }, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
		move.Completed:Once(function()
			band:Destroy()
		end)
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

	-- One upgrade -----------------------------------------------------------

	local function play(entry: Entry, index: number, total: number)
		local def = Plays.get(entry.playId) :: Types.PlayDef
		local newTier = entry.newTier
		local oldTier = newTier - 1
		local tierDef = Mastery.tierDef(newTier) :: Mastery.TierDef
		local profile = ClientState.get()
		local owned = if profile then profile.plays[entry.playId] else nil
		local finish = if newTier >= Mastery.MAX_TIER and owned then owned.finish else nil
		local palette = PlayCard.tierPalette(newTier, finish)
		local rarityColor: Color3 = Rarity.COLOR[def.rarity]
		local oldPalette = if oldTier > 0
			then PlayCard.tierPalette(oldTier)
			else { rarityColor, Rarity.COLOR_2[def.rarity], Theme.Color.White }

		skipping = false
		waiting = false
		advance = false
		counter.Text = if total > 1 then `MASTERY UP  ·  {index} OF {total}` else "MASTERY UP"
		Kit.tween(hint, TweenInfo.new(0.15), { TextTransparency = 1 })

		local transients: { Instance } = {}
		local glowTint = palette[math.min(2, #palette)]
		local spot = PlayCard.spotlight(stage, glowTint, 1.3, CENTER, 7, 0.96)
		spot.ZIndex = 1
		table.insert(transients, spot)
		local rayFrame = rays(palette)
		table.insert(transients, rayFrame)

		-- 1. the card flies in, still in its old frame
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

		local glow = frame({ Name = "Glow", Size = UDim2.fromScale(1, 1), Parent = holder }, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
			Kit.corner(Theme.Radius.Card),
		})
		glow.AnchorPoint = Vector2.new(0.5, 0.5)
		glow.Position = UDim2.fromScale(0.5, 0.5)
		local glowNear = Kit.stroke(glowTint, 6, 1)
		glowNear.Parent = glow
		local glowFarFrame = frame({ Name = "Far", Size = UDim2.fromScale(1, 1), Parent = glow }, {
			Kit.corner(Theme.Radius.Card),
		})
		local glowFar = Kit.stroke(glowTint, 18, 1)
		glowFar.Parent = glowFarFrame
		local function sizeGlow()
			local hh = holder.AbsoluteSize.Y
			glowNear.Thickness = math.max(3, hh * 0.03)
			glowFar.Thickness = math.max(8, hh * 0.1)
		end
		holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeGlow)
		sizeGlow()

		local card = PlayCard.new(def, {
			count = if owned then owned.count else 1,
			level = if owned then owned.level else 1,
			xp = 0,
			tier = oldTier,
			progress = 0,
			filmStudy = 0,
			finish = nil,
		}, { showLevel = true, showcase = true })
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.ZIndex = 3
		card.Parent = holder

		tween(holder, 0.5, { Position = CENTER }, Enum.EasingStyle.Back)
		tween(holderScale, 0.5, { Scale = 0.92 }, Enum.EasingStyle.Back)
		pause(0.55)

		-- 2. charge up
		tween(glowNear, 0.6, { Transparency = 0.2 })
		tween(glowFar, 0.6, { Transparency = 0.6 })
		tween(holderScale, 0.6, { Scale = 0.86 }, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
		shake(holder, CENTER, if skipping then 0 else 0.6, 7)

		-- 3. crack and shatter the old frame, flash, swap in the new tier
		local flash = frame({
			Name = "Flash",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Theme.Color.White,
			ZIndex = 67,
			Parent = card,
		}, { Kit.corner(Theme.Radius.Card) })
		shatter(card, oldPalette)
		PlayCard.setTier(card, newTier, finish)
		tween(flash, 0.4, { BackgroundTransparency = 1 })
		task.delay(0.45, function()
			flash:Destroy()
		end)
		if not skipping then
			local screenFlash = frame({
				Name = "ScreenFlash",
				Size = UDim2.fromScale(1, 1),
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.35,
				ZIndex = 15,
				Parent = stage,
			})
			table.insert(transients, screenFlash)
			tween(screenFlash, 0.35, { BackgroundTransparency = 1 })
		end

		-- 4. push in while the new material sweeps across
		holderScale.Scale = 0.86
		tween(holderScale, 0.32, { Scale = 1.08 }, Enum.EasingStyle.Back)
		sweepOn(card, palette)

		-- 5. particle burst
		local burstColors = { rarityColor, Rarity.COLOR_2[def.rarity], Theme.Color.White }
		for _, c in palette do
			table.insert(burstColors, c)
		end
		burst(burstColors, if newTier >= 4 then 46 else 32)
		pause(0.3)
		tween(holderScale, 0.4, { Scale = 1 }, Enum.EasingStyle.Sine)
		tween(glowFar, 0.6, { Transparency = 0.75 })

		-- 6. title slam
		local titleTop = math.max(inset + 34, 0)
		local title = Kit.label(`MASTERY UP  ·  {string.upper(tierDef.name)}`, "Display", 52, {
			Name = "Title",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, titleTop),
			Size = UDim2.new(0.9, 0, 0.09, 0),
			TextColor3 = Theme.Color.White,
			TextTransparency = 1,
			ZIndex = 12,
			Parent = stage,
		})
		Kit.new("UISizeConstraint", { MinSize = Vector2.new(0, 34), Parent = title })
		local titleGrad = Kit.new("UIGradient", {
			Color = PlayCard.tierSequence(newTier, finish),
			Rotation = 0,
			Offset = Vector2.new(-0.4, 0),
			Parent = title,
		}) :: UIGradient
		loop(titleGrad, TweenInfo.new(2.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
			Offset = Vector2.new(0.4, 0),
		})
		local titleStroke = textStroke(3)
		titleStroke.Transparency = 1
		titleStroke.Parent = title
		table.insert(transients, title)
		local titleScale = Kit.new("UIScale", { Scale = 2.4, Parent = title }) :: UIScale
		tween(title, 0.12, { TextTransparency = 0 })
		tween(titleStroke, 0.12, { Transparency = 0.15 })
		tween(titleScale, 0.38, { Scale = 1 }, Enum.EasingStyle.Back)
		local sub = Kit.label(`{def.name} reached {tierDef.name}`, "BodyBold", 18, {
			Name = "Sub",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0.09, titleTop + 4),
			Size = UDim2.new(0.7, 0, 0, 22),
			TextColor3 = Theme.Color.TextDim,
			TextTransparency = 1,
			ZIndex = 12,
			Parent = stage,
		})
		table.insert(transients, sub)
		tween(sub, 0.3, { TextTransparency = 0 })
		pause(0.22)
		if not skipping then
			task.spawn(shake, stage, UDim2.fromScale(0, 0), 0.18, 9)
		end
		pause(0.25)

		-- 7. the boost (or trait) chip slams in under the card
		local trait = Mastery.TRAITS[def.type]
		local isTrait = newTier >= Mastery.MAX_TIER
		local chipText: string
		if isTrait then
			chipText =
				`TRAIT UNLOCKED  ·  {string.upper(entry.traitName or (if trait then trait.name else "Lab Legend"))}`
		else
			local boost = Mastery.BOOSTS[def.type][newTier]
			chipText = entry.boostLabel or (if boost then boost.label else "Boost unlocked")
		end
		-- landscape phones put the chip beside the card, portrait under it
		local wide = stage.AbsoluteSize.X >= stage.AbsoluteSize.Y * 1.25
		local side = math.floor(holder.AbsoluteSize.Y * Theme.CardAspect / 2) + 26
		local chip = frame({
			Name = "Chip",
			AnchorPoint = if wide then Vector2.new(0, 0.5) else Vector2.new(0.5, 0),
			Position = if wide
				then UDim2.new(0.5, side, CENTER_Y, -14)
				else UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, 14),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 44) else UDim2.new(0.6, 0, 0, 44),
			BackgroundColor3 = Theme.Color.Background,
			Rotation = -3,
			ZIndex = 12,
			Parent = stage,
		}, {
			roundAll(),
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(460, 44), MinSize = Vector2.new(240, 40) }),
		})
		table.insert(transients, chip)
		local chipStroke = Kit.stroke(Theme.Color.White, 2.5)
		Kit.new("UIGradient", { Color = PlayCard.tierSequence(newTier, finish), Parent = chipStroke })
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
		}, { Kit.new("UIGradient", { Color = PlayCard.tierSequence(newTier, finish), Rotation = 45 }) })
		Kit.stroke(Theme.Color.White, 1, 0.3).Parent = gem
		Kit.label(chipText, "Heading", 20, {
			Name = "Text",
			Position = UDim2.new(0, 44, 0.18, 0),
			Size = UDim2.new(1, -58, 0.64, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = if isTrait then Theme.Color.Text else Theme.Color.Field:Lerp(Theme.Color.White, 0.3),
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
		local detail: string
		if isTrait then
			detail = if trait then trait.description else "A signature trait for this play."
		else
			local totalPct =
				math.floor(Mastery.totalBoost({ count = 1, level = 1, xp = 0, tier = newTier }) * 100 + 0.5)
			detail = `Total boost +{totalPct}%  ·  Max +{math.floor(Mastery.MAX_BOOST * 100 + 0.5)}%`
		end
		local detailLabel = Kit.label(detail, "BodyBold", 16, {
			Name = "Detail",
			AnchorPoint = if wide then Vector2.new(0, 0) else Vector2.new(0.5, 0),
			Position = if wide
				then UDim2.new(0.5, side + 8, CENTER_Y, 16)
				else UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, 64),
			Size = if wide then UDim2.new(0.5, -side - 24, 0, 40) else UDim2.new(0.7, 0, 0, 20),
			TextXAlignment = if wide then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Theme.Color.TextDim,
			TextTransparency = 1,
			ZIndex = 12,
			Parent = stage,
		})
		table.insert(transients, detailLabel)
		tween(detailLabel, 0.3, { TextTransparency = 0 })
		if not skipping and newTier >= 4 then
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
			play(entry, i, #entries)
		end
	end)

	return function()
		alive = false
		for _, t in loops do
			t:Cancel()
		end
		table.clear(loops)
	end
end
