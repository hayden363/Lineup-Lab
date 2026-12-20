--!strict
-- Hero Pack: the hype reveal for a hero pack.
--
-- Router overlay. params { packId: string }. Asks the server to open one
-- of the player's hero packs (ClientState.openHeroPack), then:
--   1. the pack drops in, shakes (harder when something rare is inside)
--      and bursts in a white flash
--   2. face-down hero cards fly out of it into a row
--   3. one at a time, each card lifts to the centre, glows in its rarity
--      colour and flips to the hero. Epic and Legendary heroes get the big
--      moment: a spotlight, light beams, a slower flip and their name
--      slammed across the screen
--   4. a line under it says what happened: a new hero, added to your
--      lineup, or a duplicate that became Film Room XP (66 → 70)
--   5. it drops back into the row with a tag under it
-- The first-win pack ("hero_first") opens with "FIRST WIN! MEET YOUR
-- HEROES". Tap anywhere to finish the current card, tap again for the next.
-- Skip All jumps to the end. See My Heroes opens the Heroes screen.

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
local Toast = require(LineupLab.UI.Toast)
local PlayCard = require(LineupLab.UI.PlayCard)
local HeroCard = require(LineupLab.UI.HeroCard)

local CENTER_Y = 0.47
local BIG_H = 0.5 -- the focused card, as a share of the screen height
local PACK_H = 0.42
local TAG_H = 44 -- the tag under each card in the row
local SERVER_TIMEOUT = 15
local FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type Entry = {
	pull: Types.HeroPull,
	def: Types.HeroDef,
	slot: Frame,
	cardArea: Frame,
	face: Frame, -- the card itself: glow, back, tint and front
	back: Frame,
	front: Frame,
	backAspect: UIAspectRatioConstraint,
	frontAspect: UIAspectRatioConstraint,
	tint: Frame,
	glowNear: UIStroke,
	glowFar: UIStroke,
	tag: TextLabel,
	revealed: boolean,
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

-- The card's own aspect constraint (added if it has none), so it can be
-- squashed flat for the flip.
local function aspectOf(card: Frame): UIAspectRatioConstraint
	local found = card:FindFirstChildOfClass("UIAspectRatioConstraint")
	if found then
		return found
	end
	return Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect, Parent = card })
end

local function setRating(card: Frame, rating: number, animate: boolean)
	local ok, err = pcall(HeroCard.setRating, card, rating, nil, animate)
	if not ok then
		warn(`[LineupLab] HeroCard.setRating failed: {err}`)
	end
end

local function hex(c: Color3): string
	return c:ToHex()
end

-- What the reveal says under the big card.
local function helperFor(pull: Types.HeroPull, def: Types.HeroDef): (string, string, Color3)
	if pull.isNew then
		local helps = table.concat(Heroes.ROLE_BOOST[def.role].playTypes, ", ")
		if pull.equipped then
			return "NEW HERO! Added to your lineup", `Boosts your {helps} plays.`, Theme.Color.Field
		end
		return "NEW HERO!", "Put them in your lineup any time on the Heroes screen.", Theme.Color.Field
	end
	if pull.xpGained <= 0 then
		return "ALREADY MAXED", `{def.nickname} is already rated {pull.ratingTo}.`, Theme.Color.Accent
	end
	return `+{pull.xpGained} XP (Film Room)`,
		`{def.nickname}: {pull.ratingFrom} → {pull.ratingTo}`,
		Theme.Color.Accent
end

-- The tag under each card in the row (rich text, two short lines).
local function tagFor(pull: Types.HeroPull): (string, Color3)
	local dim = hex(Theme.Color.TextDim)
	if pull.isNew then
		if pull.equipped then
			return "Added to your lineup", Theme.Color.Field
		end
		return `New hero\n<font color="#{dim}">In your collection</font>`, Theme.Color.Field
	end
	if pull.xpGained <= 0 then
		return `Already maxed\n<font color="#{dim}">Rated {pull.ratingTo}</font>`, Theme.Color.Accent
	end
	return `+{pull.xpGained} XP (Film Room)\n<font color="#{dim}">{pull.ratingFrom} → {pull.ratingTo}</font>`,
		Theme.Color.Accent
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local connections: { RBXScriptConnection } = {}
	local tapCount = 0
	local skipAll = false

	local packId: string = if type(params) == "table" and type(params.packId) == "string" then params.packId else ""
	local pack = Heroes.getPack(packId)
	local accent: Color3 = if pack then pack.accent else Theme.Color.Accent
	local packName: string = if pack then pack.name else "Hero Pack"
	local firstWin = packId == "hero_first"
	local low = Kit.lowGraphics()

	local function connect(signal: RBXScriptSignal, fn: (...any) -> ())
		table.insert(connections, signal:Connect(fn))
	end

	local function loop(target: Instance, info: TweenInfo, goal: { [string]: any }): Tween
		local tween = TweenService:Create(target, info, goal)
		tween:Play()
		table.insert(loops, tween)
		return tween
	end

	-- false as soon as the player taps (token changes), skips all, or the
	-- overlay closes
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

	local function close()
		if alive then
			Router.closeOverlay(root)
		end
	end

	-- Backdrop: catches every tap -------------------------------------------
	local backdrop = Kit.new("TextButton", {
		Name = "Backdrop",
		Size = UDim2.new(1, 800, 1, 800),
		Position = UDim2.fromOffset(-400, -400),
		BackgroundColor3 = Theme.Color.White,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		BorderSizePixel = 0,
		Parent = root,
	}, {
		Kit.gradient(accent:Lerp(Theme.Color.Background, 0.78), Theme.Color.Black),
	}) :: TextButton
	Kit.tween(backdrop, Theme.Motion.PanelIn, { BackgroundTransparency = 0 })
	connect(backdrop.Activated, function()
		tapCount += 1
	end)
	local stage = frame({ Name = "Stage", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	-- the pack's glow, behind everything on the stage
	local spotlight =
		PlayCard.spotlight(stage, accent, 1.25, UDim2.fromScale(0.5, CENTER_Y), if low then 4 else 8, 0.94)
	spotlight.ZIndex = 1
	local inset = topInset(root)
	local top = inset + 14

	-- Title (hidden while a card is in focus) ------------------------------
	local title = Kit.label(if firstWin then "FIRST WIN!" else string.upper(packName), "Display", 44, {
		Name = "Title",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, top),
		Size = UDim2.new(0.9, 0, 0, 40),
		TextColor3 = Theme.Color.White,
		ZIndex = 3,
		Parent = stage,
	})
	local titleStroke = textStroke(3)
	titleStroke.Parent = title
	if firstWin then
		Kit.new("UIGradient", {
			Color = ColorSequence.new(Color3.fromHex("#FFE27A"), accent),
			Rotation = 90,
			Parent = title,
		})
	end
	local subtitle = Kit.label(
		if firstWin
			then "Three heroes signed with you."
			elseif pack and pack.count and pack.count > 1 then `{pack.count} NEW HEROES FOR YOUR LINEUP`
			else "ONE NEW HERO FOR YOUR LINEUP",
		"Heading",
		20,
		{
			Name = "Sub",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, top + 42),
			Size = UDim2.new(0.8, 0, 0, 20),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 3,
			Parent = stage,
		}
	)
	do
		local titleScale = Kit.new("UIScale", { Scale = 2.2, Parent = title }) :: UIScale
		Kit.tween(titleScale, TweenInfo.new(0.4, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	end

	local function showTitle(visible: boolean)
		local info = TweenInfo.new(0.2)
		Kit.tween(title, info, { TextTransparency = if visible then 0 else 1 })
		Kit.tween(titleStroke, info, { Transparency = if visible then 0.2 else 1 })
		Kit.tween(subtitle, info, { TextTransparency = if visible then 0 else 1 })
	end

	-- "CARD 1 OF 3 · TAP TO CONTINUE", where the title was
	local counter = Kit.label("", "Heading", 15, {
		Name = "Counter",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, inset + 8),
		Size = UDim2.new(0.6, 0, 0, 20),
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 12,
		Parent = root,
	})

	local skipButton = Kit.button("SKIP ALL  ›", "Secondary", {
		Name = "SkipAll",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -14),
		Size = UDim2.fromOffset(132, 44),
		ZIndex = 12,
		Visible = false,
		Parent = root,
	})
	connect(skipButton.Activated, function()
		skipAll = true
	end)

	-- Dims the row while one card is in focus
	local dim = frame({
		Name = "Dim",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.Black,
		BackgroundTransparency = 1,
		ZIndex = 4,
		Parent = stage,
	})

	-- The row the cards live in (and the summary uses) ---------------------
	local rowArea = frame({
		Name = "RowArea",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, top + 70),
		Size = UDim2.new(0.94, 0, 1, -(top + 70) - 84),
		ZIndex = 3,
		Parent = stage,
	})
	local rowList = Kit.new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = rowArea,
	}) :: UIListLayout

	local entries: { Entry } = {}

	local function layoutRow()
		local n = math.max(1, #entries)
		local size = rowArea.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		local gap = if size.X < 420 then 8 else 14
		rowList.Padding = UDim.new(0, gap)
		local byHeight = math.max(30, size.Y - TAG_H) * Theme.CardAspect
		local byWidth = (size.X - gap * (n - 1)) / n
		local w = math.floor(math.clamp(math.min(byHeight, byWidth, 240), 24, 240))
		local h = math.floor(w / Theme.CardAspect)
		for _, entry in entries do
			entry.slot.Size = UDim2.fromOffset(w, h + TAG_H)
		end
	end
	connect(rowArea:GetPropertyChangedSignal("AbsoluteSize"), layoutRow)

	-- Where the card sits in its slot, in stage pixels (centre, size).
	local function slotRect(entry: Entry): (Vector2, Vector2)
		local area = entry.cardArea
		local w = math.min(area.AbsoluteSize.X, area.AbsoluteSize.Y * Theme.CardAspect)
		local size = Vector2.new(w, w / Theme.CardAspect)
		local centre = area.AbsolutePosition - stage.AbsolutePosition + area.AbsoluteSize / 2
		return centre, size
	end

	local function rectOf(gui: GuiObject): (Vector2, Vector2)
		return gui.AbsolutePosition - stage.AbsolutePosition + gui.AbsoluteSize / 2, gui.AbsoluteSize
	end

	-- A free-floating holder in stage pixels (for flying cards around).
	local function flyer(centre: Vector2, size: Vector2, zIndex: number): Frame
		return frame({
			Name = "Flyer",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(centre.X, centre.Y),
			Size = UDim2.fromOffset(size.X, size.Y),
			ZIndex = zIndex,
			Parent = stage,
		})
	end

	local function dock(entry: Entry)
		local old = entry.face.Parent
		entry.face.Parent = entry.cardArea
		if old and old ~= entry.cardArea and old.Name == "Flyer" then
			old:Destroy()
		end
	end

	local function buildEntry(pull: Types.HeroPull, def: Types.HeroDef, index: number): Entry
		local slot = frame({ Name = "Slot", LayoutOrder = index, Size = UDim2.fromOffset(80, 150), Parent = rowArea })
		local cardArea = frame({ Name = "CardArea", Size = UDim2.new(1, 0, 1, -TAG_H), Parent = slot })
		local tag = Kit.label("", "Heading", 15, {
			Name = "Tag",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.new(1, 4, 0, TAG_H - 6),
			RichText = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Visible = false,
			Parent = slot,
		})
		local tagConstraint = tag:FindFirstChildOfClass("UITextSizeConstraint")
		if tagConstraint then
			tagConstraint.MinTextSize = 8
		end
		local text, color = tagFor(pull)
		tag.Text = text
		tag.TextColor3 = color

		local rarityColor: Color3 = Rarity.COLOR[pull.rarity] or Theme.Color.White
		local face = frame({
			Name = "Face",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
		}, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
		})
		-- rarity glow around the card
		local glow = frame({ Name = "Glow", Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = face }, {
			Kit.corner(Theme.Radius.Card),
		})
		local glowNear = Kit.stroke(rarityColor, 4, 1)
		glowNear.Parent = glow
		local far = frame({ Name = "Far", Size = UDim2.fromScale(1, 1), Parent = glow }, {
			Kit.corner(Theme.Radius.Card),
		})
		local glowFar = Kit.stroke(rarityColor, 12, 1)
		glowFar.Parent = far
		local function sizeGlow()
			local h = face.AbsoluteSize.Y
			glowNear.Thickness = math.max(2, h * 0.025)
			glowFar.Thickness = math.max(5, h * 0.08)
		end
		face:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeGlow)
		sizeGlow()

		local back = HeroCard.back(accent)
		back.AnchorPoint = Vector2.new(0.5, 0.5)
		back.Position = UDim2.fromScale(0.5, 0.5)
		back.Size = UDim2.fromScale(1, 1)
		back.ZIndex = 2
		back.Parent = face
		local backAspect = aspectOf(back)

		local tint = frame({
			Name = "Tint",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = rarityColor,
			BackgroundTransparency = 1,
			ZIndex = 3,
			Parent = face,
		}, { Kit.corner(Theme.Radius.Card) })

		local startRating = if pull.isNew then pull.ratingTo else pull.ratingFrom
		local front = HeroCard.new(
			def,
			{ rating = startRating, xp = 0, copies = if pull.isNew then 1 else 2, games = 0 },
			{ isNew = pull.isNew, showcase = true }
		)
		front.AnchorPoint = Vector2.new(0.5, 0.5)
		front.Position = UDim2.fromScale(0.5, 0.5)
		front.Size = UDim2.fromScale(1, 1)
		front.ZIndex = 4
		front.Visible = false
		front.Parent = face
		local frontAspect = aspectOf(front)

		return {
			pull = pull,
			def = def,
			slot = slot,
			cardArea = cardArea,
			face = face,
			back = back,
			front = front,
			backAspect = backAspect,
			frontAspect = frontAspect,
			tint = tint,
			glowNear = glowNear,
			glowFar = glowFar,
			tag = tag,
			revealed = false,
		}
	end

	-- Effects -----------------------------------------------------------------

	local function flash(strength: number?)
		local white = frame({
			Name = "Flash",
			Size = UDim2.new(1, 800, 1, 800),
			Position = UDim2.fromOffset(-400, -400),
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 1 - (strength or 0.95),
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

	local function sparks(centre: Vector2, colors: { Color3 }, count: number, reach: number)
		local n = if low then math.max(4, math.floor(count / 3)) else count
		for i = 1, n do
			local angle = math.random() * math.pi * 2
			local distance = reach * (0.35 + math.random() * 0.7)
			local size = 5 + math.random() * 9
			local spark = frame({
				Name = "Spark",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(centre.X, centre.Y),
				Size = UDim2.fromOffset(size, if i % 4 == 0 then size * 2.4 else size),
				Rotation = 45,
				BackgroundColor3 = if math.random() < 0.3 then Theme.Color.White else colors[math.random(1, #colors)],
				ZIndex = 8,
				Parent = stage,
			})
			if i % 3 == 0 then
				roundAll().Parent = spark
			end
			local out = TweenService:Create(
				spark,
				TweenInfo.new(0.7 + math.random() * 0.4, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
				{
					Position = UDim2.fromOffset(
						centre.X + math.cos(angle) * distance,
						centre.Y + math.sin(angle) * distance
					),
					Rotation = 45 + math.random(-200, 200),
					BackgroundTransparency = 1,
					Size = UDim2.fromOffset(2, 2),
				}
			)
			out.Completed:Once(function()
				spark:Destroy()
			end)
			out:Play()
		end
	end

	local function beams(centre: Vector2, color: Color3, legendary: boolean): (Frame, { Frame })
		local bars: { Frame } = {}
		local reach = stage.AbsoluteSize.Y * 1.6
		local container = frame({
			Name = "Beams",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(centre.X, centre.Y),
			Size = UDim2.fromOffset(reach, reach),
			ZIndex = 5,
			Parent = stage,
		})
		local function layer(layerColor: Color3, count: number, width: number, offset: number, seconds: number)
			local l = frame({
				Name = "Layer",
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
					Parent = l,
				})
				Kit.new("UIGradient", {
					Rotation = 90,
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.3, 0.8),
						NumberSequenceKeypoint.new(0.5, 0.25),
						NumberSequenceKeypoint.new(0.7, 0.8),
						NumberSequenceKeypoint.new(1, 1),
					}),
					Parent = bar,
				})
				table.insert(bars, bar)
			end
			loop(l, TweenInfo.new(seconds, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
				Rotation = offset + 360,
			})
		end
		layer(color, if low then 4 else 6, 0.08, 0, 16)
		if legendary and not low then
			layer(Theme.Color.White, 6, 0.035, 15, 11)
		end
		return container, bars
	end

	local function slamName(def: Types.HeroDef, color: Color3, centre: Vector2, transients: { Instance })
		local word = Kit.label(string.upper(def.nickname), "Display", 96, {
			Name = "Name",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(centre.X, centre.Y),
			Size = UDim2.new(0.92, 0, 0.18, 0),
			TextColor3 = color,
			ZIndex = 9,
			Parent = stage,
		})
		local stroke = textStroke(4)
		stroke.Parent = word
		local scale = Kit.new("UIScale", { Scale = 2, Parent = word }) :: UIScale
		Kit.tween(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		table.insert(transients, word)
		task.delay(1, function()
			if word.Parent then
				Kit.tween(word, TweenInfo.new(0.3), { TextTransparency = 1 })
				Kit.tween(stroke, TweenInfo.new(0.3), { Transparency = 1 })
			end
		end)
	end

	-- The big reveal of one card --------------------------------------------

	local function flipInstant(entry: Entry)
		entry.back.Visible = false
		entry.front.Visible = true
		entry.backAspect.AspectRatio = Theme.CardAspect
		entry.frontAspect.AspectRatio = Theme.CardAspect
		entry.tint.BackgroundTransparency = 1
		entry.glowNear.Transparency = 0.35
		entry.glowFar.Transparency = 0.85
		if not entry.pull.isNew and entry.pull.ratingTo ~= entry.pull.ratingFrom then
			setRating(entry.front, entry.pull.ratingTo, false)
		end
		entry.revealed = true
	end

	local function showTag(entry: Entry)
		if not entry.tag.Visible then
			entry.tag.Visible = true
			Kit.pop(entry.tag)
		end
	end

	local function reveal(entry: Entry, index: number, total: number)
		local pull = entry.pull
		local def = entry.def
		local big = pull.rarity == "Epic" or pull.rarity == "Legendary"
		local legendary = pull.rarity == "Legendary"
		local rank = Rarity.rank(pull.rarity)
		local rarityColor: Color3 = Rarity.COLOR[pull.rarity] or Theme.Color.White
		local transients: { Instance } = {}
		local token = tapCount

		counter.Text = if total > 1
			then `{string.upper(packName)}  ·  HERO {index} OF {total}`
			else string.upper(packName)

		local stageSize = stage.AbsoluteSize
		local centre = Vector2.new(stageSize.X * 0.5, stageSize.Y * CENTER_Y)
		local bigH = math.floor(math.min(stageSize.Y * BIG_H, stageSize.X * 0.78 / Theme.CardAspect))
		local bigSize = Vector2.new(math.floor(bigH * Theme.CardAspect), bigH)

		-- lift the card out of the row
		local fromCentre, fromSize = rectOf(entry.face)
		local holder = flyer(fromCentre, fromSize, 6)
		table.insert(transients, holder)
		entry.face.Parent = holder
		local holderScale = Kit.new("UIScale", { Scale = 1, Parent = holder }) :: UIScale
		Kit.tween(dim, TweenInfo.new(0.25), { BackgroundTransparency = if big then 0.15 else 0.35 })

		local spot = PlayCard.spotlight(
			stage,
			rarityColor,
			if big then 1.2 else 0.9,
			UDim2.fromOffset(centre.X, centre.Y),
			if low then 4 else 7,
			if big then 0.9 else 0.95
		)
		spot.ZIndex = 5
		local spotScale = Kit.new("UIScale", { Scale = 0.3, Parent = spot }) :: UIScale
		table.insert(transients, spot)

		local beamBars: { Frame } = {}
		if big then
			local container, bars = beams(centre, rarityColor, legendary)
			beamBars = bars
			table.insert(transients, container)
		end

		-- role and rarity badge above the card
		local badge = frame({
			Name = "Badge",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromOffset(centre.X, centre.Y - bigH / 2 - 8),
			Size = UDim2.fromOffset(math.min(240, stageSize.X * 0.8), 32),
			BackgroundColor3 = rarityColor,
			Visible = false,
			ZIndex = 7,
			Parent = stage,
		}, {
			roundAll(),
			Kit.gradient(Theme.Color.White, Color3.fromRGB(205, 205, 205)),
			Kit.stroke(Theme.Color.Black, 2, 0.5),
		})
		table.insert(transients, badge)
		local badgeScale = Kit.new("UIScale", { Scale = 0, Parent = badge }) :: UIScale
		Kit.label(`{string.upper(Heroes.ROLE_LABEL[def.role])}  ·  {string.upper(pull.rarity)}`, "Display", 18, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.88, 0.62),
			TextColor3 = PlayCard.inkOn(rarityColor),
			ZIndex = 8,
			Parent = badge,
		})

		-- what it means, under the card
		local helperText, subText, helperColor = helperFor(pull, def)
		local helper = Kit.label(helperText, "Display", 28, {
			Name = "Helper",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(centre.X, centre.Y + bigH / 2 + 10),
			Size = UDim2.new(0.86, 0, 0, 30),
			TextColor3 = helperColor,
			TextTransparency = 1,
			ZIndex = 7,
			Parent = stage,
		})
		local helperStroke = textStroke(2.5)
		helperStroke.Transparency = 1
		helperStroke.Parent = helper
		table.insert(transients, helper)
		local sub = Kit.label(subText, "BodyBold", 17, {
			Name = "HelperSub",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(centre.X, centre.Y + bigH / 2 + 42),
			Size = UDim2.new(0.8, 0, 0, 20),
			TextColor3 = Theme.Color.TextDim,
			TextTransparency = 1,
			ZIndex = 7,
			Parent = stage,
		})
		table.insert(transients, sub)

		local function showHelper(info: TweenInfo)
			Kit.tween(helper, info, { TextTransparency = 0 })
			Kit.tween(helperStroke, info, { Transparency = 0.2 })
			Kit.tween(sub, info, { TextTransparency = 0 })
		end

		local function glowUp(info: TweenInfo)
			Kit.tween(entry.tint, info, { BackgroundTransparency = if big then 0.45 else 0.65 })
			Kit.tween(entry.glowNear, info, { Transparency = 0.1 })
			Kit.tween(entry.glowFar, info, { Transparency = if big then 0.5 else 0.72 })
			Kit.tween(spotScale, info, { Scale = 1 })
			for _, bar in beamBars do
				Kit.tween(bar, info, { BackgroundTransparency = 0 })
			end
		end

		-- snap straight to the revealed state
		local function finish()
			holder.Rotation = 0
			Kit.tween(holder, FAST, {
				Position = UDim2.fromOffset(centre.X, centre.Y),
				Size = UDim2.fromOffset(bigSize.X, bigSize.Y),
			})
			Kit.tween(holderScale, FAST, { Scale = 1 })
			badge.Visible = true
			Kit.tween(badgeScale, FAST, { Scale = 1 })
			glowUp(FAST)
			flipInstant(entry)
			entry.glowNear.Transparency = 0.1
			showHelper(FAST)
		end

		local function play(): boolean
			-- 1. lift to the centre
			Kit.tween(holder, TweenInfo.new(0.42, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Position = UDim2.fromOffset(centre.X, centre.Y),
				Size = UDim2.fromOffset(bigSize.X, bigSize.Y),
			})
			if not sleep(0.45, token) then
				return false
			end
			-- 2. shake, harder for rarer heroes
			local shakes = 3 + rank
			local amount = 3 + rank * 1.6
			for k = 1, shakes do
				local dir = if k % 2 == 0 then 1 else -1
				holder.Rotation = dir * (0.8 + rank * 0.45)
				holder.Position = UDim2.fromOffset(centre.X + dir * amount, centre.Y)
				if not sleep(0.065, token) then
					return false
				end
			end
			holder.Rotation = 0
			holder.Position = UDim2.fromOffset(centre.X, centre.Y)
			-- 3. role badge
			badge.Visible = true
			Kit.tween(badgeScale, Theme.Motion.Reveal, { Scale = 1 })
			if not sleep(0.35, token) then
				return false
			end
			-- 4. glow in the rarity colour
			glowUp(TweenInfo.new(if big then 0.8 else 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out))
			if big then
				Kit.tween(
					holderScale,
					TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Scale = 1.06 }
				)
			end
			if not sleep(if big then 0.85 else 0.5, token) then
				return false
			end
			-- 5. flip (slower for the big ones)
			Kit.tween(
				entry.backAspect,
				TweenInfo.new(if big then 0.24 else 0.13, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ AspectRatio = 0.03 }
			)
			if not sleep(if big then 0.24 else 0.13, token) then
				return false
			end
			entry.back.Visible = false
			entry.front.Visible = true
			entry.frontAspect.AspectRatio = 0.03
			Kit.tween(entry.tint, TweenInfo.new(0.4), { BackgroundTransparency = 1 })
			Kit.tween(
				entry.frontAspect,
				TweenInfo.new(if big then 0.55 else 0.34, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ AspectRatio = Theme.CardAspect }
			)
			entry.revealed = true
			local colors = { rarityColor, Rarity.COLOR_2[pull.rarity] or rarityColor, def.art.accent }
			if big then
				flash()
				sparks(centre, colors, 30, bigH * 0.9)
				holderScale.Scale = 1.22
				Kit.tween(
					holderScale,
					TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
					{ Scale = 1 }
				)
				slamName(def, rarityColor, centre, transients)
			else
				sparks(centre, colors, 14, bigH * 0.7)
				holderScale.Scale = 1.08
				Kit.tween(holderScale, Theme.Motion.Release, { Scale = 1 })
			end
			if not sleep(0.3, token) then
				return false
			end
			-- 6. what it means (a duplicate's rating counts up)
			showHelper(TweenInfo.new(0.3))
			if not pull.isNew and pull.ratingTo ~= pull.ratingFrom then
				setRating(entry.front, pull.ratingTo, true)
			end
			return true
		end

		if not play() then
			if not alive then
				return
			end
			if skipAll then
				flipInstant(entry)
				for _, item in transients do
					if item ~= holder then
						item:Destroy()
					end
				end
				dock(entry)
				showTag(entry)
				return
			end
			finish()
		end

		-- hold until a tap or a short beat passes
		local base = counter.Text
		counter.Text = base .. "  ·  TAP TO CONTINUE"
		sleep(if big then 1.8 else 1.15, tapCount)
		counter.Text = base
		if not alive then
			return
		end

		-- back into the row
		if not skipAll then
			local toCentre, toSize = slotRect(entry)
			Kit.tween(holder, TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Position = UDim2.fromOffset(toCentre.X, toCentre.Y),
				Size = UDim2.fromOffset(toSize.X, toSize.Y),
			})
			Kit.tween(holderScale, TweenInfo.new(0.24), { Scale = 1 })
			Kit.tween(helper, TweenInfo.new(0.15), { TextTransparency = 1 })
			Kit.tween(helperStroke, TweenInfo.new(0.15), { Transparency = 1 })
			Kit.tween(sub, TweenInfo.new(0.15), { TextTransparency = 1 })
			for _, bar in beamBars do
				Kit.tween(bar, TweenInfo.new(0.2), { BackgroundTransparency = 1 })
			end
			Kit.tween(spotScale, TweenInfo.new(0.2), { Scale = 0.2 })
			task.wait(0.25)
		end
		Kit.tween(dim, TweenInfo.new(0.2), { BackgroundTransparency = 1 })
		Kit.tween(entry.glowFar, TweenInfo.new(0.3), { Transparency = 0.85 })
		Kit.tween(entry.glowNear, TweenInfo.new(0.3), { Transparency = 0.35 })
		dock(entry)
		for _, item in transients do
			if item.Parent then
				item:Destroy()
			end
		end
		showTag(entry)
	end

	-- Summary -------------------------------------------------------------------

	local function showSummary(pulls: { Types.HeroPull })
		skipButton.Visible = false
		counter.Text = ""
		Kit.tween(dim, FAST, { BackgroundTransparency = 1 })
		for _, entry in entries do
			if not entry.revealed then
				flipInstant(entry)
			end
			dock(entry)
			showTag(entry)
		end
		local newCount = 0
		for _, pull in pulls do
			if pull.isNew then
				newCount += 1
			end
		end
		subtitle.Text = if firstWin
			then "MEET YOUR HEROES"
			else `{#pulls} HERO{if #pulls == 1 then "" else "ES"}  ·  {newCount} NEW`
		showTitle(true)
		Kit.pop(title)

		local buttons = frame({
			Name = "Buttons",
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -18),
			Size = UDim2.new(0.94, 0, 0, 52),
			ZIndex = 10,
			Parent = stage,
		}, {
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(460, 52) }),
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, 12),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local seeHeroes = Kit.button("SEE MY HEROES", "Secondary", {
			Name = "SeeHeroes",
			LayoutOrder = 1,
			Size = UDim2.new(0.5, -6, 1, 0),
			ZIndex = 11,
			Parent = buttons,
		})
		connect(seeHeroes.Activated, function()
			local onHeroes = Router.currentName() == "Heroes"
			close()
			if not onHeroes then
				Router.show("Heroes", nil, true)
			end
		end)
		local done = Kit.button("DONE", "Primary", {
			Name = "Done",
			LayoutOrder = 2,
			Size = UDim2.new(0.5, -6, 1, 0),
			ZIndex = 11,
			Parent = buttons,
		})
		connect(done.Activated, close)
		Kit.pop(done)
	end

	-- Run it ----------------------------------------------------------------------

	local function fail(text: string)
		local gui = root:FindFirstAncestorOfClass("ScreenGui")
		if gui then
			Toast.show(gui, text, "error")
		end
		close()
	end

	local function run()
		-- ask the server while the pack drops in
		local result: Types.HeroPackResult? = nil
		local answered = false
		task.spawn(function()
			local r = ClientState.openHeroPack(packId)
			result = r
			answered = true
		end)

		-- the pack
		local packHolder = frame({
			Name = "Pack",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, -0.4),
			Size = UDim2.fromScale(1, PACK_H),
			ZIndex = 6,
			Parent = stage,
		}, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = 0.72 }),
		})
		local art = HeroCard.packArt({
			name = packName,
			accent = accent,
			description = if pack then pack.description else nil,
		})
		art.AnchorPoint = Vector2.new(0.5, 0.5)
		art.Position = UDim2.fromScale(0.5, 0.5)
		art.Size = UDim2.fromScale(1, 1)
		art.Parent = packHolder
		local packScale = Kit.new("UIScale", { Scale = 0.8, Parent = packHolder }) :: UIScale
		local packCentre = UDim2.fromScale(0.5, CENTER_Y + 0.03)
		Kit.tween(packHolder, TweenInfo.new(0.55, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Position = packCentre,
		})
		Kit.tween(packScale, Theme.Motion.Reveal, { Scale = 1 })
		task.wait(0.6)
		if not alive then
			return
		end
		-- a gentle bob while the server answers
		local bob = loop(
			packHolder,
			TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Position = packCentre + UDim2.fromOffset(0, -8) }
		)
		local waited = 0
		while alive and not answered and waited < SERVER_TIMEOUT do
			waited += task.wait()
		end
		bob:Cancel()
		packHolder.Position = packCentre
		if not alive then
			return
		end
		local r = result
		local pulls = if r and r.ok and r.heroes then r.heroes else nil
		if not pulls or #pulls == 0 then
			fail(
				if r and r.error
					then r.error
					elseif not answered then "The server is taking too long. Try again in a moment."
					else "Couldn't open the pack. Try again."
			)
			return
		end

		-- keep only heroes this game knows
		local known: { { pull: Types.HeroPull, def: Types.HeroDef } } = {}
		local best = 1
		for _, pull in pulls do
			local def = Heroes.get(pull.heroId)
			if def then
				table.insert(known, { pull = pull, def = def })
				best = math.max(best, Rarity.rank(pull.rarity))
			else
				warn(`[LineupLab] hero pack gave an unknown hero {pull.heroId}`)
			end
		end
		if #known == 0 then
			fail("Your heroes are in your collection, but this version of the game can't show them yet.")
			return
		end

		-- shake, harder when something rare is inside (tap to hurry)
		local token = tapCount
		local base = packCentre
		local shakes = 6 + best * 2
		for k = 1, shakes do
			if not sleep(0.05, token) then
				break
			end
			-- (no rotation: the pack art clips its foil, and rotated frames
			-- don't clip)
			local strength = (2 + best * 1.4) * (0.5 + k / shakes)
			packScale.Scale = 1 + (if k % 2 == 0 then 0.012 else -0.012) * (1 + best * 0.4)
			packHolder.Position = base
				+ UDim2.fromOffset((math.random() - 0.5) * strength * 2.4, (math.random() - 0.5) * strength)
		end
		packScale.Scale = 1
		packHolder.Position = base
		if not alive then
			return
		end

		-- build the row now so the cards know where to land
		for i, item in known do
			table.insert(entries, buildEntry(item.pull, item.def, i))
		end
		layoutRow()
		task.wait()
		task.wait()
		if not alive then
			return
		end

		-- burst
		local packCentrePx, packSize = rectOf(packHolder)
		Kit.tween(packScale, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.25 })
		task.wait(0.12)
		flash(0.9)
		sparks(packCentrePx, { accent, Theme.Color.White, Color3.fromHex("#FFE27A") }, 26, packSize.Y * 1.1)
		Kit.tween(packScale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.In), { Scale = 0 })
		for _, ring in spotlight:GetChildren() do
			if ring:IsA("Frame") then
				Kit.tween(ring, TweenInfo.new(0.4), { BackgroundTransparency = 0.9 })
			end
		end

		-- the cards fly out into the row
		for i, entry in entries do
			local toCentre, toSize = slotRect(entry)
			local f = flyer(packCentrePx, toSize * 0.6, 6)
			f.Rotation = (math.random() - 0.5) * 50
			entry.face.Parent = f
			local fly = Kit.tween(f, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Position = UDim2.fromOffset(toCentre.X, toCentre.Y),
				Size = UDim2.fromOffset(toSize.X, toSize.Y),
				Rotation = 0,
			})
			fly.Completed:Once(function()
				if alive and entry.face.Parent == f then
					dock(entry)
				end
			end)
			if i < #entries then
				task.wait(0.09)
			end
		end
		task.wait(0.55)
		packHolder:Destroy()
		if not alive then
			return
		end
		for _, entry in entries do
			if entry.face.Parent and entry.face.Parent.Name == "Flyer" then
				dock(entry)
			end
		end

		-- one card at a time
		showTitle(false)
		skipButton.Visible = #entries > 1
		for i, entry in entries do
			if not alive or skipAll then
				break
			end
			reveal(entry, i, #entries)
		end
		if alive then
			local shown: { Types.HeroPull } = {}
			for _, entry in entries do
				table.insert(shown, entry.pull)
			end
			showSummary(shown)
		end
	end

	task.spawn(function()
		local ok, err = pcall(run)
		if not ok then
			warn(`[LineupLab] hero pack reveal failed: {err}`)
			if alive then
				-- the pack is open on the server; never leave the player stuck
				fail("Your heroes are in your collection. Open the Heroes screen to see them.")
			end
		end
	end)

	return function()
		alive = false
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
		for _, c in connections do
			c:Disconnect()
		end
		table.clear(connections)
	end
end
