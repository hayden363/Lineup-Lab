--!strict
-- Next Game: a broadcast-style matchup card. Your team against tonight's
-- opponent, each with a crest, a playbook rating and a key play, then a big
-- KICK OFF button that asks the server to start the game.
--
-- Opponents are original, made-up teams (no real NFL or college names or
-- logos). The opponent is picked from the player's id, the UTC day and how
-- many challenge attempts they've made, so it stays the same while they look
-- around and changes as they play.
--
-- The real match start is wired on the server later (GameModes.onSeason);
-- this screen only calls ClientState.requestMode("Season").

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Folder = script.Parent.Parent
local Theme = require(Folder.UI.Theme)
local Kit = require(Folder.UI.Kit)
local ClientState = require(Folder.ClientState)
local Router = require(Folder.Router)

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Plays = require(Shared:WaitForChild("Plays"))
local Mastery = require(Shared:WaitForChild("Mastery"))

type CardOpts = { state: string?, showLevel: boolean?, compact: boolean? }
type PlayCardModule = { new: (def: Types.PlayDef, owned: Types.OwnedPlay?, opts: CardOpts?) -> Frame }

local function loadPlayCard(): PlayCardModule?
	local module = Folder.UI:FindFirstChild("PlayCard")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and typeof(result) == "table" and typeof((result :: any).new) == "function" then
		return result :: any
	end
	return nil
end

type Opponent = { name: string, short: string, colors: { Color3 }, style: string }

local OPPONENTS: { Opponent } = {
	{
		name = "Moonlight Moose",
		short = "MM",
		colors = { Color3.fromHex("#818CF8"), Color3.fromHex("#1E1B4B") },
		style = "Loves the deep ball",
	},
	{
		name = "Thunder Toasters",
		short = "TT",
		colors = { Color3.fromHex("#FB923C"), Color3.fromHex("#7C2D12") },
		style = "Runs it up the middle all night",
	},
	{
		name = "Pancake Panthers",
		short = "PP",
		colors = { Color3.fromHex("#F472B6"), Color3.fromHex("#500724") },
		style = "Blitzes on every third down",
	},
	{
		name = "Neon Narwhals",
		short = "NN",
		colors = { Color3.fromHex("#22D3EE"), Color3.fromHex("#164E63") },
		style = "Quick passes, no huddle",
	},
	{
		name = "Gridiron Goats",
		short = "GG",
		colors = { Color3.fromHex("#A3E635"), Color3.fromHex("#365314") },
		style = "Grinds the clock down",
	},
	{
		name = "Rocket Raccoons",
		short = "RR",
		colors = { Color3.fromHex("#CBD5E1"), Color3.fromHex("#1E293B") },
		style = "A trick play every quarter",
	},
	{
		name = "Midnight Mallards",
		short = "MM",
		colors = { Color3.fromHex("#34D399"), Color3.fromHex("#064E3B") },
		style = "Smothering man coverage",
	},
	{
		name = "Velvet Vipers",
		short = "VV",
		colors = { Color3.fromHex("#C084FC"), Color3.fromHex("#3B0764") },
		style = "Strikes the second you blink",
	},
	{
		name = "Turbo Turtles",
		short = "TT",
		colors = { Color3.fromHex("#FACC15"), Color3.fromHex("#713F12") },
		style = "Slow start, huge finish",
	},
	{
		name = "Cosmic Coyotes",
		short = "CC",
		colors = { Color3.fromHex("#FB7185"), Color3.fromHex("#4C0519") },
		style = "Pressure, pressure, pressure",
	},
	{
		name = "Blizzard Badgers",
		short = "BB",
		colors = { Color3.fromHex("#BAE6FD"), Color3.fromHex("#0C4A6E") },
		style = "Ice cold in the red zone",
	},
	{
		name = "Lightning Llamas",
		short = "LL",
		colors = { Color3.fromHex("#FDE047"), Color3.fromHex("#1E3A8A") },
		style = "Fastest offense in the league",
	},
}

local YOUR_COLORS = { Color3.fromHex("#FFB020"), Color3.fromHex("#B4370F") }

local RADIAL_OK = pcall(function()
	local probe = Instance.new("UIGradient")
	local ok = pcall(function()
		(probe :: any).Type = (Enum :: any).UIGradientType.Radial
	end)
	probe:Destroy()
	assert(ok, "no radial gradients")
end)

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

local function glow(parent: Instance, color: Color3, size: UDim2, position: UDim2, strength: number, z: number): Frame
	if RADIAL_OK then
		local g = circle(parent, color, size, position, z)
		local gradient = Kit.new("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1 - strength),
				NumberSequenceKeypoint.new(0.5, 1 - strength * 0.4),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = g,
		}) :: UIGradient
		pcall(function()
			(gradient :: any).Type = (Enum :: any).UIGradientType.Radial
		end)
		return g
	end
	local holder = circle(parent, color, size, position, z)
	holder.BackgroundTransparency = 1
	for i, scale in { 1, 0.66, 0.36 } do
		circle(holder, color, UDim2.fromScale(scale, scale), UDim2.fromScale(0.5, 0.5), z).BackgroundTransparency = 1
			- strength * (0.18 + 0.1 * i)
	end
	return holder
end

local function rating(profile: Types.Profile?): number
	if not profile or #profile.playbook == 0 then
		return 60
	end
	-- rarity carries most of the rating; Mastery tiers (earned by using a
	-- play well) add on top, so upgrading cards visibly raises it
	local rankSum, tierSum, n = 0, 0, 0
	for _, id in profile.playbook do
		local def = Plays.get(id)
		if def then
			n += 1
			rankSum += Rarity.rank(def.rarity) - 1
			tierSum += Mastery.tierOf(profile.plays[id])
		end
	end
	if n == 0 then
		return 60
	end
	return math.clamp(math.floor(62 + rankSum / n * 7 + tierSum / n * 2.5 + n * 0.3), 55, 99)
end

local function bestPlay(profile: Types.Profile?): (Types.PlayDef?, Types.OwnedPlay?)
	if not profile then
		return nil, nil
	end
	local best: Types.PlayDef? = nil
	local bestScore = -1
	for _, id in profile.playbook do
		local def = Plays.get(id)
		if def then
			local owned = profile.plays[id]
			-- rarity first, then Mastery tier, then a signature play wins ties
			local score = Rarity.rank(def.rarity) * 10 + Mastery.tierOf(owned) + (if def.signature then 0.5 else 0)
			if score > bestScore then
				best, bestScore = def, score
			end
		end
	end
	if best then
		return best, profile.plays[best.id]
	end
	return nil, nil
end

local function seedFor(profile: Types.Profile?): number
	local attempts = 0
	if profile and profile.challenges then
		for _, progress in profile.challenges do
			attempts += progress.attempts or 0
		end
	end
	return math.abs(Players.LocalPlayer.UserId) + math.floor(os.time() / 86400) + attempts
end

return function(root: Frame, _params: any?): () -> ()
	local alive = true
	local connections: { RBXScriptConnection } = {}
	local loops: { Tween } = {}
	local localPlayer = Players.LocalPlayer
	local PlayCard = loadPlayCard()

	local function connect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(connections, signal:Connect(handler))
	end
	local function loop(instance: Instance, info: TweenInfo, goal: { [string]: any })
		local tween = TweenService:Create(instance, info, goal)
		tween:Play()
		table.insert(loops, tween)
	end

	local profile = ClientState.get()
	local seed = seedFor(profile)
	local opponent = OPPONENTS[(seed % #OPPONENTS) + 1]
	local yourRating = rating(profile)
	local theirRating = math.clamp(yourRating + (seed % 8) - 3, 55, 99)

	-- broadcast stage backdrop: diagonal team-colour sweeps
	local stage = frame({
		Name = "Stage",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		ClipsDescendants = false,
		Parent = root,
	})
	for i, info in { { YOUR_COLORS[1], -0.35, 0.8 }, { opponent.colors[1], 1.35, 0.8 } } do
		frame({
			BackgroundColor3 = info[1] :: Color3,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(info[2] :: number, 0.5),
			Size = UDim2.fromScale(0.9, 2.2),
			Rotation = 18,
			ZIndex = 1,
			Parent = stage,
		}, {
			Kit.new("UIGradient", {
				Rotation = if i == 1 then 0 else 180,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.9),
					NumberSequenceKeypoint.new(1, 1),
				}),
			}),
		})
	end
	local centerGlow =
		glow(stage, Color3.fromHex("#9CC4FF"), UDim2.fromScale(0.9, 0.9), UDim2.fromScale(0.5, 0.48), 0.25, 1)
	loop(centerGlow, TweenInfo.new(2.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		Size = UDim2.fromScale(1, 1),
	})

	-- top: back button and the broadcast banner
	local back = Kit.button("‹  BACK", "Secondary", {
		Position = UDim2.new(0, 12, 0, 8),
		Size = UDim2.fromOffset(112, 44),
		ZIndex = 30,
		Parent = root,
	})
	connect(back.Activated, function()
		Router.back()
	end)

	local banner = Kit.panel({
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.new(0.5, 0, 0, 56),
		ZIndex = 20,
		Parent = root,
	})
	Kit.new("UISizeConstraint", { MinSize = Vector2.new(220, 0), MaxSize = Vector2.new(560, 80), Parent = banner })
	frame({
		Name = "Underline",
		BackgroundColor3 = Theme.Color.Accent,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(1, -32, 0, 3),
		ZIndex = 21,
		Parent = banner,
	}, { round(UDim.new(0.5, 0)) })
	local live = circle(banner, Theme.Color.Danger, UDim2.fromOffset(10, 10), UDim2.new(0, 22, 0, 18), 22)
	loop(live, TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		BackgroundTransparency = 0.7,
	})
	Kit.label("NEXT GAME  ·  PRIMETIME", "Display", 20, {
		Position = UDim2.new(0, 34, 0, 6),
		Size = UDim2.new(1, -46, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 22,
		Parent = banner,
	})
	Kit.label("Tonight at Lineup Lab Stadium · Clear skies, 61°", "BodyBold", 14, {
		Position = UDim2.new(0, 34, 0, 30),
		Size = UDim2.new(1, -46, 0, 17),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 22,
		Parent = banner,
	})

	-- a team panel --------------------------------------------------------------

	type Side = { panel: Frame, cardHolder: Frame, info: Frame, crest: Frame }

	local function teamPanel(
		name: string,
		initials: string,
		colors: { Color3 },
		caption: string,
		teamRating: number,
		keyPlay: Types.PlayDef?,
		owned: Types.OwnedPlay?,
		keyLabel: string
	): Side
		local panel = Kit.panel({ Name = name, ZIndex = 10, Parent = root })
		panel.BackgroundColor3 = Theme.Color.Panel
		frame({
			Name = "Tint",
			BackgroundColor3 = Theme.Color.White,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 10,
			Parent = panel,
		}, {
			round(UDim.new(0, Theme.Radius.Panel)),
			Kit.new("UIGradient", {
				Color = ColorSequence.new(colors[1], colors[2]),
				Rotation = 120,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.55),
					NumberSequenceKeypoint.new(1, 0.85),
				}),
			}),
		})

		local info = frame({ Name = "Info", BackgroundTransparency = 1, ZIndex = 11, Parent = panel })
		local crest = circle(info, colors[1], UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.5, 0.27), 12)
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(140, 140), Parent = crest })
		Kit.gradient(colors[1], colors[2], 135).Parent = crest
		Kit.stroke(Theme.Color.White, 3).Parent = crest
		local ring = circle(crest, colors[1], UDim2.fromScale(0.78, 0.78), UDim2.fromScale(0.5, 0.5), 13)
		ring.BackgroundTransparency = 1
		Kit.stroke(Theme.Color.White, 2, 0.5).Parent = ring
		local initialsLabel = Kit.label(initials, "Display", 44, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.62, 0.45),
			ZIndex = 14,
			Parent = crest,
		})
		Kit.new("UIStroke", { Thickness = 2, Transparency = 0.5, Parent = initialsLabel })

		Kit.label(string.upper(name), "Display", 30, {
			Name = "TeamName",
			Position = UDim2.fromScale(0.04, 0.55),
			Size = UDim2.fromScale(0.92, 0.15),
			ZIndex = 12,
			Parent = info,
		})
		Kit.label(caption, "BodyBold", 16, {
			Position = UDim2.fromScale(0.04, 0.7),
			Size = UDim2.fromScale(0.92, 0.1),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 12,
			Parent = info,
		})
		local pill = frame({
			Name = "Rating",
			BackgroundColor3 = Theme.Color.Background,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.83),
			Size = UDim2.new(0, 150, 0.13, 0),
			ZIndex = 12,
			Parent = info,
		}, {
			round(UDim.new(0.5, 0)),
			Kit.stroke(colors[1], 2),
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(170, 40) }),
		})
		Kit.label(`PLAYBOOK  {teamRating}`, "Heading", 18, {
			Size = UDim2.fromScale(1, 1),
			ZIndex = 13,
			Parent = pill,
		})

		local cardHolder = frame({ Name = "KeyPlay", BackgroundTransparency = 1, ZIndex = 11, Parent = panel })
		Kit.label(keyLabel, "Heading", 14, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0),
			Size = UDim2.fromScale(1, 0.1),
			TextColor3 = Theme.Color.Accent,
			ZIndex = 12,
			Parent = cardHolder,
		})
		local slot = frame({
			Name = "Slot",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.12),
			Size = UDim2.fromScale(1, 0.88),
			ZIndex = 12,
			Parent = cardHolder,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }) })
		if keyPlay and PlayCard then
			local ok, card =
				pcall(PlayCard.new, keyPlay, owned, { compact = true, showLevel = Mastery.tierOf(owned) > 0 })
			if ok and card then
				card.AnchorPoint = Vector2.new(0.5, 0.5)
				card.Position = UDim2.fromScale(0.5, 0.5)
				card.Size = UDim2.fromScale(1, 1)
				card.Parent = slot
			end
		elseif keyPlay then
			-- simple stand-in until PlayCard is available
			local color = Rarity.COLOR[keyPlay.rarity]
			local stand = frame({
				BackgroundColor3 = Theme.Color.Raised,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 12,
				Parent = slot,
			}, { round(UDim.new(0, Theme.Radius.Card)), Kit.stroke(color, Theme.Stroke.Card) })
			Kit.label(keyPlay.name, "Heading", 18, {
				Position = UDim2.fromScale(0.08, 0.3),
				Size = UDim2.fromScale(0.84, 0.25),
				ZIndex = 13,
				Parent = stand,
			})
			Kit.label(string.upper(keyPlay.rarity), "BodyBold", 13, {
				Position = UDim2.fromScale(0.08, 0.6),
				Size = UDim2.fromScale(0.84, 0.12),
				TextColor3 = color,
				ZIndex = 13,
				Parent = stand,
			})
		end
		return { panel = panel, cardHolder = cardHolder, info = info, crest = crest }
	end

	local yourPlay, yourOwned = bestPlay(profile)
	local yourName = `{localPlayer.DisplayName}'s Lab`
	local you = teamPanel(
		yourName,
		string.upper(string.sub(localPlayer.DisplayName, 1, 2)),
		YOUR_COLORS,
		"Home · Your playbook",
		yourRating,
		yourPlay,
		yourOwned,
		"YOUR KEY PLAY"
	)

	local theirRarity: Types.Rarity = if yourPlay then yourPlay.rarity else "Common"
	local pool = Plays.packPool(theirRarity)
	if #pool == 0 then
		pool = Plays.packPool("Common")
	end
	local theirPlay: Types.PlayDef? = if #pool > 0 then pool[(seed % #pool) + 1] else nil
	local them = teamPanel(
		opponent.name,
		opponent.short,
		opponent.colors,
		opponent.style,
		theirRating,
		theirPlay,
		nil,
		"THEIR KEY PLAY"
	)

	-- VS badge
	local vs = frame({
		Name = "VS",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		ZIndex = 25,
		Parent = root,
	})
	local vsScale = Kit.new("UIScale", { Scale = 3, Parent = vs }) :: UIScale
	glow(vs, Theme.Color.Accent, UDim2.fromScale(1.8, 1.8), UDim2.fromScale(0.5, 0.5), 0.5, 25)
	local diamond = frame({
		BackgroundColor3 = Theme.Color.White,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.72, 0.72),
		Rotation = 45,
		ZIndex = 26,
		Parent = vs,
	}, {
		round(UDim.new(0.12, 0)),
		Kit.gradient(Color3.fromHex("#FFE27A"), Color3.fromHex("#F59E0B")),
		Kit.stroke(Theme.Color.White, 3),
	})
	diamond.Name = "Diamond"
	local vsLabel = Kit.label("VS", "Display", 40, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.42),
		TextColor3 = Color3.fromHex("#1A1200"),
		ZIndex = 27,
		Parent = vs,
	})
	vsLabel.Name = "Label"

	-- KICK OFF
	local kickGlow = glow(root, Theme.Color.Accent, UDim2.fromOffset(260, 260), UDim2.fromScale(0.5, 0.89), 0.35, 28)
	loop(kickGlow, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
		Size = UDim2.fromOffset(320, 320),
	})
	local kick = Kit.button("KICK OFF", "Primary", {
		Name = "KickOff",
		AnchorPoint = Vector2.new(0.5, 0.5),
		ZIndex = 30,
		FontFace = Theme.Font.Display,
		Parent = root,
	})
	local kickText = kick:FindFirstChildOfClass("UITextSizeConstraint")
	if kickText then
		kickText.MaxTextSize = 30
	end
	Kit.stroke(Theme.Color.White, 2, 0.3).Parent = kick
	local status = Kit.label("", "BodyBold", 16, {
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.new(0.8, 0, 0, 20),
		ZIndex = 30,
		Parent = root,
	})

	local busy = false
	connect(kick.Activated, function()
		if busy then
			return
		end
		busy = true
		Kit.setEnabled(kick, false)
		kick.Text = "HEADING OUT..."
		status.Text = ""
		task.spawn(function()
			local result = ClientState.requestMode("Season")
			if not alive then
				return
			end
			if result and result.ok then
				kick.Text = "LET'S GO!"
				status.TextColor3 = Theme.Color.Field
				status.Text = "Walking you into the stadium..."
			else
				kick.Text = "KICK OFF"
				Kit.setEnabled(kick, true)
				status.TextColor3 = Theme.Color.Danger
				status.Text = (result and result.error) or "Couldn't start the game. Try again."
				busy = false
			end
		end)
	end)

	-- layout ---------------------------------------------------------------------

	local function layout()
		local size = root.AbsoluteSize
		if size.X < 10 or size.Y < 10 then
			return
		end
		local w, h = size.X, size.Y
		local portrait = h > w * 1.05
		local top = 8 + 56 + 12
		if w < 520 then
			-- banner under the back button on narrow screens
			banner.Position = UDim2.new(0.5, 0, 0, 8 + 44 + 8)
			banner.Size = UDim2.new(1, -24, 0, 56)
			top = 8 + 44 + 8 + 56 + 10
		else
			banner.Position = UDim2.new(0.5, 0, 0, 8)
			banner.Size = UDim2.new(0.5, 0, 0, 56)
		end
		local buttonH = if h < 420 then 54 else 62
		local buttonY = h * (if portrait then 0.885 else 0.9)
		kick.Size = UDim2.fromOffset(math.clamp(w * (if portrait then 0.5 else 0.3), 200, 340), buttonH)
		kick.Position = UDim2.fromOffset(w / 2, buttonY)
		kickGlow.Position = UDim2.fromOffset(w / 2, buttonY)
		status.Position = UDim2.fromOffset(w / 2, buttonY - buttonH / 2 - 4)
		local bottom = buttonY - buttonH / 2 - 28
		local availH = bottom - top
		local gap = math.clamp(w * 0.05, 28, 90)
		local vsSize = math.clamp(math.min(w, h) * 0.17, 64, 120)
		vs.Size = UDim2.fromOffset(vsSize, vsSize)

		if portrait then
			local panelH = (availH - gap) / 2
			local panelW = math.min(w - 24, 560)
			you.panel.Size = UDim2.fromOffset(panelW, panelH)
			them.panel.Size = UDim2.fromOffset(panelW, panelH)
			you.panel.AnchorPoint = Vector2.new(0.5, 0)
			them.panel.AnchorPoint = Vector2.new(0.5, 0)
			you.panel.Position = UDim2.new(0.5, 0, 0, top)
			them.panel.Position = UDim2.new(0.5, 0, 0, top + panelH + gap)
			vs.Position = UDim2.new(0.5, 0, 0, top + panelH + gap / 2)
		else
			local panelW = math.min((w - 24 - gap) / 2, 520)
			you.panel.Size = UDim2.fromOffset(panelW, availH)
			them.panel.Size = UDim2.fromOffset(panelW, availH)
			you.panel.AnchorPoint = Vector2.new(1, 0)
			them.panel.AnchorPoint = Vector2.new(0, 0)
			you.panel.Position = UDim2.new(0.5, -gap / 2, 0, top)
			them.panel.Position = UDim2.new(0.5, gap / 2, 0, top)
			vs.Position = UDim2.new(0.5, 0, 0, top + availH / 2)
		end
		-- inside each panel: team info on the outside, key play on the inside
		for i, side in { you, them } do
			local outerLeft = i == 1
			side.info.Size = UDim2.fromScale(0.56, 0.92)
			side.cardHolder.Size = UDim2.fromScale(0.38, 0.88)
			side.info.Position = UDim2.fromScale(if outerLeft then 0.03 else 0.41, 0.04)
			side.cardHolder.Position = UDim2.fromScale(if outerLeft then 0.6 else 0.02, 0.06)
		end
	end
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(layout)
	end)
	layout()

	-- entrance: panels slide in from the sides, then VS slams down
	local youTarget = you.panel.Position
	local themTarget = them.panel.Position
	you.panel.Position = youTarget - UDim2.fromScale(0.6, 0)
	them.panel.Position = themTarget + UDim2.fromScale(0.6, 0)
	Kit.tween(you.panel, Theme.Motion.Reveal, { Position = youTarget })
	Kit.tween(them.panel, Theme.Motion.Reveal, { Position = themTarget })
	task.delay(0.35, function()
		if alive then
			Kit.tween(vsScale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
		end
	end)
	loop(diamond, TweenInfo.new(1.2, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Rotation = 50 })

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
