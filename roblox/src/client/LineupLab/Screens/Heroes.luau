--!strict
-- Heroes: the player's hero lineup and collection.
--
-- Router screen. params { heroId: string? } opens that hero's sheet.
--   * Lineup: four slots (QB, WR, RB, TE). Each shows the hero in it (or an
--     empty "Add a TE" slot), its two boosts right now and the play types
--     it helps.
--   * Open Hero Pack: a glowing button when a hero pack is waiting.
--   * Collection: every owned hero, lineup first, then by rating. Tapping
--     one opens its sheet: rating and tier, XP to the next point, the four
--     ways to level up, the tier road from Rookie to Icon, its boosts now
--     and at 99, and Put In Lineup.
--   * No heroes yet: explains that the first win opens the Rookie Heroes
--     pack, over a row of locked silhouettes.
-- Updates live from ClientState.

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

local HEADER_H = 56
local GAP = 10
local PANEL_PAD = 12
local SECTION_HEAD = 52

local TYPE_CHIP: { [Types.PlayType]: string } = {
	Deep = "DEEP",
	Medium = "MEDIUM",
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

local function roundAll(): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) })
end

local function pad(px: number): UIPadding
	local u = UDim.new(0, px)
	return Kit.new("UIPadding", { PaddingTop = u, PaddingBottom = u, PaddingLeft = u, PaddingRight = u })
end

-- A label that may shrink further than Kit's default minimum.
local function small(text: string, style: Kit.LabelStyle, maxSize: number, props: { [string]: any }): TextLabel
	local l = Kit.label(text, style, maxSize, props)
	local constraint = l:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint.MinTextSize = math.min(9, maxSize)
	end
	return l
end

local function sequence(colors: { Color3 }): ColorSequence
	if #colors <= 1 then
		return ColorSequence.new(colors[1] or Theme.Color.White)
	end
	local keys = {}
	for i, c in colors do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), c))
	end
	return ColorSequence.new(keys)
end

local function sortedOwned(p: Types.Profile): { string }
	local inLineup: { [string]: boolean } = {}
	for _, id in p.heroLineup or {} do
		inLineup[id] = true
	end
	local list: { string } = {}
	for id in p.heroes or {} do
		if Heroes.get(id) then
			table.insert(list, id)
		end
	end
	local roleOrder: { [string]: number } = {}
	for i, role in Heroes.ROLES do
		roleOrder[role] = i
	end
	table.sort(list, function(a, b)
		local la, lb = inLineup[a] == true, inLineup[b] == true
		if la ~= lb then
			return la
		end
		local defA, defB = Heroes.get(a) :: Types.HeroDef, Heroes.get(b) :: Types.HeroDef
		if la then
			return roleOrder[defA.role] < roleOrder[defB.role]
		end
		local ra, rb = (p.heroes[a] :: Types.OwnedHero).rating, (p.heroes[b] :: Types.OwnedHero).rating
		if ra ~= rb then
			return ra > rb
		end
		local qa, qb = Rarity.rank(defA.rarity), Rarity.rank(defB.rarity)
		if qa ~= qb then
			return qa > qb
		end
		return defA.nickname < defB.nickname
	end)
	return list
end

local function packsWaiting(p: Types.Profile?): (number, string?)
	if not p or not p.heroPacks then
		return 0, nil
	end
	local total = 0
	local first: string? = nil
	for _, pack in Heroes.PACKS do
		local n = p.heroPacks[pack.id] or 0
		if n > 0 then
			total += n
			first = first or pack.id
		end
	end
	return total, first
end

local function signature(p: Types.Profile): string
	local bits: { string } = {}
	for id, owned in p.heroes or {} do
		table.insert(bits, `{id}:{owned.rating}:{owned.xp}:{owned.games}:{owned.copies}`)
	end
	table.sort(bits)
	for _, role in Heroes.ROLES do
		table.insert(bits, `{role}={(p.heroLineup or {})[role] or ""}`)
	end
	for _, pack in Heroes.PACKS do
		table.insert(bits, `{pack.id}#{(p.heroPacks or {})[pack.id] or 0}`)
	end
	return table.concat(bits, "|")
end

-- The play types a role helps, as little coloured chips.
local function typeChips(parent: Instance, role: Types.HeroRole, props: { [string]: any }, center: boolean): Frame
	local row = frame(props, {
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			HorizontalAlignment = if center then Enum.HorizontalAlignment.Center else Enum.HorizontalAlignment.Left,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, playType in Heroes.ROLE_BOOST[role].playTypes do
		local color = Theme.PlayTypeColor[playType]
		Kit.new("TextLabel", {
			Name = playType,
			LayoutOrder = i,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			Text = TYPE_CHIP[playType],
			FontFace = Theme.Font.Heading,
			TextSize = 11,
			TextColor3 = PlayCard.inkOn(color),
			Parent = row,
		}, {
			roundAll(),
			Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
		})
	end
	row.Parent = parent
	return row
end

-- A dark player silhouette with a lock, for the empty state.
local function silhouette(parent: Instance, role: string, props: { [string]: any }): Frame
	local card = frame(props, {
		Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
		Kit.corner(Theme.Radius.Card),
		Kit.stroke(Theme.Color.Divider, 2),
	})
	card.BackgroundColor3 = Theme.Color.Raised
	card.BackgroundTransparency = 0
	Kit.gradient(Theme.Color.Raised, Theme.Color.Background).Parent = card
	local shade = Theme.Color.Background:Lerp(Theme.Color.Black, 0.3)
	frame({
		Name = "Head",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.33),
		Size = UDim2.fromScale(0.34, 0.34),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		BackgroundColor3 = shade,
		Parent = card,
	}, { roundAll() })
	frame({
		Name = "Shoulders",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.48),
		Size = UDim2.fromScale(0.74, 0.3),
		BackgroundColor3 = shade,
		Parent = card,
	}, { Kit.new("UICorner", { CornerRadius = UDim.new(0.4, 0) }) })
	-- the lock
	local lock = frame({
		Name = "Lock",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.26, 0.26),
		SizeConstraint = Enum.SizeConstraint.RelativeXX,
		Parent = card,
	})
	local shackle = frame({
		Name = "Shackle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromScale(0.62, 0.62),
		Parent = lock,
	}, { roundAll() })
	Kit.stroke(Theme.Color.TextDim, 3).Parent = shackle
	frame({
		Name = "Body",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.fromScale(1, 0.62),
		BackgroundColor3 = Theme.Color.TextDim,
		Parent = lock,
	}, { Kit.corner(4) })
	small(role, "Display", 22, {
		Name = "Role",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.fromScale(0.8, 0.14),
		TextColor3 = Theme.Color.TextDim,
		Parent = card,
	})
	card.Parent = parent
	return card
end

return function(root: Frame, params: any?): () -> ()
	local alive = true
	local connections: { RBXScriptConnection } = {}
	local loops: { Tween } = {}
	local profile: Types.Profile? = ClientState.get()
	local lastSignature: string? = nil
	local lastWidth = 0
	local scrollY = 0
	local detailId: string? = if type(params) == "table" and type(params.heroId) == "string" then params.heroId else nil
	local openDetail: (string) -> () = function() end

	local function connect(signal: RBXScriptSignal, fn: (...any) -> ())
		table.insert(connections, signal:Connect(fn))
	end

	local function loop(target: Instance, info: TweenInfo, goal: { [string]: any })
		local tween = TweenService:Create(target, info, goal)
		tween:Play()
		table.insert(loops, tween)
	end

	local function toast(text: string, kind: string?)
		local gui = root:FindFirstAncestorOfClass("ScreenGui")
		if gui then
			Toast.show(gui, text, kind)
		end
	end

	-- Background -------------------------------------------------------------
	local backdrop = frame({
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		ZIndex = 0,
		Parent = root,
	}, {
		Kit.gradient(Theme.Color.Raised:Lerp(Theme.Color.Background, 0.35), Theme.Color.Background),
	})
	PlayCard.spotlight(backdrop, Color3.fromHex("#FF46AA"), 1.4, UDim2.fromScale(0.85, -0.2), 6, 0.975)
	PlayCard.spotlight(backdrop, Theme.Color.Accent, 1.3, UDim2.fromScale(0.1, 1.1), 5, 0.98)

	local safe = frame({ Name = "Safe", Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = root })
	local safePad = Kit.new("UIPadding", {
		PaddingLeft = UDim.new(0.025, 0),
		PaddingRight = UDim.new(0.025, 0),
		PaddingBottom = UDim.new(0, 12),
		PaddingTop = UDim.new(0, 6),
		Parent = safe,
	}) :: UIPadding
	local header = frame({ Name = "Header", Size = UDim2.new(1, 0, 0, HEADER_H), Parent = safe })
	local body = frame({
		Name = "Body",
		Position = UDim2.fromOffset(0, HEADER_H + 4),
		Size = UDim2.new(1, 0, 1, -(HEADER_H + 4)),
		Parent = safe,
	})

	-- Header -------------------------------------------------------------------
	local back = Kit.button("‹  BACK", "Secondary", {
		Name = "Back",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(104, 44),
		Parent = header,
	})
	connect(back.Activated, function()
		Router.back()
	end)
	Kit.label("HEROES", "Display", 30, {
		Name = "Title",
		Position = UDim2.fromOffset(116, 6),
		Size = UDim2.new(1, -116, 1, -12),
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})

	local function layoutSafe()
		local inset = GuiService:GetGuiInset()
		local parentGui = root.Parent
		local top = 0
		if parentGui and parentGui:IsA("GuiObject") then
			top = math.max(0, inset.Y - parentGui.AbsolutePosition.Y)
		end
		safePad.PaddingTop = UDim.new(0, 6 + top)
	end

	-- Body ---------------------------------------------------------------------

	local scroll: ScrollingFrame? = nil

	local function newScroll(): ScrollingFrame
		local old = scroll
		if old then
			scrollY = old.CanvasPosition.Y
			old:Destroy()
		end
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
		local s = Kit.new("ScrollingFrame", {
			Name = "Scroll",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = Theme.Color.TextDim,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			Parent = body,
		}, {
			Kit.new("UIListLayout", {
				Padding = UDim.new(0, GAP),
				SortOrder = Enum.SortOrder.LayoutOrder,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
			}),
			Kit.new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 12) }),
		}) :: ScrollingFrame
		scroll = s
		local keep = scrollY
		task.defer(function()
			if s.Parent then
				s.CanvasPosition = Vector2.new(0, keep)
			end
		end)
		return s
	end

	local function sectionHead(parent: Instance, titleText: string, subText: string)
		Kit.label(titleText, "Display", 22, {
			Name = "SectionTitle",
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(1, 0, 0, 26),
			TextXAlignment = Enum.TextXAlignment.Left,
			RichText = true,
			Parent = parent,
		})
		small(subText, "BodyBold", 15, {
			Name = "SectionSub",
			Position = UDim2.fromOffset(0, 28),
			Size = UDim2.new(1, 0, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			Parent = parent,
		})
	end

	-- The glowing Open Hero Pack button.
	local function packButton(s: ScrollingFrame, p: Types.Profile, order: number)
		local count, packId = packsWaiting(p)
		if count <= 0 or not packId then
			return
		end
		local holder = frame({ Name = "PackRow", LayoutOrder = order, Size = UDim2.new(1, 0, 0, 58), Parent = s })
		local pack = Heroes.getPack(packId)
		local accent = if pack then pack.accent else Theme.Color.Accent
		local glow = frame({
			Name = "Glow",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -8, 1, -8),
			Parent = holder,
		}, { Kit.corner(Theme.Radius.Button + 4) })
		local glowStroke = Kit.stroke(accent, 6, 0.3)
		glowStroke.Parent = glow
		local button = Kit.button(`OPEN HERO PACK ({count})`, "Primary", {
			Name = "OpenHeroPack",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(1, -8, 1, -8),
			ZIndex = 2,
			Parent = holder,
		})
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(520, 54), Parent = holder })
		-- gold into the pack's colour (Kit's button already has a gradient)
		button.BackgroundColor3 = Theme.Color.White
		local gradient = button:FindFirstChildOfClass("UIGradient")
		if gradient then
			gradient.Color = ColorSequence.new(Theme.Color.Accent, accent:Lerp(Theme.Color.Accent, 0.35))
			gradient.Rotation = 0
		end
		if not Kit.lowGraphics() then
			loop(glowStroke, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), {
				Transparency = 0.85,
				Thickness = 12,
			})
		end
		button.Activated:Connect(function()
			-- a double tap (or the pack that opened by itself) mustn't stack
			if not Router.isOverlayOpen("HeroPack") then
				Router.overlay("HeroPack", { packId = packId })
			end
		end)
	end

	-- Empty state ----------------------------------------------------------------
	local function buildEmpty(s: ScrollingFrame, p: Types.Profile, width: number)
		local count = packsWaiting(p)
		local cardW = math.floor(math.clamp((width - PANEL_PAD * 2 - 2 * GAP) / 3, 60, 130))
		local cardH = math.floor(cardW / Theme.CardAspect)
		local panelH = PANEL_PAD * 2 + 30 + 66 + cardH + 16
		local panel = Kit.panel({ Name = "Empty", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, panelH), Parent = s })
		pad(PANEL_PAD).Parent = panel
		Kit.label(if count > 0 then "YOUR HEROES ARE HERE!" else "NO HEROES YET", "Display", 24, {
			Name = "Title",
			Size = UDim2.new(1, 0, 0, 28),
			Parent = panel,
		})
		small(
			if count > 0
				then "Open your hero pack above to meet them."
				else "Win your first game and three heroes will sign with you.",
			"BodyBold",
			18,
			{
				Name = "Line",
				Position = UDim2.fromOffset(0, 32),
				Size = UDim2.new(1, 0, 0, 22),
				TextColor3 = if count > 0 then Theme.Color.Accent else Theme.Color.Text,
				Parent = panel,
			}
		)
		small(
			"Heroes are players who boost the plays that use them. They level up from game to game, all the way to 99.",
			"Body",
			15,
			{
				Name = "About",
				Position = UDim2.fromOffset(0, 56),
				Size = UDim2.new(1, 0, 0, 36),
				TextColor3 = Theme.Color.TextDim,
				Parent = panel,
			}
		)
		local row = frame({
			Name = "Silhouettes",
			Position = UDim2.fromOffset(0, 100),
			Size = UDim2.new(1, 0, 0, cardH),
			Parent = panel,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Center,
				Padding = UDim.new(0, GAP),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		for i, role in { "QB", "WR", "RB" } do
			silhouette(row, role, { Name = role, LayoutOrder = i, Size = UDim2.fromOffset(cardW, cardH) })
		end
	end

	-- Lineup -------------------------------------------------------------------
	local function lineupText(
		parent: Frame,
		role: Types.HeroRole,
		def: Types.HeroDef?,
		owned: Types.OwnedHero?,
		center: boolean
	)
		local align = if center then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left
		small(string.upper(Heroes.ROLE_LABEL[role]), "Heading", 13, {
			Name = "Role",
			Size = UDim2.new(1, 0, 0, 15),
			TextXAlignment = align,
			TextColor3 = Theme.Color.TextDim,
			Parent = parent,
		})
		small(if def then def.nickname else `Add a {role}`, "Heading", 18, {
			Name = "Name",
			Position = UDim2.fromOffset(0, 17),
			Size = UDim2.new(1, 0, 0, 21),
			TextXAlignment = align,
			TextColor3 = if def then Theme.Color.Text else Theme.Color.TextDim,
			Parent = parent,
		})
		if def and owned then
			for i, boost in Heroes.boostsAt(role, owned.rating) do
				small(boost.label, "BodyBold", 15, {
					Name = `Boost{i}`,
					Position = UDim2.fromOffset(0, 40 + (i - 1) * 19),
					Size = UDim2.new(1, 0, 0, 18),
					TextXAlignment = align,
					TextColor3 = Theme.Color.Field:Lerp(Theme.Color.White, 0.2),
					Parent = parent,
				})
			end
		else
			local info = Heroes.ROLE_BOOST[role]
			small(`Boosts {info.mainLabel} and {info.secondLabel}`, "Body", 14, {
				Name = "Boosts",
				Position = UDim2.fromOffset(0, 40),
				Size = UDim2.new(1, 0, 0, 37),
				TextXAlignment = align,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextColor3 = Theme.Color.TextDim,
				Parent = parent,
			})
		end
		typeChips(
			parent,
			role,
			{ Name = "Helps", Position = UDim2.fromOffset(0, 82), Size = UDim2.new(1, 0, 0, 20) },
			center
		)
	end

	local function emptySlot(
		parent: Instance,
		role: Types.HeroRole,
		size: UDim2,
		anchor: Vector2,
		position: UDim2
	): TextButton
		local slot = Kit.new("TextButton", {
			Name = "Empty",
			AnchorPoint = anchor,
			Position = position,
			Size = size,
			BackgroundColor3 = Theme.Color.Background,
			BackgroundTransparency = 0.2,
			AutoButtonColor = false,
			Text = "",
			Parent = parent,
		}, {
			Kit.new("UIAspectRatioConstraint", { AspectRatio = Theme.CardAspect }),
			Kit.corner(Theme.Radius.Card),
			Kit.stroke(Theme.Color.Divider, 2),
		}) :: TextButton
		small("+", "Display", 40, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.42),
			Size = UDim2.fromScale(0.5, 0.3),
			TextColor3 = Theme.Color.TextDim,
			Parent = slot,
		})
		small(`Add a {role}`, "Heading", 14, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.62),
			Size = UDim2.fromScale(0.86, 0.14),
			TextColor3 = Theme.Color.TextDim,
			Parent = slot,
		})
		Kit.pressable(slot, 0.94)
		return slot
	end

	local function onEmptySlot(p: Types.Profile, role: Types.HeroRole)
		-- the best hero of that role the player owns, if any
		local bestId: string? = nil
		local bestRating = -1
		for id, owned in p.heroes or {} do
			local def = Heroes.get(id)
			if def and def.role == role and owned.rating > bestRating then
				bestId = id
				bestRating = owned.rating
			end
		end
		if bestId then
			openDetail(bestId)
		else
			toast(`No {Heroes.ROLE_LABEL[role]} yet. Hero Packs can bring one.`, "info")
		end
	end

	local function buildLineup(s: ScrollingFrame, p: Types.Profile, width: number)
		local inner = width - PANEL_PAD * 2
		local columns = inner >= 600
		local panelH: number
		local cardW: number
		local cardH: number
		local slotW: number
		local rowH = 0
		if columns then
			slotW = math.floor((inner - 3 * GAP) / 4)
			cardH = math.min(math.floor(slotW / Theme.CardAspect), 220)
			cardW = math.floor(cardH * Theme.CardAspect)
			panelH = PANEL_PAD * 2 + SECTION_HEAD + cardH + 8 + 104
		else
			slotW = inner
			cardW = math.floor(math.clamp(inner * 0.24, 64, 110))
			cardH = math.floor(cardW / Theme.CardAspect)
			rowH = math.max(cardH, 104)
			panelH = PANEL_PAD * 2 + SECTION_HEAD + 4 * rowH + 3 * GAP
		end
		local panel = Kit.panel({ Name = "Lineup", LayoutOrder = 2, Size = UDim2.new(1, 0, 0, panelH), Parent = s })
		pad(PANEL_PAD).Parent = panel
		sectionHead(panel, "YOUR LINEUP", "Each hero boosts the play types under it. Tap one to see how it levels up.")
		local lineup = p.heroLineup or {}
		for i, role in Heroes.ROLES do
			local heroId = lineup[role]
			local def = if heroId then Heroes.get(heroId) else nil
			local owned = if heroId then (p.heroes or {})[heroId] else nil
			if def and def.role ~= role then
				def = nil
			end
			local slot = frame({
				Name = role,
				Position = if columns
					then UDim2.fromOffset((i - 1) * (slotW + GAP), SECTION_HEAD)
					else UDim2.fromOffset(0, SECTION_HEAD + (i - 1) * (rowH + GAP)),
				Size = if columns then UDim2.fromOffset(slotW, cardH + 8 + 104) else UDim2.fromOffset(slotW, rowH),
				Parent = panel,
			})
			local cardHolder = frame({
				Name = "Card",
				AnchorPoint = if columns then Vector2.new(0.5, 0) else Vector2.new(0, 0.5),
				Position = if columns then UDim2.fromScale(0.5, 0) else UDim2.fromScale(0, 0.5),
				Size = UDim2.fromOffset(cardW, cardH),
				Parent = slot,
			})
			if def and owned and heroId then
				local card = HeroCard.new(def, owned, { mini = cardW < 120 })
				card.Parent = cardHolder
				local id = heroId
				HeroCard.button(card).Activated:Connect(function()
					openDetail(id)
				end)
			else
				local empty =
					emptySlot(cardHolder, role, UDim2.fromScale(1, 1), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5))
				empty.Activated:Connect(function()
					onEmptySlot(p, role)
				end)
			end
			local text = frame({
				Name = "Text",
				Position = if columns then UDim2.fromOffset(0, cardH + 8) else UDim2.new(0, cardW + 12, 0.5, -52),
				Size = if columns then UDim2.new(1, 0, 0, 104) else UDim2.new(1, -(cardW + 12), 0, 104),
				Parent = slot,
			})
			lineupText(text, role, def, owned, columns)
		end
	end

	-- Collection -----------------------------------------------------------------
	local function buildCollection(s: ScrollingFrame, p: Types.Profile, width: number)
		local ids = sortedOwned(p)
		local inner = width - PANEL_PAD * 2
		local target = if inner < 500 then 86 else 128
		local columns = math.max(2, math.floor((inner + GAP) / (target + GAP)))
		local cellW = math.floor((inner - GAP * (columns - 1)) / columns)
		local cardH = math.floor(cellW / Theme.CardAspect)
		local cellH = cardH + 22
		local rows = math.max(1, math.ceil(#ids / columns))
		local gridH = rows * cellH + (rows - 1) * GAP
		local panelH = PANEL_PAD * 2 + SECTION_HEAD + gridH
		local panel = Kit.panel({ Name = "Collection", LayoutOrder = 3, Size = UDim2.new(1, 0, 0, panelH), Parent = s })
		pad(PANEL_PAD).Parent = panel
		sectionHead(
			panel,
			`COLLECTION  <font color="#{Theme.Color.TextDim:ToHex()}">{#ids}/{#Heroes.LIST}</font>`,
			"Tap a hero to see how to level them up."
		)
		local grid = frame({
			Name = "Grid",
			Position = UDim2.fromOffset(0, SECTION_HEAD),
			Size = UDim2.new(1, 0, 0, gridH),
			Parent = panel,
		}, {
			Kit.new("UIGridLayout", {
				CellSize = UDim2.fromOffset(cellW, cellH),
				CellPadding = UDim2.fromOffset(GAP, GAP),
				SortOrder = Enum.SortOrder.LayoutOrder,
				HorizontalAlignment = Enum.HorizontalAlignment.Left,
			}),
		})
		local lineup = p.heroLineup or {}
		for i, id in ids do
			local def = Heroes.get(id) :: Types.HeroDef
			local owned = (p.heroes :: any)[id] :: Types.OwnedHero
			local inLineup = lineup[def.role] == id
			local cell = frame({ Name = id, LayoutOrder = i, Parent = grid })
			local cardHolder = frame({ Name = "Card", Size = UDim2.new(1, 0, 0, cardH), Parent = cell })
			local card = HeroCard.new(def, owned, { mini = cellW < 120, showXp = true })
			card.Parent = cardHolder
			HeroCard.button(card).Activated:Connect(function()
				openDetail(id)
			end)
			small(if inLineup then "IN LINEUP" else `{def.role}  ·  {string.upper(def.rarity)}`, "Heading", 13, {
				Name = "Status",
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.5, 1),
				Size = UDim2.new(1, 0, 0, 18),
				TextColor3 = if inLineup then Theme.Color.Field else Theme.Color.TextDim,
				Parent = cell,
			})
		end
	end

	-- Detail sheet ---------------------------------------------------------------
	local function closeDetail()
		detailId = nil
		local existing = root:FindFirstChild("Detail")
		if existing then
			existing:Destroy()
		end
	end

	local function buildDetail(heroId: string, animate: boolean)
		local existing = root:FindFirstChild("Detail")
		local keepScroll = 0
		if existing then
			local info = existing:FindFirstChild("Info", true)
			if info and info:IsA("ScrollingFrame") then
				keepScroll = info.CanvasPosition.Y
			end
			existing:Destroy()
		end
		local p = profile
		local def = Heroes.get(heroId)
		local owned = if p and p.heroes then p.heroes[heroId] else nil
		if not p or not def or not owned then
			detailId = nil
			return
		end
		detailId = heroId
		local role = def.role
		local wide = root.AbsoluteSize.X >= root.AbsoluteSize.Y * 1.15
		local tier = Heroes.tierFor(owned.rating)
		local tierColors = tier.frameColors
		local rarityColor: Color3 = Rarity.COLOR[def.rarity] or Theme.Color.White

		local layer = frame({ Name = "Detail", Size = UDim2.fromScale(1, 1), ZIndex = 50, Parent = root })
		local shade = Kit.new("TextButton", {
			Name = "Shade",
			Size = UDim2.new(1, 800, 1, 800),
			Position = UDim2.fromOffset(-400, -400),
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = if animate then 1 else 0.35,
			AutoButtonColor = false,
			Text = "",
			Parent = layer,
		}) :: TextButton
		if animate then
			Kit.tween(shade, Theme.Motion.PanelIn, { BackgroundTransparency = 0.35 })
		end
		shade.Activated:Connect(closeDetail)

		local panel = Kit.panel({
			Name = "Sheet",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.53),
			Size = if wide then UDim2.fromScale(0.84, 0.88) else UDim2.fromScale(0.94, 0.86),
			ZIndex = 2,
			Parent = layer,
		})
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(940, 640), Parent = panel })
		pad(14).Parent = panel
		if animate then
			local scale = Kit.new("UIScale", { Scale = 0.9, Parent = panel }) :: UIScale
			Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })
		end

		-- the big card
		local cardHolder = frame({
			Name = "CardHolder",
			Size = if wide then UDim2.fromScale(0.36, 1) else UDim2.fromScale(1, 0.36),
			Parent = panel,
		})
		local card = HeroCard.new(def, owned, { showcase = true, showXp = true })
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.5)
		card.Size = UDim2.fromScale(if wide then 0.94 else 1, if wide then 1 else 0.96)
		card.Parent = cardHolder

		local info = Kit.new("ScrollingFrame", {
			Name = "Info",
			Position = if wide then UDim2.fromScale(0.39, 0) else UDim2.fromScale(0, 0.38),
			Size = if wide then UDim2.fromScale(0.61, 1) else UDim2.fromScale(1, 0.62),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = Theme.Color.TextDim,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			Parent = panel,
		}, {
			Kit.new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }),
			Kit.new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }),
		}) :: ScrollingFrame
		if keepScroll > 0 then
			task.defer(function()
				if info.Parent then
					info.CanvasPosition = Vector2.new(0, keepScroll)
				end
			end)
		end
		local order = 0
		local function nextOrder(): number
			order += 1
			return order
		end
		local function block(name: string, height: number): Frame
			return frame({ Name = name, LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, height), Parent = info })
		end
		local function heading(text: string)
			small(text, "Display", 18, {
				Name = "Heading",
				LayoutOrder = nextOrder(),
				Size = UDim2.new(1, 0, 0, 24),
				TextXAlignment = Enum.TextXAlignment.Left,
				Parent = info,
			})
		end

		-- name and close
		local top = block("Top", 44)
		small(def.name, "Display", 30, {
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
		close.Activated:Connect(closeDetail)

		-- tags: role, rarity, tier
		local tags = block("Tags", 26)
		Kit.new("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = tags,
		})
		local function tag(text: string, color: Color3, n: number, colors: { Color3 }?)
			local t = frame({
				Name = "Tag",
				LayoutOrder = n,
				Size = UDim2.fromScale(0.31, 1),
				BackgroundColor3 = if colors then Theme.Color.White else color,
				Parent = tags,
			}, { roundAll() })
			if colors then
				Kit.new("UIGradient", { Color = sequence(colors), Parent = t })
			end
			small(text, "Heading", 14, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.88, 0.66),
				TextColor3 = PlayCard.inkOn(color),
				Parent = t,
			})
		end
		tag(string.upper(Heroes.ROLE_LABEL[role]), Theme.Color.Raised:Lerp(Theme.Color.White, 0.15), 1)
		tag(string.upper(def.rarity), rarityColor, 2)
		tag(string.upper(tier.name), tierColors[1], 3, tierColors)

		small(`"{def.tagline}"`, "Body", 16, {
			Name = "Tagline",
			LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, 38),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Theme.Color.TextDim,
			Parent = info,
		})

		-- rating and XP
		local rating = block("Rating", 70)
		local ratingLabel = small(`RATED {owned.rating}`, "Display", 30, {
			Name = "Rating",
			Size = UDim2.new(0.6, 0, 0, 32),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.White,
			Parent = rating,
		})
		Kit.new("UIGradient", { Color = sequence(tierColors), Rotation = 0, Parent = ratingLabel })
		small(`{owned.games} game{if owned.games == 1 then "" else "s"}  ·  pulled {owned.copies}x`, "BodyBold", 14, {
			Name = "Stats",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, 8),
			Size = UDim2.new(0.4, 0, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Theme.Color.TextDim,
			Parent = rating,
		})
		local need = Heroes.xpToNext(owned.rating)
		local bar = frame({
			Name = "Bar",
			Position = UDim2.fromOffset(0, 38),
			Size = UDim2.new(1, 0, 0, 10),
			BackgroundColor3 = Theme.Color.Divider,
			ClipsDescendants = true,
			Parent = rating,
		}, { roundAll() })
		local share = if need then math.clamp(owned.xp / need, 0, 1) else 1
		local fill = frame({
			Name = "Fill",
			Size = UDim2.fromScale(if animate then 0 else share, 1),
			BackgroundColor3 = Theme.Color.White,
			Parent = bar,
		}, { roundAll(), Kit.new("UIGradient", { Color = sequence(tierColors) }) })
		if animate then
			Kit.tween(fill, TweenInfo.new(0.6, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
				Size = UDim2.fromScale(share, 1),
			})
		end
		small(
			if need
				then `{owned.xp} / {need} XP to {owned.rating + 1}`
				else `Maxed out at {Heroes.MAX_RATING}. An Icon!`,
			"BodyBold",
			14,
			{
				Name = "XpText",
				Position = UDim2.fromOffset(0, 51),
				Size = UDim2.new(1, 0, 0, 17),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = rating,
			}
		)

		-- lineup button
		local lineup = p.heroLineup or {}
		local inLineup = lineup[role] == heroId
		local currentId = lineup[role]
		local currentDef = if currentId and currentId ~= heroId then Heroes.get(currentId) else nil
		local action = block("Lineup", 70)
		local put = Kit.button(if inLineup then "IN LINEUP" else "PUT IN LINEUP", "Primary", {
			Name = "PutInLineup",
			Size = UDim2.new(if inLineup then 0.62 else 1, if inLineup then -6 else 0, 0, 46),
			Parent = action,
		})
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(if inLineup then 260 else 360, 46), Parent = put })
		if inLineup then
			Kit.setEnabled(put, false)
			put.BackgroundColor3 = Theme.Color.Field
			put.BackgroundTransparency = 0
			put.TextTransparency = 0
		end
		local takeOut: TextButton? = nil
		local note = small(
			if inLineup
				then `Boosting your {table.concat(Heroes.ROLE_BOOST[role].playTypes, ", ")} plays.`
				elseif currentDef then `Swaps out {currentDef.nickname}.`
				else `Your {Heroes.ROLE_LABEL[role]} slot is empty.`,
			"BodyBold",
			14,
			{
				Name = "Note",
				Position = UDim2.fromOffset(0, 50),
				Size = UDim2.new(1, 0, 0, 18),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = action,
			}
		)
		local busy = false
		local function change(target: string?)
			if busy then
				return
			end
			busy = true
			put.Text = "SAVING…"
			Kit.setEnabled(put, false)
			task.spawn(function()
				local result = ClientState.setHeroLineup(role, target)
				busy = false
				if not alive or not put.Parent then
					return
				end
				if result and result.ok then
					-- the profile update redraws the sheet; this covers a slow one
					put.Text = if target then "IN LINEUP" else "PUT IN LINEUP"
					Kit.pop(put)
				else
					put.Text = if inLineup then "IN LINEUP" else "PUT IN LINEUP"
					if inLineup then
						put.BackgroundTransparency = 0
						put.TextTransparency = 0
					else
						Kit.setEnabled(put, true)
					end
					local out = takeOut
					if out then
						Kit.setEnabled(out, true)
					end
					note.Text = if result and result.error
						then result.error
						else "Couldn't change your lineup. Try again."
					note.TextColor3 = Theme.Color.Danger
				end
			end)
		end
		if inLineup then
			local outButton = Kit.button("TAKE OUT", "Ghost", {
				Name = "TakeOut",
				AnchorPoint = Vector2.new(0, 0),
				Position = UDim2.new(0.62, 6, 0, 0),
				Size = UDim2.new(0.38, -6, 0, 46),
				Parent = action,
			})
			takeOut = outButton
			Kit.new("UISizeConstraint", { MaxSize = Vector2.new(150, 46), Parent = outButton })
			-- keep it next to the (size-capped) In Lineup button
			local function place()
				outButton.Position = UDim2.fromOffset(put.AbsoluteSize.X + 8, 0)
			end
			put:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
			place()
			outButton.Activated:Connect(function()
				if busy or not outButton.Active then
					return
				end
				Kit.setEnabled(outButton, false)
				change(nil)
			end)
		else
			put.Activated:Connect(function()
				if put.Active then
					change(heroId)
				end
			end)
		end

		-- how to level up
		heading("HOW TO LEVEL UP")
		local xp = Heroes.XP
		local ways = {
			{ "Reps", `+{xp.REPS} XP every game in your lineup, +{xp.WIN} more for a win.`, Theme.Color.Text },
			{
				"Big Plays",
				`Up to +{xp.BIG_PLAY_CAP} XP a game from {string.lower(Heroes.HOW_TO_UPGRADE[role])}.`,
				Theme.Color.Field,
			},
			{ "Coach's Trust", `+{xp.STAR} XP for every new Challenge star.`, Theme.Color.Accent },
			{ "Film Room", `+{xp.DUPLICATE} XP when you pull this hero again.`, Color3.fromHex("#FF46AA") },
		}
		for _, way in ways do
			local row = block("Way", 40)
			frame({
				Name = "Dot",
				AnchorPoint = Vector2.new(0, 0),
				Position = UDim2.fromOffset(0, 5),
				Size = UDim2.fromOffset(8, 8),
				BackgroundColor3 = way[3] :: Color3,
				Parent = row,
			}, { roundAll() })
			small(way[1] :: string, "Heading", 15, {
				Name = "Name",
				Position = UDim2.fromOffset(14, 0),
				Size = UDim2.new(1, -14, 0, 18),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = way[3] :: Color3,
				Parent = row,
			})
			small(way[2] :: string, "Body", 14, {
				Name = "Text",
				Position = UDim2.fromOffset(14, 19),
				Size = UDim2.new(1, -14, 0, 20),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = row,
			})
		end

		-- the tier road
		heading("TIER ROAD")
		local road = block("Road", 56)
		local tiers = Heroes.TIERS
		local count = #tiers
		frame({
			Name = "Line",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0.5 / count, 0, 0, 12),
			Size = UDim2.new(1 - 1 / count, 0, 0, 3),
			BackgroundColor3 = Theme.Color.Divider,
			Parent = road,
		})
		for i, t in tiers do
			local reached = owned.rating >= t.minRating
			local current = t.name == tier.name
			local x = (i - 0.5) / count
			local node = frame({
				Name = t.name,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(x, 0, 0, 12),
				Size = UDim2.fromOffset(if current then 24 else 16, if current then 24 else 16),
				BackgroundColor3 = if reached then Theme.Color.White else Theme.Color.Panel,
				ZIndex = 2,
				Parent = road,
			}, { roundAll() })
			if reached then
				Kit.new("UIGradient", { Color = sequence(t.frameColors), Rotation = 45, Parent = node })
			end
			Kit.stroke(if current then Theme.Color.White else Theme.Color.Divider, if current then 2.5 else 1.5).Parent =
				node
			small(t.name, "Heading", 12, {
				Name = "Label",
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(x, 0, 0, 28),
				Size = UDim2.new(1 / count, -2, 0, 14),
				TextColor3 = if current
					then Theme.Color.White
					elseif reached then Theme.Color.Text
					else Theme.Color.TextDim,
				Parent = road,
			})
			small(if t.minRating <= 0 then "start" else tostring(t.minRating), "Body", 11, {
				Name = "Min",
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(x, 0, 0, 42),
				Size = UDim2.new(1 / count, -2, 0, 13),
				TextColor3 = Theme.Color.TextDim,
				Parent = road,
			})
		end

		-- boosts now and at 99
		heading("BOOSTS")
		local boosts = block("Boosts", 64)
		local now = Heroes.boostsAt(role, owned.rating)
		local max = Heroes.boostsAt(role, Heroes.MAX_RATING)
		local function column(
			titleText: string,
			list: { { stat: string, amount: number, label: string } },
			x: number,
			color: Color3
		)
			small(titleText, "Heading", 13, {
				Position = UDim2.new(x, 0, 0, 0),
				Size = UDim2.new(0.5, -6, 0, 16),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextColor3 = Theme.Color.TextDim,
				Parent = boosts,
			})
			for i, boost in list do
				small(boost.label, "BodyBold", 15, {
					Position = UDim2.new(x, 0, 0, 18 + (i - 1) * 19),
					Size = UDim2.new(0.5, -6, 0, 18),
					TextXAlignment = Enum.TextXAlignment.Left,
					TextColor3 = color,
					Parent = boosts,
				})
			end
		end
		column(`NOW ({owned.rating})`, now, 0, Theme.Color.Field:Lerp(Theme.Color.White, 0.2))
		column(`AT {Heroes.MAX_RATING}`, max, 0.5, Theme.Color.Accent)
		local helps = block("Helps", 22)
		small("Helps on", "BodyBold", 14, {
			Size = UDim2.fromOffset(64, 22),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			Parent = helps,
		})
		typeChips(helps, role, { Position = UDim2.fromOffset(66, 1), Size = UDim2.new(1, -66, 0, 20) }, false)
	end

	openDetail = function(heroId: string)
		buildDetail(heroId, true)
	end

	-- Render -----------------------------------------------------------------------

	local function render()
		local s = newScroll()
		local p = profile
		if not p then
			lastSignature = nil
			Kit.label("Loading your heroes…", "BodyBold", 20, {
				Name = "Message",
				Size = UDim2.new(1, 0, 0, 60),
				TextColor3 = Theme.Color.TextDim,
				Parent = s,
			})
			return
		end
		lastSignature = signature(p)
		local width = math.floor(body.AbsoluteSize.X - 8)
		lastWidth = width
		if width < 40 then
			return -- not laid out yet; the size change renders again
		end
		packButton(s, p, 1)
		local owned = 0
		for id in p.heroes or {} do
			if Heroes.get(id) then
				owned += 1
			end
		end
		if owned == 0 then
			buildEmpty(s, p, width)
		else
			buildLineup(s, p, width)
			buildCollection(s, p, width)
		end
		local openId = detailId
		if openId then
			buildDetail(openId, root:FindFirstChild("Detail") == nil)
		end
	end

	-- Resize: rebuild once the size settles
	local pending = false
	connect(body:GetPropertyChangedSignal("AbsoluteSize"), function()
		if pending then
			return
		end
		pending = true
		task.delay(0.15, function()
			pending = false
			if not alive then
				return
			end
			layoutSafe()
			local width = math.floor(body.AbsoluteSize.X - 8)
			if math.abs(width - lastWidth) >= 2 then
				render()
			end
		end)
	end)

	layoutSafe()
	render()

	local unsubscribe = ClientState.subscribe(function(newProfile: Types.Profile)
		if not alive then
			return
		end
		local hadProfile = profile ~= nil
		if hadProfile and newProfile == profile then
			return
		end
		profile = newProfile
		if signature(newProfile) ~= lastSignature or not hadProfile then
			render()
		end
	end)

	return function()
		alive = false
		unsubscribe()
		for _, c in connections do
			c:Disconnect()
		end
		table.clear(connections)
		for _, tween in loops do
			tween:Cancel()
		end
		table.clear(loops)
	end
end
