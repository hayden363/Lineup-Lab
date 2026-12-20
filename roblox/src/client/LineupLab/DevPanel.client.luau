--!strict
-- Lineup Lab demo panel: a small floating "DEMO" button that opens a panel
-- for showing every feature without playing real matches (packs, coins,
-- plays, Challenges, Play Mastery, stadiums, cutscenes, receiver icons and
-- field effects, and a data reset).
--
-- It only appears when the server's DevService says this player is allowed
-- (any Studio test session, or the owner / an allow-listed user on a server
-- with DEMO_MODE on). Everything that changes data runs on the server; this
-- script only asks. The field effects preview is local to this screen.
--
-- In Studio, F4 also toggles the panel. (F9 is left alone because Roblox uses it
-- for the Developer Console.)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Ask the server first. No answer or not allowed: no panel at all.
local remotesFolder = ReplicatedStorage:WaitForChild("LineupLabRemotes", 30)
local found = if remotesFolder then remotesFolder:WaitForChild("DevCommand", 20) else nil
if not found or not found:IsA("RemoteFunction") then
	return
end
local remote = found :: RemoteFunction

type Result = { [string]: any }

local function invoke(command: string, args: { [string]: any }?): Result
	local ok, result = pcall(remote.InvokeServer, remote, command, args or {})
	if not ok or typeof(result) ~= "table" then
		return { ok = false, message = "No answer from the server." }
	end
	return result
end

local whoami = invoke("whoami")
if whoami.allowed ~= true then
	return
end
local IS_STUDIO_SESSION = whoami.studio == true

-- Modules ------------------------------------------------------------------

local Folder = script.Parent
local UI = Folder:WaitForChild("UI")
local Theme = require(UI:WaitForChild("Theme"))
local Kit = require(UI:WaitForChild("Kit"))

local function tryRequire(parent: Instance?, name: string): any
	if not parent then
		return nil
	end
	local module = parent:WaitForChild(name, 10)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if not ok then
		warn(`[DevPanel] {name} failed to load: {result}`)
		return nil
	end
	return result
end

local SharedFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Plays: any = tryRequire(SharedFolder, "Plays")
local Chapters: any = tryRequire(SharedFolder, "Chapters")
local Mastery: any = tryRequire(SharedFolder, "Mastery")
local Router: any = tryRequire(Folder, "Router")
local ClientState: any = tryRequire(Folder, "ClientState")
local FieldFolder = Folder.Parent and Folder.Parent:WaitForChild("Field", 10)
local ReceiverIcons: any = tryRequire(FieldFolder, "ReceiverIcons")
local FieldFX: any = tryRequire(FieldFolder, "FieldFX")

-- Look ---------------------------------------------------------------------

local PANEL_WIDTH = 360
local ROW = 44
local GAP = 6
local KIND_COLOR: { [string]: Color3 } = {
	success = Theme.Color.Field,
	error = Theme.Color.Danger,
	reward = Theme.Color.Accent,
	info = Color3.fromHex("#5BA8FF"),
}
local KIND_GLYPH: { [string]: string } = { success = "✓", error = "!", reward = "★", info = "i" }

do
	local old = playerGui:FindFirstChild("LineupLabDevPanel")
	if old then
		old:Destroy()
	end
end

local gui = Kit.new("ScreenGui", {
	Name = "LineupLabDevPanel",
	ResetOnSpawn = false,
	DisplayOrder = 60,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
	Parent = playerGui,
}) :: ScreenGui

local function smallText(button: TextButton, max: number)
	local constraint = button:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MaxTextSize = max
		constraint.MinTextSize = math.min(10, max)
	end
	local padding = button:FindFirstChildOfClass("UIPadding")
	if padding then
		padding.PaddingTop = UDim.new(0.26, 0)
		padding.PaddingBottom = UDim.new(0.26, 0)
	end
end

-- The DEMO button: top-left, under where screens put their Back button and
-- well away from the thumbstick and jump button at the bottom.
local demoButton = Kit.button("DEMO", "Primary", {
	Name = "DemoButton",
	Size = UDim2.fromOffset(76, ROW),
	Position = UDim2.fromOffset(8, 70),
	ZIndex = 10,
	Parent = gui,
})
smallText(demoButton, 16)

local panel = Kit.panel({
	Name = "Panel",
	Position = UDim2.fromOffset(8, 8),
	Size = UDim2.new(1, -16, 1, -16),
	Visible = false,
	ZIndex = 20,
	Parent = gui,
})
Kit.new("UISizeConstraint", { MaxSize = Vector2.new(PANEL_WIDTH, 660), Parent = panel })
local panelScale = Kit.new("UIScale", { Scale = 1, Parent = panel }) :: UIScale

-- Header
local header = Kit.new("Frame", {
	Name = "Header",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, -20, 0, ROW),
	Position = UDim2.fromOffset(10, 8),
	ZIndex = 21,
	Parent = panel,
}) :: Frame
Kit.label("LINEUP LAB DEMO", "Display", 20, {
	Size = UDim2.new(1, -150, 1, 0),
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 22,
	Parent = header,
})
local badge = Kit.new("Frame", {
	Name = "Mode",
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -52, 0.5, 0),
	Size = UDim2.fromOffset(92, 24),
	BackgroundColor3 = if IS_STUDIO_SESSION then Theme.Color.Field else Theme.Color.Accent,
	BorderSizePixel = 0,
	ZIndex = 22,
	Parent = header,
}, { Kit.corner(12) }) :: Frame
Kit.label(if IS_STUDIO_SESSION then "STUDIO" else "LIVE DEMO", "Heading", 13, {
	Size = UDim2.fromScale(1, 1),
	TextColor3 = Theme.Color.Background,
	ZIndex = 23,
	Parent = badge,
})
local closeButton = Kit.button("✕", "Secondary", {
	Name = "Close",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.fromOffset(ROW, ROW),
	ZIndex = 22,
	Parent = header,
})
smallText(closeButton, 18)

-- Result line, styled like the game's toasts
local statusCard = Kit.new("Frame", {
	Name = "Status",
	BackgroundColor3 = Theme.Color.Raised,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(10, 8 + ROW + 8),
	Size = UDim2.new(1, -20, 0, 46),
	ZIndex = 21,
	Parent = panel,
}, { Kit.corner(Theme.Radius.Button) }) :: Frame
local statusStroke = Kit.stroke(KIND_COLOR.info, 1.5, 0.35)
statusStroke.Parent = statusCard
local statusEdge = Kit.new("Frame", {
	BackgroundColor3 = KIND_COLOR.info,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(6, 8),
	Size = UDim2.new(0, 5, 1, -16),
	ZIndex = 22,
	Parent = statusCard,
}, { Kit.corner(3) }) :: Frame
local statusBadge = Kit.new("Frame", {
	BackgroundColor3 = KIND_COLOR.info,
	BorderSizePixel = 0,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 18, 0.5, 0),
	Size = UDim2.fromOffset(22, 22),
	ZIndex = 22,
	Parent = statusCard,
}, { Kit.corner(11) }) :: Frame
local statusGlyph = Kit.label("i", "Heading", 14, {
	Size = UDim2.fromScale(1, 1),
	TextColor3 = Theme.Color.Background,
	ZIndex = 23,
	Parent = statusBadge,
})
local statusText = Kit.label("Ready. Pick a feature to show.", "BodyBold", 15, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 48, 0.5, 0),
	Size = UDim2.new(1, -56, 1, -8),
	TextXAlignment = Enum.TextXAlignment.Left,
	ZIndex = 22,
	Parent = statusCard,
})

local function setStatus(text: string, kind: string?)
	local key = if kind and KIND_COLOR[kind] then kind else "info"
	local color = KIND_COLOR[key]
	statusText.Text = string.sub(text, 1, 160)
	statusGlyph.Text = KIND_GLYPH[key]
	statusEdge.BackgroundColor3 = color
	statusBadge.BackgroundColor3 = color
	statusStroke.Color = color
	Kit.pop(statusCard)
end

local scroll = Kit.new("ScrollingFrame", {
	Name = "Sections",
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Position = UDim2.fromOffset(10, 8 + ROW + 8 + 46 + 8),
	Size = UDim2.new(1, -20, 1, -(8 + ROW + 8 + 46 + 8 + 10)),
	CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	ScrollBarThickness = 4,
	ScrollBarImageColor3 = Theme.Color.Divider,
	ZIndex = 21,
	Parent = panel,
}, {
	Kit.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 12) }),
	Kit.new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }),
}) :: ScrollingFrame

-- Building blocks ------------------------------------------------------------

local sectionCount = 0

local function section(title: string, note: string?): Frame
	sectionCount += 1
	local frame = Kit.new("Frame", {
		Name = title,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = sectionCount,
		ZIndex = 21,
		Parent = scroll,
	}, {
		Kit.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, GAP) }),
	}) :: Frame
	Kit.label(string.upper(title), "Heading", 15, {
		Size = UDim2.new(1, 0, 0, 20),
		TextColor3 = Theme.Color.Accent,
		TextXAlignment = Enum.TextXAlignment.Left,
		LayoutOrder = 0,
		ZIndex = 22,
		Parent = frame,
	})
	if note then
		Kit.label(note, "Body", 13, {
			Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			TextScaled = false,
			TextSize = 13,
			TextColor3 = Theme.Color.TextDim,
			TextXAlignment = Enum.TextXAlignment.Left,
			LayoutOrder = 1,
			ZIndex = 22,
			Parent = frame,
		})
	end
	return frame
end

local rowCount = 10

local function grid(parent: Frame, columns: number): Frame
	rowCount += 1
	return Kit.new("Frame", {
		Name = "Row",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = rowCount,
		ZIndex = 21,
		Parent = parent,
	}, {
		Kit.new("UIGridLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			CellSize = UDim2.new(1 / columns, -GAP * (columns - 1) / columns, 0, ROW),
			CellPadding = UDim2.fromOffset(GAP, GAP),
		}),
	}) :: Frame
end

local buttonCount = 0

local function button(parent: Frame, text: string, style: Kit.ButtonStyle, onClick: (TextButton) -> ()): TextButton
	buttonCount += 1
	local b = Kit.button(text, style, { LayoutOrder = buttonCount, ZIndex = 22, Parent = parent })
	smallText(b, 15)
	b.Activated:Connect(function()
		if b.Active then
			onClick(b)
		end
	end)
	return b
end

-- A "◀ label ▶" picker. Returns a function that redraws the label.
local function picker(parent: Frame, label: () -> string, step: (delta: number) -> ()): () -> ()
	rowCount += 1
	local frame = Kit.new("Frame", {
		Name = "Picker",
		BackgroundColor3 = Theme.Color.Background,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, ROW),
		LayoutOrder = rowCount,
		ZIndex = 21,
		Parent = parent,
	}, { Kit.corner(Theme.Radius.Button), Kit.stroke(Theme.Color.Divider, 1) }) :: Frame
	local text = Kit.label("", "BodyBold", 14, {
		Position = UDim2.fromOffset(ROW + 4, 0),
		Size = UDim2.new(1, -(ROW + 4) * 2, 1, 0),
		ZIndex = 22,
		Parent = frame,
	})
	local function redraw()
		text.Text = label()
	end
	local left = Kit.button("◀", "Secondary", { Size = UDim2.fromOffset(ROW, ROW), ZIndex = 22, Parent = frame })
	local right = Kit.button("▶", "Secondary", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(ROW, ROW),
		ZIndex = 22,
		Parent = frame,
	})
	smallText(left, 14)
	smallText(right, 14)
	left.Activated:Connect(function()
		step(-1)
		redraw()
	end)
	right.Activated:Connect(function()
		step(1)
		redraw()
	end)
	redraw()
	return redraw
end

-- Running commands -------------------------------------------------------------

local busy = false

local function run(command: string, args: { [string]: any }?, after: ((Result) -> ())?)
	if busy then
		setStatus("Still working on the last one...", "info")
		return
	end
	busy = true
	setStatus("Working...", "info")
	task.spawn(function()
		local result = invoke(command, args)
		busy = false
		local ok = result.ok == true
		local message = if typeof(result.message) == "string" then result.message elseif ok then "Done." else "Failed."
		setStatus(message, if ok then "success" else "error")
		if ok and after then
			after(result)
		end
	end)
end

local function inMatchView(): boolean
	return player:GetAttribute("LineupLabInMatch") == true
end

-- Hides the menu so the 3D world shows (stadiums, field effects).
local function ensureMatchView()
	if not inMatchView() then
		invoke("matchView", { on = true })
	end
end

local function profile(): any
	return if ClientState then ClientState.get() else nil
end

local function openScreen(name: string)
	task.spawn(function()
		if inMatchView() then
			invoke("matchView", { on = false })
			-- let the menu come back (it reopens the Hub) before switching
			local started = os.clock()
			while inMatchView() and os.clock() - started < 2 do
				task.wait(0.05)
			end
			task.wait(0.1)
		end
		if not Router then
			setStatus("The menu isn't loaded.", "error")
			return
		end
		local ok = pcall(Router.show, name)
		setStatus(if ok then `Opened {name}.` else `Couldn't open {name}.`, if ok then "success" else "error")
	end)
end

-- Sections -----------------------------------------------------------------

local STUDIO_NOTE = if IS_STUDIO_SESSION then nil else "Studio only today: these need a Studio test session."

do -- Menus
	local s = section("Menus", "Jump to a screen, or hide the menu to see the 3D world.")
	local row = grid(s, 3)
	button(row, "Hub", "Secondary", function()
		openScreen("Hub")
	end)
	button(row, "My Team", "Secondary", function()
		openScreen("MyTeam")
	end)
	button(row, "Challenges", "Secondary", function()
		openScreen("Challenges")
	end)
	local row2 = grid(s, 2)
	button(row2, "Hide menu", "Ghost", function()
		run("matchView", { on = true })
	end)
	button(row2, "Show menu", "Ghost", function()
		run("matchView", { on = false })
	end)
end

do -- Packs
	local s = section("Packs", "Adds unopened packs. Open them in My Team for the reveal.")
	local row = grid(s, 2)
	button(row, "Rookie Playbook", "Secondary", function()
		run("pack", { packId = "rookie", count = 1 })
	end)
	button(row, "Lab Pack x3", "Secondary", function()
		run("pack", { packId = "standard", count = 3 })
	end)
	button(row, "Chapter Pack x2", "Secondary", function()
		run("pack", { packId = "chapter", count = 2 })
	end)
	button(row, "Daily Drive", "Primary", function()
		run("dailyDrive", { bypass = false })
	end)
	local row2 = grid(s, 1)
	button(row2, "Daily Drive again (skip daily limit)", "Secondary", function()
		run("dailyDrive", { bypass = true })
	end)
end

do -- Coins
	local s = section("Coins")
	local row = grid(s, 4)
	button(row, "+500", "Secondary", function()
		run("coins", { amount = 500 })
	end)
	button(row, "+750", "Secondary", function()
		run("coins", { amount = 750 })
	end)
	button(row, "+5000", "Secondary", function()
		run("coins", { amount = 5000 })
	end)
	button(row, "Zero", "Ghost", function()
		run("coins", { amount = -1000000 })
	end)
end

do -- Heroes
	local s = section(
		"Heroes",
		STUDIO_NOTE
			or "Hero packs, a demo win (the first one gives Rookie Heroes) and Hero XP. Rewards show while the menu is up."
	)
	local row = grid(s, 2)
	button(row, "Give Rookie Heroes pack", "Secondary", function()
		run("heroPack", { packId = "hero_first", count = 1 })
	end)
	button(row, "Give Hero Pack", "Secondary", function()
		run("heroPack", { packId = "hero", count = 1 })
	end)
	button(row, "Play a demo win", "Primary", function()
		run("demoWin", { won = true })
	end)
	button(row, "+500 XP to my QB", "Secondary", function()
		local data = profile()
		local lineup = if typeof(data) == "table" then data.heroLineup else nil
		local qb = if typeof(lineup) == "table" then lineup.QB else nil
		if typeof(qb) ~= "string" then
			setStatus("No QB in your lineup yet. Open the Rookie Heroes pack first.", "error")
			return
		end
		run("heroXp", { heroId = qb, amount = 500 })
	end)
	local row2 = grid(s, 2)
	button(row2, "Open Heroes screen", "Secondary", function()
		openScreen("Heroes")
	end)
	local armedUntil = 0
	local label = "Reset heroes"
	button(row2, label, "Danger", function(b)
		if os.clock() > armedUntil then
			armedUntil = os.clock() + 4
			b.Text = "Tap again to reset"
			setStatus("Tap Reset heroes again within 4 seconds to clear every hero.", "error")
			task.delay(4, function()
				if os.clock() >= armedUntil then
					b.Text = label
				end
			end)
			return
		end
		armedUntil = 0
		b.Text = label
		run("heroReset")
	end)
end

-- Play picker shared by Plays and Mastery
local playList: { any } = if Plays then Plays.LIST else {}
local playIndex = 1
-- start on a Rookie Playbook play, so Mastery works on a card you own
for i, def in playList do
	if def.id == "four_verts" then
		playIndex = i
		break
	end
end
local redrawPlay: () -> () = function() end

local function selectedPlay(): any
	return playList[playIndex]
end

local function playLabel(): string
	local def = selectedPlay()
	if not def then
		return "No plays loaded"
	end
	local data = profile()
	local owned = data and data.plays and data.plays[def.id]
	local tier = if owned and typeof(owned.tier) == "number" then owned.tier else 0
	local ownedText = if owned then `T{tier}` else "not owned"
	return `{def.name} · {def.type} · {def.rarity} · {ownedText}`
end

do -- Plays and Mastery
	local s = section("Plays and Mastery", STUDIO_NOTE or "Mastery tiers normally come from real games.")
	redrawPlay = picker(s, playLabel, function(delta)
		if #playList > 0 then
			playIndex = (playIndex - 1 + delta) % #playList + 1
		end
	end)
	local row = grid(s, 2)
	button(row, "Give this play", "Secondary", function()
		local def = selectedPlay()
		if def then
			run("play", { playId = def.id })
		end
	end)
	button(row, "Give every play", "Secondary", function()
		run("allPlays")
	end)
	button(row, "+1 Mastery progress", "Secondary", function()
		local def = selectedPlay()
		if def then
			run("mastery", { playId = def.id, amount = 1 })
		end
	end)
	button(row, "Finish next tier", "Primary", function()
		local def = selectedPlay()
		local data = profile()
		local owned = def and data and data.plays and data.plays[def.id]
		local tier = if owned and typeof(owned.tier) == "number" then owned.tier else 0
		if def then
			run("masteryTier", { playId = def.id, tier = math.min(tier + 1, 5) })
		end
	end)
	local tiers = grid(s, 5)
	for tier = 1, 5 do
		local tierDef = Mastery and Mastery.tierDef(tier)
		local name = if tierDef then tierDef.name else `T{tier}`
		button(tiers, if tier == 5 then "Legend" else name, "Ghost", function()
			local def = selectedPlay()
			if def then
				run("masteryTier", { playId = def.id, tier = tier })
			end
		end)
	end
end

do -- Challenges
	local chapters: { any } = if Chapters then Chapters.LIST else {}
	local chapterIndex = 1
	local challengeIndex = 1
	local s = section("Challenges", STUDIO_NOTE or "Scores a challenge with the stars you pick, then shows the result.")

	local function chapter(): any
		return chapters[chapterIndex]
	end
	local function challenge(): any
		local c = chapter()
		return c and c.challenges[challengeIndex]
	end
	local function starsFor(challengeId: string): string
		local data = profile()
		local progress = data and data.challenges and data.challenges[challengeId]
		local stars = progress and progress.stars
		if not stars then
			return "☆☆☆"
		end
		return (if stars.clear then "★" else "☆")
			.. (if stars.bonus then "★" else "☆")
			.. (if stars.mastery then "★" else "☆")
	end

	local redrawChallenge: () -> () = function() end
	picker(s, function()
		local c = chapter()
		return if c then `Ch {c.order}: {c.character.name}` else "No chapters loaded"
	end, function(delta)
		if #chapters > 0 then
			chapterIndex = (chapterIndex - 1 + delta) % #chapters + 1
			challengeIndex = 1
			redrawChallenge()
		end
	end)
	redrawChallenge = picker(s, function()
		local c = challenge()
		if not c then
			return "-"
		end
		local tag = if c.isBoss then "Boss" else `#{c.order}`
		return `{tag} {c.title} {starsFor(c.id)}`
	end, function(delta)
		local c = chapter()
		if c and #c.challenges > 0 then
			challengeIndex = (challengeIndex - 1 + delta) % #c.challenges + 1
		end
	end)

	local starsRow = grid(s, 4)
	for stars = 0, 3 do
		local text = if stars == 0 then "Lose" else string.rep("★", stars)
		button(starsRow, text, if stars == 3 then "Primary" else "Secondary", function()
			local c = challenge()
			if c then
				run("challenge", { challengeId = c.id, stars = stars }, function()
					task.delay(0.5, redrawChallenge)
				end)
			end
		end)
	end
	local row = grid(s, 1)
	button(row, "Clear whole chapter (18 stars)", "Secondary", function()
		local c = chapter()
		if c then
			run("chapter", { chapterId = c.id }, function()
				task.delay(0.5, redrawChallenge)
			end)
		end
	end)
	local gauntlet = grid(s, 2)
	button(gauntlet, "Gauntlet: win", "Secondary", function()
		run("gauntlet", { won = true })
	end)
	button(gauntlet, "Gauntlet: loss", "Ghost", function()
		run("gauntlet", { won = false })
	end)

	if ClientState then
		ClientState.subscribe(function()
			redrawChallenge()
			redrawPlay()
		end)
	end
end

do -- Stadiums
	local s = section("Stadiums", "Builds around the field part (a temporary field if none). Hides the menu.")
	local row = grid(s, 2)
	local function build(style: string)
		run("stadium", { style = style, teleport = true }, function()
			ensureMatchView()
		end)
	end
	button(row, "Grand (Next Game)", "Primary", function()
		build("Grand")
	end)
	button(row, "The Lot (Friend)", "Primary", function()
		build("Lot")
	end)
	local row2 = grid(s, 3)
	button(row2, "Night lights", "Secondary", function()
		run("lights")
	end)
	button(row2, "Go to field", "Secondary", function()
		run("toField", nil, function()
			ensureMatchView()
		end)
	end)
	button(row2, "Remove", "Ghost", function()
		run("clearStadium")
	end)
end

do -- Cutscenes
	local s = section("Cutscenes", "Played by the server, like the real game will.")
	local row = grid(s, 2)
	for _, name in { "Intro", "WelcomeBack", "Kickoff", "Touchdown", "FirstWin" } do
		button(row, if name == "WelcomeBack" then "Welcome Back" else name, "Secondary", function()
			run("cutscene", { name = name })
		end)
	end
end

-- Field FX preview (local only) ----------------------------------------------

local rigFolder: Folder? = nil
local rigs: { Model } = {}
local rigKeys = { "X", "Y", "RB", "A", "B" }
local primaryIndex = 2
local rbCovered = false
local streakOn = false
local routeConn: RBXScriptConnection? = nil
local fieldForward = Vector3.new(0, 0, -1)

local TEAM_COLOR = Color3.fromHex("#2563EB")
local PANTS = Color3.fromHex("#E5E7EB")
local SKIN = Color3.fromHex("#8D5A3B")

local function stopRoutes()
	local conn = routeConn
	if conn then
		conn:Disconnect()
		routeConn = nil
	end
end

local function clearRigs()
	stopRoutes()
	if ReceiverIcons then
		pcall(ReceiverIcons.hide)
	end
	if FieldFX then
		pcall(FieldFX.clear)
	end
	if rigFolder then
		rigFolder:Destroy()
		rigFolder = nil
	end
	table.clear(rigs)
	streakOn = false
	rbCovered = false
end

local function rigPart(model: Model, name: string, size: Vector3, offset: CFrame, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = true
	part:SetAttribute("Offset", offset)
	part.Parent = model
	return part
end

-- A simple blocky player, built locally. Facing `facing` at `base` (ground).
local function makeRig(key: string, number: number, base: Vector3, facing: Vector3): Model
	local model = Instance.new("Model")
	model.Name = `DemoReceiver_{key}`
	model:SetAttribute("TeamColor", TEAM_COLOR)
	local pivot = CFrame.lookAt(base + Vector3.new(0, 3, 0), base + Vector3.new(0, 3, 0) + facing)

	local root = rigPart(model, "HumanoidRootPart", Vector3.new(2, 2, 1), CFrame.new(), TEAM_COLOR)
	root.Transparency = 1
	local torso = rigPart(model, "Torso", Vector3.new(2, 2, 1), CFrame.new(), TEAM_COLOR)
	rigPart(model, "Left Leg", Vector3.new(1, 2, 1), CFrame.new(-0.5, -2, 0), PANTS)
	rigPart(model, "Right Leg", Vector3.new(1, 2, 1), CFrame.new(0.5, -2, 0), PANTS)
	rigPart(model, "Left Arm", Vector3.new(1, 2, 1), CFrame.new(-1.5, 0, 0), SKIN)
	rigPart(model, "Right Arm", Vector3.new(1, 2, 1), CFrame.new(1.5, 0, 0), SKIN)
	local head = rigPart(model, "Head", Vector3.new(1.3, 1.3, 1.3), CFrame.new(0, 1.65, 0), TEAM_COLOR)
	head.Shape = Enum.PartType.Ball
	rigPart(model, "Facemask", Vector3.new(0.9, 0.35, 0.2), CFrame.new(0, 1.45, -0.65), Theme.Color.Text)

	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local surface = Instance.new("SurfaceGui")
		surface.Face = face
		surface.CanvasSize = Vector2.new(100, 100)
		surface.LightInfluence = 0.6
		surface.Parent = torso
		Kit.label(tostring(number), "Display", 70, {
			Size = UDim2.fromScale(1, 1),
			TextColor3 = Theme.Color.White,
			Parent = surface,
		})
	end

	model.PrimaryPart = root
	for _, child in model:GetChildren() do
		if child:IsA("BasePart") then
			local offset = child:GetAttribute("Offset")
			child.CFrame = pivot * (if typeof(offset) == "CFrame" then offset else CFrame.new())
		end
	end
	return model
end

local function groundAt(position: Vector3): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	if player.Character then
		table.insert(ignore, player.Character)
	end
	if rigFolder then
		table.insert(ignore, rigFolder)
	end
	params.FilterDescendantsInstances = ignore
	local hit = Workspace:Raycast(position + Vector3.new(0, 40, 0), Vector3.new(0, -200, 0), params)
	return if hit then hit.Position else position
end

local function rigHead(model: Model): Vector3
	local head = model:FindFirstChild("Head")
	return if head and head:IsA("BasePart") then head.Position else model:GetPivot().Position
end

local function spawnReceivers()
	clearRigs()
	local camera = Workspace.CurrentCamera
	if not camera then
		setStatus("No camera.", "error")
		return
	end
	local look = camera.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	fieldForward = if flat.Magnitude > 0.1 then flat.Unit else Vector3.new(0, 0, -1)
	local right = fieldForward:Cross(Vector3.yAxis)
	local origin = camera.CFrame.Position + fieldForward * 26

	local folder = Instance.new("Folder")
	folder.Name = "LineupLabDemoRigs"
	folder.Parent = Workspace
	rigFolder = folder

	-- X wide left, Y slot left, RB in the backfield, A slot right, B wide right
	local slots = { { -16, 0 }, { -7, 1 }, { 0, -5 }, { 7, 1 }, { 16, 0 } }
	local numbers = { 11, 87, 22, 18, 81 }
	for i, slot in slots do
		local base = groundAt(origin + right * slot[1] + fieldForward * slot[2])
		local rig = makeRig(rigKeys[i], numbers[i], base, fieldForward)
		rig.Parent = folder
		table.insert(rigs, rig)
	end

	if ReceiverIcons then
		ReceiverIcons.show(rigs, {
			primary = rigKeys[primaryIndex],
			onPick = function(key: string, receiver: Model)
				setStatus(`Threw to {key}. (The real game passes the ball here.)`, "success")
				if FieldFX then
					FieldFX.burst("Catch", rigHead(receiver))
				end
				ReceiverIcons.hide()
			end,
		})
	end
	if FieldFX then
		FieldFX.setControlled(rigs[2])
	end
	setStatus("5 receivers with icons. Press a button, 1-5, or tap a badge.", "success")
end

-- Simple routes in (right, downfield) studs: go, slant, flat, curl, post.
local ROUTES: { { Vector2 } } = {
	{ Vector2.new(0, 34) },
	{ Vector2.new(0, 6), Vector2.new(10, 20) },
	{ Vector2.new(-4, 3), Vector2.new(-14, 5) },
	{ Vector2.new(0, 16), Vector2.new(-1, 13) },
	{ Vector2.new(0, 16), Vector2.new(-8, 32) },
}
local RUN_SPEED = 16

local function runRoutes()
	if #rigs == 0 then
		setStatus("Spawn the receivers first.", "error")
		return
	end
	stopRoutes()
	local right = fieldForward:Cross(Vector3.yAxis)
	type Plan = { model: Model, points: { Vector3 }, travelled: number }
	local plans: { Plan } = {}
	for i, rig in rigs do
		local start = rig:GetPivot().Position
		local points = { start }
		for _, offset in ROUTES[i] or {} do
			table.insert(points, start + right * offset.X + fieldForward * offset.Y)
		end
		table.insert(plans, { model = rig, points = points, travelled = 0 })
	end
	if FieldFX then
		FieldFX.setBallCarrier(nil)
	end
	routeConn = RunService.Heartbeat:Connect(function(dt: number)
		local moving = false
		for _, plan in plans do
			if plan.model.Parent then
				plan.travelled += RUN_SPEED * dt
				local remaining = plan.travelled
				for j = 1, #plan.points - 1 do
					local a, b = plan.points[j], plan.points[j + 1]
					local length = (b - a).Magnitude
					if remaining <= length or j == #plan.points - 1 then
						local alpha = if length > 0 then math.clamp(remaining / length, 0, 1) else 1
						local position = a:Lerp(b, alpha)
						local dir = if length > 0 then (b - a).Unit else fieldForward
						plan.model:PivotTo(CFrame.lookAt(position, position + dir))
						if alpha < 1 then
							moving = true
						end
						break
					end
					remaining -= length
				end
			end
		end
		if not moving then
			stopRoutes()
		end
	end)
	setStatus("Routes running. Icons stay above the heads.", "success")
end

local function needRigs(): boolean
	if #rigs == 0 then
		setStatus("Spawn the receivers first.", "error")
		return false
	end
	return true
end

local function burst(kind: string)
	if not FieldFX then
		setStatus("FieldFX isn't loaded.", "error")
		return
	end
	if not needRigs() then
		return
	end
	local target = rigs[primaryIndex] or rigs[1]
	local position = if kind == "Catch" or kind == "Interception" then rigHead(target) else target:GetPivot().Position
	local ok = pcall(FieldFX.burst, kind, position)
	setStatus(if ok then `{kind} burst.` else `{kind} burst failed.`, if ok then "success" else "error")
end

do -- Field FX
	local s = section("Field FX preview", "Local preview: spawns 5 receivers in front of the camera. Hides the menu.")
	local row = grid(s, 2)
	button(row, "Spawn receivers", "Primary", function()
		task.spawn(function()
			ensureMatchView()
			spawnReceivers()
		end)
	end)
	button(row, "Run routes", "Primary", function()
		runRoutes()
	end)
	button(row, "Next primary read", "Secondary", function()
		if not needRigs() then
			return
		end
		primaryIndex = primaryIndex % #rigKeys + 1
		if ReceiverIcons then
			ReceiverIcons.setPrimary(rigKeys[primaryIndex])
		end
		setStatus(`Primary read: {rigKeys[primaryIndex]}.`, "success")
	end)
	button(row, "Cover / uncover RB", "Secondary", function()
		if not needRigs() then
			return
		end
		rbCovered = not rbCovered
		if ReceiverIcons then
			ReceiverIcons.setCovered("RB", rbCovered)
		end
		setStatus(if rbCovered then "RB covered (badge dims)." else "RB open again.", "success")
	end)
	button(row, "Ball carrier", "Secondary", function()
		if not needRigs() or not FieldFX then
			return
		end
		local carrier = rigs[primaryIndex] or rigs[1]
		FieldFX.setBallCarrier(carrier)
		setStatus(`{carrier.Name}: ball carrier outline and ring.`, "success")
	end)
	button(row, "Hot streak", "Secondary", function()
		if not needRigs() or not FieldFX then
			return
		end
		streakOn = not streakOn
		FieldFX.hotStreak(rigs[1], streakOn)
		setStatus(if streakOn then "X is on fire (hot streak)." else "Hot streak off.", "success")
	end)
	local bursts = grid(s, 3)
	for _, kind in { "Juke", "Catch", "BigHit", "Touchdown", "Interception" } do
		button(
			bursts,
			if kind == "BigHit" then "Big Hit" elseif kind == "Interception" then "Pick" else kind,
			"Ghost",
			function()
				burst(kind)
			end
		)
	end
	button(bursts, "Clear", "Danger", function()
		clearRigs()
		setStatus("Preview cleared.", "info")
	end)
end

do -- Reset
	local s = section("Reset", STUDIO_NOTE or "Wipes your Lineup Lab data and gives a fresh Rookie Playbook.")
	local row = grid(s, 1)
	local armedUntil = 0
	local label = "Reset my data"
	button(row, label, "Danger", function(b)
		if os.clock() > armedUntil then
			armedUntil = os.clock() + 4
			b.Text = "Tap again to reset"
			setStatus("Tap Reset again within 4 seconds to confirm.", "error")
			task.delay(4, function()
				if os.clock() >= armedUntil then
					b.Text = label
				end
			end)
			return
		end
		armedUntil = 0
		b.Text = label
		run("reset", { confirm = "RESET" })
	end)
end

-- Open / close -----------------------------------------------------------------

local open = false

local function setOpen(value: boolean)
	open = value
	panel.Visible = value
	demoButton.Visible = not value
	if value then
		panelScale.Scale = 0.94
		Kit.tween(panelScale, Theme.Motion.Release, { Scale = 1 })
		redrawPlay()
	end
end

demoButton.Activated:Connect(function()
	setOpen(true)
end)
closeButton.Activated:Connect(function()
	setOpen(false)
end)

if RunService:IsStudio() then
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if not gameProcessed and input.KeyCode == Enum.KeyCode.F4 then
			setOpen(not open)
		end
	end)
end

-- Stay out of the way of cutscenes: hide while the cinematic overlay is up.
local function watchOverlay(child: Instance)
	if child.Name ~= "CinematicOverlay" or not child:IsA("ScreenGui") then
		return
	end
	local overlay = child :: ScreenGui
	local function update()
		gui.Enabled = not overlay.Enabled
	end
	overlay:GetPropertyChangedSignal("Enabled"):Connect(update)
	overlay.AncestryChanged:Connect(function()
		if not overlay:IsDescendantOf(playerGui) then
			gui.Enabled = true
		end
	end)
	update()
end

for _, child in playerGui:GetChildren() do
	watchOverlay(child)
end
playerGui.ChildAdded:Connect(watchOverlay)

setStatus(
	if IS_STUDIO_SESSION then "Studio session: every tool works." else "Live demo server: some tools are Studio-only.",
	"info"
)
