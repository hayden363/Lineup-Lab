--!strict
-- Lineup Lab menu bootstrap: builds the UI, registers every screen and
-- overlay, and opens the right thing at the right time (first pack, reward
-- choices, challenge results, server notices).
--
-- WIRING NOTE: when this goes into the place file, remove the old menu from
-- the existing game first: the Quick Slants starter pack and the old Season,
-- 1v1 and Career screens (and the old My Team screen). Their jobs now live in
-- Next Game (Matchup), Play a Friend (FriendPicker), Challenges and MyTeam.
--
-- Living with the cinematics: this script shares the Client folder with
-- Cinematic/ and IntroController and only uses them to play the FirstWin
-- scene before the first Hero Pack opens. While the
-- cinematic overlay (PlayerGui.CinematicOverlay) is up, the menu is hidden so
-- the intro and cutscenes play on a clear screen, and the first-pack reveal
-- waits until the intro is over.
--
-- In a match: when the game sets the player attribute "LineupLabInMatch" to
-- true, the menu hides; when it goes back to false, the menu returns to the
-- Hub.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Folder = script.Parent
local UI = Folder:WaitForChild("UI")
local Theme = require(UI:WaitForChild("Theme"))
local Kit = require(UI:WaitForChild("Kit"))
local Toast = require(UI:WaitForChild("Toast"))
local ClientState = require(Folder:WaitForChild("ClientState"))
local Router = require(Folder:WaitForChild("Router"))

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Net = require(Shared:WaitForChild("Net"))

local SCREENS = { "Hub", "MyTeam", "Matchup", "FriendPicker", "Challenges", "Heroes" }
local OVERLAYS = { "PackOpening", "RewardChoice", "Odds", "ChallengeResult", "MasteryUp", "HeroPack", "HeroUp" }
-- Overlays that are a "big moment": only one of these at a time.
local BIG_OVERLAYS = { "PackOpening", "ChallengeResult", "RewardChoice", "MasteryUp", "HeroPack", "HeroUp" }
local MAX_PENDING_HERO_UPS = 20
local PROFILE_WAIT_SECONDS = 20
local QUIET_SECONDS = 1

-- Chapters registers the hosts' signature plays with Plays when required, so
-- load it before any screen draws a card.
do
	local chapters = Shared:WaitForChild("Chapters", 10)
	if chapters and chapters:IsA("ModuleScript") then
		local ok, err = pcall(require, chapters)
		if not ok then
			warn(`[LineupLab] Chapters failed to load: {err}`)
		end
	else
		warn("[LineupLab] Chapters module not found; Challenges will be empty")
	end
end

-- UI ---------------------------------------------------------------------

do
	local old = playerGui:FindFirstChild("LineupLabUI")
	if old then
		old:Destroy()
	end
end

local gui = Kit.new("ScreenGui", {
	Name = "LineupLabUI",
	ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 5,
	ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
	Parent = playerGui,
}) :: ScreenGui

-- Full-screen night sky behind every screen. It reaches past the safe area
-- so notches and the top bar don't show the 3D world through the menu.
Kit.new("Frame", {
	Name = "Backdrop",
	BackgroundColor3 = Theme.Color.Background,
	BorderSizePixel = 0,
	Position = UDim2.new(0, -400, 0, -400),
	Size = UDim2.new(1, 800, 1, 800),
	ZIndex = 0,
	Parent = gui,
}, {
	Kit.new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromHex("#03060F")),
			ColorSequenceKeypoint.new(0.42, Color3.fromHex("#081230")),
			ColorSequenceKeypoint.new(0.62, Color3.fromHex("#10214E")),
			ColorSequenceKeypoint.new(0.78, Color3.fromHex("#081230")),
			ColorSequenceKeypoint.new(1, Color3.fromHex("#02040A")),
		}),
	}),
})

Router.init(gui)

-- Screens ------------------------------------------------------------------

local registered: { [string]: boolean } = {}
local ScreensFolder = Folder:WaitForChild("Screens")

local function register(name: string)
	local module = ScreensFolder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		warn(`[LineupLab] screen {name} is missing; skipping it`)
		return
	end
	local ok, mount = pcall(require, module)
	if not ok or typeof(mount) ~= "function" then
		warn(`[LineupLab] screen {name} failed to load: {mount}`)
		return
	end
	Router.register(name, mount)
	registered[name] = true
end

for _, name in SCREENS do
	register(name)
end
for _, name in OVERLAYS do
	register(name)
end

local function isOpen(name: string): boolean
	-- the Router names each screen's root after the screen
	return gui:FindFirstChild(name) ~= nil
end

-- Visibility: hide for cutscenes and matches ---------------------------------

local cinematicUp = false
local inMatch = player:GetAttribute("LineupLabInMatch") == true
local quietSince = os.clock()
local hubShown = false
local checkQueue: () -> ()

-- After a cutscene, replay the Hub's entrance so the menu arrives with a
-- bit of energy instead of just appearing.
local function replayHub()
	if not hubShown or inMatch or not registered.Hub or Router.currentName() ~= "Hub" then
		return
	end
	for _, name in OVERLAYS do
		if isOpen(name) then
			return
		end
	end
	Router.show("Hub", nil, false)
end

local function refreshVisible()
	gui.Enabled = not cinematicUp and not inMatch
end

local function watchOverlay(child: Instance)
	if child.Name ~= "CinematicOverlay" or not child:IsA("ScreenGui") then
		return
	end
	local overlay = child :: ScreenGui
	local function update()
		local wasUp = cinematicUp
		cinematicUp = overlay.Enabled
		refreshVisible()
		if wasUp and not cinematicUp then
			quietSince = os.clock()
			replayHub()
			task.delay(QUIET_SECONDS + 0.1, function()
				checkQueue()
			end)
		end
	end
	overlay:GetPropertyChangedSignal("Enabled"):Connect(update)
	overlay.AncestryChanged:Connect(function()
		if not overlay:IsDescendantOf(playerGui) then
			cinematicUp = false
			refreshVisible()
		end
	end)
	update()
end

for _, child in playerGui:GetChildren() do
	watchOverlay(child)
end
playerGui.ChildAdded:Connect(watchOverlay)

player:GetAttributeChangedSignal("LineupLabInMatch"):Connect(function()
	local now = player:GetAttribute("LineupLabInMatch") == true
	if now == inMatch then
		return
	end
	inMatch = now
	refreshVisible()
	if inMatch then
		-- the menu is hidden for the whole match: tear it down so its
		-- animations and loops don't run in the background
		Router.clear()
	elseif registered.Hub then
		Router.show("Hub", nil, false)
		quietSince = os.clock()
		task.delay(QUIET_SECONDS + 0.1, function()
			checkQueue()
		end)
	end
end)
refreshVisible()

-- Overlays that open on their own --------------------------------------------

local rookieShown = false
-- the first-win Rookie Heroes pack opens by itself once a session (again
-- if the server says a new one was earned)
local heroFirstShown = false
local shownChoices: { [string]: boolean } = {}
-- Challenge results wait here for a quiet moment, so one that arrives during
-- a match isn't closed by the Hub reopening when the match ends.
local pendingResults: { Types.ChallengeResult } = {}

-- Every result that earned something (stars, coins, packs, a reward pick or a
-- chapter) is kept until it has been shown, however many pile up. Only plain
-- "not this time" results are merged or dropped, so a long Gauntlet run or a
-- burst of results during a match never loses a reward screen.
local MAX_PENDING_RESULTS = 30

-- Every attempt pays a few coins, so only coins above that count as earned.
local ATTEMPT_COINS = 25
do
	local chapters = Shared:FindFirstChild("Chapters")
	if chapters and chapters:IsA("ModuleScript") then
		local ok, module = pcall(require, chapters)
		if ok and typeof(module) == "table" and typeof((module :: any).ATTEMPT_COINS) == "number" then
			ATTEMPT_COINS = (module :: any).ATTEMPT_COINS
		end
	end
end

local function earnedSomething(result: Types.ChallengeResult): boolean
	return result.completed
		or result.chapterMastered
		or result.choiceId ~= nil
		or (typeof(result.coins) == "number" and result.coins > ATTEMPT_COINS)
		or (typeof(result.packs) == "table" and #result.packs > 0)
		or (typeof(result.newStars) == "table" and #result.newStars > 0)
end

local function queueResult(result: Types.ChallengeResult)
	if not earnedSomething(result) then
		-- a newer miss on the same challenge replaces the older miss
		for i, queued in pendingResults do
			if queued.challengeId == result.challengeId and not earnedSomething(queued) then
				pendingResults[i] = result
				return
			end
		end
	end
	table.insert(pendingResults, result)
	if #pendingResults > MAX_PENDING_RESULTS then
		for i, queued in pendingResults do
			if not earnedSomething(queued) then
				table.remove(pendingResults, i)
				break
			end
		end
	end
end
-- Mastery upgrades the server sent, waiting for a quiet moment
local pendingMastery: { { playId: string, newTier: number, boostLabel: string?, traitName: string? } } = {}
-- Hero rating ups the server sent, waiting the same way
local pendingHeroUps: { Types.HeroUp } = {}

local function bigOverlayOpen(): boolean
	for _, name in BIG_OVERLAYS do
		if isOpen(name) then
			return true
		end
	end
	return false
end

local function quiet(): boolean
	return not cinematicUp and not inMatch and os.clock() - quietSince >= QUIET_SECONDS
end

checkQueue = function()
	local profile = ClientState.get()
	if not profile or not hubShown or not quiet() then
		return
	end
	-- one big moment at a time
	if bigOverlayOpen() then
		return
	end
	if #pendingResults > 0 and registered.ChallengeResult then
		Router.overlay("ChallengeResult", table.remove(pendingResults, 1))
		return
	end
	if not rookieShown and registered.PackOpening and (profile.packs.rookie or 0) > 0 then
		rookieShown = true
		Router.overlay("PackOpening", { packId = "rookie", mode = "open" })
		return
	end
	local heroPacks = profile.heroPacks or {}
	if not heroFirstShown and registered.HeroPack and (heroPacks.hero_first or 0) > 0 then
		heroFirstShown = true
		Router.overlay("HeroPack", { packId = "hero_first" })
		return
	end
	if #pendingMastery > 0 and registered.MasteryUp then
		local list = pendingMastery
		pendingMastery = {}
		Router.overlay("MasteryUp", { list = list })
		return
	end
	if #pendingHeroUps > 0 and registered.HeroUp then
		local list = pendingHeroUps
		pendingHeroUps = {}
		Router.overlay("HeroUp", { list = list })
		return
	end
	local choice: Types.PendingChoice? = profile.pendingChoices and profile.pendingChoices[1]
	if choice and registered.RewardChoice and not shownChoices[choice.id] then
		shownChoices[choice.id] = true
		Router.overlay("RewardChoice", { choice = choice })
	end
end

-- An overlay closing may let the next one open.
gui.ChildRemoved:Connect(function(child)
	if table.find(BIG_OVERLAYS, child.Name) then
		task.delay(0.35, checkQueue)
	end
end)

-- Play Mastery: the server fires "MasteryUp" with the plays that reached a
-- new tier after a finished game. Queue them; the celebration plays when the
-- menu is back and nothing else big is showing.
task.spawn(function()
	local eventName = (Net.EVENTS :: any).MasteryUp or "MasteryUp"
	local ok, remote = pcall(Net.event, eventName)
	if not ok or not remote then
		warn(`[LineupLab] MasteryUp event unavailable: {remote}`)
		return
	end
	remote.OnClientEvent:Connect(function(list: any)
		if typeof(list) ~= "table" then
			return
		end
		-- accept { list = {...} } as well as the list itself
		local items = if typeof(list.list) == "table" then list.list else list
		for _, item in items do
			if
				typeof(item) == "table"
				and typeof(item.playId) == "string"
				and typeof(item.newTier) == "number"
				and #pendingMastery < 20
			then
				table.insert(pendingMastery, {
					playId = item.playId,
					newTier = item.newTier,
					boostLabel = if typeof(item.boostLabel) == "string" then item.boostLabel else nil,
					traitName = if typeof(item.traitName) == "string" then item.traitName else nil,
				})
			end
		end
		quietSince = math.max(quietSince, os.clock())
		task.delay(QUIET_SECONDS + 0.1, function()
			checkQueue()
		end)
	end)
end)

-- Heroes: rating ups queue like Mastery (one card per hero: two ups for the
-- same hero from the same source merge into one climb).
local function queueHeroUp(item: any)
	if
		typeof(item) ~= "table"
		or typeof(item.heroId) ~= "string"
		or typeof(item.from) ~= "number"
		or typeof(item.to) ~= "number"
	then
		return
	end
	local source = if typeof(item.source) == "string" then item.source else "Game"
	local xp = if typeof(item.xpGained) == "number" then item.xpGained else 0
	local newTier = if typeof(item.newTier) == "string" then item.newTier else nil
	for _, queued in pendingHeroUps do
		if queued.heroId == item.heroId and queued.source == source then
			queued.to = math.max(queued.to, item.to)
			queued.xpGained += xp
			queued.newTier = newTier or queued.newTier
			return
		end
	end
	if #pendingHeroUps >= MAX_PENDING_HERO_UPS then
		return
	end
	table.insert(pendingHeroUps, {
		heroId = item.heroId,
		from = item.from,
		to = item.to,
		xpGained = xp,
		source = source,
		newTier = newTier,
	})
end

local function soon()
	quietSince = math.max(quietSince, os.clock())
	task.delay(QUIET_SECONDS + 0.1, function()
		checkQueue()
	end)
end

-- First win: the short "FirstWin" cutscene (Client.Cinematic) plays on this
-- screen before the Rookie Heroes pack opens. It waits for the match to hand
-- back (and for any cutscene still running); the queue holds the pack while
-- the cutscene overlay is up, and soon() afterwards opens it whether the
-- scene played, was skipped or failed.
local firstWinScenePlayed = false
local function playFirstWinScene()
	if firstWinScenePlayed then
		return
	end
	firstWinScenePlayed = true
	task.spawn(function()
		local ok, err = pcall(function()
			local started = os.clock()
			while inMatch and os.clock() - started < 30 do
				task.wait(0.25)
			end
			local cinematic = Folder.Parent and Folder.Parent:WaitForChild("Cinematic", 5)
			local module = cinematic and cinematic:FindFirstChild("CinematicPlayer")
			if inMatch or not module or not module:IsA("ModuleScript") then
				return
			end
			local CinematicPlayer = require(module) :: any
			while CinematicPlayer.isPlaying() and os.clock() - started < 45 do
				task.wait(0.25)
			end
			local sequence = CinematicPlayer.load("FirstWin")
			if sequence and not inMatch and not CinematicPlayer.isPlaying() then
				CinematicPlayer.play(sequence, { vars = { player = player.DisplayName } })
			end
		end)
		if not ok then
			warn(`[LineupLab] first-win scene skipped: {err}`)
		end
		soon()
	end)
end

-- (in its own thread: waiting for the remotes must not hold up the menu)
task.spawn(function()
	local ok, err = pcall(function()
		ClientState.onHeroUp(function(list: any)
			if typeof(list) ~= "table" then
				return
			end
			local items = if typeof(list.list) == "table" then list.list else list
			for _, item in items do
				queueHeroUp(item)
			end
			soon()
		end)
		ClientState.onHeroPackEarned(function(packId: any, reason: any)
			if typeof(packId) ~= "string" then
				return
			end
			if reason == "FirstWin" then
				playFirstWinScene()
			end
			if packId == "hero_first" then
				-- a newly earned first-win pack opens by itself again
				heroFirstShown = false
			elseif reason ~= "FirstWin" then
				Toast.show(gui, "You earned a Hero Pack! Open it on the Heroes screen.", "reward")
			end
			soon()
		end)
	end)
	if not ok then
		warn(`[LineupLab] hero events unavailable: {err}`)
	end
end)

ClientState.onChallengeResult(function(result: Types.ChallengeResult)
	if typeof(result) ~= "table" or typeof(result.challengeId) ~= "string" then
		return
	end
	if not registered.ChallengeResult then
		Toast.show(gui, if result.completed then "Challenge complete!" else "Not this time", "info")
		return
	end
	queueResult(result)
	checkQueue()
end)

ClientState.onToast(function(text: string, kind: string?)
	if typeof(text) ~= "string" or text == "" then
		return
	end
	Toast.show(gui, string.sub(text, 1, 140), if typeof(kind) == "string" then kind else nil)
end)

ClientState.subscribe(function()
	-- the server saves (and sends the profile) just before it sends a
	-- challenge result; wait a beat so the result shows before its reward
	task.delay(0.4, checkQueue)
end)

-- Start --------------------------------------------------------------------

ClientState.start()

-- A small intentional "loading" card while the first profile is on its way,
-- so the menu never shows an empty night sky.
local function showLoader(): () -> ()
	local holder = Kit.panel({
		Name = "Loading",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(240, 64),
		ZIndex = 50,
		Parent = gui,
	})
	local spinner = Kit.new("Frame", {
		Name = "Spinner",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 18, 0.5, 0),
		Size = UDim2.fromOffset(26, 26),
		BackgroundTransparency = 1,
		ZIndex = 51,
		Parent = holder,
	}, {
		Kit.corner(13),
		Kit.new("UIStroke", { Color = Theme.Color.Accent, Thickness = 3 }, {
			Kit.new("UIGradient", {
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0),
					NumberSequenceKeypoint.new(0.7, 0.85),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		}),
	}) :: Frame
	Kit.label("Loading your lab…", "Heading", 18, {
		Position = UDim2.new(0, 58, 0, 0),
		Size = UDim2.new(1, -72, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 51,
		Parent = holder,
	})
	local spin = game:GetService("TweenService"):Create(
		spinner,
		TweenInfo.new(0.9, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
		{ Rotation = 360 }
	)
	spin:Play()
	return function()
		spin:Cancel()
		holder:Destroy()
	end
end

task.spawn(function()
	local started = os.clock()
	local hideLoader: (() -> ())? = nil
	if not ClientState.get() then
		hideLoader = showLoader()
	end
	while not ClientState.get() and os.clock() - started < PROFILE_WAIT_SECONDS do
		task.wait(0.1)
	end
	if hideLoader then
		hideLoader()
	end
	if not ClientState.get() then
		warn("[LineupLab] profile still loading; opening the Hub anyway")
	end
	if not registered.Hub then
		warn("[LineupLab] no Hub screen registered")
	elseif not inMatch then
		-- (mid-match joins get the Hub when the match ends)
		Router.show("Hub", nil, false)
	end
	hubShown = true
	-- let the intro (if any) put its overlay up before deciding it's quiet
	quietSince = os.clock() + 1
	task.delay(QUIET_SECONDS + 1.2, checkQueue)
end)
