--!strict
-- "View odds": the chance of each rarity for every card in a pack.
--
-- Router overlay. params { packId: string }.
-- Uses Rarity.ODDS, re-weighted the same way Rarity.pick does when the pack
-- has a minimumRarity (tiers below it can't come out; the rest keep their
-- ratios).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Packs = require(Shared:WaitForChild("Packs"))

local LineupLab = script.Parent.Parent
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

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

-- Percent chance per tier, matching Rarity.pick.
local function oddsFor(minimum: Types.Rarity?): { [Types.Rarity]: number }
	local floor = if minimum then Rarity.rank(minimum) else 1
	local total = 0
	for i = floor, #Rarity.ORDER do
		total += Rarity.ODDS[Rarity.ORDER[i]]
	end
	local result: { [Types.Rarity]: number } = {}
	for i, tier in Rarity.ORDER do
		result[tier] = if i >= floor and total > 0 then Rarity.ODDS[tier] / total * 100 else 0
	end
	return result
end

local function percent(value: number): string
	local rounded = math.floor(value * 10 + 0.5) / 10
	if rounded == math.floor(rounded) then
		return `{math.floor(rounded)}%`
	end
	return string.format("%.1f%%", rounded)
end

return function(root: Frame, params: any?): () -> ()
	local packId: string = if type(params) == "table" and type(params.packId) == "string" then params.packId else ""
	local pack = Packs.get(packId)

	local shade = Kit.new("TextButton", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.Black,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		BorderSizePixel = 0,
		Parent = root,
	}) :: TextButton
	Kit.tween(shade, Theme.Motion.PanelIn, { BackgroundTransparency = 0.3 })
	shade.Activated:Connect(function()
		Router.closeOverlay(root)
	end)

	local sheet = Kit.panel({
		Name = "Sheet",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromScale(0.92, 0.86),
		ZIndex = 2,
		Parent = root,
	})
	-- phone-width on phones (with a margin at 320 px), capped on big screens
	Kit.new("UISizeConstraint", { MinSize = Vector2.new(260, 260), MaxSize = Vector2.new(480, 520), Parent = sheet })
	Kit.new("UIPadding", {
		PaddingTop = UDim.new(0, 16),
		PaddingBottom = UDim.new(0, 14),
		PaddingLeft = UDim.new(0, 18),
		PaddingRight = UDim.new(0, 18),
		Parent = sheet,
	})
	local sheetScale = Kit.new("UIScale", { Scale = 0.92, Parent = sheet }) :: UIScale
	Kit.tween(sheetScale, Theme.Motion.Reveal, { Scale = 1 })
	-- accent bar along the top
	local accent: Color3 = if pack then pack.accent else Theme.Color.Accent
	frame({
		Name = "AccentBar",
		Position = UDim2.new(0, 0, 0, -16),
		Size = UDim2.new(1, 0, 0, 4),
		BackgroundColor3 = accent,
		Parent = sheet,
	}, { roundAll() })

	Kit.label(if pack then pack.name else "Pack odds", "Display", 28, {
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 32),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = sheet,
	})

	local subtitle: string
	if not pack then
		subtitle = "This pack doesn't exist anymore."
	elseif pack.fixed then
		subtitle = `{#pack.fixed} set plays. {pack.description}`
	else
		local n = pack.cards or 1
		subtitle = `{n} card{if n == 1 then "" else "s"} per pack`
		if pack.minimumRarity then
			subtitle ..= `, each {pack.minimumRarity} or better`
		end
	end
	Kit.label(subtitle, "BodyBold", 16, {
		Name = "Subtitle",
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 20),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.Color.TextDim,
		Parent = sheet,
	})

	local rows = frame({
		Name = "Rows",
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 1, -66 - 58),
		Parent = sheet,
	}, {
		Kit.new("UIListLayout", {
			Padding = UDim.new(0.025, 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	if pack and not pack.fixed then
		local odds = oddsFor(pack.minimumRarity)
		-- show the rarest first, like a pack's back label
		for i = #Rarity.ORDER, 1, -1 do
			local tier = Rarity.ORDER[i]
			local value = odds[tier]
			local available = value > 0
			local color: Color3 = Rarity.COLOR[tier]
			local row = frame({
				Name = tier,
				LayoutOrder = #Rarity.ORDER - i + 1,
				Size = UDim2.fromScale(1, 0.18),
				Parent = rows,
			})
			-- tier chip with its name (readable without colour)
			local chip = frame({
				Name = "Chip",
				Size = UDim2.new(0.34, 0, 1, 0),
				BackgroundColor3 = if available then Theme.Color.White else Theme.Color.Raised,
				Parent = row,
			}, {
				Kit.corner(Theme.Radius.Button),
			})
			if available then
				Kit.gradient(color, Rarity.COLOR_2[tier], 0).Parent = chip
			end
			Kit.label(string.upper(tier), "Heading", 16, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.86, 0.56),
				TextColor3 = if available
					then PlayCard.inkOn(color:Lerp(Rarity.COLOR_2[tier], 0.5))
					else Theme.Color.TextDim,
				Parent = chip,
			})
			-- bar
			local track = frame({
				Name = "Track",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0.34, 10, 0.5, 0),
				Size = UDim2.new(0.66, -84, 0.42, 0),
				BackgroundColor3 = Theme.Color.Background,
				Parent = row,
			}, { roundAll() })
			local fill = frame({
				Name = "Fill",
				Size = UDim2.fromScale(0, 1),
				BackgroundColor3 = Theme.Color.White,
				Parent = track,
			}, {
				roundAll(),
				Kit.gradient(color, Rarity.COLOR_2[tier], 0),
			})
			if available then
				task.delay(0.05 * (#Rarity.ORDER - i), function()
					if fill.Parent then
						Kit.tween(fill, Theme.Motion.Reveal, { Size = UDim2.fromScale(math.max(value / 100, 0.02), 1) })
					end
				end)
			end
			Kit.label(if available then percent(value) else "—", "Display", 22, {
				Name = "Percent",
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.fromScale(1, 0.5),
				Size = UDim2.new(0, 70, 0.7, 0),
				TextXAlignment = Enum.TextXAlignment.Right,
				TextColor3 = if available then color else Theme.Color.TextDim,
				Parent = row,
			})
		end
	end

	Kit.label(
		if pack and pack.fixed then "This pack always has the same plays." else "Every card is rolled on its own.",
		"BodyBold",
		15,
		{
			Name = "Footnote",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -50),
			Size = UDim2.new(1, 0, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			Parent = sheet,
		}
	)
	local done = Kit.button("CLOSE", "Primary", {
		Name = "Done",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(1, 0, 0, 44),
		Parent = sheet,
	})
	done.Activated:Connect(function()
		Router.closeOverlay(root)
	end)

	return function() end
end
