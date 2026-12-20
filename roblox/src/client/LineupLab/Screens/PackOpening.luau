--!strict
-- Pack opening: the staged cinematic reveal.
--
-- Router overlay. params { packId: string, mode: "open" | "buy" }.
-- Asks the server to open (or buy and open) the pack, then reveals each
-- card in about 3 seconds:
--   1. a face-down card back drops in and shakes (harder for rarer cards)
--   2. the play-type badge pops in above it
--   3. the back glows in the rarity colour (Epic/Legendary: light beams)
--   4. it flips to the play card (Epic/Legendary: white flash, sparks,
--      a bigger pop and the tier name stamped across the screen)
--   5. a helper line says what it does for you ("NEW! Fills a Deep slot
--      in your Playbook", "+1 Film Study: your next game with Smash counts
--      double", or at Mastery tier 5 "New finish: Aurora")
-- Tap anywhere to finish the current reveal, tap again for the next card.
-- Skip All jumps to the summary row; Done closes the overlay.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Plays = require(Shared:WaitForChild("Plays"))
local Packs = require(Shared:WaitForChild("Packs"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))
local Mastery = require(Shared:WaitForChild("Mastery"))

local LineupLab = script.Parent.Parent
local ClientState = require(LineupLab.ClientState)
local Router = require(LineupLab.Router)
local Theme = require(LineupLab.UI.Theme)
local Kit = require(LineupLab.UI.Kit)
local PlayCard = require(LineupLab.UI.PlayCard)

local CARD_HEIGHT = 0.52 -- of the screen height
local CENTER_Y = 0.45
local FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local CENTER = UDim2.fromScale(0.5, CENTER_Y)

type Helper = { text: string, sub: string?, color: Color3, tag: string, kind: "New" | "Film" | "Finish" }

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
		Transparency = 0.2,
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

-- What the reveal says about each card. Counts are updated as it goes so a
-- second Deep play doesn't claim the same empty slot. Duplicates no longer
-- give XP: below Mastery tier 5 they give a Film Study token (the next game
-- with that play counts double); at tier 5 they roll a cosmetic finish.
local function helperFor(
	card: Types.PackCard,
	def: Types.PlayDef?,
	counts: { [Types.PlayType]: number },
	before: Types.OwnedPlay?,
	after: Types.OwnedPlay?
): Helper
	if card.isNew then
		if def and counts[def.type] < PlaybookRules.MINIMUM[def.type] then
			counts[def.type] += 1
			return {
				text = `NEW! Fills a {def.type} slot in your Playbook`,
				color = Theme.Color.Field,
				tag = "NEW",
				kind = "New",
			}
		end
		return {
			text = "NEW!",
			sub = "Add it to your Playbook in My Team.",
			color = Theme.Color.Field,
			tag = "NEW",
			kind = "New",
		}
	end
	local name = if def then def.name else "this play"
	if Mastery.tierOf(before) >= Mastery.MAX_TIER then
		local rolled: any = (card :: any).finish
		local finish: string? = if typeof(rolled) == "string"
			then rolled
			elseif after and after.finish then after.finish
			else nil
		local legend = PlayCard.tierPalette(Mastery.MAX_TIER, finish)
		return {
			text = if finish then `New finish: {finish}` else "New finish unlocked",
			sub = `{name} is fully mastered, so duplicates roll cosmetic finishes.`,
			color = legend[2]:Lerp(Theme.Color.White, 0.25),
			tag = if finish then string.upper(finish) else "FINISH",
			kind = "Finish",
		}
	end
	return {
		text = `+1 Film Study: your next game with {name} counts double`,
		sub = "Plays level up by being used in real games, never with coins.",
		color = Theme.Color.Accent,
		tag = "+1 FILM",
		kind = "Film",
	}
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local tapCount = 0
	local skipAll = false

	local packId: string = if type(params) == "table" and type(params.packId) == "string" then params.packId else ""
	local mode: string = if type(params) == "table" and params.mode == "buy" then "buy" else "open"
	local pack = Packs.get(packId)
	local accent: Color3 = if pack then pack.accent else Theme.Color.Accent
	local packName: string = if pack then pack.name else "Pack"

	local function loop(target: Instance, info: TweenInfo, goal: { [string]: any }): Tween
		local tween = TweenService:Create(target, info, goal)
		tween:Play()
		table.insert(loops, tween)
		return tween
	end

	-- Returns false as soon as the player taps (token changes), skips all,
	-- or the overlay closes.
	local function sleep(seconds: number, token: number): boolean
		local t = 0
		while t < seconds do
			if not alive or skipAll or tapCount ~= token then
				return false
			end
			t += task.wait()
		end
		return alive and not skipAll and tapCount == token
	end

	-- Backdrop: catches every tap -----------------------------------------
	local backdrop = Kit.new("TextButton", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Kit.gradient(Theme.Color.Raised:Lerp(Theme.Color.Background, 0.55), Theme.Color.Black),
	}) :: TextButton
	Kit.tween(backdrop, Theme.Motion.PanelIn, { BackgroundTransparency = 0 })
	backdrop.Activated:Connect(function()
		tapCount += 1
	end)

	local spotlight = PlayCard.spotlight(backdrop, accent, 1.25, CENTER, 8, 0.94)
	-- a light floor under the card
	local floor = frame({
		Name = "Floor",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, CENTER_Y + CARD_HEIGHT / 2 + 0.015),
		Size = UDim2.new(0.5, 0, 0, 2),
		BackgroundColor3 = accent,
		Parent = backdrop,
	})
	Kit.new("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = floor,
	})

	local stage = frame({ Name = "Stage", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	local inset = topInset(root)

	local counter = Kit.label("", "Heading", 15, {
		Name = "Counter",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.new(0.5, 0, 0, 20),
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 5,
		Parent = root,
	})

	local skipButton = Kit.button("SKIP ALL  ›", "Secondary", {
		Name = "SkipAll",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 12 + inset),
		Size = UDim2.fromOffset(132, 44),
		ZIndex = 6,
		Visible = false,
		Parent = root,
	})
	skipButton.Activated:Connect(function()
		skipAll = true
	end)

	-- Pieces -------------------------------------------------------------

	local function spinner(): Frame
		local holder = frame({
			Name = "Spinner",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = CENTER,
			Size = UDim2.fromScale(0.3, 0.3),
			Parent = stage,
		})
		local ringHolder = frame({
			Name = "RingHolder",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.4),
			Size = UDim2.fromOffset(72, 72),
			Parent = holder,
		})
		local ring = frame({ Name = "Ring", Size = UDim2.fromScale(1, 1), Parent = ringHolder }, { roundAll() })
		local ringStroke = Kit.stroke(accent, 6)
		Kit.new("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.6, 0.7),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = ringStroke,
		})
		ringStroke.Parent = ring
		loop(
			ringHolder,
			TweenInfo.new(0.9, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
			{ Rotation = 360 }
		)
		PlayCard.mark(ringHolder, { Size = UDim2.fromScale(0.62, 0.62), Position = UDim2.fromScale(0.5, 0.5) })
		Kit.label(if mode == "buy" then `Buying {packName}…` else `Opening {packName}…`, "Heading", 22, {
			Name = "Text",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0.4, 52),
			Size = UDim2.new(1.6, 0, 0, 28),
			Parent = holder,
		})
		return holder
	end

	local function showError(text: string)
		local panel = Kit.panel({
			Name = "Error",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = CENTER,
			Size = UDim2.fromScale(0.5, 0.5),
			ZIndex = 3,
			Parent = stage,
		})
		Kit.new(
			"UISizeConstraint",
			{ MinSize = Vector2.new(280, 200), MaxSize = Vector2.new(520, 300), Parent = panel }
		)
		Kit.new("UIPadding", {
			PaddingTop = UDim.new(0, 18),
			PaddingBottom = UDim.new(0, 18),
			PaddingLeft = UDim.new(0, 20),
			PaddingRight = UDim.new(0, 20),
			Parent = panel,
		})
		Kit.label("Couldn't open the pack", "Display", 26, {
			Size = UDim2.fromScale(1, 0.24),
			Parent = panel,
		})
		Kit.label(text, "Body", 18, {
			Position = UDim2.fromScale(0, 0.28),
			Size = UDim2.fromScale(1, 0.36),
			TextColor3 = Theme.Color.TextDim,
			Parent = panel,
		})
		local close = Kit.button("CLOSE", "Primary", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.fromOffset(180, 48),
			Parent = panel,
		})
		close.Activated:Connect(function()
			Router.closeOverlay(root)
		end)
		Kit.pop(panel)
	end

	local function makeBeams(color: Color3, legendary: boolean): (Frame, { Frame })
		local bars: { Frame } = {}
		local container = frame({
			Name = "Beams",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = CENTER,
			Size = UDim2.fromScale(1.7, 1.7),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			ZIndex = 1,
			Parent = stage,
		})
		local function addLayer(
			layerColor: Color3,
			count: number,
			width: number,
			offset: number,
			seconds: number,
			spin: number
		)
			local layer = frame({
				Name = "Layer",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(1, 1),
				Rotation = offset,
				Parent = container,
			})
			for i = 0, count - 1 do
				local bar = frame({
					Name = "Beam",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(width, 1),
					Rotation = i * (180 / count),
					BackgroundColor3 = layerColor,
					BackgroundTransparency = 1,
					Parent = layer,
				})
				Kit.new("UIGradient", {
					Rotation = 90,
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.28, 0.8),
						NumberSequenceKeypoint.new(0.5, 0.25),
						NumberSequenceKeypoint.new(0.72, 0.8),
						NumberSequenceKeypoint.new(1, 1),
					}),
					Parent = bar,
				})
				table.insert(bars, bar)
			end
			loop(layer, TweenInfo.new(seconds, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
				Rotation = offset + 360 * spin,
			})
		end
		addLayer(color, 6, 0.08, 0, 16, 1)
		if legendary then
			addLayer(Theme.Color.White, 6, 0.035, 15, 11, -1)
		end
		return container, bars
	end

	local function flash()
		local white = frame({
			Name = "Flash",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 0.05,
			ZIndex = 20,
			Parent = root,
		})
		Kit.tween(white, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		}).Completed
			:Once(function()
				white:Destroy()
			end)
	end

	local function sparks(color: Color3)
		for _ = 1, 18 do
			local angle = math.random() * math.pi * 2
			local distance = 0.22 + math.random() * 0.3
			local size = 6 + math.random() * 8
			local spark = frame({
				Name = "Spark",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = CENTER,
				Size = UDim2.fromOffset(size, size),
				Rotation = 45,
				BackgroundColor3 = if math.random() < 0.35 then Theme.Color.White else color,
				ZIndex = 8,
				Parent = stage,
			})
			local target =
				UDim2.fromScale(0.5 + math.cos(angle) * distance * 0.75, CENTER_Y + math.sin(angle) * distance)
			Kit.tween(spark, TweenInfo.new(0.8, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
				Position = target,
				Rotation = 45 + math.random(-180, 180),
				BackgroundTransparency = 1,
				Size = UDim2.fromOffset(2, 2),
			}).Completed
				:Once(function()
					spark:Destroy()
				end)
		end
	end

	local function stampTier(rarity: Types.Rarity, transients: { Instance })
		local word = Kit.label(string.upper(rarity), "Display", 96, {
			Name = "Tier",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, CENTER_Y),
			Size = UDim2.fromScale(0.9, 0.2),
			TextColor3 = Rarity.COLOR[rarity],
			ZIndex = 9,
			Parent = stage,
		})
		textStroke(4).Parent = word
		local scale = Kit.new("UIScale", { Scale = 1.9, Parent = word }) :: UIScale
		Kit.tween(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		table.insert(transients, word)
		task.delay(0.85, function()
			if word.Parent then
				Kit.tween(word, TweenInfo.new(0.3), { TextTransparency = 1 })
				local s = word:FindFirstChildOfClass("UIStroke")
				if s then
					Kit.tween(s, TweenInfo.new(0.3), { Transparency = 1 })
				end
			end
		end)
	end

	-- One card -------------------------------------------------------------

	local function reveal(card: Types.PackCard, def: Types.PlayDef, helper: Helper, owned: Types.OwnedPlay?)
		local big = Rarity.BIG_REVEAL[card.rarity] == true
		local legendary = card.rarity == "Legendary"
		local rank = Rarity.rank(card.rarity)
		local rarityColor: Color3 = Rarity.COLOR[card.rarity]
		local typeColor: Color3 = Theme.PlayTypeColor[def.type]
		local transients: { Instance } = {}

		local holder = frame({
			Name = "Holder",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, -0.35),
			Size = UDim2.fromScale(1, CARD_HEIGHT),
			ZIndex = 4,
			Parent = stage,
		})
		table.insert(transients, holder)
		local holderScale = Kit.new("UIScale", { Scale = 0.7, Parent = holder }) :: UIScale

		local beams: Frame? = nil
		local beamBars: { Frame } = {}
		if big then
			local b, bars = makeBeams(rarityColor, legendary)
			beams = b
			beamBars = bars
			table.insert(transients, b)
		end

		-- rarity glow around the card
		local glow = frame({
			Name = "Glow",
			Size = UDim2.fromScale(1, 1),
			Parent = holder,
		}, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
			Kit.corner(Theme.Radius.Card),
		})
		local glowNear = Kit.stroke(rarityColor, 6, 1)
		glowNear.Parent = glow
		local glowFarFrame = frame({ Name = "Far", Size = UDim2.fromScale(1, 1), Parent = glow }, {
			Kit.corner(Theme.Radius.Card),
		})
		local glowFar = Kit.stroke(rarityColor, 18, 1)
		glowFar.Parent = glowFarFrame
		local function sizeGlow()
			local h = holder.AbsoluteSize.Y
			glowNear.Thickness = math.max(3, h * 0.025)
			glowFar.Thickness = math.max(8, h * (if big then 0.09 else 0.06))
		end
		holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeGlow)
		sizeGlow()

		local back = PlayCard.back()
		back.ZIndex = 2
		back.Parent = holder
		local backAspect = back:FindFirstChild("Aspect") :: UIAspectRatioConstraint
		local backBody = back:FindFirstChild("Body") :: Frame
		local backBorder = backBody:FindFirstChild("Border") :: UIStroke
		local backTint = backBody:FindFirstChild("Tint") :: Frame

		local front = PlayCard.new(def, owned, { showLevel = true, isNew = card.isNew, showcase = true })
		front.Visible = false
		front.ZIndex = 3
		front.Parent = holder
		local frontAspect = front:FindFirstChild("Aspect") :: UIAspectRatioConstraint

		-- play-type badge above the card
		local badge = frame({
			Name = "Badge",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, CENTER_Y - CARD_HEIGHT / 2, -10),
			Size = UDim2.fromOffset(190, 36),
			BackgroundColor3 = typeColor,
			Visible = false,
			ZIndex = 6,
			Parent = stage,
		}, {
			roundAll(),
			Kit.gradient(Theme.Color.White, Color3.fromRGB(200, 200, 200)),
			Kit.stroke(Theme.Color.Black, 2, 0.5),
		})
		table.insert(transients, badge)
		local badgeScale = Kit.new("UIScale", { Scale = 0, Parent = badge }) :: UIScale
		Kit.label(string.upper(Plays.TYPE_LABEL[def.type]), "Display", 20, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.86, 0.62),
			TextColor3 = PlayCard.inkOn(typeColor),
			ZIndex = 7,
			Parent = badge,
		})

		-- helper line under the card (two lines when it's long)
		local helperHeight = if #helper.text > 30 then 48 else 34
		local helperLabel = Kit.label(helper.text, "Display", 28, {
			Name = "Helper",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, 12),
			Size = UDim2.new(if helperHeight > 34 then 0.86 else 0.8, 0, 0, helperHeight),
			TextColor3 = helper.color,
			TextTransparency = 1,
			ZIndex = 6,
			Parent = stage,
		})
		local helperStroke = textStroke(2.5)
		helperStroke.Transparency = 1
		helperStroke.Parent = helperLabel
		table.insert(transients, helperLabel)
		local subLabel: TextLabel? = nil
		if helper.sub then
			local sub = Kit.label(helper.sub, "BodyBold", 17, {
				Name = "Sub",
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, CENTER_Y + CARD_HEIGHT / 2, helperHeight + 14),
				Size = UDim2.new(0.7, 0, 0, 20),
				TextColor3 = Theme.Color.TextDim,
				TextTransparency = 1,
				ZIndex = 6,
				Parent = stage,
			})
			table.insert(transients, sub)
			subLabel = sub
		end

		local function showHelper(info: TweenInfo)
			Kit.tween(helperLabel, info, { TextTransparency = 0 })
			Kit.tween(helperStroke, info, { Transparency = 0.2 })
			if subLabel then
				Kit.tween(subLabel, info, { TextTransparency = 0 })
			end
		end

		local function glowUp(info: TweenInfo)
			Kit.tween(backBorder, info, { Color = rarityColor })
			Kit.tween(backTint, info, {
				BackgroundColor3 = rarityColor,
				BackgroundTransparency = if big then 0.45 else 0.68,
			})
			Kit.tween(glowNear, info, { Transparency = 0.15 })
			Kit.tween(glowFar, info, { Transparency = if big then 0.55 else 0.75 })
			for _, ring in spotlight:GetChildren() do
				if ring:IsA("Frame") then
					Kit.tween(ring, info, { BackgroundColor3 = rarityColor })
				end
			end
			for _, bar in beamBars do
				Kit.tween(bar, info, { BackgroundTransparency = 0 })
			end
		end

		local function showFront()
			back.Visible = false
			front.Visible = true
		end

		-- Snap straight to the revealed state.
		local function finish()
			holder.Rotation = 0
			Kit.tween(holder, FAST, { Position = CENTER })
			Kit.tween(holderScale, FAST, { Scale = 1 })
			badge.Visible = true
			Kit.tween(badgeScale, FAST, { Scale = 1 })
			glowUp(FAST)
			showFront()
			Kit.tween(backAspect, FAST, { AspectRatio = Theme.CardAspect })
			Kit.tween(frontAspect, FAST, { AspectRatio = Theme.CardAspect })
			showHelper(FAST)
		end

		local function play(): boolean
			local token = tapCount
			-- 1. drop in
			Kit.tween(
				holder,
				TweenInfo.new(0.42, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Position = CENTER }
			)
			Kit.tween(holderScale, Theme.Motion.Reveal, { Scale = 1 })
			if not sleep(0.45, token) then
				return false
			end
			-- 2. shake, harder for rarer cards
			local shakes = 3 + rank
			local amount = 0.004 + rank * 0.0018
			for k = 1, shakes do
				local dir = if k % 2 == 0 then 1 else -1
				holder.Rotation = dir * (0.8 + rank * 0.45)
				Kit.tween(holder, TweenInfo.new(0.05), { Position = CENTER + UDim2.fromScale(dir * amount, 0) })
				if not sleep(0.065, token) then
					return false
				end
			end
			holder.Rotation = 0
			Kit.tween(holder, TweenInfo.new(0.08), { Position = CENTER })
			-- 3. play-type badge
			badge.Visible = true
			Kit.tween(badgeScale, Theme.Motion.Reveal, { Scale = 1 })
			if not sleep(0.38, token) then
				return false
			end
			-- 4. glow in the rarity colour
			glowUp(TweenInfo.new(if big then 0.7 else 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))
			if big then
				Kit.tween(
					holderScale,
					TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Scale = 1.06 }
				)
			end
			if not sleep(if big then 0.75 else 0.5, token) then
				return false
			end
			-- 5. flip
			Kit.tween(backAspect, TweenInfo.new(0.13, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				AspectRatio = 0.03,
			})
			if not sleep(0.13, token) then
				return false
			end
			showFront()
			frontAspect.AspectRatio = 0.03
			Kit.tween(frontAspect, TweenInfo.new(0.34, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				AspectRatio = Theme.CardAspect,
			})
			if big then
				flash()
				sparks(rarityColor)
				holderScale.Scale = 1.22
				Kit.tween(
					holderScale,
					TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
					{ Scale = 1 }
				)
				stampTier(card.rarity, transients)
			else
				holderScale.Scale = 1.08
				Kit.tween(holderScale, Theme.Motion.Release, { Scale = 1 })
			end
			if not sleep(0.3, token) then
				return false
			end
			-- 6. what it does for you
			showHelper(TweenInfo.new(0.3))
			return true
		end

		if not play() then
			if not alive or skipAll then
				for _, item in transients do
					item:Destroy()
				end
				return
			end
			finish()
		end

		-- Hold until a tap or a short beat passes
		local counterText = counter.Text
		counter.Text = counterText .. "  ·  TAP TO CONTINUE"
		sleep(if big then 1.6 else 1.05, tapCount)
		counter.Text = counterText
		if not alive then
			return
		end

		-- Out
		if not skipAll then
			Kit.tween(holder, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Position = UDim2.fromScale(0.5, CENTER_Y - 0.06),
			})
			Kit.tween(holderScale, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.8 })
			Kit.tween(helperLabel, TweenInfo.new(0.15), { TextTransparency = 1 })
			Kit.tween(helperStroke, TweenInfo.new(0.15), { Transparency = 1 })
			if beams then
				for _, bar in beamBars do
					Kit.tween(bar, TweenInfo.new(0.18), { BackgroundTransparency = 1 })
				end
			end
			task.wait(0.18)
		end
		for _, item in transients do
			item:Destroy()
		end
		-- settle the spotlight back to the pack colour
		for _, ring in spotlight:GetChildren() do
			if ring:IsA("Frame") then
				Kit.tween(ring, TweenInfo.new(0.3), { BackgroundColor3 = accent })
			end
		end
	end

	-- Summary --------------------------------------------------------------

	local function showSummary(cards: { Types.PackCard }, helpers: { Helper }, owned: { Types.OwnedPlay })
		stage:ClearAllChildren()
		skipButton.Visible = false
		counter.Text = ""

		local top = inset + 14
		local title = Kit.label("PACK OPENED", "Display", 44, {
			Name = "Title",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, top),
			Size = UDim2.new(0.7, 0, 0, 46),
			ZIndex = 3,
			Parent = stage,
		})
		textStroke(3).Parent = title
		Kit.pop(title)
		local newCount = 0
		for _, c in cards do
			if c.isNew then
				newCount += 1
			end
		end
		Kit.label(
			`{string.upper(packName)}  ·  {#cards} PLAY{if #cards == 1 then "" else "S"}  ·  {newCount} NEW`,
			"Heading",
			16,
			{
				Name = "Sub",
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, top + 48),
				Size = UDim2.new(0.7, 0, 0, 20),
				TextColor3 = Theme.Color.TextDim,
				ZIndex = 3,
				Parent = stage,
			}
		)

		local row = Kit.new("ScrollingFrame", {
			Name = "Row",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, top + 80),
			Size = UDim2.new(0.94, 0, 1, -(top + 80) - 86),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 0,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.X,
			ScrollingDirection = Enum.ScrollingDirection.X,
			ZIndex = 3,
			Parent = stage,
		}) :: ScrollingFrame
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 12),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = row,
		})
		local items: { Frame } = {}
		for i, c in cards do
			local def = Plays.get(c.playId)
			if def then
				local helper = helpers[i]
				local item = frame({ Name = "Item", LayoutOrder = i, Size = UDim2.new(0, 120, 1, 0), Parent = row })
				local cardFrame = PlayCard.new(def, owned[i], { showLevel = true, isNew = c.isNew })
				cardFrame.Size = UDim2.fromScale(1, 0.84)
				cardFrame.Parent = item
				local tag = frame({
					Name = "Tag",
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.fromScale(0.5, 1),
					Size = UDim2.new(0.86, 0, 0.11, 0),
					BackgroundColor3 = if helper.kind == "New"
						then Theme.Color.Field
						elseif helper.kind == "Film" then Theme.Color.Accent
						else helper.color,
					Parent = item,
				}, { roundAll() })
				Kit.label(helper.tag, "Heading", 15, {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.84, 0.7),
					TextColor3 = PlayCard.inkOn(
						if helper.kind == "New"
							then Theme.Color.Field
							elseif helper.kind == "Film" then Theme.Color.Accent
							else helper.color
					),
					Parent = tag,
				})
				local itemScale = Kit.new("UIScale", { Scale = 0, Parent = item }) :: UIScale
				task.delay(0.06 * i, function()
					if itemScale.Parent then
						Kit.tween(itemScale, Theme.Motion.Reveal, { Scale = 1 })
					end
				end)
				table.insert(items, item)
			end
		end
		local function sizeItems()
			local h = row.AbsoluteSize.Y
			for _, item in items do
				item.Size = UDim2.new(0, math.floor(h * 0.84 * Theme.CardAspect), 1, 0)
			end
		end
		row:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeItems)
		sizeItems()

		-- Buttons, bottom centre (clear of the touch-control corners)
		local buttons = frame({
			Name = "Buttons",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -20),
			Size = UDim2.new(0.94, 0, 0, 52),
			ZIndex = 4,
			Parent = stage,
		}, {
			-- shrinks with the screen so both buttons fit on small phones
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(if newCount > 0 then 440 else 220, 52) }),
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, 12),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		if newCount > 0 then
			local toPlaybook = Kit.button("OPEN PLAYBOOK", "Secondary", {
				Name = "Playbook",
				LayoutOrder = 1,
				Size = UDim2.new(0.5, -6, 1, 0),
				Parent = buttons,
			})
			toPlaybook.Activated:Connect(function()
				local onMyTeam = Router.currentName() == "MyTeam"
				Router.closeOverlay(root)
				Router.show("MyTeam", { tab = "Playbook" }, not onMyTeam)
			end)
		end
		local done = Kit.button("DONE", "Primary", {
			Name = "Done",
			LayoutOrder = 2,
			Size = if newCount > 0 then UDim2.new(0.5, -6, 1, 0) else UDim2.fromScale(1, 1),
			Parent = buttons,
		})
		done.Activated:Connect(function()
			Router.closeOverlay(root)
		end)
		Kit.pop(done)
	end

	-- Run it -----------------------------------------------------------------

	task.spawn(function()
		local before = ClientState.get()
		local counts = PlaybookRules.counts(if before then before.playbook else {})
		local busy = spinner()
		local started = os.clock()
		local result: Types.PackResult
		if mode == "buy" then
			result = ClientState.buyPack(packId)
		else
			result = ClientState.openPack(packId)
		end
		local waited = os.clock() - started
		if waited < 0.7 then
			task.wait(0.7 - waited)
		end
		if not alive then
			return
		end
		busy:Destroy()
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)

		local cards = if result and result.ok then result.cards else nil
		if not cards or #cards == 0 then
			showError(if result and result.error then result.error else "Something went wrong. Try again.")
			return
		end

		-- A tier 5 duplicate rolls a finish on the server; give the new profile
		-- a moment to arrive so the reveal can name it.
		local needsAfter = false
		for _, c in cards do
			local had = if before then before.plays[c.playId] else nil
			if not c.isNew and Mastery.tierOf(had) >= Mastery.MAX_TIER then
				needsAfter = true
			end
		end
		if needsAfter then
			local waitedFor = 0
			while ClientState.get() == before and waitedFor < 1 do
				waitedFor += task.wait(0.05)
			end
		end
		local after = ClientState.get()

		-- Work out each card's helper line and how it looks up front.
		local helpers: { Helper } = {}
		local ownedList: { Types.OwnedPlay } = {}
		for i, c in cards do
			local def = Plays.get(c.playId)
			local existing = if before then before.plays[c.playId] else nil
			local now = if after and after ~= before then after.plays[c.playId] else nil
			helpers[i] = helperFor(c, def, counts, existing, now)
			local shown = existing or now
			ownedList[i] = {
				count = (if existing then existing.count else 0) + 1,
				level = if shown then shown.level else 1,
				xp = 0,
				tier = if existing then Mastery.tierOf(existing) else 0,
				progress = if shown then shown.progress else 0,
				filmStudy = if now then now.filmStudy elseif existing then existing.filmStudy else 0,
				finish = if now and now.finish then now.finish elseif existing then existing.finish else nil,
			}
		end

		skipButton.Visible = #cards > 1
		for i, c in cards do
			if not alive or skipAll then
				break
			end
			local def = Plays.get(c.playId)
			if def then
				counter.Text = `{string.upper(packName)}  ·  CARD {i} OF {#cards}`
				reveal(c, def, helpers[i], ownedList[i])
			end
		end
		if alive then
			showSummary(cards, helpers, ownedList)
		end
	end)

	return function()
		alive = false
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
	end
end
