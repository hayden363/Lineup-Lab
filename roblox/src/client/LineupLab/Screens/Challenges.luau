--!strict
-- Challenges (replaces Career). Six chapters, each hosted by an original
-- parody character, then the Gauntlet.
--
-- Carousel: one big portrait card per host (swipe, arrows, or the keyboard
-- arrows), with stars, the lock reason and mastery. The last card is the
-- Gauntlet.
-- Chapter: the host panel (stars, milestone track at 6 / 12 / 18 stars and
-- the signature play) and the path of 5 challenges plus the boss. Tapping a
-- challenge opens the host's intro with the objectives; "Let's go" calls
-- ClientState.startChallenge and shows "Get ready" while the game applies the
-- scenario.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Folder = script.Parent.Parent
local Theme = require(Folder.UI.Theme)
local Kit = require(Folder.UI.Kit)
local Toast = require(Folder.UI.Toast)
local ClientState = require(Folder.ClientState)
local Router = require(Folder.Router)

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Plays = require(Shared:WaitForChild("Plays"))

type ChaptersModule = {
	LIST: { Types.ChapterDef },
	isUnlocked: (data: Types.PlayerData, challengeId: string) -> (boolean, string?),
	STAR_MILESTONES: { number }?,
	GAUNTLET: { games: number, lives: number }?,
}

type CardOpts = { state: string?, showLevel: boolean?, compact: boolean? }
type PlayCardModule = { new: (def: Types.PlayDef, owned: Types.OwnedPlay?, opts: CardOpts?) -> Frame }

local function loadModule(parent: Instance, name: string): any
	local module = parent:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	return if ok then result else nil
end

type ObjectiveRow = { label: string, objective: Types.Objective, earned: boolean }

local GOLD = Color3.fromHex("#FFC83D")
local GAUNTLET_COLORS = { Color3.fromHex("#FF6A3D"), Color3.fromHex("#3A0A0A") }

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

local function star(parent: Instance, earned: boolean, maxSize: number, props: { [string]: any }): TextLabel
	local label = Kit.label("★", "Heading", maxSize, props)
	label.TextColor3 = if earned then GOLD else Color3.fromHex("#3A4568")
	label.Parent = parent
	return label
end

local function lockIcon(parent: Instance, size: number, position: UDim2, z: number, color: Color3): Frame
	local holder = frame({
		Name = "Lock",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		ZIndex = z,
		Parent = parent,
	})
	frame({
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.02),
		Size = UDim2.fromScale(0.54, 0.62),
		ZIndex = z,
		Parent = holder,
	}, { round(UDim.new(0.5, 0)), Kit.stroke(color, math.max(2, size * 0.09)) })
	local body = frame({
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(0.82, 0.56),
		ZIndex = z + 1,
		Parent = holder,
	}, { round(UDim.new(0.2, 0)) })
	circle(body, Theme.Color.Background, UDim2.fromScale(0.24, 0.24), UDim2.fromScale(0.5, 0.42), z + 2)
	frame({
		BackgroundColor3 = Theme.Color.Background,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromScale(0.09, 0.3),
		ZIndex = z + 2,
		Parent = body,
	})
	return holder
end

local function heart(parent: Instance, size: number, position: UDim2, z: number, color: Color3): Frame
	local holder = frame({
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		ZIndex = z,
		Parent = parent,
	})
	frame({
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.58),
		Size = UDim2.fromScale(0.56, 0.56),
		Rotation = 45,
		ZIndex = z,
		Parent = holder,
	}, { round(UDim.new(0.12, 0)) })
	circle(holder, color, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.33, 0.4), z)
	circle(holder, color, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.67, 0.4), z)
	return holder
end

local function starsOf(profile: Types.Profile?, challengeId: string): Types.StarFlags
	local progress = profile and profile.challenges and profile.challenges[challengeId]
	if progress and progress.stars then
		return progress.stars
	end
	return { clear = false, bonus = false, mastery = false }
end

local function countStars(flags: Types.StarFlags): number
	return (if flags.clear then 1 else 0) + (if flags.bonus then 1 else 0) + (if flags.mastery then 1 else 0)
end

local function chapterStars(profile: Types.Profile?, chapter: Types.ChapterDef): number
	local total = 0
	for _, challenge in chapter.challenges do
		total += countStars(starsOf(profile, challenge.id))
	end
	return total
end

local function chapterProgress(profile: Types.Profile?, chapterId: string): Types.ChapterProgress?
	return profile and profile.chapters and profile.chapters[chapterId]
end

local function humanize(word: string): string
	return (string.gsub(word, "(%l)(%u)", "%1 %2"))
end

-- What each opponent style looks like on a scenario chip. Styles not listed
-- fall back to the humanized id.
local STYLE_CHIPS: { [string]: string } = {
	Balanced = "Balanced opponent",
	DefendDrive = "You're on defense",
	StackTheBox = "Their D: eight in the box",
	TwoDeepZone = "Their D: two-deep zone",
	PressMan = "Their D: press man",
	BlitzHeavy = "Their D: blitzes a lot",
	HurryUp = "Their O: no huddle",
	Prevent = "Their D: prevent",
}

local function scenarioChips(s: Types.Scenario?): { string }
	local chips: { string } = {}
	if not s then
		return chips
	end
	table.insert(
		chips,
		if s.kind == "Drive" then "One drive" elseif s.kind == "Half" then "Short half" else "Full game"
	)
	if s.startYardLine then
		-- startYardLine is the offense's own yard line; on defense that's the CPU.
		local y = s.startYardLine
		local defending = s.side == "Defense" or s.opponentStyle == "DefendDrive"
		local near = if defending then "their" else "your"
		local far = if defending then "your" else "their"
		table.insert(
			chips,
			if y == 50 then "Ball at midfield" elseif y > 50 then `Ball on {far} {100 - y}` else `Ball on {near} {y}`
		)
	end
	if s.scoreDiff and s.scoreDiff ~= 0 then
		table.insert(chips, if s.scoreDiff < 0 then `Down by {-s.scoreDiff}` else `Up by {s.scoreDiff}`)
	end
	if s.clockSeconds then
		table.insert(
			chips,
			string.format("%d:%02d on the clock", math.floor(s.clockSeconds / 60), math.floor(s.clockSeconds % 60))
		)
	end
	if s.maxPlays then
		table.insert(chips, `{s.maxPlays} plays max`)
	end
	if s.onlyPlayTypes and #s.onlyPlayTypes > 0 then
		table.insert(chips, `{table.concat(s.onlyPlayTypes, " + ")} plays only`)
	end
	if s.opponentStyle then
		table.insert(chips, STYLE_CHIPS[s.opponentStyle] or `Opponent: {humanize(s.opponentStyle)}`)
	end
	return chips
end

return function(root: Frame, _params: any?): () -> ()
	local alive = true
	local connections: { RBXScriptConnection } = {}
	local viewConnections: { RBXScriptConnection } = {}
	local viewLoops: { Tween } = {}
	local gui = root:FindFirstAncestorOfClass("ScreenGui")

	local chapters: ChaptersModule? = loadModule(Shared, "Chapters")
	local PlayCard: PlayCardModule? = loadModule(Folder.UI, "PlayCard")
	local list: { Types.ChapterDef } = if chapters and typeof(chapters.LIST) == "table" then chapters.LIST else {}
	local gauntletRules = (chapters and chapters.GAUNTLET) or { games = 5, lives = 2 }
	local milestones = (chapters and chapters.STAR_MILESTONES) or { 6, 12 }

	local profile: Types.Profile? = ClientState.get()
	local view: "carousel" | "chapter" = "carousel"
	local index = 1 -- carousel position: chapters, then the Gauntlet
	local openChapter = 1

	local function connect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(connections, signal:Connect(handler))
	end
	local function viewConnect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(viewConnections, signal:Connect(handler))
	end
	local function viewLoop(instance: Instance, info: TweenInfo, goal: { [string]: any })
		local tween = TweenService:Create(instance, info, goal)
		tween:Play()
		table.insert(viewLoops, tween)
	end
	local function toast(text: string, kind: string?)
		if gui then
			Toast.show(gui, text, kind)
		end
	end
	local function unlocked(challengeId: string): (boolean, string?)
		if not chapters or not profile then
			return false, "Loading your progress..."
		end
		local ok, isOpen, reason = pcall(chapters.isUnlocked, profile, challengeId)
		if not ok then
			return false, nil
		end
		return isOpen == true, reason
	end
	local function shake(guiObject: GuiObject)
		if guiObject:GetAttribute("Shaking") then
			return
		end
		guiObject:SetAttribute("Shaking", true)
		local start = guiObject.Position
		task.spawn(function()
			for _, dx in { 10, -8, 6, -4, 0 } do
				guiObject.Position = start + UDim2.fromOffset(dx, 0)
				task.wait(0.04)
			end
			guiObject.Position = start
			guiObject:SetAttribute("Shaking", nil)
		end)
	end

	-- Header -----------------------------------------------------------------

	local back = Kit.button("‹  BACK", "Secondary", {
		Position = UDim2.new(0, 12, 0, 8),
		Size = UDim2.fromOffset(112, 44),
		ZIndex = 40,
		Parent = root,
	})
	local title = Kit.label("CHALLENGES", "Display", 30, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.new(1, -300, 0, 40),
		ZIndex = 40,
		Parent = root,
	})
	local starPill = Kit.panel({
		Name = "Stars",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 8),
		Size = UDim2.fromOffset(132, 44),
		ZIndex = 40,
		Parent = root,
	})
	local starPillText = Kit.label("★ 0", "Heading", 20, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -12, 1, -10),
		TextColor3 = GOLD,
		ZIndex = 41,
		Parent = starPill,
	})

	-- The title sits in whatever room the back button and star pill leave.
	-- On narrow phones the back button shrinks to an arrow and the pill
	-- narrows, so the three never overlap (checked down to 320 px wide).
	local function layoutHeader()
		local w = root.AbsoluteSize.X
		if w < 10 then
			return
		end
		local narrow = w < 480
		local backW = if narrow then 48 else 112
		local pillW = if narrow then 100 else 132
		back.Text = if narrow then "‹" else "‹  BACK"
		back.Size = UDim2.fromOffset(backW, 44)
		starPill.Size = UDim2.fromOffset(pillW, 44)
		local left = 12 + backW + 8
		local right = 12 + pillW + 8
		if narrow then
			-- use all the room between the two, centred in it
			title.AnchorPoint = Vector2.new(0, 0)
			title.Position = UDim2.fromOffset(left, 10)
			title.Size = UDim2.new(1, -(left + right), 0, 40)
		else
			-- keep the title centred on the screen
			local side = math.max(left, right)
			title.AnchorPoint = Vector2.new(0.5, 0)
			title.Position = UDim2.new(0.5, 0, 0, 10)
			title.Size = UDim2.new(1, -2 * side, 0, 40)
		end
	end
	layoutHeader()
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), layoutHeader)

	local body = frame({
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 0, 0, 60),
		Size = UDim2.new(1, 0, 1, -60),
		ZIndex = 5,
		Parent = root,
	})
	local modalLayer = frame({
		Name = "Modal",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 60,
		Parent = root,
	})

	local render: () -> ()

	-- Intro panel and "Get ready" ----------------------------------------------

	local modalOpen = false
	local modalLoops: { Tween } = {}

	local function closeModal()
		modalOpen = false
		for _, tween in modalLoops do
			tween:Cancel()
		end
		table.clear(modalLoops)
		modalLayer:ClearAllChildren()
	end

	local function typewriter(label: TextLabel)
		local text = label.Text
		local total = utf8.len(text) or #text
		label.MaxVisibleGraphemes = 0
		task.spawn(function()
			local shown = 0
			while alive and label.Parent and shown < total do
				shown += 2
				label.MaxVisibleGraphemes = shown
				task.wait(0.02)
			end
			label.MaxVisibleGraphemes = -1
		end)
	end

	type Shell = { panel: Frame, band: Frame, content: Frame, wide: boolean }

	-- Builds the modal: a backdrop, a centred panel, the host band (a column
	-- on the left in landscape, a strip on top in portrait) and a content
	-- area for the rest.
	local function modalShell(colors: { Color3 }): Shell
		closeModal()
		modalOpen = true
		local size = root.AbsoluteSize
		local wide = size.X > size.Y * 1.2

		local backdrop = Kit.new("TextButton", {
			Name = "Backdrop",
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			Position = UDim2.new(0, -400, 0, -400),
			Size = UDim2.new(1, 800, 1, 800),
			ZIndex = 60,
			Parent = modalLayer,
		}) :: TextButton
		backdrop.Activated:Connect(function()
			if modalLayer:GetAttribute("Locked") ~= true then
				closeModal()
			end
		end)
		modalLayer:SetAttribute("Locked", false)

		local panel = Kit.panel({
			Name = "Panel",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = if wide then UDim2.fromScale(0.9, 0.9) else UDim2.fromScale(0.92, 0.84),
			ZIndex = 61,
			Parent = modalLayer,
		})
		Kit.new("UISizeConstraint", {
			MaxSize = if wide then Vector2.new(780, 430) else Vector2.new(560, 620),
			Parent = panel,
		})

		local band = frame({
			Name = "Band",
			BackgroundColor3 = Theme.Color.White,
			Size = if wide then UDim2.fromScale(0.36, 1) else UDim2.fromScale(1, 0.28),
			ZIndex = 61,
			Parent = panel,
		}, {
			round(UDim.new(0, Theme.Radius.Panel)),
			Kit.new(
				"UIGradient",
				{ Color = ColorSequence.new(colors[1], colors[2]), Rotation = if wide then 70 else 20 }
			),
		})
		-- square off the band's inner corners
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = if wide then Vector2.new(1, 0) else Vector2.new(0, 1),
			Position = if wide then UDim2.fromScale(1, 0) else UDim2.fromScale(0, 1),
			Size = if wide then UDim2.new(0, Theme.Radius.Panel, 1, 0) else UDim2.new(1, 0, 0, Theme.Radius.Panel),
			ZIndex = 61,
			Parent = band,
		}, {
			Kit.new("UIGradient", {
				Color = ColorSequence.new(if wide then colors[2] else colors[1], colors[2]),
				Rotation = if wide then 90 else 0,
			}),
		})

		local content = frame({
			Name = "Content",
			BackgroundTransparency = 1,
			Position = if wide then UDim2.new(0.36, 16, 0, 12) else UDim2.new(0, 16, 0.28, 10),
			Size = if wide then UDim2.new(0.64, -32, 1, -24) else UDim2.new(1, -32, 0.72, -20),
			ZIndex = 62,
			Parent = panel,
		})

		local scale = Kit.new("UIScale", { Scale = 0.85, Parent = panel }) :: UIScale
		Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })
		return { panel = panel, band = band, content = content, wide = wide }
	end

	local function hostBubble(shell: Shell, character: Types.Character, line: string)
		local band, wide = shell.band, shell.wide
		local medal = circle(
			band,
			character.colors[1],
			if wide then UDim2.fromScale(0.46, 0.46) else UDim2.fromScale(0.8, 0.8),
			if wide then UDim2.fromScale(0.5, 0.24) else UDim2.new(0, 56, 0.5, 0),
			63
		)
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(110, 110), Parent = medal })
		Kit.gradient(character.colors[1], character.colors[2], 135).Parent = medal
		Kit.stroke(Theme.Color.White, 3).Parent = medal
		Kit.label(character.initials, "Display", 40, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.64, 0.46),
			ZIndex = 64,
			Parent = medal,
		})
		local bubble = frame({
			Name = "Bubble",
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = if wide then Vector2.new(0.5, 0) else Vector2.new(0, 0.5),
			Position = if wide then UDim2.fromScale(0.5, 0.47) else UDim2.new(0, 116, 0.5, 0),
			Size = if wide then UDim2.fromScale(0.86, 0.47) else UDim2.new(1, -130, 0.8, 0),
			ZIndex = 63,
			Parent = band,
		}, { round(UDim.new(0, 14)) })
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = if wide then UDim2.fromScale(0.5, 0) else UDim2.fromScale(0, 0.5),
			Size = UDim2.fromOffset(16, 16),
			Rotation = 45,
			ZIndex = 63,
			Parent = bubble,
		})
		Kit.label(string.upper(character.name), "Heading", 13, {
			Position = UDim2.new(0, 12, 0, 6),
			Size = UDim2.new(1, -24, 0, 16),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = character.colors[2],
			ZIndex = 64,
			Parent = bubble,
		})
		local said = Kit.label(`"{line}"`, "BodyBold", 18, {
			Position = UDim2.new(0, 12, 0, 24),
			Size = UDim2.new(1, -24, 1, -30),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Color3.fromHex("#10162A"),
			ZIndex = 64,
			Parent = bubble,
		})
		typewriter(said)
	end

	local function showGetReady(character: Types.Character?, colors: { Color3 }, heading: string, lines: { string })
		local shell = modalShell(colors)
		local content = shell.content
		modalLayer:SetAttribute("Locked", true)
		if character then
			hostBubble(shell, character, character.catchphrase)
		else
			Kit.label("THE GAUNTLET", "Display", 30, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.9, 0.3),
				ZIndex = 63,
				Parent = shell.band,
			})
		end
		local ring = circle(content, colors[1], UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.5, 0.36), 62)
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(170, 170), Parent = ring })
		ring.BackgroundTransparency = 1
		Kit.stroke(colors[1], 4, 0.3).Parent = ring
		local ringScale = Kit.new("UIScale", { Parent = ring }) :: UIScale
		local pulse = TweenService:Create(
			ringScale,
			TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Scale = 1.25 }
		)
		pulse:Play()
		table.insert(modalLoops, pulse)
		local big = Kit.label("GET READY", "Display", 54, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.36),
			Size = UDim2.fromScale(0.95, 0.2),
			ZIndex = 63,
			Parent = content,
		})
		Kit.new("UIStroke", { Color = colors[1], Thickness = 2, Transparency = 0.2, Parent = big })
		local bigScale = Kit.new("UIScale", { Scale = 2.4, Parent = big }) :: UIScale
		Kit.tween(bigScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		Kit.label(heading, "Heading", 20, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.6),
			Size = UDim2.fromScale(0.95, 0.09),
			TextColor3 = Theme.Color.Accent,
			ZIndex = 63,
			Parent = content,
		})
		Kit.label(table.concat(lines, "  ·  "), "Body", 15, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.7),
			Size = UDim2.new(0.95, 0, 0.3, -58),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 63,
			Parent = content,
		})
		local done = Kit.button("BACK TO CHALLENGES", "Ghost", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.new(0.8, 0, 0, Theme.ButtonHeight),
			ZIndex = 64,
			Parent = content,
		})
		done.Activated:Connect(closeModal)
	end

	local function openIntro(chapter: Types.ChapterDef, challenge: Types.ChallengeDef)
		local character = chapter.character
		local shell = modalShell(character.colors)
		local content = shell.content
		hostBubble(shell, character, challenge.intro)
		local flags = starsOf(profile, challenge.id)

		-- title, scenario chips and objectives stack in the upper area; the
		-- footer line and buttons sit at the bottom
		local upper = frame({
			Name = "Upper",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1, -84),
			ZIndex = 62,
			Parent = content,
		}, {
			Kit.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0.025, 0) }),
		})

		local titleRow = frame({
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 0.2),
			LayoutOrder = 1,
			ZIndex = 62,
			Parent = upper,
		})
		Kit.label(string.upper(challenge.title), "Display", 28, {
			Size = UDim2.fromScale(if challenge.isBoss then 0.78 else 1, 1),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 62,
			Parent = titleRow,
		})
		if challenge.isBoss then
			local chip = frame({
				BackgroundColor3 = Theme.Color.Danger,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.fromScale(1, 0.5),
				Size = UDim2.new(0.2, 0, 0.75, 0),
				ZIndex = 62,
				Parent = titleRow,
			}, { round(UDim.new(0.5, 0)) })
			Kit.label("BOSS", "Heading", 16, { Size = UDim2.fromScale(1, 1), ZIndex = 63, Parent = chip })
		end

		local chipRow = frame({
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			Size = UDim2.fromScale(1, 0.14),
			LayoutOrder = 2,
			ZIndex = 62,
			Parent = upper,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 6),
			}),
		})
		local chipList: { GuiObject } = {}
		for _, text in scenarioChips(challenge.scenario) do
			local chip = frame({
				BackgroundColor3 = Theme.Color.Raised,
				Size = UDim2.new(0, 0, 0.9, 0),
				AutomaticSize = Enum.AutomaticSize.X,
				ZIndex = 62,
				Parent = chipRow,
			}, {
				round(UDim.new(0.5, 0)),
				Kit.stroke(Theme.Color.Divider, 1),
				Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
			})
			Kit.new("TextLabel", {
				BackgroundTransparency = 1,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.new(0, 0, 1, 0),
				Text = text,
				FontFace = Theme.Font.BodyBold,
				TextSize = 14,
				TextColor3 = Theme.Color.Text,
				ZIndex = 63,
				Parent = chip,
			})
			table.insert(chipList, chip)
		end
		-- narrow phones: drop the last chips rather than cut one in half
		Kit.fitRow(chipRow, chipList, 6)

		local objectives: { ObjectiveRow } = {
			{ label = "CLEAR", objective = challenge.clear, earned = flags.clear },
			{ label = "BONUS", objective = challenge.bonus, earned = flags.bonus },
			{ label = "MASTERY", objective = challenge.mastery, earned = flags.mastery },
		}
		for i, entry in objectives do
			local row = frame({
				BackgroundColor3 = Theme.Color.Raised,
				Size = UDim2.fromScale(1, 0.18),
				LayoutOrder = 2 + i,
				ZIndex = 62,
				Parent = upper,
			}, { round(UDim.new(0, 8)) })
			star(row, entry.earned, 24, {
				Position = UDim2.new(0, 8, 0, 0),
				Size = UDim2.new(0, 28, 1, 0),
				ZIndex = 63,
			})
			Kit.label(entry.label, "Heading", 12, {
				Position = UDim2.new(0, 42, 0, 0),
				Size = UDim2.new(0, 66, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = if entry.earned then GOLD else Theme.Color.TextDim,
				ZIndex = 63,
				Parent = row,
			})
			Kit.label(entry.objective.text, "BodyBold", 16, {
				Position = UDim2.new(0, 110, 0, 0),
				Size = UDim2.new(1, -118, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 63,
				Parent = row,
			})
		end

		local rewardText = if flags.clear
			then "Every try earns 25 coins. Go get the stars you're missing."
			else `First clear: +{challenge.firstClearCoins} coins  ·  Every try: +25 coins`
		local footer = Kit.label(rewardText, "BodyBold", 15, {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -58),
			Size = UDim2.new(1, 0, 0, 20),
			TextColor3 = Theme.Color.Accent,
			ZIndex = 62,
			Parent = content,
		})

		local notNow = Kit.button("NOT NOW", "Secondary", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(0.38, -6, 0, Theme.ButtonHeight),
			ZIndex = 63,
			Parent = content,
		})
		local go = Kit.button(if flags.clear then "PLAY AGAIN" else "LET'S GO", "Primary", {
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.fromScale(1, 1),
			Size = UDim2.new(0.62, -6, 0, Theme.ButtonHeight),
			ZIndex = 63,
			Parent = content,
		})
		notNow.Activated:Connect(closeModal)
		local starting = false
		go.Activated:Connect(function()
			if starting then
				return
			end
			starting = true
			modalLayer:SetAttribute("Locked", true)
			Kit.setEnabled(go, false)
			Kit.setEnabled(notNow, false)
			go.Text = "STARTING..."
			footer.Text = rewardText
			footer.TextColor3 = Theme.Color.Accent
			task.spawn(function()
				local result = ClientState.startChallenge(challenge.id)
				if not alive then
					return
				end
				if result and result.ok then
					local lines = {}
					for _, entry in objectives do
						table.insert(lines, entry.objective.text)
					end
					showGetReady(character, character.colors, challenge.title, lines)
				else
					starting = false
					modalLayer:SetAttribute("Locked", false)
					Kit.setEnabled(go, true)
					Kit.setEnabled(notNow, true)
					go.Text = "TRY AGAIN"
					footer.TextColor3 = Theme.Color.Danger
					footer.Text = (result and result.error) or "Couldn't start the challenge. Try again."
				end
			end)
		end)
	end

	-- Carousel ---------------------------------------------------------------

	type CardEntry = { holder: Frame, scale: UIScale, dim: Frame, card: TextButton }
	local cards: { CardEntry } = {}
	local cardW, cardH, spacing = 260, 360, 280
	local placeCards: (animate: boolean) -> ()
	local dotsFrame: Frame? = nil
	local leftArrow: TextButton? = nil
	local rightArrow: TextButton? = nil
	local swipedAt = 0
	local dragStart: Vector2? = nil
	local dragCurrent: Vector2? = nil
	local function dragDistance(): number
		if dragStart and dragCurrent then
			return (dragCurrent - dragStart).Magnitude
		end
		return 0
	end

	local function allBossesCleared(): (boolean, number)
		local beaten = 0
		for _, chapter in list do
			local progress = chapterProgress(profile, chapter.id)
			if progress and progress.bossCleared then
				beaten += 1
			end
		end
		return beaten == #list and #list > 0, beaten
	end

	local function hostCard(parent: Frame, chapter: Types.ChapterDef): TextButton
		local character = chapter.character
		local c1, c2 = character.colors[1], character.colors[2] or character.colors[1]
		local stars = chapterStars(profile, chapter)
		local maxStars = #chapter.challenges * 3
		local progress = chapterProgress(profile, chapter.id)
		local firstId = if chapter.challenges[1] then chapter.challenges[1].id else ""
		local isOpen, reason = unlocked(firstId)

		local card = Kit.new("TextButton", {
			Name = "Card",
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Color.White,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 10,
			Parent = parent,
		}, {
			round(UDim.new(0, 22)),
			Kit.new("UIGradient", { Color = ColorSequence.new(c1, c2), Rotation = 150 }),
			Kit.stroke(Theme.Color.White, 2.5, 0.45),
		}) :: TextButton
		Kit.pressable(card, 0.97)

		-- poster texture: giant faint initials and a top glow
		Kit.label(character.initials, "Display", 400, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.4),
			Size = UDim2.fromScale(0.96, 0.6),
			TextTransparency = 0.9,
			ZIndex = 10,
			Parent = card,
		})
		frame({
			BackgroundColor3 = Theme.Color.Black,
			Position = UDim2.fromScale(0, 0.55),
			Size = UDim2.fromScale(1, 0.45),
			ZIndex = 10,
			Parent = card,
		}, {
			round(UDim.new(0, 22)),
			Kit.new("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.4, 0.45),
					NumberSequenceKeypoint.new(1, 0.25),
				}),
			}),
		})

		-- top row: chapter kicker and stars
		local kicker = frame({
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 0.35,
			Position = UDim2.new(0, 12, 0, 12),
			Size = UDim2.new(0.46, 0, 0.075, 0),
			ZIndex = 12,
			Parent = card,
		}, { round(UDim.new(0.5, 0)) })
		Kit.label(`CHAPTER {chapter.order}`, "Heading", 15, {
			Size = UDim2.fromScale(1, 1),
			ZIndex = 13,
			Parent = kicker,
		})
		local starChip = frame({
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 0.35,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 12),
			Size = UDim2.new(0.34, 0, 0.075, 0),
			ZIndex = 12,
			Parent = card,
		}, { round(UDim.new(0.5, 0)) })
		Kit.label(`★ {stars}/{maxStars}`, "Heading", 15, {
			Size = UDim2.fromScale(1, 1),
			TextColor3 = GOLD,
			ZIndex = 13,
			Parent = starChip,
		})

		-- the host's medallion with an orbiting ring of lights
		local medalBox = frame({
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.37),
			Size = UDim2.fromScale(0.62, 0.62),
			ZIndex = 11,
			Parent = card,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
		local halo = circle(medalBox, Theme.Color.White, UDim2.fromScale(1.15, 1.15), UDim2.fromScale(0.5, 0.5), 11)
		halo.BackgroundTransparency = 0.88
		local orbit = frame({
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1.06, 1.06),
			ZIndex = 11,
			Parent = medalBox,
		})
		for i = 0, 11 do
			local angle = math.rad(i * 30)
			circle(
				orbit,
				Theme.Color.White,
				UDim2.fromScale(0.035, 0.035),
				UDim2.fromScale(0.5 + 0.5 * math.cos(angle), 0.5 + 0.5 * math.sin(angle)),
				12
			).BackgroundTransparency = if i
						% 3
					== 0
				then 0
				else 0.5
		end
		viewLoop(
			orbit,
			TweenInfo.new(14, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false),
			{ Rotation = 360 }
		)
		local medal = circle(medalBox, c1, UDim2.fromScale(0.84, 0.84), UDim2.fromScale(0.5, 0.5), 13)
		Kit.gradient(c2, c1, 135).Parent = medal
		Kit.stroke(Theme.Color.White, 4).Parent = medal
		local inner = circle(medal, c1, UDim2.fromScale(0.82, 0.82), UDim2.fromScale(0.5, 0.5), 14)
		inner.BackgroundTransparency = 1
		Kit.stroke(Theme.Color.White, 2, 0.55).Parent = inner
		local initials = Kit.label(character.initials, "Display", 90, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.66, 0.46),
			ZIndex = 15,
			Parent = medal,
		})
		Kit.new("UIStroke", { Thickness = 2.5, Transparency = 0.45, Parent = initials })

		-- name, title, catchphrase
		Kit.label(string.upper(character.name), "Display", 30, {
			Position = UDim2.fromScale(0.06, 0.62),
			Size = UDim2.fromScale(0.88, 0.085),
			ZIndex = 12,
			Parent = card,
		})
		Kit.label(character.title, "BodyBold", 16, {
			Position = UDim2.fromScale(0.06, 0.705),
			Size = UDim2.fromScale(0.88, 0.05),
			TextColor3 = Color3.fromHex("#E6ECFF"),
			ZIndex = 12,
			Parent = card,
		})
		local bubble = frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.775),
			Size = UDim2.fromScale(0.86, 0.105),
			ZIndex = 12,
			Parent = card,
		}, { round(UDim.new(0, 12)) })
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0),
			Size = UDim2.fromOffset(12, 12),
			Rotation = 45,
			ZIndex = 12,
			Parent = bubble,
		})
		Kit.label(`"{character.catchphrase}"`, "BodyBold", 16, {
			Position = UDim2.fromScale(0.05, 0.1),
			Size = UDim2.fromScale(0.9, 0.8),
			TextColor3 = Color3.fromHex("#10162A"),
			ZIndex = 13,
			Parent = bubble,
		})

		-- footer: progress segments and what the chapter teaches
		for seg = 0, 2 do
			local segFrame = frame({
				BackgroundColor3 = Theme.Color.Black,
				BackgroundTransparency = 0.5,
				Position = UDim2.new(0.06 + seg * 0.297, 0, 0.905, 0),
				Size = UDim2.new(0.28, 0, 0.018, 0),
				ZIndex = 12,
				Parent = card,
			}, { round(UDim.new(0.5, 0)) })
			local fill = math.clamp((stars - seg * 6) / 6, 0, 1)
			if fill > 0 then
				frame({
					BackgroundColor3 = GOLD,
					Size = UDim2.fromScale(fill, 1),
					ZIndex = 13,
					Parent = segFrame,
				}, { round(UDim.new(0.5, 0)) })
			end
		end
		Kit.label(`Teaches: {chapter.theme}   ·   Tap to enter  ›`, "BodyBold", 14, {
			Position = UDim2.fromScale(0.06, 0.935),
			Size = UDim2.fromScale(0.88, 0.045),
			TextColor3 = Theme.Color.Text,
			ZIndex = 12,
			Parent = card,
		})

		-- status badges
		if progress and progress.mastered then
			kicker.BackgroundColor3 = GOLD
			kicker.BackgroundTransparency = 0
			local label = kicker:FindFirstChildOfClass("TextLabel")
			if label then
				label.Text = "MASTERED ★"
				label.TextColor3 = Color3.fromHex("#1A1200")
			end
		elseif progress and progress.bossCleared then
			local label = kicker:FindFirstChildOfClass("TextLabel")
			if label then
				label.Text = "BOSS BEATEN"
			end
		end

		if not isOpen then
			local veil = frame({
				Name = "Locked",
				BackgroundColor3 = Theme.Color.Background,
				BackgroundTransparency = 0.25,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 20,
				Parent = card,
			}, { round(UDim.new(0, 22)) })
			lockIcon(veil, 64, UDim2.fromScale(0.5, 0.37), 21, Theme.Color.Text)
			Kit.label("LOCKED", "Display", 26, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.55),
				Size = UDim2.fromScale(0.8, 0.07),
				ZIndex = 21,
				Parent = veil,
			})
			Kit.label(reason or "Clear the chapter before this one", "BodyBold", 16, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.63),
				Size = UDim2.fromScale(0.82, 0.1),
				TextColor3 = Theme.Color.TextDim,
				ZIndex = 21,
				Parent = veil,
			})
		end
		card:SetAttribute("Open", isOpen)
		card:SetAttribute("Reason", reason or "")
		return card
	end

	local function gauntletCard(parent: Frame): TextButton
		local open, beaten = allBossesCleared()
		local run = profile and profile.gauntlet
		local card = Kit.new("TextButton", {
			Name = "Gauntlet",
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Color.White,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 10,
			Parent = parent,
		}, {
			round(UDim.new(0, 22)),
			Kit.new("UIGradient", {
				Color = ColorSequence.new(Color3.fromHex("#12040A"), Color3.fromHex("#7F1D1D")),
				Rotation = 90,
			}),
			Kit.stroke(Color3.fromHex("#FF6A3D"), 2.5, 0.2),
		}) :: TextButton
		Kit.pressable(card, 0.97)

		-- embers along the bottom
		for i = 1, 5 do
			local ember =
				circle(card, Color3.fromHex("#FF6A3D"), UDim2.fromScale(0.3, 0.3), UDim2.fromScale(i / 6, 0.88), 10)
			ember.BackgroundTransparency = 0.82
			viewLoop(
				ember,
				TweenInfo.new(1 + i * 0.23, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ BackgroundTransparency = 0.95, Position = UDim2.fromScale(i / 6, 0.84) }
			)
		end

		local titleLabel = Kit.label("THE GAUNTLET", "Display", 40, {
			Position = UDim2.fromScale(0.06, 0.08),
			Size = UDim2.fromScale(0.88, 0.11),
			ZIndex = 12,
			Parent = card,
		})
		Kit.new(
			"UIStroke",
			{ Color = Color3.fromHex("#FF6A3D"), Thickness = 2, Transparency = 0.3, Parent = titleLabel }
		)
		Kit.label(`{gauntletRules.games} games in a row  ·  {gauntletRules.lives} lives`, "BodyBold", 18, {
			Position = UDim2.fromScale(0.06, 0.2),
			Size = UDim2.fromScale(0.88, 0.06),
			TextColor3 = Color3.fromHex("#FFD7C2"),
			ZIndex = 12,
			Parent = card,
		})

		-- the five games as a ladder of nodes
		local wins = if run and run.active then run.wins else 0
		local losses = if run and run.active then run.losses else 0
		for g = 1, gauntletRules.games do
			local x = 0.12 + (g - 1) * (0.76 / math.max(gauntletRules.games - 1, 1))
			if g > 1 then
				frame({
					BackgroundColor3 = if g <= wins + 1 then GOLD else Color3.fromHex("#5A1A1A"),
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.fromScale(x, 0.4),
					Size = UDim2.new(0.76 / math.max(gauntletRules.games - 1, 1), 0, 0, 4),
					ZIndex = 11,
					Parent = card,
				})
			end
			local node = circle(
				card,
				if g <= wins then GOLD else Color3.fromHex("#2A0C0C"),
				UDim2.fromScale(0.13, 0.13),
				UDim2.fromScale(x, 0.4),
				12
			)
			Kit.stroke(if g == gauntletRules.games then GOLD else Color3.fromHex("#FF6A3D"), 2).Parent = node
			Kit.label(if g == gauntletRules.games then "♛" else tostring(g), "Display", 20, {
				Size = UDim2.fromScale(0.7, 0.7),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				TextColor3 = if g <= wins then Color3.fromHex("#1A1200") else Theme.Color.Text,
				ZIndex = 13,
				Parent = node,
			})
		end

		-- lives
		for l = 1, gauntletRules.lives do
			heart(
				card,
				30,
				UDim2.fromScale(0.5 + (l - (gauntletRules.lives + 1) / 2) * 0.13, 0.54),
				12,
				if l > losses then Theme.Color.Danger else Color3.fromHex("#4A2020")
			)
		end

		local best = if run then run.bestWins else 0
		local info = if run and run.completed
			then "CHAMPION · You've beaten the Gauntlet"
			elseif run and run.active then `Run in progress: {run.wins} W · {run.losses} L`
			else `Best run: {best} win{if best == 1 then "" else "s"}`
		Kit.label(info, "Heading", 18, {
			Position = UDim2.fromScale(0.06, 0.62),
			Size = UDim2.fromScale(0.88, 0.06),
			TextColor3 = if run and run.completed then GOLD else Theme.Color.Text,
			ZIndex = 12,
			Parent = card,
		})
		Kit.label("Win it all: choose 1 of 3 Epic-or-better plays", "BodyBold", 14, {
			Position = UDim2.fromScale(0.06, 0.69),
			Size = UDim2.fromScale(0.88, 0.05),
			TextColor3 = Color3.fromHex("#FFD7C2"),
			ZIndex = 12,
			Parent = card,
		})

		local start = Kit.button(if run and run.active then "CONTINUE RUN" else "START GAUNTLET", "Primary", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.78),
			Size = UDim2.new(0.8, 0, 0, Theme.ButtonHeight),
			ZIndex = 14,
			Parent = card,
		})
		local status = Kit.label("", "BodyBold", 13, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0.78, Theme.ButtonHeight + 4),
			Size = UDim2.new(0.9, 0, 0, 16),
			TextColor3 = Theme.Color.Danger,
			ZIndex = 14,
			Parent = card,
		})

		if not open then
			Kit.setEnabled(start, false)
			local veil = frame({
				Name = "Locked",
				BackgroundColor3 = Theme.Color.Background,
				BackgroundTransparency = 0.3,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 20,
				Parent = card,
			}, { round(UDim.new(0, 22)) })
			lockIcon(veil, 64, UDim2.fromScale(0.5, 0.4), 21, Theme.Color.Text)
			Kit.label("LOCKED", "Display", 26, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.52),
				Size = UDim2.fromScale(0.8, 0.07),
				ZIndex = 21,
				Parent = veil,
			})
			Kit.label(`Beat all {#list} bosses to unlock  ·  {beaten}/{#list} beaten`, "BodyBold", 16, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.6),
				Size = UDim2.fromScale(0.84, 0.1),
				TextColor3 = Theme.Color.TextDim,
				ZIndex = 21,
				Parent = veil,
			})
		end
		card:SetAttribute("Open", open)
		local reasonText = `Beat all {#list} bosses to unlock the Gauntlet`
		if chapters and profile and typeof((chapters :: any).isGauntletUnlocked) == "function" then
			local ok, _, why = pcall((chapters :: any).isGauntletUnlocked, profile)
			if ok and typeof(why) == "string" then
				reasonText = why
			end
		end
		card:SetAttribute("Reason", reasonText)

		local busy = false
		viewConnect(start.Activated, function()
			if busy or not open then
				return
			end
			busy = true
			Kit.setEnabled(start, false)
			start.Text = "STARTING..."
			status.Text = ""
			task.spawn(function()
				local result = ClientState.startGauntlet()
				if not alive then
					return
				end
				if result and result.ok then
					showGetReady(nil, GAUNTLET_COLORS, `Game {wins + 1} of {gauntletRules.games}`, {
						`{gauntletRules.lives - losses} lives left`,
						"Win and keep going",
					})
				else
					status.Text = (result and result.error) or "Couldn't start the Gauntlet. Try again."
				end
				if start.Parent then
					Kit.setEnabled(start, true)
					start.Text = if run and run.active then "CONTINUE RUN" else "START GAUNTLET"
				end
				busy = false
			end)
		end)
		return card
	end

	local function setIndex(newIndex: number)
		local count = #cards
		if count == 0 then
			return
		end
		newIndex = math.clamp(newIndex, 1, count)
		if newIndex ~= index then
			index = newIndex
			placeCards(true)
		end
	end

	placeCards = function(animate: boolean)
		for i, entry in cards do
			local offset = i - index
			local target = UDim2.new(0.5, offset * spacing, 0.5, 0)
			local targetScale = if offset == 0 then 1 else 0.82
			entry.holder.Visible = math.abs(offset) <= 2
			entry.holder.ZIndex = 10 - math.abs(offset)
			if animate then
				Kit.tween(entry.holder, Theme.Motion.PanelIn, { Position = target })
				Kit.tween(entry.scale, Theme.Motion.PanelIn, { Scale = targetScale })
				Kit.tween(entry.dim, Theme.Motion.PanelIn, { BackgroundTransparency = if offset == 0 then 1 else 0.45 })
			else
				entry.holder.Position = target
				entry.scale.Scale = targetScale
				entry.dim.BackgroundTransparency = if offset == 0 then 1 else 0.45
			end
		end
		if leftArrow then
			leftArrow.Visible = index > 1
		end
		if rightArrow then
			rightArrow.Visible = index < #cards
		end
		local dots = dotsFrame
		if dots then
			for _, child in dots:GetChildren() do
				if child:IsA("Frame") then
					local i = child.LayoutOrder
					local active = i == index
					local color = if i <= #list and list[i] then list[i].character.colors[1] else GAUNTLET_COLORS[1]
					Kit.tween(child, Theme.Motion.Lift, {
						Size = UDim2.fromOffset(if active then 26 else 9, 9),
						BackgroundColor3 = if active then color else Theme.Color.Divider,
					})
				end
			end
		end
	end

	local function buildCarousel()
		table.clear(cards)
		local track = frame({
			Name = "Track",
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 1, -34),
			ZIndex = 8,
			Parent = body,
		})
		local entries = #list + 1
		for i = 1, entries do
			local holder = frame({
				Name = `Slot{i}`,
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(cardW, cardH),
				ZIndex = 10,
				Parent = track,
			})
			local scale = Kit.new("UIScale", { Parent = holder }) :: UIScale
			local card = if i <= #list then hostCard(holder, list[i]) else gauntletCard(holder)
			local dim = frame({
				Name = "Dim",
				BackgroundColor3 = Theme.Color.Background,
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 30,
				Active = false,
				Parent = holder,
			}, { round(UDim.new(0, 22)) })
			table.insert(cards, { holder = holder, scale = scale, dim = dim, card = card })

			viewConnect(card.Activated, function()
				if os.clock() - swipedAt < 0.25 or dragDistance() > 20 then
					return
				end
				if i ~= index then
					setIndex(i)
					return
				end
				if card:GetAttribute("Open") ~= true then
					shake(holder)
					local reason = card:GetAttribute("Reason")
					if typeof(reason) == "string" and reason ~= "" then
						toast(reason, "info")
					end
					return
				end
				if i <= #list then
					openChapter = i
					view = "chapter"
					render()
				end
			end)
		end

		-- arrows sit at the sides, mid-height (clear of the touch controls)
		local function arrow(text: string, side: number): TextButton
			local button = Kit.button(text, "Secondary", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(if side < 0 then 0 else 1, side * -40, 0.5, 0),
				Size = UDim2.fromOffset(52, 52),
				ZIndex = 35,
				Parent = track,
			})
			local corner = button:FindFirstChildOfClass("UICorner")
			if corner then
				corner.CornerRadius = UDim.new(0.5, 0)
			end
			local sizeLimit = button:FindFirstChildOfClass("UITextSizeConstraint")
			if sizeLimit then
				sizeLimit.MaxTextSize = 30
			end
			return button
		end
		leftArrow = arrow("‹", -1)
		rightArrow = arrow("›", 1)
		viewConnect((leftArrow :: TextButton).Activated, function()
			setIndex(index - 1)
		end)
		viewConnect((rightArrow :: TextButton).Activated, function()
			setIndex(index + 1)
		end)

		local dots = frame({
			Name = "Dots",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -12),
			Size = UDim2.fromOffset(entries * 30, 12),
			ZIndex = 8,
			Parent = body,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 7),
			}),
		})
		for i = 1, entries do
			frame({
				BackgroundColor3 = Theme.Color.Divider,
				Size = UDim2.fromOffset(9, 9),
				LayoutOrder = i,
				ZIndex = 8,
				Parent = dots,
			}, { round(UDim.new(0.5, 0)) })
		end
		dotsFrame = dots

		-- swipe
		local function isPointer(input: InputObject): boolean
			return input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
		end
		viewConnect(UserInputService.InputChanged, function(input: InputObject)
			if
				dragStart
				and (
					input.UserInputType == Enum.UserInputType.Touch
					or input.UserInputType == Enum.UserInputType.MouseMovement
				)
			then
				dragCurrent = Vector2.new(input.Position.X, input.Position.Y)
			end
		end)
		local function beginDrag(input: InputObject)
			if isPointer(input) then
				dragStart = Vector2.new(input.Position.X, input.Position.Y)
				dragCurrent = dragStart
			end
		end
		viewConnect(track.InputBegan, beginDrag)
		for _, entry in cards do
			viewConnect(entry.card.InputBegan, beginDrag)
		end
		viewConnect(UserInputService.InputEnded, function(input: InputObject)
			local startPos = dragStart
			if not startPos or not isPointer(input) then
				return
			end
			dragStart = nil
			dragCurrent = nil
			local dx = input.Position.X - startPos.X
			if math.abs(dx) > 45 then
				swipedAt = os.clock()
				setIndex(index + (if dx < 0 then 1 else -1))
			end
		end)
	end

	-- Chapter view -------------------------------------------------------------

	local function buildChapter(chapter: Types.ChapterDef)
		local character = chapter.character
		local c1, c2 = character.colors[1], character.colors[2] or character.colors[1]
		local stars = chapterStars(profile, chapter)
		local maxStars = #chapter.challenges * 3
		local progress = chapterProgress(profile, chapter.id)
		local size = root.AbsoluteSize
		local portrait = size.Y > size.X * 1.05

		starPillText.Text = `★ {stars}/{maxStars}`

		-- host panel
		local host = Kit.panel({ Name = "Host", ZIndex = 6, Parent = body })
		frame({ BackgroundColor3 = Theme.Color.White, Size = UDim2.fromScale(1, 1), ZIndex = 6, Parent = host }, {
			round(UDim.new(0, Theme.Radius.Panel)),
			Kit.new("UIGradient", {
				Color = ColorSequence.new(c1, c2),
				Rotation = 135,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.35),
					NumberSequenceKeypoint.new(1, 0.8),
				}),
			}),
		})
		local list_ = frame({ Name = "Path", BackgroundTransparency = 1, ZIndex = 6, Parent = body })
		if portrait then
			host.Position = UDim2.fromOffset(12, 6)
			host.Size = UDim2.new(1, -24, 0.36, 0)
			-- stops short of the bottom corners (touch controls); it scrolls
			list_.Position = UDim2.new(0, 12, 0.36, 18)
			list_.Size = UDim2.new(1, -24, 0.5, -18)
		else
			host.Position = UDim2.fromOffset(12, 6)
			host.Size = UDim2.new(0.36, 0, 0.84, -6)
			list_.Position = UDim2.new(0.36, 24, 0, 6)
			list_.Size = UDim2.new(0.64, -36, 0.84, -6)
		end

		-- info block and signature-play block inside the host panel
		local info = frame({ Name = "Info", BackgroundTransparency = 1, ZIndex = 7, Parent = host })
		local sig = frame({ Name = "Signature", BackgroundTransparency = 1, ZIndex = 7, Parent = host })
		if portrait then
			info.Position = UDim2.fromScale(0.03, 0.05)
			info.Size = UDim2.fromScale(0.66, 0.9)
			sig.Position = UDim2.fromScale(0.71, 0.04)
			sig.Size = UDim2.fromScale(0.27, 0.92)
		else
			info.Position = UDim2.fromScale(0.05, 0.03)
			info.Size = UDim2.fromScale(0.9, 0.56)
			sig.Position = UDim2.fromScale(0.05, 0.6)
			sig.Size = UDim2.fromScale(0.9, 0.38)
		end

		local medal = circle(info, c1, UDim2.fromScale(0.3, 0.3), UDim2.fromScale(0.15, 0.17), 8)
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(84, 84), Parent = medal })
		medal.AnchorPoint = Vector2.new(0, 0)
		medal.Position = UDim2.fromScale(0, 0)
		Kit.gradient(c2, c1, 135).Parent = medal
		Kit.stroke(Theme.Color.White, 3).Parent = medal
		Kit.label(character.initials, "Display", 34, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.64, 0.46),
			ZIndex = 9,
			Parent = medal,
		})
		Kit.label(string.upper(character.name), "Display", 24, {
			Position = UDim2.new(0.33, 0, 0, 0),
			Size = UDim2.new(0.67, 0, 0.16, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 8,
			Parent = info,
		})
		Kit.label(character.title, "BodyBold", 15, {
			Position = UDim2.new(0.33, 0, 0.16, 0),
			Size = UDim2.new(0.67, 0, 0.1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromHex("#E6ECFF"),
			ZIndex = 8,
			Parent = info,
		})
		Kit.label(`"{character.catchphrase}"`, "BodyBold", 16, {
			Position = UDim2.fromScale(0, 0.32),
			Size = UDim2.fromScale(1, 0.16),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.Text,
			ZIndex = 8,
			Parent = info,
		})
		Kit.label(`★ {stars} / {maxStars}`, "Display", 26, {
			Position = UDim2.fromScale(0, 0.5),
			Size = UDim2.fromScale(0.6, 0.16),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = GOLD,
			ZIndex = 8,
			Parent = info,
		})
		Kit.label(`Teaches: {chapter.theme}`, "BodyBold", 14, {
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.5, 0.12),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 8,
			Parent = info,
		})

		-- milestone track: 6 and 12 stars give a Chapter Pack, 18 the signature
		local track = frame({
			BackgroundColor3 = Theme.Color.Background,
			Position = UDim2.fromScale(0.02, 0.74),
			Size = UDim2.new(0.96, 0, 0, 10),
			ZIndex = 8,
			Parent = info,
		}, { round(UDim.new(0.5, 0)) })
		local fill = frame({
			BackgroundColor3 = GOLD,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 9,
			Parent = track,
		}, { round(UDim.new(0.5, 0)), Kit.gradient(Color3.fromHex("#FFE27A"), GOLD, 0) })
		Kit.tween(fill, TweenInfo.new(0.8, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(math.clamp(stars / math.max(maxStars, 1), 0, 1), 1),
		})
		local marks: { number } = table.clone(milestones)
		table.insert(marks, maxStars)
		for _, mark in marks do
			local reached = stars >= mark
			local claimed = progress and progress.starRewardsClaimed and progress.starRewardsClaimed[tostring(mark)]
			local isSignature = mark == maxStars
			local node = frame({
				BackgroundColor3 = if reached
					then (if isSignature then GOLD else Color3.fromHex("#A855F7"))
					else Theme.Color.Raised,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(mark / math.max(maxStars, 1), 0.5),
				Size = UDim2.fromOffset(24, 24),
				Rotation = if isSignature then 0 else 45,
				ZIndex = 10,
				Parent = track,
			}, {
				round(UDim.new(0, if isSignature then 12 else 5)),
				Kit.stroke(if reached then Theme.Color.White else Theme.Color.Divider, 2),
			})
			Kit.label(if reached or claimed then "✓" else "", "Heading", 14, {
				Size = UDim2.fromScale(1, 1),
				Rotation = if isSignature then 0 else -45,
				TextColor3 = Theme.Color.White,
				ZIndex = 11,
				Parent = node,
			})
			Kit.label(if isSignature then `{mark}★ Signature` else `{mark}★ Pack`, "BodyBold", 12, {
				AnchorPoint = Vector2.new(if isSignature then 1 else 0.5, 0),
				Position = UDim2.new(if isSignature then 1 else mark / math.max(maxStars, 1), 0, 1, 10),
				Size = UDim2.fromOffset(90, 16),
				TextXAlignment = if isSignature then Enum.TextXAlignment.Right else Enum.TextXAlignment.Center,
				TextColor3 = if reached then Theme.Color.Text else Theme.Color.TextDim,
				ZIndex = 9,
				Parent = track,
			})
		end

		-- signature play
		local mastered = progress ~= nil and progress.mastered == true
		Kit.label(if mastered then "SIGNATURE PLAY · YOURS" else "SIGNATURE PLAY", "Heading", 13, {
			Size = UDim2.fromScale(1, 0.12),
			TextColor3 = GOLD,
			ZIndex = 8,
			Parent = sig,
		})
		local slot = frame({
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.13),
			Size = UDim2.fromScale(1, 0.87),
			ZIndex = 8,
			Parent = sig,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }) })
		local def = Plays.get(chapter.signaturePlayId)
		local drewCard = false
		if def and PlayCard then
			local ok, card =
				pcall(PlayCard.new, def, nil, { compact = true, state = if mastered then "Normal" else "Locked" })
			if ok and card then
				card.AnchorPoint = Vector2.new(0.5, 0.5)
				card.Position = UDim2.fromScale(0.5, 0.5)
				card.Size = UDim2.fromScale(1, 1)
				card.Parent = slot
				drewCard = true
			end
		end
		if not drewCard then
			local stand = frame({
				BackgroundColor3 = Theme.Color.Raised,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 9,
				Parent = slot,
			}, { round(UDim.new(0, Theme.Radius.Card)), Kit.stroke(GOLD, Theme.Stroke.Card) })
			Kit.label(if def then def.name else "Signature play", "Heading", 18, {
				Position = UDim2.fromScale(0.08, 0.2),
				Size = UDim2.fromScale(0.84, 0.25),
				ZIndex = 10,
				Parent = stand,
			})
			if not mastered then
				lockIcon(stand, 34, UDim2.fromScale(0.5, 0.58), 11, Theme.Color.TextDim)
			end
		end
		if not mastered then
			local caption = frame({
				BackgroundColor3 = Theme.Color.Background,
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.new(0.5, 0, 1, -6),
				Size = UDim2.new(0.92, 0, 0.13, 0),
				ZIndex = 40,
				Parent = slot,
			}, { round(UDim.new(0.5, 0)), Kit.stroke(GOLD, 1, 0.3) })
			Kit.label(`Earn all {maxStars} ★`, "BodyBold", 13, {
				Size = UDim2.fromScale(1, 1),
				TextColor3 = GOLD,
				ZIndex = 41,
				Parent = caption,
			})
		end

		-- the path of challenges
		local scroller = Kit.new("ScrollingFrame", {
			Name = "Challenges",
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollBarThickness = 5,
			ScrollBarImageColor3 = Theme.Color.Divider,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ZIndex = 7,
			Parent = list_,
		}, {
			Kit.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 0) }),
			Kit.new("UIPadding", {
				PaddingRight = UDim.new(0, 8),
				PaddingBottom = UDim.new(0, 12),
				PaddingTop = UDim.new(0, 2),
			}),
		}) :: ScrollingFrame

		local nextMarked = false
		local previousCleared = true
		for i, challenge in chapter.challenges do
			local flags = starsOf(profile, challenge.id)
			local isOpen, reason = unlocked(challenge.id)
			local isBoss = challenge.isBoss
			local rowH = if isBoss then 138 else 112
			local nodeSize = if isBoss then 66 else 50
			local isNext = isOpen and not flags.clear and not nextMarked
			if isNext then
				nextMarked = true
			end

			local row = frame({
				Name = challenge.id,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, rowH),
				LayoutOrder = i,
				ZIndex = 7,
				Parent = scroller,
			})

			-- connector from the previous node
			if i > 1 then
				frame({
					BackgroundColor3 = if previousCleared then c1 else Theme.Color.Divider,
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.fromOffset(36, 0),
					Size = UDim2.new(0, 4, 0.5, 0),
					ZIndex = 7,
					Parent = row,
				})
			end
			if i < #chapter.challenges then
				frame({
					BackgroundColor3 = if flags.clear then c1 else Theme.Color.Divider,
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.new(0, 36, 0.5, 0),
					Size = UDim2.new(0, 4, 0.5, 0),
					ZIndex = 7,
					Parent = row,
				})
			end
			previousCleared = flags.clear

			local node = circle(
				row,
				if flags.clear then c1 elseif isOpen then Theme.Color.Raised else Theme.Color.Panel,
				UDim2.fromOffset(nodeSize, nodeSize),
				UDim2.new(0, 36, 0.5, 0),
				9
			)
			if flags.clear then
				Kit.gradient(c1, c2, 135).Parent = node
			end
			Kit.stroke(
				if isBoss then GOLD elseif isOpen then Theme.Color.White else Theme.Color.Divider,
				if isBoss then 3 else 2
			).Parent =
				node
			if isOpen or flags.clear then
				Kit.label(if isBoss then "♛" else tostring(challenge.order), "Display", if isBoss then 32 else 22, {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromScale(0.5, 0.5),
					Size = UDim2.fromScale(0.7, 0.7),
					TextColor3 = if isBoss and not flags.clear then GOLD else Theme.Color.Text,
					ZIndex = 10,
					Parent = node,
				})
			else
				lockIcon(node, nodeSize * 0.42, UDim2.fromScale(0.5, 0.5), 10, Theme.Color.TextDim)
			end
			if isNext then
				local ring = circle(row, c1, UDim2.fromOffset(nodeSize, nodeSize), UDim2.new(0, 36, 0.5, 0), 8)
				ring.BackgroundTransparency = 0.5
				viewLoop(
					ring,
					TweenInfo.new(1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out, -1, false),
					{ Size = UDim2.fromOffset(nodeSize * 1.6, nodeSize * 1.6), BackgroundTransparency = 1 }
				)
			end

			-- the challenge card
			local button = Kit.new("TextButton", {
				Name = "Card",
				Text = "",
				AutoButtonColor = false,
				BackgroundColor3 = if isBoss then Theme.Color.White else Theme.Color.Raised,
				BorderSizePixel = 0,
				Position = UDim2.new(0, 76, 0, 6),
				Size = UDim2.new(1, -78, 1, -12),
				ZIndex = 8,
				Parent = row,
			}, {
				round(UDim.new(0, Theme.Radius.Card)),
				Kit.stroke(
					if isBoss then GOLD elseif isNext then c1 else Theme.Color.Divider,
					if isBoss or isNext then 2 else 1
				),
			}) :: TextButton
			if isBoss then
				Kit.new("UIGradient", {
					Color = ColorSequence.new(c2:Lerp(Theme.Color.Background, 0.35), Theme.Color.Raised),
					Rotation = 0,
					Parent = button,
				})
			end
			local pressScale = Kit.new("UIScale", { Parent = button }) :: UIScale
			viewConnect(button.MouseButton1Down, function()
				Kit.tween(pressScale, Theme.Motion.Press, { Scale = 0.97 })
			end)
			viewConnect(button.MouseButton1Up, function()
				Kit.tween(pressScale, Theme.Motion.Release, { Scale = 1 })
			end)
			viewConnect(button.MouseLeave, function()
				Kit.tween(pressScale, Theme.Motion.Release, { Scale = 1 })
			end)

			local tag = if isBoss then `BOSS  ·  vs {character.name}` else `CHALLENGE {challenge.order}`
			Kit.label(tag, "Heading", 12, {
				Position = UDim2.new(0, 14, 0, 8),
				Size = UDim2.new(1, -130, 0, 14),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = if isBoss then GOLD elseif isNext then c1 else Theme.Color.TextDim,
				ZIndex = 9,
				Parent = button,
			})
			Kit.label(challenge.title, "Heading", if isBoss then 22 else 19, {
				Position = UDim2.new(0, 14, 0, 22),
				Size = UDim2.new(1, -130, 0, if isBoss then 28 else 24),
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 9,
				Parent = button,
			})
			local objectives: { ObjectiveRow } = {
				{ label = "CLEAR", objective = challenge.clear, earned = flags.clear },
				{ label = "BONUS", objective = challenge.bonus, earned = flags.bonus },
				{ label = "MASTERY", objective = challenge.mastery, earned = flags.mastery },
			}
			local lineTop = if isBoss then 54 else 48
			local lineH = if isBoss then 19 else 17
			for o, entry in objectives do
				local y = lineTop + (o - 1) * lineH
				star(button, entry.earned, 16, {
					Position = UDim2.new(0, 12, 0, y),
					Size = UDim2.fromOffset(18, lineH),
					ZIndex = 9,
				})
				Kit.label(entry.objective.text, "Body", 15, {
					Position = UDim2.new(0, 34, 0, y),
					Size = UDim2.new(1, -150, 0, lineH),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = if entry.earned then Theme.Color.Text else Theme.Color.TextDim,
					ZIndex = 9,
					Parent = button,
				})
			end

			-- right side: action or state
			local side = frame({
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -10, 0.5, 0),
				Size = UDim2.fromOffset(106, 60),
				ZIndex = 9,
				Parent = button,
			})
			if isOpen then
				local playChip = frame({
					BackgroundColor3 = if flags.clear then Theme.Color.Panel else Theme.Color.Accent,
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.fromScale(0.5, 0),
					Size = UDim2.fromOffset(98, 36),
					ZIndex = 10,
					Parent = side,
				}, {
					round(UDim.new(0, Theme.Radius.Button)),
					Kit.stroke(if flags.clear then Theme.Color.Divider else Theme.Color.Accent, 1),
				})
				Kit.label(if flags.clear then "REPLAY  ›" else "PLAY  ›", "Heading", 15, {
					Size = UDim2.fromScale(1, 1),
					TextColor3 = if flags.clear then Theme.Color.Text else Color3.fromHex("#1A1200"),
					ZIndex = 11,
					Parent = playChip,
				})
				Kit.label(
					if flags.clear then `{countStars(flags)}/3 stars` else `+{challenge.firstClearCoins} coins`,
					"BodyBold",
					13,
					{
						Position = UDim2.fromOffset(0, 40),
						Size = UDim2.new(1, 0, 0, 16),
						TextColor3 = if flags.clear then GOLD else Theme.Color.Accent,
						ZIndex = 10,
						Parent = side,
					}
				)
			else
				local veil = frame({
					BackgroundColor3 = Theme.Color.Background,
					BackgroundTransparency = 0.45,
					Size = UDim2.fromScale(1, 1),
					ZIndex = 12,
					Parent = button,
				}, { round(UDim.new(0, Theme.Radius.Card)) })
				Kit.label(reason or "Clear the one before it", "BodyBold", 13, {
					AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, -12, 0.5, 0),
					Size = UDim2.new(0, 110, 0.7, 0),
					TextXAlignment = Enum.TextXAlignment.Right,
					TextColor3 = Theme.Color.Text,
					ZIndex = 13,
					Parent = veil,
				})
			end

			viewConnect(button.Activated, function()
				if modalOpen then
					return
				end
				if not isOpen then
					shake(button)
					toast(reason or "Clear the challenge before this one first", "info")
					return
				end
				openIntro(chapter, challenge)
			end)

			-- slide in
			button.Position = UDim2.new(0, 76 + 40, 0, 6)
			task.delay(0.04 * i, function()
				if button.Parent then
					Kit.tween(button, Theme.Motion.PanelIn, { Position = UDim2.new(0, 76, 0, 6) })
				end
			end)
		end
	end

	local function buildEmpty()
		Kit.label("Challenges are warming up", "Display", 28, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.4),
			Size = UDim2.fromScale(0.8, 0.12),
			ZIndex = 8,
			Parent = body,
		})
		Kit.label("The Legends aren't here yet. Check back in a moment.", "Body", 18, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.8, 0.08),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 8,
			Parent = body,
		})
	end

	-- Render and layout --------------------------------------------------------

	local function layoutCarousel()
		local size = body.AbsoluteSize
		if size.X < 10 or size.Y < 10 then
			return
		end
		local availH = size.Y - 34 - 16
		local portrait = root.AbsoluteSize.Y > root.AbsoluteSize.X * 1.05
		if portrait then
			cardW = math.min(size.X * 0.74, availH * 0.7)
		else
			cardW = math.min(availH * 0.7, size.X * 0.42)
		end
		cardH = cardW / 0.7
		spacing = cardW * 0.92 + 16
		for _, entry in cards do
			entry.holder.Size = UDim2.fromOffset(cardW, cardH)
		end
		placeCards(false)
	end

	render = function()
		for _, c in viewConnections do
			c:Disconnect()
		end
		table.clear(viewConnections)
		for _, tween in viewLoops do
			tween:Cancel()
		end
		table.clear(viewLoops)
		body:ClearAllChildren()
		cards = {}
		dotsFrame = nil
		leftArrow = nil
		rightArrow = nil

		local total, maxTotal = 0, 0
		for _, chapter in list do
			total += chapterStars(profile, chapter)
			maxTotal += #chapter.challenges * 3
		end

		if #list == 0 then
			title.Text = "CHALLENGES"
			starPillText.Text = "★ 0"
			buildEmpty()
			return
		end
		if view == "chapter" and list[openChapter] then
			title.Text = `CHAPTER {list[openChapter].order}`
			buildChapter(list[openChapter])
		else
			view = "carousel"
			title.Text = "CHALLENGES"
			buildCarousel()
			layoutCarousel()
			starPillText.Text = `★ {total}/{maxTotal}`
		end
	end

	connect(back.Activated, function()
		if modalOpen then
			if modalLayer:GetAttribute("Locked") ~= true then
				closeModal()
			end
			return
		end
		if view == "chapter" then
			view = "carousel"
			index = openChapter
			render()
		else
			Router.back()
		end
	end)

	-- keyboard arrows on desktop
	connect(UserInputService.InputBegan, function(input: InputObject, processed: boolean)
		if processed or modalOpen or view ~= "carousel" then
			return
		end
		if input.KeyCode == Enum.KeyCode.Left or input.KeyCode == Enum.KeyCode.A then
			setIndex(index - 1)
		elseif input.KeyCode == Enum.KeyCode.Right or input.KeyCode == Enum.KeyCode.D then
			setIndex(index + 1)
		elseif input.KeyCode == Enum.KeyCode.Return and cards[index] then
			local slot = cards[index].holder
			local card = slot:FindFirstChildOfClass("TextButton")
			if card and card:GetAttribute("Open") == true and index <= #list then
				openChapter = index
				view = "chapter"
				render()
			end
		end
	end)

	local lastSize = Vector2.zero
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(function()
			local size = root.AbsoluteSize
			if size == lastSize then
				return
			end
			local wasPortrait = lastSize.Y > lastSize.X * 1.05
			local isPortrait = size.Y > size.X * 1.05
			lastSize = size
			if view == "chapter" and wasPortrait ~= isPortrait then
				render()
			elseif view == "carousel" then
				layoutCarousel()
			end
		end)
	end)

	-- start on the first chapter that isn't mastered yet
	for i, chapter in list do
		local progress = chapterProgress(profile, chapter.id)
		if not (progress and progress.mastered) then
			index = i
			break
		end
	end
	lastSize = root.AbsoluteSize
	render()

	local unsubscribe = ClientState.subscribe(function(newProfile)
		-- the first call hands back the profile we already built with
		local changed = newProfile ~= profile
		profile = newProfile
		if alive and changed then
			render()
		end
	end)

	return function()
		alive = false
		unsubscribe()
		for _, c in connections do
			c:Disconnect()
		end
		for _, c in viewConnections do
			c:Disconnect()
		end
		for _, tween in viewLoops do
			tween:Cancel()
		end
		for _, tween in modalLoops do
			tween:Cancel()
		end
	end
end
