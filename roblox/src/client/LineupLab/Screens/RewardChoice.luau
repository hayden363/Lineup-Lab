--!strict
-- "Choose your reward": pick one of 2-3 plays (boss clears, the Gauntlet).
--
-- Router overlay. params { choice: Types.PendingChoice }.
-- Tap a card to select it, Confirm claims it through
-- ClientState.chooseReward, then a short celebration and the overlay closes.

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

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	return Kit.new("Frame", props, children) :: Frame
end

local function sourceLine(source: string): string
	if source == "gauntlet" then
		return "Gauntlet champion! Pick one Epic-or-better play."
	elseif string.sub(source, 1, 8) == "chapter:" then
		return "Boss beaten! Pick one play to add to your collection."
	end
	return "Pick one play to add to your collection."
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local choice: Types.PendingChoice? = if type(params) == "table" then params.choice else nil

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
		Kit.gradient(Theme.Color.Raised:Lerp(Theme.Color.Background, 0.5), Theme.Color.Black),
	}) :: TextButton
	Kit.tween(backdrop, Theme.Motion.PanelIn, { BackgroundTransparency = 0 })
	local spotlight = PlayCard.spotlight(backdrop, Rarity.COLOR.Epic, 1.4, UDim2.fromScale(0.5, 0.5), 8, 0.94)

	local inset = 0
	do
		local gui = root.Parent
		if gui and gui:IsA("GuiObject") then
			inset = math.max(0, GuiService:GetGuiInset().Y - gui.AbsolutePosition.Y)
		end
	end

	local stage = frame({ Name = "Stage", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })

	local title = Kit.label("CHOOSE YOUR REWARD", "Display", 42, {
		Name = "Title",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, inset + 12),
		Size = UDim2.new(0.8, 0, 0, 44),
		Parent = stage,
	})
	Kit.new("UIStroke", {
		Color = Theme.Color.Black,
		Thickness = 3,
		Transparency = 0.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Parent = title,
	})
	Kit.pop(title)
	local subtitle = Kit.label(if choice then sourceLine(choice.source) else "", "BodyBold", 18, {
		Name = "Subtitle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, inset + 58),
		Size = UDim2.new(0.8, 0, 0, 22),
		TextColor3 = Theme.Color.TextDim,
		Parent = stage,
	})

	local function cleanup()
		alive = false
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
	end

	if not choice or #choice.options == 0 then
		subtitle.Text = "This reward isn't available anymore."
		local close = Kit.button("CLOSE", "Primary", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -20),
			Size = UDim2.fromOffset(200, 52),
			Parent = stage,
		})
		close.Activated:Connect(function()
			Router.closeOverlay(root)
		end)
		return cleanup
	end
	local pending: Types.PendingChoice = choice

	-- Option cards side by side. On narrow phones three cards side by side
	-- would be tiny, so the row scrolls sideways and each card stays big
	-- enough to read (see sizeItems below).
	local row = Kit.new("ScrollingFrame", {
		Name = "Options",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, inset + 92),
		Size = UDim2.new(0.92, 0, 1, -(inset + 92) - 92),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		Parent = stage,
	}, {
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 18),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		Kit.new("UIPadding", { Name = "Pad" }),
	}) :: ScrollingFrame

	local profile = ClientState.get()
	local selectedId: string? = nil
	local claiming = false
	local options: { { id: string, item: Frame, card: Frame, scale: UIScale } } = {}

	local confirm = Kit.button("PICK A PLAY", "Primary", {
		Name = "Confirm",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -20),
		Size = UDim2.fromOffset(240, 52),
		ZIndex = 3,
		Parent = stage,
	})
	Kit.setEnabled(confirm, false)
	local errorLabel = Kit.label("", "BodyBold", 16, {
		Name = "Error",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -76),
		Size = UDim2.new(0.6, 0, 0, 18),
		TextColor3 = Theme.Color.Danger,
		Parent = stage,
	})

	-- defined once the cards and the row's sizing exist (below)
	local centreOn: (id: string) -> ()

	local function pick(id: string)
		if claiming then
			return
		end
		selectedId = id
		for _, option in options do
			local chosen = option.id == id
			PlayCard.setState(option.card, if chosen then "Selected" else "Normal")
			Kit.tween(option.scale, Theme.Motion.Release, { Scale = if chosen then 1.04 else 0.94 })
		end
		local def = Plays.get(id)
		confirm.Text = if def then `TAKE {string.upper(def.name)}` else "CONFIRM"
		Kit.setEnabled(confirm, true)
		Kit.pop(confirm)
		errorLabel.Text = ""
		centreOn(id)
	end

	for i, playId in pending.options do
		local def = Plays.get(playId)
		if def then
			local owned = if profile then profile.plays[playId] else nil
			local item = frame({ Name = playId, LayoutOrder = i, Size = UDim2.new(0, 160, 1, 0), Parent = row })
			local scale = Kit.new("UIScale", { Scale = 0, Parent = item }) :: UIScale
			local card = PlayCard.new(def, owned, { showLevel = true })
			card.Size = UDim2.fromScale(1, 0.86)
			card.Parent = item
			Kit.label(
				if not owned
					then "New to your collection"
					elseif Mastery.tierOf(owned) >= Mastery.MAX_TIER then "You own it: rolls a new finish"
					else "You own it: +1 Film Study",
				"BodyBold",
				15,
				{
					Name = "Note",
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.fromScale(0.5, 1),
					Size = UDim2.fromScale(1, 0.1),
					TextColor3 = if owned then Theme.Color.TextDim else Theme.Color.Field,
					Parent = item,
				}
			)
			PlayCard.button(card).Activated:Connect(function()
				pick(playId)
			end)
			table.insert(options, { id = playId, item = item, card = card, scale = scale })
			task.delay(0.12 * i, function()
				if alive then
					Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })
				end
			end)
		end
	end

	-- Cards narrower than this are hard to read and tap, so below it the row
	-- scrolls instead of shrinking the cards further.
	local MIN_CARD_WIDTH = 132
	local scrolls = false
	local function sizeItems()
		local h = row.AbsoluteSize.Y
		local w = row.AbsoluteSize.X
		if w <= 0 or h <= 0 then
			return
		end
		local count = math.max(1, #options)
		-- tighter gaps on narrow phones so the cards stay as big as possible
		local gap = if w < 420 then 10 else 18
		local layout = row:FindFirstChildOfClass("UIListLayout")
		local pad = row:FindFirstChild("Pad") :: UIPadding?
		local byHeight = h * 0.86 * Theme.CardAspect
		local byWidth = (w - gap * (count - 1)) / count
		local itemWidth = math.floor(math.min(byHeight, byWidth))
		scrolls = count > 1 and itemWidth < MIN_CARD_WIDTH and byHeight > itemWidth
		local edge = 0
		if scrolls then
			-- each card takes most of the width, and the next one peeks in from
			-- the side so it is clear there is more to see
			itemWidth = math.floor(math.min(byHeight, w * 0.62))
			edge = math.floor((w - itemWidth) / 2)
		end
		if layout then
			layout.Padding = UDim.new(0, gap)
			layout.HorizontalAlignment = if scrolls
				then Enum.HorizontalAlignment.Left
				else Enum.HorizontalAlignment.Center
		end
		if pad then
			pad.PaddingLeft = UDim.new(0, edge)
			pad.PaddingRight = UDim.new(0, edge)
		end
		for _, option in options do
			option.item.Size = UDim2.new(0, itemWidth, 1, 0)
		end
		local total = edge * 2 + itemWidth * count + gap * (count - 1)
		row.CanvasSize = if scrolls then UDim2.fromOffset(total, 0) else UDim2.new(0, 0, 0, 0)
		row.ScrollingEnabled = scrolls
		if not scrolls then
			row.CanvasPosition = Vector2.zero
		end
	end
	row:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeItems)
	sizeItems()

	-- On a scrolling row, picking a card glides it to the middle.
	centreOn = function(id: string)
		if not scrolls then
			return
		end
		for _, option in options do
			if option.id == id then
				local itemX = option.item.AbsolutePosition.X - row.AbsolutePosition.X + row.CanvasPosition.X
				local target = itemX + option.item.AbsoluteSize.X / 2 - row.AbsoluteSize.X / 2
				local maxX = math.max(0, row.AbsoluteCanvasSize.X - row.AbsoluteSize.X)
				Kit.tween(row, Theme.Motion.Release, {
					CanvasPosition = Vector2.new(math.clamp(target, 0, maxX), 0),
				})
				return
			end
		end
	end

	local function celebrate(id: string)
		for _, option in options do
			if option.id ~= id then
				Kit.tween(
					option.scale,
					TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Scale = 0 }
				)
			end
		end
		local def = Plays.get(id)
		local color: Color3 = if def then Rarity.COLOR[def.rarity] else Theme.Color.Accent
		for _, ring in spotlight:GetChildren() do
			if ring:IsA("Frame") then
				Kit.tween(ring, TweenInfo.new(0.4), { BackgroundColor3 = color })
			end
		end
		-- beams behind the row
		local beams = frame({
			Name = "Beams",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1.6, 1.6),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			ZIndex = 1,
			Parent = root,
		})
		for k = 0, 5 do
			local bar = frame({
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.07, 1),
				Rotation = k * 30,
				BackgroundColor3 = color,
				BackgroundTransparency = 1,
				Parent = beams,
			})
			Kit.new("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.3),
					NumberSequenceKeypoint.new(1, 1),
				}),
				Parent = bar,
			})
			Kit.tween(bar, TweenInfo.new(0.4), { BackgroundTransparency = 0 })
		end
		local spin =
			TweenService:Create(beams, TweenInfo.new(14, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1), {
				Rotation = 360,
			})
		spin:Play()
		table.insert(loops, spin)
		-- white flash
		local flash = frame({
			Name = "Flash",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 0.1,
			ZIndex = 20,
			Parent = root,
		})
		Kit.tween(flash, TweenInfo.new(0.5), { BackgroundTransparency = 1 })
		for _, option in options do
			if option.id == id then
				Kit.tween(option.scale, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
					Scale = 1.12,
				})
			end
		end
		title.Text = "ADDED TO YOUR COLLECTION!"
		title.TextColor3 = color
		Kit.pop(title)
		subtitle.Text = if def then `{def.name} is yours. Put it in your Playbook in My Team.` else ""
		confirm.Visible = false
	end

	confirm.Activated:Connect(function()
		local id = selectedId
		if not id or claiming or not confirm.Active then
			return
		end
		claiming = true
		confirm.Text = "CLAIMING…"
		Kit.setEnabled(confirm, false)
		task.spawn(function()
			local result = ClientState.chooseReward(pending.id, id)
			if not alive then
				return
			end
			if result and result.ok then
				celebrate(id)
				task.wait(1.8)
				if alive then
					Router.closeOverlay(root)
				end
			else
				claiming = false
				errorLabel.Text = if result and result.error then result.error else "Couldn't claim it. Try again."
				Kit.setEnabled(confirm, true)
				local def = Plays.get(id)
				confirm.Text = if def then `TAKE {string.upper(def.name)}` else "CONFIRM"
			end
		end)
	end)

	return cleanup
end
