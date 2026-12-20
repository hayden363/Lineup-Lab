--!strict
-- My Team: the player's plays, their Playbook and their packs.
--
-- Tabs:
--   Playbook    build a balanced playbook from owned plays. Four rows of
--               slots (Deep, Medium, Short, Run) with counts against the
--               rules, glowing slots for what's missing, a balance meter,
--               and the owned collection to tap from. Save is enabled only
--               when the playbook is legal; changes apply from the next game.
--   Collection  every play in the game: owned ones in full colour with
--               their Mastery tier, the rest as locked cards showing their
--               rarity. Tapping a card (or the "i" on a Playbook card)
--               opens its detail sheet with the Play Mastery panel: tier
--               track, current task and progress, boosts, trait, Film Study
--               tokens and finish.
--   Packs       unopened packs to open, the Lab Pack to buy with coins, and
--               "View odds" on every rolled pack.
--
-- Router screen: params { tab: "Playbook" | "Collection" | "Packs" }?
-- Landscape phones get one header bar with the tabs in it; portrait gets a
-- second row for the tabs.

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

type Tab = "Playbook" | "Collection" | "Packs"
type SortMode = "Rarity" | "Type"

local TABS: { Tab } = { "Playbook", "Collection", "Packs" }
local HEADER_H = 56
local TABS_H = 50
local GAP = 10
-- the Heroes button at the end of the tab bar (narrower on small screens)
local HEROES_W = 104
local HEROES_W_TIGHT = 86

local TYPE_CHIP: { [Types.PlayType]: string } = {
	Deep = "DEEP",
	Medium = "MED",
	Short = "SHORT",
	Run = "RUN",
}

-- Helpers ------------------------------------------------------------------

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	if props.BackgroundTransparency == nil and props.BackgroundColor3 == nil then
		props.BackgroundTransparency = 1
	end
	return Kit.new("Frame", props, children) :: Frame
end

local function pad(px: number): UIPadding
	local u = UDim.new(0, px)
	return Kit.new("UIPadding", { PaddingTop = u, PaddingBottom = u, PaddingLeft = u, PaddingRight = u })
end

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

local function fmt(n: number): string
	local s = tostring(math.floor(n))
	local reversed = string.gsub(string.reverse(s), "(%d%d%d)", "%1,")
	local out = string.reverse(reversed)
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function copy(list: { string }): { string }
	return table.clone(list)
end

local function sameSet(a: { string }, b: { string }): boolean
	if #a ~= #b then
		return false
	end
	local set: { [string]: boolean } = {}
	for _, id in b do
		set[id] = true
	end
	for _, id in a do
		if not set[id] then
			return false
		end
	end
	return true
end

local function typeIndex(t: Types.PlayType): number
	return table.find(Plays.TYPE_ORDER, t) or 1
end

local function sortPlays(list: { Types.PlayDef }, mode: SortMode)
	table.sort(list, function(a, b)
		local ra, rb = Rarity.rank(a.rarity), Rarity.rank(b.rarity)
		local ta, tb = typeIndex(a.type), typeIndex(b.type)
		if mode == "Rarity" then
			if ra ~= rb then
				return ra > rb
			end
			if ta ~= tb then
				return ta < tb
			end
		else
			if ta ~= tb then
				return ta < tb
			end
			if ra ~= rb then
				return ra > rb
			end
		end
		return a.name < b.name
	end)
end

local function scroller(props: { [string]: any }): ScrollingFrame
	local defaults: { [string]: any } = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.Color.Divider,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
	}
	for key, value in props do
		defaults[key] = value
	end
	return Kit.new("ScrollingFrame", defaults) :: ScrollingFrame
end

-- Keeps a grid's cells card-shaped with at least `minCell` px per card.
local function fitGrid(scroll: ScrollingFrame, grid: UIGridLayout, minCell: number, aspect: number, gap: number)
	local function apply()
		local width = scroll.AbsoluteSize.X - scroll.ScrollBarThickness - 4
		if width < 20 then
			return
		end
		local columns = math.max(2, math.floor((width + gap) / (minCell + gap)))
		local cell = math.floor((width - gap * (columns - 1)) / columns)
		grid.CellSize = UDim2.fromOffset(cell, math.floor(cell / aspect))
		grid.CellPadding = UDim2.fromOffset(gap, gap + 2)
	end
	scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(apply)
	apply()
end

local function coinIcon(parent: Instance, props: { [string]: any }): Frame
	local coin = frame(props, {
		roundAll(),
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
		Kit.gradient(Theme.Color.Accent, Theme.Color.Accent:Lerp(Theme.Color.Black, 0.35), 45),
	})
	coin.BackgroundColor3 = Theme.Color.White
	coin.BackgroundTransparency = 0
	frame({
		Name = "Inner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.62),
		Parent = coin,
	}, {
		roundAll(),
		Kit.stroke(Theme.Color.Accent:Lerp(Theme.Color.White, 0.5), 1.5, 0.2),
	})
	coin.Parent = parent
	return coin
end

-- The screen ---------------------------------------------------------------

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local connections: { RBXScriptConnection } = {}
	local loops: { Tween } = {}
	local scrollMemory: { [string]: Vector2 } = {}
	local rebuilding = false

	local tab: Tab = "Playbook"
	if type(params) == "table" and type(params.tab) == "string" and table.find(TABS, params.tab) then
		tab = params.tab
	end

	local profile: Types.Profile? = ClientState.get()
	local draft: { string } = if profile then copy(profile.playbook) else {}
	local draftDirty = false
	local bookFilter: Types.PlayType? = nil
	local collectionFilter: Types.PlayType? = nil
	local sortMode: SortMode = "Rarity"
	local saving = false
	local statusOverride: { text: string, color: Color3, untilTime: number }? = nil
	local wide = true
	-- landscape phones: too narrow for the title and the tabs side by side
	local compactHeader = false
	local shownCoins = if profile then profile.coins else 0

	-- Playbook tab hooks, set while that tab is open
	local refreshBook: (() -> ())? = nil

	local function connect(signal: RBXScriptSignal, fn: (...any) -> ())
		table.insert(connections, signal:Connect(fn))
	end

	local function loop(target: Instance, info: TweenInfo, goal: { [string]: any })
		local tween = TweenService:Create(target, info, goal)
		tween:Play()
		table.insert(loops, tween)
	end

	-- Remembers a scroller's position across re-renders.
	local function remember(scroll: ScrollingFrame, key: string)
		local saved = scrollMemory[key]
		if saved then
			task.spawn(function()
				task.wait()
				if scroll.Parent then
					scroll.CanvasPosition = saved
				end
			end)
		end
		scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			if not rebuilding then
				scrollMemory[key] = scroll.CanvasPosition
			end
		end)
	end

	-- Background ---------------------------------------------------------
	local backdrop = frame({
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 0,
		Parent = root,
	}, {
		Kit.gradient(Theme.Color.Raised:Lerp(Theme.Color.Background, 0.35), Theme.Color.Background),
	})
	PlayCard.spotlight(backdrop, Theme.Color.Accent, 1.6, UDim2.fromScale(0.5, -0.25), 7, 0.975)
	PlayCard.spotlight(backdrop, Theme.Color.Field, 1.2, UDim2.fromScale(0.15, 1.1), 5, 0.98)
	-- faint yard lines receding toward the bottom
	for i = 1, 7 do
		local y = 0.5 + (i / 7) ^ 1.6 * 0.5
		frame({
			Name = "YardLine",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, y),
			Size = UDim2.new(1, 0, 0, 1),
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 0.95,
			Parent = backdrop,
		})
	end

	local safe = frame({ Name = "Safe", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	local safePad = Kit.new("UIPadding", {
		PaddingLeft = UDim.new(0.025, 0),
		PaddingRight = UDim.new(0.025, 0),
		PaddingBottom = UDim.new(0, 12),
		PaddingTop = UDim.new(0, 6),
		Parent = safe,
	}) :: UIPadding
	local header = frame({ Name = "Header", Size = UDim2.new(1, 0, 0, HEADER_H), Parent = safe })
	local tabsRow = frame({
		Name = "TabsRow",
		Position = UDim2.fromOffset(0, HEADER_H),
		Size = UDim2.new(1, 0, 0, TABS_H),
		Parent = safe,
	})
	local body = frame({ Name = "Body", Parent = safe })

	-- Header ----------------------------------------------------------------
	local coinsLabel: TextLabel? = nil
	local tabButtons: { [Tab]: TextButton } = {}
	local tabIndicator: Frame? = nil
	local packsBadge: Frame? = nil
	local heroesBadge: Frame? = nil

	local function packCount(): number
		local total = 0
		if profile then
			for _, n in profile.packs do
				total += n
			end
		end
		return total
	end

	local function heroPackCount(): number
		local total = 0
		if profile and profile.heroPacks then
			for _, n in profile.heroPacks do
				total += n
			end
		end
		return total
	end

	local function updateBadges()
		local badge = packsBadge
		if badge then
			local n = packCount()
			badge.Visible = n > 0
			local text = badge:FindFirstChild("Text") :: TextLabel?
			if text then
				text.Text = tostring(n)
			end
		end
		local heroBadge = heroesBadge
		if heroBadge then
			local n = heroPackCount()
			heroBadge.Visible = n > 0
			local text = heroBadge:FindFirstChild("Text") :: TextLabel?
			if text then
				text.Text = tostring(n)
			end
		end
	end

	local function animateCoins(target: number)
		local labelObj = coinsLabel
		if not labelObj then
			return
		end
		local from = shownCoins
		shownCoins = target
		if from == target then
			labelObj.Text = fmt(target)
			return
		end
		task.spawn(function()
			local t = 0
			while t < 0.5 and alive and labelObj.Parent do
				t += task.wait()
				local a = math.min(1, t / 0.5)
				labelObj.Text = fmt(from + (target - from) * (1 - (1 - a) ^ 3))
			end
			if labelObj.Parent then
				labelObj.Text = fmt(target)
				Kit.pop(labelObj)
			end
		end)
	end

	local setTab: (Tab) -> () = function() end

	local function placeIndicator(instant: boolean)
		local indicator = tabIndicator
		if not indicator then
			return
		end
		local index = table.find(TABS, tab) or 1
		local goal = UDim2.new((index - 1) / 3, 3, 0, 3)
		if instant then
			indicator.Position = goal
		else
			Kit.tween(indicator, Theme.Motion.Lift, { Position = goal })
		end
		for name, button in tabButtons do
			local active = name == tab
			Kit.tween(button, Theme.Motion.Lift, {
				TextColor3 = if active then Theme.Color.Background else Theme.Color.TextDim,
			})
		end
	end

	local function heroesWidth(): number
		return if root.AbsoluteSize.X > 0 and root.AbsoluteSize.X < 700 then HEROES_W_TIGHT else HEROES_W
	end

	local function buildTabs(parent: Instance, props: { [string]: any })
		-- the tab bar and, at its end, the Heroes button
		local wrap = frame(props)
		wrap.Name = "Tabs"
		local heroesW = heroesWidth()
		local tight = heroesW == HEROES_W_TIGHT
		local bar = frame({ Name = "Bar", Size = UDim2.new(1, -(heroesW + 6), 1, 0), Parent = wrap }, {
			Kit.corner(Theme.Radius.Button + 2),
			Kit.stroke(Theme.Color.Divider, Theme.Stroke.Panel),
		})
		bar.BackgroundColor3 = Theme.Color.Panel
		bar.BackgroundTransparency = 0
		local indicator = frame({
			Name = "Indicator",
			Size = UDim2.new(1 / 3, -6, 1, -6),
			BackgroundColor3 = Theme.Color.White,
			Parent = bar,
		}, {
			Kit.corner(Theme.Radius.Button),
			Kit.gradient(Theme.Color.Accent, Theme.Color.Accent:Lerp(Theme.Color.Danger, 0.25)),
		})
		tabIndicator = indicator
		tabButtons = {}
		for i, name in TABS do
			local button = Kit.new("TextButton", {
				Name = name,
				Position = UDim2.fromScale((i - 1) / 3, 0),
				Size = UDim2.fromScale(1 / 3, 1),
				BackgroundTransparency = 1,
				AutoButtonColor = false,
				Text = string.upper(name),
				FontFace = Theme.Font.Heading,
				TextColor3 = Theme.Color.TextDim,
				TextScaled = true,
				ZIndex = 3,
				Parent = bar,
			}, {
				Kit.new("UITextSizeConstraint", { MaxTextSize = 18, MinTextSize = if tight then 9 else 11 }),
				Kit.new("UIPadding", {
					PaddingTop = UDim.new(0.28, 0),
					PaddingBottom = UDim.new(0.28, 0),
					PaddingLeft = UDim.new(if tight then 0.04 else 0.08, 0),
					PaddingRight = UDim.new(if tight then 0.04 else 0.08, 0),
				}),
			}) :: TextButton
			tabButtons[name] = button
			Kit.pressable(button, 0.92)
			button.Activated:Connect(function()
				setTab(name)
			end)
			if name == "Packs" then
				local badge = frame({
					Name = "Badge",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(1, -10, 0, 8),
					Size = UDim2.fromOffset(20, 20),
					BackgroundColor3 = Theme.Color.Danger,
					ZIndex = 5,
					Visible = false,
					Parent = bar,
				}, { roundAll(), Kit.stroke(Theme.Color.Panel, 2) })
				Kit.label("0", "Heading", 13, {
					Name = "Text",
					Size = UDim2.fromScale(1, 1),
					ZIndex = 6,
					Parent = badge,
				})
				packsBadge = badge
			end
		end

		-- Heroes: its own screen, styled like the tab bar with a gold edge
		local heroes = Kit.new("TextButton", {
			Name = "Heroes",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.new(0, heroesW, 1, 0),
			BackgroundColor3 = Theme.Color.Panel,
			AutoButtonColor = false,
			Text = "HEROES",
			FontFace = Theme.Font.Heading,
			TextColor3 = Theme.Color.Accent,
			TextScaled = true,
			BorderSizePixel = 0,
			Parent = wrap,
		}, {
			Kit.corner(Theme.Radius.Button + 2),
			Kit.stroke(Theme.Color.Accent, Theme.Stroke.Panel, 0.35),
			Kit.new("UITextSizeConstraint", { MaxTextSize = 18, MinTextSize = 11 }),
			Kit.new("UIPadding", {
				PaddingTop = UDim.new(0.28, 0),
				PaddingBottom = UDim.new(0.28, 0),
				PaddingLeft = UDim.new(0.1, 0),
				PaddingRight = UDim.new(0.1, 0),
			}),
		}) :: TextButton
		Kit.pressable(heroes, 0.92)
		heroes.Activated:Connect(function()
			Router.show("Heroes")
		end)
		local heroBadge = frame({
			Name = "HeroesBadge",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -8, 0, 6),
			Size = UDim2.fromOffset(20, 20),
			BackgroundColor3 = Theme.Color.Danger,
			ZIndex = 5,
			Visible = false,
			Parent = wrap,
		}, { roundAll(), Kit.stroke(Theme.Color.Panel, 2) })
		Kit.label("0", "Heading", 13, {
			Name = "Text",
			Size = UDim2.fromScale(1, 1),
			ZIndex = 6,
			Parent = heroBadge,
		})
		heroesBadge = heroBadge

		wrap.Parent = parent
		placeIndicator(true)
		updateBadges()
	end

	local function buildHeader()
		header:ClearAllChildren()
		tabsRow:ClearAllChildren()
		local back = Kit.button("‹  BACK", "Secondary", {
			Name = "Back",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Size = UDim2.fromOffset(104, 44),
			Parent = header,
		})
		back.Activated:Connect(function()
			Router.back()
		end)
		Kit.label("MY TEAM", "Display", 30, {
			Name = "Title",
			Position = UDim2.fromOffset(116, 6),
			Size = if wide then UDim2.new(0, 170, 1, -12) else UDim2.new(1, -(116 + 134), 1, -12),
			TextXAlignment = Enum.TextXAlignment.Left,
			Visible = not (wide and compactHeader),
			Parent = header,
		})
		-- coins
		local pill = frame({
			Name = "Coins",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(124, 42),
			BackgroundColor3 = Theme.Color.Panel,
			Parent = header,
		}, {
			roundAll(),
			Kit.stroke(Theme.Color.Accent, 1.5, 0.55),
		})
		coinIcon(pill, {
			Name = "Coin",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromScale(0.62, 0.62),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
		})
		coinsLabel = Kit.label(fmt(shownCoins), "Heading", 20, {
			Name = "Amount",
			Position = UDim2.new(0, 38, 0.18, 0),
			Size = UDim2.new(1, -50, 0.64, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Theme.Color.Accent,
			Parent = pill,
		})
		if wide then
			tabsRow.Visible = false
			local tabsX = if compactHeader then 116 else 296
			buildTabs(header, {
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, tabsX, 0.5, 0),
				Size = UDim2.new(1, -tabsX - 140, 0, 46),
			})
			local tabs = header:FindFirstChild("Tabs")
			if tabs then
				Kit.new("UISizeConstraint", { MaxSize = Vector2.new(460 + heroesWidth() + 6, 46), Parent = tabs })
			end
		else
			tabsRow.Visible = true
			buildTabs(tabsRow, {
				Position = UDim2.fromOffset(0, 2),
				Size = UDim2.new(1, 0, 0, 46),
			})
		end
	end

	local function isCompact(): boolean
		-- the header is the screen minus the side padding
		local width = root.AbsoluteSize.X * 0.95
		return width > 0 and width < 760
	end

	local function layout()
		wide = root.AbsoluteSize.X >= root.AbsoluteSize.Y * 1.15
		compactHeader = isCompact()
		-- Keep clear of Roblox's top bar when this GUI ignores the inset.
		local inset = GuiService:GetGuiInset()
		local parentGui = root.Parent
		local top = 0
		if parentGui and parentGui:IsA("GuiObject") then
			top = math.max(0, inset.Y - parentGui.AbsolutePosition.Y)
		end
		safePad.PaddingTop = UDim.new(0, 6 + top)
		local headerTotal = if wide then HEADER_H else HEADER_H + TABS_H
		body.Position = UDim2.fromOffset(0, headerTotal + 4)
		body.Size = UDim2.new(1, 0, 1, -(headerTotal + 4))
		buildHeader()
	end

	-- Body ------------------------------------------------------------------

	local function clearBody()
		rebuilding = true
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
		body:ClearAllChildren()
		refreshBook = nil
		rebuilding = false
	end

	local function message(text: string)
		Kit.label(text, "BodyBold", 20, {
			Name = "Message",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.45),
			Size = UDim2.fromScale(0.8, 0.2),
			TextColor3 = Theme.Color.TextDim,
			Parent = body,
		})
	end

	local function chipRow(
		parent: Instance,
		props: { [string]: any },
		current: Types.PlayType?,
		onPick: (Types.PlayType?) -> ()
	): Frame
		local row = frame(props, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 5),
				VerticalAlignment = Enum.VerticalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local options: { string } = { "All", "Deep", "Medium", "Short", "Run" }
		for i, option in options do
			local playType: Types.PlayType? = if option == "All" then nil else option :: Types.PlayType
			local active = playType == current
			local color = if playType then Theme.PlayTypeColor[playType] else Theme.Color.Accent
			local chip = Kit.new("TextButton", {
				Name = if playType then playType else "All",
				LayoutOrder = i,
				Size = UDim2.new(0.2, -4, 1, 0),
				AutoButtonColor = false,
				BackgroundColor3 = if active then color else Theme.Color.Raised,
				Text = if playType then TYPE_CHIP[playType] else "ALL",
				FontFace = Theme.Font.Heading,
				TextColor3 = if active then PlayCard.inkOn(color) else Theme.Color.TextDim,
				TextScaled = true,
				BorderSizePixel = 0,
			}, {
				roundAll(),
				Kit.new("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9 }),
				Kit.new("UIPadding", {
					PaddingTop = UDim.new(0.27, 0),
					PaddingBottom = UDim.new(0.27, 0),
					PaddingLeft = UDim.new(0.06, 0),
					PaddingRight = UDim.new(0.06, 0),
				}),
			}) :: TextButton
			if not active then
				Kit.stroke(color, 1.5, 0.55).Parent = chip
			end
			Kit.pressable(chip, 0.92)
			chip.Activated:Connect(function()
				onPick(playType)
			end)
			chip.Parent = row
		end
		row.Parent = parent
		return row
	end

	-- Detail sheet (Collection and Playbook) -----------------------------------

	-- The Mastery panel: tier track, current task, boosts, trait, Film Study
	-- and finish. Built into a vertical list (`list`) with fixed heights.
	local function masteryPanel(list: Instance, def: Types.PlayDef, owned: Types.OwnedPlay, order: number)
		local tier = Mastery.tierOf(owned)
		local panel = frame({
			Name = "Mastery",
			LayoutOrder = order,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.Color.Raised,
			Parent = list,
		}, {
			Kit.corner(Theme.Radius.Button),
			Kit.stroke(
				if tier > 0 then PlayCard.tierPalette(tier, owned.finish)[2] else Theme.Color.Divider,
				1.5,
				if tier > 0 then 0.25 else 0
			),
			pad(10),
			Kit.new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		})
		local n = 0
		local function nextOrder(): number
			n += 1
			return n
		end
		local function line(
			text: string,
			style: Kit.LabelStyle,
			size: number,
			height: number,
			color: Color3?
		): TextLabel
			local l = Kit.label(text, style, size, {
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, height),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Center,
				TextColor3 = color or Theme.Color.Text,
				Parent = panel,
			})
			local constraint = l:FindFirstChildOfClass("UITextSizeConstraint")
			if constraint then
				constraint.MinTextSize = 9
			end
			return l
		end

		-- title row
		local titleRow =
			frame({ Name = "Title", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 24), Parent = panel })
		Kit.label("PLAY MASTERY", "Display", 18, {
			Size = UDim2.fromScale(0.55, 1),
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = titleRow,
		})
		local tierDef = Mastery.tierDef(tier)
		local tierPill = frame({
			Name = "TierPill",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.new(0.42, 0, 1, 0),
			BackgroundColor3 = if tier > 0 then Theme.Color.White else Theme.Color.Panel,
			Parent = titleRow,
		}, { roundAll() })
		if tier > 0 then
			Kit.new(
				"UIGradient",
				{ Color = PlayCard.tierSequence(tier, owned.finish), Rotation = 0, Parent = tierPill }
			)
		else
			Kit.stroke(Theme.Color.Divider, 1).Parent = tierPill
		end
		Kit.label(if tierDef then string.upper(tierDef.name) else "UNRANKED", "Heading", 14, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.86, 0.66),
			TextColor3 = if tier > 0 then PlayCard.tierInk(tier, owned.finish) else Theme.Color.TextDim,
			Parent = tierPill,
		})
		line("Plays level up by being used in real games, never with coins.", "BodyBold", 14, 18, Theme.Color.TextDim)

		-- the 5-step tier track
		local track =
			frame({ Name = "Track", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 50), Parent = panel })
		frame({
			Name = "Rail",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0.1, 0, 0, 15),
			Size = UDim2.new(0.8, 0, 0, 3),
			BackgroundColor3 = Theme.Color.Divider,
			Parent = track,
		}, { roundAll() })
		if tier > 1 then
			frame({
				Name = "RailFill",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0.1, 0, 0, 15),
				Size = UDim2.new(0.8 * (math.min(tier, 5) - 1) / 4, 0, 0, 3),
				BackgroundColor3 = Theme.Color.White,
				Parent = track,
			}, {
				roundAll(),
				Kit.new("UIGradient", { Color = PlayCard.tierSequence(tier, owned.finish), Rotation = 0 }),
			})
		end
		for i = 1, Mastery.MAX_TIER do
			local x = 0.1 + 0.8 * (i - 1) / 4
			local earned = i <= tier
			local isNext = i == tier + 1
			local node = frame({
				Name = `Node{i}`,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(x, 0, 0, 15),
				Size = UDim2.fromOffset(if isNext then 20 else 18, if isNext then 20 else 18),
				Rotation = 45,
				BackgroundColor3 = if earned then Theme.Color.White else Theme.Color.Panel,
				Parent = track,
			}, { Kit.corner(4) })
			if earned then
				Kit.new("UIGradient", { Color = PlayCard.tierSequence(i, owned.finish), Rotation = 45, Parent = node })
				Kit.stroke(Theme.Color.White, 1.5, 0.3).Parent = node
			else
				local ring =
					Kit.stroke(if isNext then Theme.Color.Accent else Theme.Color.Divider, if isNext then 2 else 1.5)
				ring.Parent = node
				if isNext then
					loop(ring, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
						Transparency = 0.7,
					})
				end
			end
			local name = (Mastery.tierDef(i) :: Mastery.TierDef).name
			local tag = Kit.label(string.upper(name), "Heading", 10, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(x, 0, 0, 30),
				Size = UDim2.new(0.22, 0, 0, 14),
				TextColor3 = if earned
					then Theme.Color.Text
					elseif isNext then Theme.Color.Accent
					else Theme.Color.TextDim,
				Parent = track,
			})
			local constraint = tag:FindFirstChildOfClass("UITextSizeConstraint")
			if constraint then
				constraint.MinTextSize = 7
			end
		end

		-- the current task and its progress
		local nextTask = Mastery.nextTask(def.type, owned)
		if nextTask then
			local nextDef = Mastery.tierDef(tier + 1) :: Mastery.TierDef
			line(`NEXT: {string.upper(nextDef.name)}`, "Heading", 13, 16, Theme.Color.Accent)
			line(nextTask.text, "BodyBold", 18, 24)
			local progress = math.max(0, owned.progress or 0)
			local target = math.max(1, nextTask.target)
			local barRow =
				frame({ Name = "Progress", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 16), Parent = panel })
			local bar = frame({
				Name = "Bar",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.new(1, -70, 0, 10),
				BackgroundColor3 = Theme.Color.Divider,
				Parent = barRow,
			}, { roundAll() })
			local fill = frame({
				Name = "Fill",
				Size = UDim2.fromScale(0, 1),
				BackgroundColor3 = Theme.Color.White,
				Parent = bar,
			}, {
				roundAll(),
				Kit.new("UIGradient", { Color = PlayCard.tierSequence(tier + 1, owned.finish), Rotation = 0 }),
			})
			local fraction = math.clamp(progress / target, 0, 1)
			Kit.tween(fill, Theme.Motion.Reveal, { Size = UDim2.fromScale(math.max(fraction, 0.03), 1) })
			Kit.label(`{math.min(progress, target)} / {target}`, "Heading", 14, {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.fromScale(1, 0.5),
				Size = UDim2.new(0, 64, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Right,
				Parent = barRow,
			})
			local nextBoost = Mastery.BOOSTS[def.type][tier + 1]
			local trait = Mastery.TRAITS[def.type]
			if nextBoost then
				line(`Unlocks {nextBoost.label}`, "Body", 14, 18, Theme.Color.TextDim)
			elseif trait then
				line(`Unlocks the {trait.name} trait`, "Body", 14, 18, Theme.Color.TextDim)
			end
		else
			line("FULLY MASTERED", "Heading", 15, 18, Theme.Color.Field)
			line("Every tier earned. Duplicates now roll cosmetic finishes.", "Body", 14, 18, Theme.Color.TextDim)
		end

		-- Film Study tokens
		local film = owned.filmStudy or 0
		if film > 0 then
			local row = frame({
				Name = "FilmStudy",
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, 40),
				BackgroundColor3 = Theme.Color.Accent:Lerp(Theme.Color.Background, 0.82),
				Parent = panel,
			}, { Kit.corner(8), Kit.stroke(Theme.Color.Accent, 1, 0.5) })
			-- a little film strip
			local strip = frame({
				Name = "Strip",
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 8, 0.5, 0),
				Size = UDim2.fromOffset(26, 22),
				BackgroundColor3 = Theme.Color.Accent,
				Parent = row,
			}, { Kit.corner(3) })
			for k = 0, 2 do
				for _, y in { 0.12, 0.72 } do
					frame({
						AnchorPoint = Vector2.new(0.5, 0),
						Position = UDim2.fromScale(0.2 + k * 0.3, y),
						Size = UDim2.fromScale(0.16, 0.16),
						BackgroundColor3 = Theme.Color.Background,
						Parent = strip,
					})
				end
			end
			Kit.label(`FILM STUDY ×{film}`, "Heading", 14, {
				Position = UDim2.new(0, 42, 0.08, 0),
				Size = UDim2.new(1, -50, 0.44, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.Accent,
				Parent = row,
			})
			Kit.label("Next game with this play counts double", "BodyBold", 13, {
				Position = UDim2.new(0, 42, 0.52, 0),
				Size = UDim2.new(1, -50, 0.4, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.Text,
				Parent = row,
			})
		end

		-- boosts earned
		local boosts = Mastery.boostsFor(def.type, owned)
		local pct = math.floor(Mastery.totalBoost(owned) * 100 + 0.5)
		line(
			`BOOSTS  ·  +{pct}% OF +{math.floor(Mastery.MAX_BOOST * 100 + 0.5)}% MAX`,
			"Heading",
			13,
			16,
			Theme.Color.TextDim
		)
		if #boosts == 0 then
			line("None yet. Finish the task above for the first one.", "Body", 14, 18, Theme.Color.TextDim)
		end
		for i = 1, #boosts do
			local boost = Mastery.BOOSTS[def.type][i]
			local row =
				frame({ Name = "Boost", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 20), Parent = panel })
			local dot = frame({
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 2, 0.5, 0),
				Size = UDim2.fromOffset(10, 10),
				Rotation = 45,
				BackgroundColor3 = Theme.Color.White,
				Parent = row,
			}, { Kit.new("UIGradient", { Color = PlayCard.tierSequence(i, owned.finish), Rotation = 45 }) })
			dot.Name = "Dot"
			Kit.label(boost.label, "BodyBold", 15, {
				Position = UDim2.new(0, 20, 0, 0),
				Size = UDim2.new(1, -20, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.Field:Lerp(Theme.Color.White, 0.3),
				Parent = row,
			})
		end

		-- the signature trait
		local trait = Mastery.TRAITS[def.type]
		if trait then
			local has = tier >= Mastery.MAX_TIER
			local box = frame({
				Name = "Trait",
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, 46),
				BackgroundColor3 = Theme.Color.Panel,
				Parent = panel,
			}, { Kit.corner(8) })
			local boxStroke = Kit.stroke(Theme.Color.White, 1.5, if has then 0 else 0.6)
			Kit.new("UIGradient", { Color = PlayCard.tierSequence(5, owned.finish), Parent = boxStroke })
			boxStroke.Parent = box
			local gem = frame({
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0, 22, 0.5, 0),
				Size = UDim2.fromOffset(18, 18),
				Rotation = 45,
				BackgroundColor3 = if has then Theme.Color.White else Theme.Color.Divider,
				Parent = box,
			}, { Kit.corner(3) })
			if has then
				Kit.new("UIGradient", { Color = PlayCard.tierSequence(5, owned.finish), Rotation = 45, Parent = gem })
			end
			Kit.label(
				if has then `TRAIT: {string.upper(trait.name)}` else `LAB LEGEND TRAIT: {string.upper(trait.name)}`,
				"Heading",
				14,
				{
					Position = UDim2.new(0, 42, 0.06, 0),
					Size = UDim2.new(1, -50, 0.44, 0),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = if has then Theme.Color.Text else Theme.Color.TextDim,
					Parent = box,
				}
			)
			Kit.label(trait.description, "Body", 13, {
				Position = UDim2.new(0, 42, 0.5, 0),
				Size = UDim2.new(1, -50, 0.44, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = box,
			})
		end

		-- cosmetic finish
		if owned.finish then
			local row =
				frame({ Name = "Finish", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 24), Parent = panel })
			Kit.label("FINISH", "Heading", 13, {
				Size = UDim2.new(0, 60, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = row,
			})
			local chip = frame({
				Position = UDim2.new(0, 64, 0, 0),
				Size = UDim2.new(0.5, 0, 1, 0),
				BackgroundColor3 = Theme.Color.White,
				Parent = row,
			}, {
				roundAll(),
				Kit.new("UIGradient", { Color = PlayCard.tierSequence(5, owned.finish), Rotation = 0 }),
			})
			Kit.label(string.upper(owned.finish), "Heading", 13, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.86, 0.66),
				TextColor3 = PlayCard.tierInk(5, owned.finish),
				Parent = chip,
			})
		end
	end

	local function openDetail(def: Types.PlayDef)
		local existing = root:FindFirstChild("Detail")
		if existing then
			existing:Destroy()
		end
		local owned = if profile then profile.plays[def.id] else nil
		local layer = frame({ Name = "Detail", Size = UDim2.fromScale(1, 1), ZIndex = 50, Parent = root })
		local shade = Kit.new("TextButton", {
			Name = "Shade",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 1,
			AutoButtonColor = false,
			Text = "",
			Parent = layer,
		}) :: TextButton
		Kit.tween(shade, Theme.Motion.PanelIn, { BackgroundTransparency = 0.35 })
		shade.Activated:Connect(function()
			layer:Destroy()
		end)

		local panel = Kit.panel({
			Name = "Sheet",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.53),
			Size = if wide then UDim2.fromScale(0.8, 0.88) else UDim2.fromScale(0.94, 0.8),
			ZIndex = 2,
			Parent = layer,
		})
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(900, 600), Parent = panel })
		pad(14).Parent = panel
		local scale = Kit.new("UIScale", { Scale = 0.9, Parent = panel }) :: UIScale
		Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })

		local cardHolder = frame({
			Name = "CardHolder",
			Size = if wide then UDim2.fromScale(0.38, 1) else UDim2.fromScale(1, 0.42),
			Parent = panel,
		})
		local card = PlayCard.new(def, owned, {
			state = if owned then "Normal" else "Locked",
			showLevel = true,
			showcase = true,
		})
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.fromScale(if wide then 0.9 else 1, if wide then 1 else 0.94)
		card.Parent = cardHolder

		local info = scroller({
			Name = "Info",
			Position = if wide then UDim2.fromScale(0.41, 0) else UDim2.fromScale(0, 0.44),
			Size = if wide then UDim2.fromScale(0.59, 1) else UDim2.fromScale(1, 0.56),
			ScrollBarThickness = 3,
			Parent = panel,
		})
		Kit.new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8), Parent = info })
		Kit.new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = info })

		local rarityColor: Color3 = Rarity.COLOR[def.rarity]
		-- name and close
		local top = frame({ Name = "Top", LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 44), Parent = info })
		Kit.label(def.name, "Display", 32, {
			Name = "Name",
			Size = UDim2.new(1, -104, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = top,
		})
		local close = Kit.button("CLOSE", "Secondary", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(96, 44),
			Parent = top,
		})
		close.Activated:Connect(function()
			layer:Destroy()
		end)
		-- tags
		local tags = frame({
			Name = "Tags",
			LayoutOrder = 2,
			Size = UDim2.new(1, 0, 0, 28),
			Parent = info,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local function tag(text: string, color: Color3, order: number, sequence: ColorSequence?)
			local t = frame({
				Name = "Tag",
				LayoutOrder = order,
				Size = UDim2.fromScale(0.31, 1),
				BackgroundColor3 = if sequence then Theme.Color.White else color,
				Parent = tags,
			}, { roundAll() })
			if sequence then
				Kit.new("UIGradient", { Color = sequence, Rotation = 0, Parent = t })
			end
			Kit.label(text, "Heading", 14, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.86, 0.66),
				TextColor3 = PlayCard.inkOn(color),
				Parent = t,
			})
		end
		tag(string.upper(Plays.TYPE_LABEL[def.type]), Theme.PlayTypeColor[def.type], 1)
		tag(string.upper(def.rarity), rarityColor, 2)
		local tier = Mastery.tierOf(owned)
		local tierDef = Mastery.tierDef(tier)
		if owned and tierDef then
			tag(
				string.upper(tierDef.name),
				PlayCard.tierPalette(tier, owned.finish)[2],
				3,
				PlayCard.tierSequence(tier, owned.finish)
			)
		end
		Kit.label(def.formation, "BodyBold", 17, {
			Name = "Formation",
			LayoutOrder = 3,
			Size = UDim2.new(1, 0, 0, 20),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			Parent = info,
		})
		Kit.label(def.blurb, "Body", 17, {
			Name = "Blurb",
			LayoutOrder = 4,
			Size = UDim2.new(1, 0, 0, 40),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = info,
		})

		local statusText: string
		local statusColor: Color3
		if owned then
			if table.find(draft, def.id) then
				statusText = "In your Playbook."
				statusColor = Theme.Color.Field
			else
				statusText = "Not in your Playbook. Add it from the Playbook tab."
				statusColor = Theme.Color.TextDim
			end
			if owned.count > 1 then
				statusText ..= `  You've pulled it {owned.count} times.`
			end
		elseif def.signature then
			statusText = "Signature play. Earn all 18 stars in its Legend's chapter to get it."
			statusColor = Theme.Color.Accent
		else
			statusText = `Not owned yet. Open packs for a chance at this {def.rarity} play.`
			statusColor = Theme.Color.TextDim
		end
		Kit.label(statusText, "BodyBold", 15, {
			Name = "Status",
			LayoutOrder = 5,
			Size = UDim2.new(1, 0, 0, 34),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = statusColor,
			Parent = info,
		})
		if owned then
			masteryPanel(info, def, owned, 6)
		end
	end

	-- Playbook tab ----------------------------------------------------------

	local function buildPlaybook(p: Types.Profile)
		local bookPanel = Kit.panel({
			Name = "Book",
			Size = if wide then UDim2.new(0.56, -GAP / 2, 1, 0) else UDim2.new(1, 0, 0.5, -GAP / 2),
			Parent = body,
		})
		pad(10).Parent = bookPanel
		local collPanel = Kit.panel({
			Name = "Owned",
			Position = if wide then UDim2.new(0.56, GAP / 2, 0, 0) else UDim2.new(0, 0, 0.5, GAP / 2),
			Size = if wide then UDim2.new(0.44, -GAP / 2, 1, 0) else UDim2.new(1, 0, 0.5, -GAP / 2),
			Parent = body,
		})
		pad(10).Parent = collPanel

		-- Top row: title + count, Reset and Save
		local top = frame({ Name = "Top", Size = UDim2.new(1, 0, 0, 44), Parent = bookPanel })
		local titleLabel = Kit.label("PLAYBOOK", "Display", 24, {
			Name = "Title",
			Size = UDim2.new(1, -196, 1, -6),
			Position = UDim2.fromOffset(0, 3),
			TextXAlignment = Enum.TextXAlignment.Left,
			RichText = true,
			Parent = top,
		})
		local resetButton = Kit.button("RESET", "Ghost", {
			Name = "Reset",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -112, 0.5, 0),
			Size = UDim2.fromOffset(78, 44),
			Parent = top,
		})
		local saveButton = Kit.button("SAVE", "Primary", {
			Name = "Save",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(106, 44),
			Parent = top,
		})
		local statusLabel = Kit.label("", "BodyBold", 15, {
			Name = "Status",
			Position = UDim2.fromOffset(0, 46),
			Size = UDim2.new(1, 0, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = bookPanel,
		})
		local statusConstraint = statusLabel:FindFirstChildOfClass("UITextSizeConstraint")
		if statusConstraint then
			statusConstraint.MinTextSize = 10
		end

		-- Balance meter
		local meter = frame({
			Name = "Meter",
			Position = UDim2.fromOffset(0, 68),
			Size = UDim2.new(1, 0, 0, 8),
			BackgroundColor3 = Theme.Color.Divider,
			ClipsDescendants = true,
			Parent = bookPanel,
		}, {
			roundAll(),
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		local segments: { [Types.PlayType]: Frame } = {}
		for i, playType in Plays.TYPE_ORDER do
			segments[playType] = frame({
				Name = playType,
				LayoutOrder = i,
				Size = UDim2.fromScale(0, 1),
				BackgroundColor3 = Theme.Color.White,
				Parent = meter,
			}, {
				Kit.gradient(Theme.PlayTypeColor[playType], Theme.PlayTypeColor[playType]:Lerp(Theme.Color.Black, 0.3)),
			})
		end

		local rowLoops: { Tween } = {}
		local rowsHolder = frame({
			Name = "Rows",
			Position = UDim2.fromOffset(0, 84),
			Size = UDim2.new(1, 0, 1, -84),
			Parent = bookPanel,
		}, {
			Kit.new("UIListLayout", {
				Padding = UDim.new(0, 5),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})

		-- Owned collection on the side
		local cards: { [string]: Frame } = {}
		local function rebuildOwned()
			for _, child in collPanel:GetChildren() do
				if
					not child:IsA("UIPadding")
					and not child:IsA("UICorner")
					and not child:IsA("UIStroke")
					and not child:IsA("UIGradient")
				then
					child:Destroy()
				end
			end
			table.clear(cards)
			chipRow(collPanel, { Name = "Filters", Size = UDim2.new(1, 0, 0, 44) }, bookFilter, function(t)
				bookFilter = t
				rebuildOwned()
			end)
			local grid = scroller({
				Name = "Grid",
				Position = UDim2.fromOffset(0, 52),
				Size = UDim2.new(1, 0, 1, -52),
				Parent = collPanel,
			})
			Kit.new("UIPadding", {
				PaddingTop = UDim.new(0, 14),
				PaddingLeft = UDim.new(0, 4),
				PaddingRight = UDim.new(0, 4),
				PaddingBottom = UDim.new(0, 8),
				Parent = grid,
			})
			local layoutObj = Kit.new("UIGridLayout", {
				SortOrder = Enum.SortOrder.LayoutOrder,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Parent = grid,
			}) :: UIGridLayout
			fitGrid(grid, layoutObj, 100, Theme.CardAspect, 8)

			local list: { Types.PlayDef } = {}
			for id in p.plays do
				local def = Plays.get(id)
				if def and (bookFilter == nil or def.type == bookFilter) then
					table.insert(list, def)
				end
			end
			sortPlays(list, "Type")
			if #list == 0 then
				Kit.label(
					if bookFilter
						then `No {Plays.TYPE_LABEL[bookFilter]} plays yet. Open packs to find more.`
						else "No plays yet. Open your packs!",
					"BodyBold",
					16,
					{
						Size = UDim2.fromScale(1, 0.3),
						Position = UDim2.fromScale(0, 0.3),
						TextColor3 = Theme.Color.TextDim,
						Parent = collPanel,
					}
				)
			end
			for i, def in list do
				local selected = table.find(draft, def.id) ~= nil
				local card = PlayCard.new(def, p.plays[def.id], {
					state = if selected then "Selected" else "Normal",
					showLevel = true,
				})
				card.LayoutOrder = i
				card.Parent = grid
				cards[def.id] = card
				local hit = PlayCard.button(card)
				-- "i" opens the detail sheet (Mastery) without toggling the card.
				-- The dot stays 26 px, but the tap area is 44 px so it is easy to
				-- hit on a phone.
				local infoButton = Kit.new("TextButton", {
					Name = "Info",
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0, 10, 0, 10),
					Size = UDim2.fromOffset(44, 44),
					AutoButtonColor = false,
					BackgroundTransparency = 1,
					Text = "",
					ZIndex = 62,
					Parent = card,
				}, {
					Kit.new("TextLabel", {
						Name = "Dot",
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(0.5, 0.5),
						Size = UDim2.fromOffset(26, 26),
						BackgroundColor3 = Theme.Color.Background,
						BackgroundTransparency = 0.1,
						Text = "i",
						FontFace = Theme.Font.Display,
						TextColor3 = Theme.Color.Text,
						TextSize = 16,
						ZIndex = 62,
					}, { roundAll(), Kit.stroke(Theme.Color.White, 1.5, 0.35) }),
				}) :: TextButton
				Kit.pressable(infoButton, 0.85)
				infoButton.Activated:Connect(function()
					openDetail(def)
				end)
				hit.Activated:Connect(function()
					local index = table.find(draft, def.id)
					local label = Plays.TYPE_LABEL[def.type]
					if index then
						table.remove(draft, index)
						statusOverride =
							{ text = `Removed {def.name}.`, color = Theme.Color.TextDim, untilTime = os.clock() + 2 }
					else
						local counts = PlaybookRules.counts(draft)
						if counts[def.type] >= PlaybookRules.MAXIMUM[def.type] then
							statusOverride = {
								text = `{label} slots are full (max {PlaybookRules.MAXIMUM[def.type]}). Tap one to take it out.`,
								color = Theme.Color.Danger,
								untilTime = os.clock() + 3,
							}
							if refreshBook then
								refreshBook()
							end
							return
						elseif #draft >= PlaybookRules.MAX_SIZE then
							statusOverride = {
								text = `Your playbook is full ({PlaybookRules.MAX_SIZE} plays). Take one out first.`,
								color = Theme.Color.Danger,
								untilTime = os.clock() + 3,
							}
							if refreshBook then
								refreshBook()
							end
							return
						end
						table.insert(draft, def.id)
						statusOverride =
							{ text = `Added {def.name}.`, color = Theme.Color.Field, untilTime = os.clock() + 2 }
					end
					draftDirty = not sameSet(draft, p.playbook)
					if refreshBook then
						refreshBook()
					end
				end)
			end
			remember(grid, "playbookOwned" .. tostring(bookFilter))
		end

		local function tileWidth(scroll: ScrollingFrame, tiles: { GuiObject })
			local function apply()
				local h = scroll.AbsoluteSize.Y
				if h < 4 then
					return
				end
				for _, tile in tiles do
					tile.Size = UDim2.new(0, math.floor(h * 2.55), 1, -4)
				end
			end
			scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(apply)
			apply()
		end

		local function slotTile(parent: Instance, order: number): TextButton
			local tile = Kit.new("TextButton", {
				Name = "Slot",
				LayoutOrder = order,
				Size = UDim2.new(0, 110, 1, -4),
				AutoButtonColor = false,
				BackgroundColor3 = Theme.Color.Raised,
				BorderSizePixel = 0,
				Text = "",
				Parent = parent,
			}, {
				Kit.corner(Theme.Radius.Button),
			}) :: TextButton
			Kit.pressable(tile, 0.94)
			return tile
		end

		local function buildRow(playType: Types.PlayType, order: number)
			local count = 0
			local inRow: { Types.PlayDef } = {}
			for _, id in draft do
				local def = Plays.get(id)
				if def and def.type == playType then
					count += 1
					table.insert(inRow, def)
				end
			end
			sortPlays(inRow, "Rarity")
			local minimum = PlaybookRules.MINIMUM[playType]
			local maximum = PlaybookRules.MAXIMUM[playType]
			local color: Color3 = Theme.PlayTypeColor[playType]

			local row = frame({
				Name = playType,
				LayoutOrder = order,
				Size = UDim2.new(1, 0, 0.25, -4),
				Parent = rowsHolder,
			})
			-- label block
			local block = frame({
				Name = "Label",
				Size = UDim2.new(0, 88, 1, 0),
				BackgroundColor3 = Theme.Color.Raised,
				Parent = row,
			}, { Kit.corner(Theme.Radius.Button) })
			frame({
				Name = "Stripe",
				Position = UDim2.new(0, 0, 0.15, 0),
				Size = UDim2.new(0, 4, 0.7, 0),
				BackgroundColor3 = color,
				Parent = block,
			}, { roundAll() })
			Kit.label(TYPE_CHIP[playType], "Heading", 18, {
				Name = "Type",
				Position = UDim2.new(0, 12, 0.08, 0),
				Size = UDim2.new(1, -16, 0.5, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = color,
				Parent = block,
			})
			local under = count < minimum
			local countLabel = Kit.label(
				if under then `{count} / {minimum} NEEDED` else `{count}  ·  MAX {maximum}`,
				"BodyBold",
				13,
				{
					Name = "Count",
					Position = UDim2.new(0, 12, 0.56, 0),
					Size = UDim2.new(1, -16, 0.34, 0),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = if under then Theme.Color.Danger else Theme.Color.TextDim,
					Parent = block,
				}
			)
			local countConstraint = countLabel:FindFirstChildOfClass("UITextSizeConstraint")
			if countConstraint then
				countConstraint.MinTextSize = 8
			end

			local lane = scroller({
				Name = "Lane",
				Position = UDim2.fromOffset(94, 0),
				Size = UDim2.new(1, -94, 1, 0),
				ScrollBarThickness = 0,
				AutomaticCanvasSize = Enum.AutomaticSize.X,
				ScrollingDirection = Enum.ScrollingDirection.X,
				Parent = row,
			})
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 6),
				VerticalAlignment = Enum.VerticalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Parent = lane,
			})
			local tiles: { GuiObject } = {}

			for i, def in inRow do
				local rarityColor: Color3 = Rarity.COLOR[def.rarity]
				local tile = slotTile(lane, i)
				Kit.gradient(Theme.Color.White, Color3.fromRGB(205, 205, 205)).Parent = tile
				Kit.stroke(rarityColor, 1.5, 0.35).Parent = tile
				frame({
					Name = "Rarity",
					Position = UDim2.new(0, 5, 0.18, 0),
					Size = UDim2.new(0, 4, 0.64, 0),
					BackgroundColor3 = rarityColor,
					Parent = tile,
				}, { roundAll() })
				Kit.label(def.name, "BodyBold", 16, {
					Name = "Name",
					Position = UDim2.new(0, 15, 0.1, 0),
					Size = UDim2.new(1, -38, 0.5, 0),
					TextXAlignment = Enum.TextXAlignment.Left,
					Parent = tile,
				})
				local owned = p.plays[def.id]
				local slotTier = Mastery.tierDef(Mastery.tierOf(owned))
				local sub = string.upper(def.rarity)
				if slotTier then
					sub ..= `  ·  {string.upper(slotTier.name)}`
				end
				Kit.label(sub, "Heading", 11, {
					Name = "Sub",
					Position = UDim2.new(0, 15, 0.6, 0),
					Size = UDim2.new(1, -38, 0.3, 0),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = rarityColor,
					Parent = tile,
				})
				for _, angle in { 45, -45 } do
					frame({
						Name = "X",
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.new(1, -14, 0.5, 0),
						Size = UDim2.fromOffset(11, 2),
						Rotation = angle,
						BackgroundColor3 = Theme.Color.TextDim,
						Parent = tile,
					}, { roundAll() })
				end
				tile.Activated:Connect(function()
					local index = table.find(draft, def.id)
					if index then
						table.remove(draft, index)
						draftDirty = not sameSet(draft, p.playbook)
						statusOverride =
							{ text = `Removed {def.name}.`, color = Theme.Color.TextDim, untilTime = os.clock() + 2 }
						if refreshBook then
							refreshBook()
						end
					end
				end)
				table.insert(tiles, tile)
			end

			-- Missing required slots glow and say what's needed
			for i = count + 1, math.max(minimum, count) do
				local tile = slotTile(lane, 100 + i)
				tile.BackgroundColor3 = color:Lerp(Theme.Color.Panel, 0.86)
				local glow = Kit.stroke(color, 2, 0)
				glow.Parent = tile
				local pulse = TweenService:Create(
					glow,
					TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
					{ Transparency = 0.75 }
				)
				pulse:Play()
				table.insert(rowLoops, pulse)
				table.insert(loops, pulse)
				Kit.label(`+ ADD {TYPE_CHIP[playType]}`, "Heading", 15, {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.84, 0.5),
					TextColor3 = color,
					Parent = tile,
				})
				tile.Activated:Connect(function()
					bookFilter = playType
					statusOverride = {
						text = `Pick a {Plays.TYPE_LABEL[playType]} play from your collection.`,
						color = color,
						untilTime = os.clock() + 3,
					}
					rebuildOwned()
					if refreshBook then
						refreshBook()
					end
				end)
				table.insert(tiles, tile)
			end
			-- One open optional slot while there's room
			if count >= minimum and count < maximum and #draft < PlaybookRules.MAX_SIZE then
				local tile = slotTile(lane, 200)
				tile.BackgroundColor3 = Theme.Color.Panel
				Kit.stroke(Theme.Color.Divider, 1.5, 0.1).Parent = tile
				Kit.label("+", "Display", 26, {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.5, 0.6),
					TextColor3 = Theme.Color.TextDim,
					Parent = tile,
				})
				tile.Activated:Connect(function()
					bookFilter = playType
					rebuildOwned()
				end)
				table.insert(tiles, tile)
			end
			tileWidth(lane, tiles)
		end

		local function refresh()
			local check = PlaybookRules.check(draft, p.plays)
			-- rows
			for _, pulse in rowLoops do
				pulse:Cancel()
				local index = table.find(loops, pulse)
				if index then
					table.remove(loops, index)
				end
			end
			table.clear(rowLoops)
			for _, child in rowsHolder:GetChildren() do
				if child:IsA("Frame") then
					child:Destroy()
				end
			end
			for i, playType in Plays.TYPE_ORDER do
				buildRow(playType, i)
			end
			-- meter
			local total = #draft
			for _, playType in Plays.TYPE_ORDER do
				local share = if total > 0 then check.counts[playType] / total else 0
				Kit.tween(segments[playType], Theme.Motion.Reveal, { Size = UDim2.fromScale(share, 1) })
			end
			-- title, buttons, status
			titleLabel.Text =
				`PLAYBOOK  <font color="#{Theme.Color.TextDim:ToHex()}">{total}/{PlaybookRules.MAX_SIZE}</font>`
			Kit.setEnabled(resetButton, draftDirty and not saving)
			Kit.setEnabled(saveButton, check.ok and draftDirty and not saving)
			saveButton.Text = if saving then "SAVING…" elseif draftDirty then "SAVE" else "SAVED"

			local override = statusOverride
			if override and os.clock() < override.untilTime then
				statusLabel.Text = override.text
				statusLabel.TextColor3 = override.color
				task.delay(override.untilTime - os.clock() + 0.05, function()
					if alive and statusLabel.Parent and statusOverride == override and refreshBook then
						refreshBook()
					end
				end)
			elseif not check.ok then
				statusLabel.Text = check.problems[1] or "This playbook isn't ready yet."
				statusLabel.TextColor3 = Theme.Color.Accent
			elseif draftDirty then
				statusLabel.Text = "Looks balanced! Save it to use it from your next game."
				statusLabel.TextColor3 = Theme.Color.Field
			else
				statusLabel.Text = "This is your playbook. Changes apply from your next game."
				statusLabel.TextColor3 = Theme.Color.TextDim
			end

			for id, card in cards do
				local selected = table.find(draft, id) ~= nil
				local want = if selected then "Selected" else "Normal"
				if PlayCard.getState(card) ~= want then
					PlayCard.setState(card, want)
				end
			end
		end

		resetButton.Activated:Connect(function()
			if not resetButton.Active then
				return
			end
			local current = profile
			if current then
				draft = copy(current.playbook)
			end
			draftDirty = false
			statusOverride =
				{ text = "Back to your saved playbook.", color = Theme.Color.TextDim, untilTime = os.clock() + 2 }
			refresh()
		end)

		saveButton.Activated:Connect(function()
			if not saveButton.Active or saving then
				return
			end
			saving = true
			refresh()
			local toSave = copy(draft)
			task.spawn(function()
				local result = ClientState.savePlaybook(toSave)
				if not alive then
					return
				end
				saving = false
				if result and result.ok then
					draftDirty = false
					statusOverride = {
						text = "Playbook saved! You'll run it from your next game.",
						color = Theme.Color.Field,
						untilTime = os.clock() + 4,
					}
					if saveButton.Parent then
						Kit.pop(saveButton)
					end
				else
					local problems = if result and result.problems then result.problems else {}
					local text = if #problems > 0
						then table.concat(problems, " ")
						else ((result :: any) and (result :: any).error or "Couldn't save. Try again.")
					statusOverride = { text = text, color = Theme.Color.Danger, untilTime = os.clock() + 5 }
				end
				if refreshBook then
					refreshBook()
				end
			end)
		end)

		rebuildOwned()
		refreshBook = refresh
		refresh()
	end

	-- Collection tab --------------------------------------------------------

	local function buildCollection(p: Types.Profile)
		local panel = Kit.panel({ Name = "Collection", Size = UDim2.fromScale(1, 1), Parent = body })
		pad(10).Parent = panel
		local top = frame({ Name = "Top", Size = UDim2.new(1, 0, 0, 44), Parent = panel })
		chipRow(
			top,
			{ Name = "Filters", Size = UDim2.fromScale(if wide then 0.5 else 0.6, 1) },
			collectionFilter,
			function(t)
				collectionFilter = t
				clearBody()
				buildCollection(p)
			end
		)
		local sortButton = Kit.button(if sortMode == "Rarity" then "SORT: RARITY" else "SORT: TYPE", "Secondary", {
			Name = "Sort",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(if wide then 0.5 else 0.6, 8, 0.5, 0),
			Size = UDim2.new(if wide then 0.2 else 0.24, 0, 0, 44),
			Parent = top,
		})
		sortButton.Activated:Connect(function()
			sortMode = if sortMode == "Rarity" then "Type" else "Rarity"
			clearBody()
			buildCollection(p)
		end)

		local ownedList: { Types.PlayDef } = {}
		local lockedList: { Types.PlayDef } = {}
		local ownedCount = 0
		for _, def in Plays.LIST do
			local owns = p.plays[def.id] ~= nil
			if owns then
				ownedCount += 1
			end
			if collectionFilter == nil or def.type == collectionFilter then
				table.insert(if owns then ownedList else lockedList, def)
			end
		end
		Kit.label(`{ownedCount} / {#Plays.LIST}`, "Display", 22, {
			Name = "Progress",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.new(if wide then 0.28 else 0.15, -8, 0.62, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Theme.Color.Accent,
			Parent = top,
		})
		Kit.label("COLLECTED", "Heading", 11, {
			Name = "ProgressLabel",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0.62),
			Size = UDim2.new(if wide then 0.28 else 0.15, -8, 0.38, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Theme.Color.TextDim,
			Parent = top,
		})

		-- owned first, each part in the chosen sort
		sortPlays(ownedList, sortMode)
		sortPlays(lockedList, sortMode)
		local all = ownedList
		for _, def in lockedList do
			table.insert(all, def)
		end

		local grid = scroller({
			Name = "Grid",
			Position = UDim2.fromOffset(0, 52),
			Size = UDim2.new(1, 0, 1, -52),
			Parent = panel,
		})
		Kit.new("UIPadding", {
			PaddingTop = UDim.new(0, 14),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 4),
			PaddingRight = UDim.new(0, 4),
			Parent = grid,
		})
		local layoutObj = Kit.new("UIGridLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Parent = grid,
		}) :: UIGridLayout
		fitGrid(grid, layoutObj, if wide then 108 else 100, Theme.CardAspect, 10)
		for i, def in all do
			local owned = p.plays[def.id]
			local card = PlayCard.new(def, owned, {
				state = if owned then "Normal" else "Locked",
				showLevel = true,
			})
			card.LayoutOrder = i
			card.Parent = grid
			PlayCard.button(card).Activated:Connect(function()
				openDetail(def)
			end)
		end
		remember(grid, `collection{tostring(collectionFilter)}{sortMode}`)
	end

	-- Packs tab ----------------------------------------------------------------

	local function buildPacks(p: Types.Profile)
		local top = 0
		if #(p.pendingChoices or {}) > 0 then
			local banner = frame({
				Name = "RewardBanner",
				Size = UDim2.new(1, 0, 0, 56),
				BackgroundColor3 = Theme.Color.White,
				Parent = body,
			}, {
				Kit.corner(Theme.Radius.Panel),
				Kit.gradient(Rarity.COLOR.Epic:Lerp(Theme.Color.Panel, 0.4), Theme.Color.Panel, 0),
				Kit.stroke(Rarity.COLOR.Epic, 1.5, 0.3),
			})
			Kit.label("You have a reward to choose!", "Heading", 20, {
				Position = UDim2.new(0, 16, 0.2, 0),
				Size = UDim2.new(1, -170, 0.6, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = banner,
			})
			local choose = Kit.button("CHOOSE", "Primary", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -6, 0.5, 0),
				Size = UDim2.fromOffset(130, 44),
				Parent = banner,
			})
			choose.Activated:Connect(function()
				local current = profile
				if current and current.pendingChoices[1] then
					Router.overlay("RewardChoice", { choice = current.pendingChoices[1] })
				end
			end)
			top = 64
		end

		local list = scroller({
			Name = "PackList",
			Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(1, 0, 1, -top),
			AutomaticCanvasSize = if wide then Enum.AutomaticSize.X else Enum.AutomaticSize.Y,
			ScrollingDirection = if wide then Enum.ScrollingDirection.X else Enum.ScrollingDirection.Y,
			Parent = body,
		})
		Kit.new("UIListLayout", {
			FillDirection = if wide then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
			Padding = UDim.new(0, GAP),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = list,
		})
		Kit.new("UIPadding", {
			PaddingBottom = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 6),
			Parent = list,
		})
		local tiles: { Frame } = {}

		local shown: { Packs.PackDef } = {}
		for _, def in Packs.LIST do
			local count = p.packs[def.id] or 0
			if count > 0 or def.coinPrice then
				table.insert(shown, def)
			end
		end
		table.sort(shown, function(a, b)
			local ca, cb = p.packs[a.id] or 0, p.packs[b.id] or 0
			if (ca > 0) ~= (cb > 0) then
				return ca > 0
			end
			return (table.find(Packs.LIST, a) or 0) < (table.find(Packs.LIST, b) or 0)
		end)

		for i, def in shown do
			local count = p.packs[def.id] or 0
			local tile = Kit.panel({ Name = def.id, LayoutOrder = i, Parent = list })
			pad(12).Parent = tile
			table.insert(tiles, tile)
			local artHolder = frame({
				Name = "Art",
				Size = UDim2.fromScale(0.4, 1),
				Parent = tile,
			})
			local art = PlayCard.packArt(def)
			art.Parent = artHolder
			if count > 0 then
				local scaleObj = Kit.new("UIScale", { Scale = 1, Parent = art }) :: UIScale
				loop(scaleObj, TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
					Scale = 1.04,
				})
			end
			local column = frame({
				Name = "Info",
				Position = UDim2.fromScale(0.44, 0),
				Size = UDim2.fromScale(0.56, 1),
				Parent = tile,
			})
			Kit.label(def.name, "Display", 26, {
				Name = "Name",
				Size = UDim2.fromScale(1, 0.16),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = column,
			})
			Kit.label(def.description, "Body", 16, {
				Name = "Description",
				Position = UDim2.fromScale(0, 0.18),
				Size = UDim2.fromScale(1, if wide then 0.24 else 0.2),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextColor3 = Theme.Color.TextDim,
				Parent = column,
			})
			Kit.label(
				if count > 0 then `YOU HAVE {count}` elseif def.coinPrice then `{fmt(def.coinPrice)} COINS` else "",
				"Heading",
				16,
				{
					Name = "Owned",
					Position = UDim2.fromScale(0, if wide then 0.44 else 0.4),
					Size = UDim2.fromScale(1, 0.1),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = if count > 0 then Theme.Color.Field else Theme.Color.Accent,
					Parent = column,
				}
			)

			local buttons: { TextButton } = {}
			if count > 0 then
				local open = Kit.button(if count > 1 then `OPEN  (x{count})` else "OPEN", "Primary", { Name = "Open" })
				open.Activated:Connect(function()
					if not open.Active then
						return
					end
					Kit.setEnabled(open, false)
					Router.overlay("PackOpening", { packId = def.id, mode = "open" })
					task.delay(1.5, function()
						if open.Parent then
							Kit.setEnabled(open, true)
						end
					end)
				end)
				table.insert(buttons, open)
			end
			local price = def.coinPrice
			if price and count == 0 then
				local canAfford = p.coins >= price
				local buy = Kit.button(
					if canAfford then `BUY  ·  {fmt(price)}` else `NEED {fmt(price - p.coins)} MORE`,
					"Primary",
					{ Name = "Buy" }
				)
				Kit.setEnabled(buy, canAfford)
				local armed = false
				buy.Activated:Connect(function()
					if not buy.Active then
						return
					end
					if not armed then
						armed = true
						buy.Text = "TAP TO CONFIRM"
						Kit.pop(buy)
						task.delay(3, function()
							if armed and buy.Parent then
								armed = false
								buy.Text = `BUY  ·  {fmt(price)}`
							end
						end)
						return
					end
					armed = false
					Kit.setEnabled(buy, false)
					Router.overlay("PackOpening", { packId = def.id, mode = "buy" })
					task.delay(1.5, function()
						if buy.Parent then
							Kit.setEnabled(buy, true)
							buy.Text = `BUY  ·  {fmt(price)}`
						end
					end)
				end)
				table.insert(buttons, buy)
			end
			if def.showOdds and not def.fixed then
				local odds = Kit.button("VIEW ODDS", "Ghost", { Name = "Odds" })
				odds.Activated:Connect(function()
					Router.overlay("Odds", { packId = def.id })
				end)
				table.insert(buttons, odds)
			end
			-- stack the buttons from the bottom (side by side on portrait)
			for b, button in buttons do
				button.Parent = column
				if wide then
					local fromBottom = #buttons - b
					button.AnchorPoint = Vector2.new(0, 1)
					button.Position = UDim2.new(0, 0, 1, -fromBottom * 52)
					button.Size = UDim2.new(1, 0, 0, 46)
				else
					local w = 1 / #buttons
					button.AnchorPoint = Vector2.new(0, 1)
					button.Position = UDim2.new((b - 1) * w, if b > 1 then 4 else 0, 1, 0)
					button.Size = UDim2.new(w, if #buttons > 1 then -4 else 0, 0, 46)
				end
			end
		end

		-- How to earn packs
		local info = Kit.panel({ Name = "HowToEarn", LayoutOrder = 99, Parent = list })
		pad(14).Parent = info
		table.insert(tiles, info)
		Kit.label("EARN MORE PACKS", "Display", 22, {
			Size = UDim2.fromScale(1, 0.16),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.Accent,
			Parent = info,
		})
		local lines = {
			{ "Daily Drive", "Finish it once a day for a Daily Drive Pack." },
			{ "Challenges", "Earn coins, and Chapter Packs at 6 and 12 stars." },
			{ "Lab Pack", "Three plays for 750 coins from Challenges." },
		}
		for n, line in lines do
			local y = 0.2 + (n - 1) * 0.27
			Kit.label(line[1], "Heading", 18, {
				Position = UDim2.fromScale(0, y),
				Size = UDim2.fromScale(1, 0.1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = info,
			})
			Kit.label(line[2], "Body", 15, {
				Position = UDim2.fromScale(0, y + 0.1),
				Size = UDim2.fromScale(1, 0.15),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextColor3 = Theme.Color.TextDim,
				Parent = info,
			})
		end

		-- Size the tiles from the list's size
		local function sizeTiles()
			local s = list.AbsoluteSize
			if s.X < 10 or s.Y < 10 then
				return
			end
			for _, tile in tiles do
				if wide then
					local h = s.Y - 8
					local w = if tile.Name == "HowToEarn" then h * 0.95 else h * 1.4
					tile.Size = UDim2.fromOffset(math.floor(w), math.floor(h))
				else
					local w = s.X - 8
					local h = if tile.Name == "HowToEarn" then w * 0.6 else w / 1.85
					tile.Size = UDim2.fromOffset(math.floor(w), math.floor(h))
				end
			end
		end
		list:GetPropertyChangedSignal("AbsoluteSize"):Connect(sizeTiles)
		sizeTiles()
		remember(list, "packs")
	end

	-- Tabs ------------------------------------------------------------------

	-- What the open tab draws from the profile. A profile update that
	-- leaves this unchanged (coins from a challenge, a Mastery tick on another
	-- tab's data) skips the rebuild, so card grids aren't redrawn for nothing.
	local lastSignature: string? = nil
	local function signature(p: Types.Profile): string
		local bits: { string } = {}
		if tab == "Packs" then
			for id, n in p.packs do
				table.insert(bits, `{id}={n}`)
			end
			table.insert(bits, `coins={p.coins}`)
			for _, choice in p.pendingChoices or {} do
				table.insert(bits, `choice={choice.id}`)
			end
		else
			for id, owned in p.plays do
				table.insert(
					bits,
					`{id}:{owned.count}:{owned.tier or 0}:{owned.progress or 0}:{owned.filmStudy or 0}:{owned.finish or ""}`
				)
			end
			table.insert(bits, `book={table.concat(p.playbook, ",")}`)
		end
		table.sort(bits)
		return `{tab}#{table.concat(bits, "|")}`
	end

	local function renderBody()
		clearBody()
		local p = profile
		if not p then
			lastSignature = nil
			message("Loading your team…")
			return
		end
		lastSignature = signature(p)
		if tab == "Playbook" then
			buildPlaybook(p)
		elseif tab == "Collection" then
			buildCollection(p)
		else
			buildPacks(p)
		end
	end

	setTab = function(name: Tab)
		if name == tab then
			return
		end
		tab = name
		placeIndicator(false)
		renderBody()
	end

	-- Keep the layout right on rotation and resize.
	local pendingLayout = false
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), function()
		if pendingLayout then
			return
		end
		pendingLayout = true
		task.delay(0.15, function()
			pendingLayout = false
			if not alive then
				return
			end
			local nowWide = root.AbsoluteSize.X >= root.AbsoluteSize.Y * 1.15
			if nowWide ~= wide then
				layout()
				renderBody()
			elseif isCompact() ~= compactHeader then
				layout()
			end
		end)
	end)

	layout()
	renderBody()

	local unsubscribe = ClientState.subscribe(function(newProfile: Types.Profile)
		if not alive then
			return
		end
		local hadProfile = profile ~= nil
		if hadProfile and newProfile == profile then
			return -- the first call repeats the profile we built with
		end
		profile = newProfile
		if not draftDirty then
			draft = copy(newProfile.playbook)
		else
			-- drop anything no longer owned
			for i = #draft, 1, -1 do
				if not newProfile.plays[draft[i]] then
					table.remove(draft, i)
				end
			end
			draftDirty = not sameSet(draft, newProfile.playbook)
		end
		animateCoins(newProfile.coins)
		updateBadges()
		if (not saving or not hadProfile) and signature(newProfile) ~= lastSignature then
			renderBody()
		end
	end)

	return function()
		alive = false
		unsubscribe()
		for _, c in connections do
			c:Disconnect()
		end
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
	end
end
