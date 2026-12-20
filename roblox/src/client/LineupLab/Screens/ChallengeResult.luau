--!strict
-- Overlay shown after a challenge attempt (params: Types.ChallengeResult).
-- Stars slam in one by one for the stars earned this time, coins count up,
-- packs and the boss reward are listed, and a mastery banner drops in when
-- the whole chapter is done. Continue closes it; Retry starts the same
-- challenge again.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Folder = script.Parent.Parent
local Theme = require(Folder.UI.Theme)
local Kit = require(Folder.UI.Kit)
local Toast = require(Folder.UI.Toast)
local ClientState = require(Folder.ClientState)
local Router = require(Folder.Router)

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Packs = require(Shared:WaitForChild("Packs"))
local Heroes = require(Shared:WaitForChild("Heroes"))
local Plays = require(Shared:WaitForChild("Plays"))

type ChaptersModule = { LIST: { Types.ChapterDef } }

local GOLD = Color3.fromHex("#FFC83D")
local EMPTY_STAR = Color3.fromHex("#2E3858")
local GAUNTLET_ID = "gauntlet"
local GAUNTLET_COLORS = { Color3.fromHex("#FF6A3D"), Color3.fromHex("#3A0A0A") }
local STAR_KEYS = { "clear", "bonus", "mastery" }
local STAR_NAMES = { clear = "CLEAR", bonus = "BONUS", mastery = "MASTERY" }

-- stat key -> label, in the order they're worth showing
local STAT_LABELS: { { string } } = {
	{ "touchdowns", "Touchdowns" },
	{ "passYards", "Pass yards" },
	{ "rushYards", "Rush yards" },
	{ "completions", "Completions" },
	{ "deepCompletions", "Deep catches" },
	{ "longCompletions", "20+ yd catches" },
	{ "firstDowns", "First downs" },
	{ "stops", "Stops" },
	{ "sacks", "Sacks" },
	{ "turnovers", "Turnovers" },
	{ "pointsAllowed", "Points allowed" },
	{ "margin", "Margin" },
}

local function frame(props: { [string]: any }, children: { Instance }?): Frame
	props.BorderSizePixel = 0
	return Kit.new("Frame", props, children) :: Frame
end

local function round(radius: UDim): UICorner
	return Kit.new("UICorner", { CornerRadius = radius }) :: UICorner
end

local function circle(parent: Instance, color: Color3, size: UDim2, position: UDim2, z: number): Frame
	return frame({
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = size,
		Position = position,
		ZIndex = z,
		Parent = parent,
	}, { round(UDim.new(0.5, 0)), Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
end

local function findChallenge(challengeId: string): (Types.ChallengeDef?, Types.ChapterDef?)
	local module = Shared:FindFirstChild("Chapters")
	if not module or not module:IsA("ModuleScript") then
		return nil, nil
	end
	local ok, chapters = pcall(require, module)
	if not ok or typeof(chapters) ~= "table" then
		return nil, nil
	end
	for _, chapter in (chapters :: ChaptersModule).LIST do
		for _, challenge in chapter.challenges do
			if challenge.id == challengeId then
				return challenge, chapter
			end
		end
	end
	return nil, nil
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local loops: { Tween } = {}
	local connections: { RBXScriptConnection } = {}
	local gui = root:FindFirstAncestorOfClass("ScreenGui")

	local result: Types.ChallengeResult = if typeof(params) == "table"
		then params
		else {
			challengeId = "",
			completed = false,
			newStars = {},
			coins = 0,
			packs = {},
			chapterMastered = false,
			stats = {},
		}
	local challenge, chapter = findChallenge(result.challengeId)
	local profile = ClientState.get()
	local isGauntlet = result.challengeId == GAUNTLET_ID
	local run = profile and profile.gauntlet
	local accent = if result.completed then Theme.Color.Field else Theme.Color.Danger
	local hostColors = if chapter
		then chapter.character.colors
		elseif isGauntlet then GAUNTLET_COLORS
		else { Theme.Color.Accent, Theme.Color.Panel }

	local function connect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(connections, signal:Connect(handler))
	end
	local function loop(instance: Instance, info: TweenInfo, goal: { [string]: any })
		local tween = TweenService:Create(instance, info, goal)
		tween:Play()
		table.insert(loops, tween)
	end
	local function later(seconds: number, fn: () -> ())
		task.delay(seconds, function()
			if alive then
				fn()
			end
		end)
	end

	-- backdrop (blocks taps to the screen behind)
	Kit.new("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Color.Black,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.new(0, -400, 0, -400),
		Size = UDim2.new(1, 800, 1, 800),
		ZIndex = 1,
		Parent = root,
	})

	-- light rays behind the panel on a win
	if result.completed then
		local rays = frame({
			Name = "Rays",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.45),
			Size = UDim2.fromScale(1.6, 1.6),
			ZIndex = 2,
			Parent = root,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
		for i = 0, 11 do
			frame({
				BackgroundColor3 = GOLD,
				BackgroundTransparency = 0.86,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.07, 1),
				Rotation = i * 15,
				ZIndex = 2,
				Parent = rays,
			}, {
				Kit.new("UIGradient", {
					Rotation = 90,
					Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 1),
						NumberSequenceKeypoint.new(0.5, 0),
						NumberSequenceKeypoint.new(1, 1),
					}),
				}),
			})
		end
		loop(rays, TweenInfo.new(24, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false), {
			Rotation = 360,
		})
	end

	-- panel
	local panel = Kit.panel({
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.92, 0, 0.92, 0),
		ZIndex = 5,
		Parent = root,
	})
	Kit.new("UISizeConstraint", { MaxSize = Vector2.new(580, 470), Parent = panel })
	local stroke = panel:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = accent
		stroke.Thickness = 2
		stroke.Transparency = 0.2
	end
	local panelScale = Kit.new("UIScale", { Scale = 0.7, Parent = panel }) :: UIScale
	Kit.tween(panelScale, Theme.Motion.Reveal, { Scale = 1 })

	-- header band in the host's colours
	frame({
		Name = "Band",
		BackgroundColor3 = Theme.Color.White,
		Size = UDim2.fromScale(1, 0.2),
		ZIndex = 5,
		Parent = panel,
	}, {
		round(UDim.new(0, Theme.Radius.Panel)),
		Kit.new("UIGradient", {
			Color = ColorSequence.new(hostColors[1], hostColors[2] or hostColors[1]),
			Rotation = 20,
			Transparency = NumberSequence.new(0.35),
		}),
	})
	local heading = Kit.label(if result.completed then "CHALLENGE COMPLETE" else "NOT THIS TIME", "Display", 34, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.03),
		Size = UDim2.fromScale(0.9, 0.1),
		TextColor3 = if result.completed then Theme.Color.Text else Color3.fromHex("#FFD0D5"),
		ZIndex = 7,
		Parent = panel,
	})
	Kit.new("UIStroke", { Color = accent, Thickness = 2, Transparency = 0.25, Parent = heading })
	local headingScale = Kit.new("UIScale", { Scale = 1.8, Parent = heading }) :: UIScale
	Kit.tween(headingScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	local subtitle = if challenge and chapter
		then `{challenge.title}  ·  {chapter.character.name}`
		elseif isGauntlet then "The Gauntlet"
		elseif result.completed then "Nice calling."
		else "Shake it off and run it back."
	Kit.label(subtitle, "BodyBold", 17, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.13),
		Size = UDim2.fromScale(0.9, 0.06),
		TextColor3 = Theme.Color.Text,
		ZIndex = 7,
		Parent = panel,
	})

	-- stars --------------------------------------------------------------------

	local newSet: { [string]: boolean } = {}
	for _, key in result.newStars or {} do
		newSet[key] = true
	end
	local previous: Types.StarFlags? = nil
	local progress = profile and profile.challenges and profile.challenges[result.challengeId]
	if progress then
		previous = progress.stars
	end

	local newIndex = 0
	if isGauntlet then
		-- no stars in the Gauntlet: show where the run stands instead
		local line = if run and run.completed
			then "GAUNTLET CHAMPION"
			elseif run and run.active then `{run.wins} win{if run.wins == 1 then "" else "s"}  ·  keep it going`
			elseif run then `Run over  ·  best run {run.bestWins} win{if run.bestWins == 1 then "" else "s"}`
			else ""
		local runLabel = Kit.label(line, "Display", 34, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.36),
			Size = UDim2.fromScale(0.9, 0.14),
			TextColor3 = if run and run.completed then GOLD else Theme.Color.Text,
			ZIndex = 7,
			Parent = panel,
		})
		Kit.pop(runLabel)
	end
	for i, key in (if isGauntlet then {} else STAR_KEYS) :: { string } do
		local x = 0.5 + (i - 2) * 0.27
		local isNew = newSet[key] == true
		local had = previous ~= nil and (previous :: any)[key] == true and not isNew
		local holder = frame({
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.33),
			Size = UDim2.fromScale(0.22, 0.2),
			ZIndex = 6,
			Parent = panel,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
		local base = Kit.label("★", "Heading", 90, {
			Size = UDim2.fromScale(1, 1),
			TextColor3 = if had then GOLD else EMPTY_STAR,
			ZIndex = 7,
			Parent = holder,
		})
		base.Name = "Base"
		local objective: Types.Objective? = if challenge then (challenge :: any)[key] else nil
		Kit.label(STAR_NAMES[key], "Heading", 13, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(x, 0.44),
			Size = UDim2.fromScale(0.26, 0.04),
			TextColor3 = if had or isNew then GOLD else Theme.Color.TextDim,
			ZIndex = 7,
			Parent = panel,
		})
		if objective then
			Kit.label(objective.text, "Body", 13, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(x, 0.48),
				Size = UDim2.fromScale(0.26, 0.07),
				TextColor3 = Theme.Color.TextDim,
				ZIndex = 7,
				Parent = panel,
			})
		end

		if isNew then
			newIndex += 1
			local delaySeconds = 0.45 + newIndex * 0.45
			local slam = Kit.label("★", "Heading", 90, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(1, 1),
				TextColor3 = GOLD,
				TextTransparency = 1,
				ZIndex = 9,
				Parent = holder,
			})
			local slamScale = Kit.new("UIScale", { Scale = 3, Parent = slam }) :: UIScale
			later(delaySeconds, function()
				Kit.tween(slam, TweenInfo.new(0.18), { TextTransparency = 0 })
				Kit.tween(slamScale, TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
					Scale = 1,
				})
				later(0.22, function()
					base.TextColor3 = GOLD
					-- burst ring
					local ring = circle(holder, GOLD, UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.5, 0.5), 8)
					ring.BackgroundTransparency = 1
					local ringStroke = Kit.stroke(GOLD, 4) :: UIStroke
					ringStroke.Parent = ring
					TweenService:Create(ring, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
						Size = UDim2.fromScale(1.8, 1.8),
					}):Play()
					TweenService:Create(ringStroke, TweenInfo.new(0.5), { Transparency = 1 }):Play()
					-- sparkles
					for s = 0, 7 do
						local angle = math.rad(s * 45 + 22)
						local spark =
							circle(holder, Theme.Color.White, UDim2.fromScale(0.07, 0.07), UDim2.fromScale(0.5, 0.5), 9)
						TweenService
							:Create(spark, TweenInfo.new(0.45, Enum.EasingStyle.Quad), {
								Position = UDim2.fromScale(0.5 + math.cos(angle) * 0.85, 0.5 + math.sin(angle) * 0.85),
								BackgroundTransparency = 1,
							})
							:Play()
					end
					Kit.pop(holder)
				end)
			end)
		end
	end
	local starsDone = 0.45 + newIndex * 0.45 + 0.4

	-- coins and packs ----------------------------------------------------------------

	local rewards = frame({
		Name = "Rewards",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.57),
		Size = UDim2.fromScale(0.9, 0.09),
		ZIndex = 6,
		Parent = panel,
	}, {
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 10),
		}),
	})
	local coinChip = frame({
		BackgroundColor3 = Theme.Color.Raised,
		Size = UDim2.new(0, 150, 1, 0),
		LayoutOrder = 1,
		ZIndex = 6,
		Parent = rewards,
	}, { round(UDim.new(0.5, 0)), Kit.stroke(GOLD, 1.5, 0.3) })
	local coin = circle(coinChip, GOLD, UDim2.fromScale(0.7, 0.7), UDim2.new(0, 22, 0.5, 0), 7)
	Kit.gradient(Color3.fromHex("#FFE27A"), Color3.fromHex("#F59E0B"), 135).Parent = coin
	local coinRing = circle(coin, GOLD, UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.5, 0.5), 8)
	coinRing.BackgroundTransparency = 1
	Kit.stroke(Color3.fromHex("#B45309"), 2).Parent = coinRing
	local coinText = Kit.label("+0", "Display", 24, {
		Position = UDim2.new(0, 42, 0, 0),
		Size = UDim2.new(1, -52, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = GOLD,
		ZIndex = 7,
		Parent = coinChip,
	})
	local coinValue = Kit.new("NumberValue", { Value = 0, Parent = coinChip }) :: NumberValue
	connect(coinValue.Changed, function(value: number)
		coinText.Text = `+{math.floor(value + 0.5)}`
	end)
	later(starsDone, function()
		Kit.tween(
			coinValue,
			TweenInfo.new(0.9, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Value = result.coins or 0 }
		)
		Kit.pop(coinChip)
	end)

	for p, packId in result.packs or {} do
		-- play packs and hero packs share the list
		local def = Packs.get(packId)
		local heroDef = if def then nil else Heroes.getPack(packId)
		local color = if def then def.accent elseif heroDef then heroDef.accent else Theme.Color.Accent
		local packName = if def then def.name elseif heroDef then heroDef.name else "Pack"
		local chip = frame({
			BackgroundColor3 = Theme.Color.Raised,
			Size = UDim2.new(0, 0, 1, 0),
			AutomaticSize = Enum.AutomaticSize.X,
			LayoutOrder = 1 + p,
			Visible = false,
			ZIndex = 6,
			Parent = rewards,
		}, {
			round(UDim.new(0.5, 0)),
			Kit.stroke(color, 1.5, 0.2),
			Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 40), PaddingRight = UDim.new(0, 14) }),
		})
		local box = frame({
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, -30, 0.5, 0),
			Size = UDim2.fromOffset(22, 26),
			Rotation = -8,
			ZIndex = 7,
			Parent = chip,
		}, { round(UDim.new(0, 4)), Kit.stroke(Theme.Color.White, 1.5) })
		box.Name = "Pack"
		Kit.new("TextLabel", {
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			Text = `+ {packName}`,
			FontFace = Theme.Font.Heading,
			TextSize = 17,
			TextColor3 = if heroDef then color:Lerp(Theme.Color.White, 0.25) else Theme.Color.Text,
			ZIndex = 7,
			Parent = chip,
		})
		later(starsDone + 0.3 + p * 0.25, function()
			chip.Visible = true
			Kit.pop(chip)
		end)
	end

	-- the boss reward, the mastery banner, or the attempt's stats ----------------------

	local lineY = 0.69
	if result.chapterMastered then
		local signature = if chapter then Plays.get(chapter.signaturePlayId) else nil
		local banner = frame({
			Name = "Mastered",
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, lineY),
			Size = UDim2.fromScale(1.04, 0.1),
			Rotation = -2,
			Visible = false,
			ZIndex = 10,
			Parent = panel,
		}, {
			round(UDim.new(0, 6)),
			Kit.gradient(Color3.fromHex("#FFE27A"), Color3.fromHex("#F59E0B"), 0),
			Kit.stroke(Theme.Color.White, 2),
		})
		Kit.label(
			`CHAPTER MASTERED  ·  {if signature then signature.name else "Signature play"} is yours`,
			"Display",
			20,
			{
				Size = UDim2.fromScale(0.94, 0.8),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				TextColor3 = Color3.fromHex("#1A1200"),
				ZIndex = 11,
				Parent = banner,
			}
		)
		local bannerScale = Kit.new("UIScale", { Scale = 2, Parent = banner }) :: UIScale
		later(starsDone + 0.9, function()
			banner.Visible = true
			Kit.tween(bannerScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		end)
	elseif result.choiceId then
		Kit.label("Boss beaten! Pick your play, then open your Hero Pack.", "Heading", 18, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, lineY + 0.01),
			Size = UDim2.fromScale(0.9, 0.07),
			TextColor3 = GOLD,
			ZIndex = 7,
			Parent = panel,
		})
	else
		local statRow = frame({
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, lineY + 0.005),
			Size = UDim2.fromScale(0.92, 0.075),
			ZIndex = 6,
			Parent = panel,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, 8),
			}),
		})
		local shown = 0
		local statChips: { GuiObject } = {}
		local stats = result.stats or {}
		for _, entry in STAT_LABELS do
			local value = stats[entry[1]]
			if shown < 4 and typeof(value) == "number" and (value ~= 0 or entry[1] == "pointsAllowed") then
				shown += 1
				local chip = frame({
					BackgroundColor3 = Theme.Color.Raised,
					Size = UDim2.new(0, 0, 1, 0),
					AutomaticSize = Enum.AutomaticSize.X,
					ZIndex = 6,
					Parent = statRow,
				}, {
					round(UDim.new(0, 8)),
					Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
				})
				Kit.new("TextLabel", {
					BackgroundTransparency = 1,
					AutomaticSize = Enum.AutomaticSize.X,
					Size = UDim2.new(0, 0, 1, 0),
					RichText = true,
					Text = `<b>{math.floor(value)}</b>  {entry[2]}`,
					FontFace = Theme.Font.Body,
					TextSize = 14,
					TextColor3 = Theme.Color.Text,
					ZIndex = 7,
					Parent = chip,
				})
				table.insert(statChips, chip)
			end
		end
		Kit.fitRow(statRow, statChips, 8)
	end

	-- buttons ------------------------------------------------------------------

	local status = Kit.label("", "BodyBold", 14, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -66),
		Size = UDim2.new(0.9, 0, 0, 18),
		TextColor3 = Theme.Color.Danger,
		ZIndex = 7,
		Parent = panel,
	})
	local canRetry = challenge ~= nil or isGauntlet
	local continueButton = Kit.button("CONTINUE", "Primary", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -12),
		Size = UDim2.new(if canRetry then 0.55 else 1, if canRetry then -18 else -36, 0, Theme.ButtonHeight),
		ZIndex = 8,
		Parent = panel,
	})
	connect(continueButton.Activated, function()
		Router.closeOverlay(root)
	end)

	if canRetry then
		local retryText = if not isGauntlet
			then "RETRY"
			elseif run and run.active then "NEXT GAME"
			elseif run and run.completed then "RUN IT AGAIN"
			else "NEW RUN"
		local retry = Kit.button(retryText, "Secondary", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 18, 1, -12),
			Size = UDim2.new(0.45, -18, 0, Theme.ButtonHeight),
			ZIndex = 8,
			Parent = panel,
		})
		local busy = false
		connect(retry.Activated, function()
			if busy then
				return
			end
			busy = true
			Kit.setEnabled(retry, false)
			retry.Text = "STARTING..."
			status.Text = ""
			task.spawn(function()
				local response = if isGauntlet
					then ClientState.startGauntlet()
					else ClientState.startChallenge(result.challengeId)
				if not alive then
					return
				end
				if response and response.ok then
					if gui then
						Toast.show(gui, "Get ready! Running it back.", "info")
					end
					Router.closeOverlay(root)
				else
					busy = false
					Kit.setEnabled(retry, true)
					retry.Text = retryText
					status.Text = (response and response.error) or "Couldn't restart. Try again."
				end
			end)
		end)
	end

	return function()
		alive = false
		for _, c in connections do
			c:Disconnect()
		end
		for _, tween in loops do
			tween:Cancel()
		end
	end
end
