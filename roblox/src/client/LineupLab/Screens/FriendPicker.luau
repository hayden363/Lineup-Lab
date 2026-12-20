--!strict
-- Play a Friend: pick someone in this server and challenge them to a game in
-- the Lot, the smaller stadium. Same field size; one low set of aluminium
-- bleachers, string lights and a chain-link fence, so it feels rowdier and
-- closer. The header draws the Lot from Frames.
--
-- Each row calls ClientState.requestMode("Versus", userId). The server
-- decides what happens next (invite, match start).

local Players = game:GetService("Players")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")

local Folder = script.Parent.Parent
local Theme = require(Folder.UI.Theme)
local Kit = require(Folder.UI.Kit)
local Toast = require(Folder.UI.Toast)
local ClientState = require(Folder.ClientState)
local Router = require(Folder.Router)

local AVATAR_COLORS = {
	Color3.fromHex("#F97316"),
	Color3.fromHex("#22D3EE"),
	Color3.fromHex("#A855F7"),
	Color3.fromHex("#1ED760"),
	Color3.fromHex("#F43F5E"),
	Color3.fromHex("#FACC15"),
	Color3.fromHex("#3B82F6"),
}

local NEON = Color3.fromHex("#FF5FD2")
local BULB = Color3.fromHex("#FFD98A")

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

-- A thin bar from a to b (pixels, in the parent's space).
local function segment(parent: Instance, a: Vector2, b: Vector2, thickness: number, color: Color3, z: number): Frame
	local d = b - a
	return frame({
		BackgroundColor3 = color,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2),
		Size = UDim2.fromOffset(d.Magnitude + 1, thickness),
		Rotation = math.deg(math.atan2(d.Y, d.X)),
		ZIndex = z,
		Parent = parent,
	})
end

return function(root: Frame, _params: any?): () -> ()
	local alive = true
	local connections: { RBXScriptConnection } = {}
	local artLoops: { Tween } = {}
	local localPlayer = Players.LocalPlayer
	local gui = root:FindFirstAncestorOfClass("ScreenGui")

	local function connect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(connections, signal:Connect(handler))
	end

	local back = Kit.button("‹  BACK", "Secondary", {
		Position = UDim2.new(0, 12, 0, 8),
		Size = UDim2.fromOffset(112, 44),
		ZIndex = 30,
		Parent = root,
	})
	connect(back.Activated, function()
		Router.back()
	end)

	-- The Lot (header art) --------------------------------------------------

	local artPanel = Kit.panel({ Name = "TheLot", ClipsDescendants = true, ZIndex = 5, Parent = root })
	local art: Frame? = nil

	local function buildArt(w: number, h: number)
		for _, tween in artLoops do
			tween:Cancel()
		end
		table.clear(artLoops)
		if art then
			art:Destroy()
		end
		local a = frame({
			Name = "Art",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 5,
			Parent = artPanel,
		})
		art = a

		-- dusk sky
		frame({ BackgroundColor3 = Theme.Color.White, Size = UDim2.fromScale(1, 1), ZIndex = 5, Parent = a }, {
			round(UDim.new(0, Theme.Radius.Panel)),
			Kit.new("UIGradient", {
				Rotation = 90,
				Color = ColorSequence.new(Color3.fromHex("#120B33"), Color3.fromHex("#3A1F5C")),
			}),
		})

		-- the field peeking out at the bottom
		local grassTop = h * 0.86
		frame({
			BackgroundColor3 = Color3.fromHex("#1A7F43"),
			Position = UDim2.fromOffset(0, grassTop),
			Size = UDim2.new(1, 0, 0, h - grassTop),
			ZIndex = 6,
			Parent = a,
		}, { Kit.gradient(Color3.fromHex("#1E9A50"), Color3.fromHex("#0F5A2E")) })

		-- bleachers: four aluminium rows, each set back a little
		local rows = 4
		local bleacherLeft = w * 0.12
		local bleacherW = w * 0.76
		local bleacherBottom = h * 0.8
		local rowH = h * 0.085
		local fanRng = Random.new(4)
		for row = 0, rows - 1 do
			local y = bleacherBottom - (row + 1) * rowH
			local inset = row * w * 0.012
			-- riser
			frame({
				BackgroundColor3 = Color3.fromHex("#4B5470"),
				Position = UDim2.fromOffset(bleacherLeft + inset, y + rowH * 0.3),
				Size = UDim2.fromOffset(bleacherW - inset * 2, rowH * 0.7),
				ZIndex = 7,
				Parent = a,
			})
			-- seat plank
			frame({
				BackgroundColor3 = Theme.Color.White,
				Position = UDim2.fromOffset(bleacherLeft + inset - 2, y),
				Size = UDim2.fromOffset(bleacherW - inset * 2 + 4, rowH * 0.32),
				ZIndex = 8,
				Parent = a,
			}, {
				round(UDim.new(0, 2)),
				Kit.gradient(Color3.fromHex("#E5E9F2"), Color3.fromHex("#8D97B0")),
			})
			-- fans on the row
			local seats = math.floor((bleacherW - inset * 2) / math.max(rowH * 0.9, 10))
			for seat = 1, seats do
				if fanRng:NextNumber() < 0.45 then
					local fx = bleacherLeft + inset + (seat - 0.5) * (bleacherW - inset * 2) / seats
					local size = rowH * 0.42
					local color = AVATAR_COLORS[fanRng:NextInteger(1, #AVATAR_COLORS)]
					local fan = frame({
						BackgroundColor3 = color:Lerp(Color3.new(0, 0, 0), 0.35),
						AnchorPoint = Vector2.new(0.5, 1),
						Position = UDim2.fromOffset(fx, y + 1),
						Size = UDim2.fromOffset(size * 1.3, size * 0.9),
						ZIndex = 7,
						Parent = a,
					}, { round(UDim.new(0.4, 0)) })
					local headDot = circle(
						fan,
						Color3.fromHex("#2A2440"),
						UDim2.fromOffset(size * 0.7, size * 0.7),
						UDim2.new(0.5, 0, 0, -size * 0.25),
						7
					)
					headDot.Name = "Head"
					if fanRng:NextNumber() < 0.3 then
						local tween = TweenService:Create(
							fan,
							TweenInfo.new(
								fanRng:NextNumber(0.3, 0.5),
								Enum.EasingStyle.Sine,
								Enum.EasingDirection.InOut,
								-1,
								true
							),
							{ Position = UDim2.fromOffset(fx, y + 1 - size * 0.25) }
						)
						tween:Play()
						table.insert(artLoops, tween)
					end
				end
			end
		end
		-- legs under the bleachers
		for i = 0, 6 do
			frame({
				BackgroundColor3 = Color3.fromHex("#2F3650"),
				Position = UDim2.fromOffset(bleacherLeft + i * bleacherW / 6 - 2, bleacherBottom),
				Size = UDim2.fromOffset(4, h * 0.06),
				ZIndex = 7,
				Parent = a,
			})
		end

		-- string lights: two sagging strands of warm bulbs
		local bulbs: { Frame } = {}
		for strand = 1, 2 do
			local y0 = h * (if strand == 1 then 0.08 else 0.2)
			local sag = h * (if strand == 1 then 0.16 else 0.12)
			local count = math.clamp(math.floor(w / 26), 10, 30)
			local previous: Vector2? = nil
			for i = 0, count do
				local t = i / count
				local p = Vector2.new(w * t, y0 + sag * (1 - (2 * t - 1) ^ 2))
				if previous then
					segment(a, previous, p, 1.5, Color3.fromHex("#1A1430"), 9)
				end
				previous = p
				if i > 0 and i < count then
					local bulb = circle(a, BULB, UDim2.fromOffset(7, 7), UDim2.fromOffset(p.X, p.Y + 5), 10)
					local halo = circle(a, BULB, UDim2.fromOffset(18, 18), UDim2.fromOffset(p.X, p.Y + 5), 9)
					halo.BackgroundTransparency = 0.82
					table.insert(bulbs, bulb)
				end
			end
		end

		-- chain-link fence across the front
		local fenceTop = h * 0.7
		local fenceH = h * 0.19
		local fence = frame({
			Name = "Fence",
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			Position = UDim2.fromOffset(0, fenceTop),
			Size = UDim2.new(1, 0, 0, fenceH),
			ZIndex = 11,
			Parent = a,
		})
		local spacing = math.max(10, fenceH / 4)
		local x = -fenceH
		while x < w + fenceH do
			for _, dir in { 1, -1 } do
				-- clip each wire to the art by hand: rotated frames aren't
				-- reliably clipped by ClipsDescendants
				local a0 = Vector2.new(x, if dir == 1 then 0 else fenceH)
				local b0 = Vector2.new(x + fenceH, if dir == 1 then fenceH else 0)
				local t0 = math.clamp((0 - a0.X) / fenceH, 0, 1)
				local t1 = math.clamp((w - a0.X) / fenceH, 0, 1)
				if t1 - t0 > 0.02 then
					local wire = segment(fence, a0:Lerp(b0, t0), a0:Lerp(b0, t1), 1, Color3.fromHex("#9AA3BC"), 11)
					wire.BackgroundTransparency = 0.45
				end
			end
			x += spacing
		end
		frame({
			Name = "Rail",
			BackgroundColor3 = Color3.fromHex("#B8C0D6"),
			Position = UDim2.fromOffset(0, fenceTop - 2),
			Size = UDim2.new(1, 0, 0, 4),
			ZIndex = 12,
			Parent = a,
		}, { round(UDim.new(0.5, 0)) })
		for i = 0, 4 do
			frame({
				BackgroundColor3 = Color3.fromHex("#8D97B0"),
				Position = UDim2.fromOffset(w * (0.02 + i * 0.24) - 2, fenceTop - 2),
				Size = UDim2.fromOffset(4, fenceH + 4),
				ZIndex = 12,
				Parent = a,
			})
		end

		-- neon sign
		local sign = Kit.label("THE LOT", "Display", 46, {
			Name = "Sign",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.3),
			Size = UDim2.fromScale(0.8, 0.2),
			TextColor3 = Color3.fromHex("#FFE4F6"),
			ZIndex = 14,
			Parent = a,
		})
		local signStroke =
			Kit.new("UIStroke", { Color = NEON, Thickness = 3, Transparency = 0.1, Parent = sign }) :: UIStroke
		Kit.label("PLAY A FRIEND  ·  A scrimmage across the street from the stadium", "BodyBold", 15, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.9, 0.08),
			TextColor3 = Theme.Color.Text,
			ZIndex = 14,
			Parent = a,
		})

		-- flicker the sign and twinkle the bulbs now and then
		task.spawn(function()
			local rng = Random.new()
			while alive and art == a do
				task.wait(rng:NextNumber(0.15, 0.5))
				if not (alive and art == a) then
					break
				end
				if #bulbs > 0 then
					local bulb = bulbs[rng:NextInteger(1, #bulbs)]
					bulb.BackgroundTransparency = 0.6
					TweenService:Create(bulb, TweenInfo.new(0.4), { BackgroundTransparency = 0 }):Play()
				end
				if rng:NextNumber() < 0.08 then
					signStroke.Transparency = 0.8
					sign.TextTransparency = 0.4
					task.wait(0.06)
					signStroke.Transparency = 0.1
					sign.TextTransparency = 0
				end
			end
		end)
	end

	-- The list ---------------------------------------------------------------

	local listPanel = Kit.panel({ Name = "Players", ZIndex = 5, Parent = root })
	Kit.label("PLAYERS IN THIS SERVER", "Heading", 16, {
		Position = UDim2.new(0, 16, 0, 10),
		Size = UDim2.new(1, -32, 0, 22),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 6,
		Parent = listPanel,
	})
	local scroller = Kit.new("ScrollingFrame", {
		Name = "List",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 10, 0, 40),
		Size = UDim2.new(1, -20, 1, -50),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 5,
		ScrollBarImageColor3 = Theme.Color.Divider,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ZIndex = 6,
		Parent = listPanel,
	}, {
		Kit.new("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 8) }),
		Kit.new("UIPadding", { PaddingRight = UDim.new(0, 8), PaddingBottom = UDim.new(0, 8) }),
	}) :: ScrollingFrame

	local empty = frame({
		Name = "Empty",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -20, 1, -50),
		Position = UDim2.new(0, 10, 0, 40),
		ZIndex = 6,
		Parent = listPanel,
	})
	do
		-- two empty seats
		for i, x in { 0.4, 0.6 } do
			local seat = frame({
				BackgroundColor3 = Theme.Color.Raised,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(x, 0.22),
				Size = UDim2.fromOffset(54, 40),
				Rotation = if i == 1 then -6 else 6,
				ZIndex = 7,
				Parent = empty,
			}, { round(UDim.new(0, 8)), Kit.stroke(Theme.Color.Divider, 2) })
			frame({
				BackgroundColor3 = Theme.Color.Divider,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 1, 2),
				Size = UDim2.fromOffset(6, 16),
				ZIndex = 7,
				Parent = seat,
			})
		end
		Kit.label("Invite a friend here to play them in the Lot", "Heading", 22, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.38),
			Size = UDim2.fromScale(0.9, 0.16),
			ZIndex = 7,
			Parent = empty,
		})
		Kit.label("Friends who join show up here right away.", "Body", 16, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.55),
			Size = UDim2.fromScale(0.9, 0.1),
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 7,
			Parent = empty,
		})
	end
	local invite = Kit.button("INVITE FRIENDS", "Primary", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.7),
		Size = UDim2.new(0.6, 0, 0, Theme.ButtonHeight),
		ZIndex = 8,
		Visible = false,
		Parent = empty,
	})
	Kit.new("UISizeConstraint", { MaxSize = Vector2.new(260, 60), Parent = invite })
	connect(invite.Activated, function()
		pcall(function()
			SocialService:PromptGameInvite(localPlayer)
		end)
	end)
	task.spawn(function()
		local ok, canInvite = pcall(function()
			return SocialService:CanSendGameInviteAsync(localPlayer)
		end)
		if alive and ok and canInvite then
			invite.Visible = true
		end
	end)

	local friendCache: { [number]: boolean } = {}
	local busy: { [number]: boolean } = {}

	local function makeRow(other: Player, index: number): Frame
		local row = Kit.panel({
			Name = tostring(other.UserId),
			Size = UDim2.new(1, 0, 0, 72),
			LayoutOrder = 1000 + index,
			ZIndex = 7,
			Parent = scroller,
		})
		row.BackgroundColor3 = Theme.Color.Raised

		local color = AVATAR_COLORS[(math.abs(other.UserId) % #AVATAR_COLORS) + 1]
		local avatar = circle(row, color, UDim2.fromOffset(48, 48), UDim2.new(0, 36, 0.5, 0), 8)
		Kit.gradient(color, color:Lerp(Color3.new(0, 0, 0), 0.4), 135).Parent = avatar
		Kit.stroke(Theme.Color.White, 2, 0.3).Parent = avatar
		Kit.label(string.upper(string.sub(other.DisplayName, 1, 1)), "Display", 24, {
			Size = UDim2.fromScale(1, 1),
			ZIndex = 9,
			Parent = avatar,
		})

		local nameRow = frame({
			BackgroundTransparency = 1,
			Position = UDim2.new(0, 70, 0, 12),
			Size = UDim2.new(1, -220, 0, 24),
			ZIndex = 8,
			Parent = row,
		}, {
			Kit.new("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 8),
			}),
		})
		local nameLabel = Kit.new("TextLabel", {
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			Text = other.DisplayName,
			FontFace = Theme.Font.Heading,
			TextSize = 19,
			TextColor3 = Theme.Color.Text,
			TextTruncate = Enum.TextTruncate.AtEnd,
			LayoutOrder = 1,
			ZIndex = 8,
			Parent = nameRow,
		}) :: TextLabel
		-- long names truncate instead of running under the button
		local nameMax = Kit.new("UISizeConstraint", { Parent = nameLabel }) :: UISizeConstraint
		nameRow.ClipsDescendants = true
		local friendBadge = frame({
			Name = "Friend",
			BackgroundColor3 = Theme.Color.Field,
			Size = UDim2.new(0, 0, 0, 20),
			AutomaticSize = Enum.AutomaticSize.X,
			LayoutOrder = 2,
			Visible = false,
			ZIndex = 8,
			Parent = nameRow,
		}, {
			round(UDim.new(0.5, 0)),
			Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		})
		Kit.new("TextLabel", {
			BackgroundTransparency = 1,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.new(0, 0, 1, 0),
			Text = "✓ FRIEND",
			FontFace = Theme.Font.BodyBold,
			TextSize = 13,
			TextColor3 = Color3.fromHex("#05210F"),
			ZIndex = 9,
			Parent = friendBadge,
		})
		local handle = Kit.label(`@{other.Name}`, "Body", 15, {
			Position = UDim2.new(0, 70, 0, 38),
			Size = UDim2.new(1, -220, 0, 18),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Theme.Color.TextDim,
			ZIndex = 8,
			Parent = row,
		})

		local button = Kit.button("CHALLENGE", "Primary", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(132, Theme.ButtonHeight),
			ZIndex = 9,
			Parent = row,
		})
		-- narrow phones: a slimmer button, and the name gets the rest
		local function fitRow()
			local rowW = row.AbsoluteSize.X
			if rowW < 10 then
				return
			end
			local buttonW = if rowW < 380 then 108 else 132
			button.Size = UDim2.fromOffset(buttonW, Theme.ButtonHeight)
			local textW = math.max(40, rowW - 70 - buttonW - 24)
			nameRow.Size = UDim2.new(0, textW, 0, 24)
			handle.Size = UDim2.new(0, textW, 0, 18)
			local badgeW = if friendBadge.Visible then friendBadge.AbsoluteSize.X + 8 else 0
			nameMax.MaxSize = Vector2.new(math.max(30, textW - badgeW), 24)
		end
		row:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitRow)
		friendBadge:GetPropertyChangedSignal("Visible"):Connect(function()
			task.defer(fitRow)
		end)
		task.defer(fitRow)
		connect(button.Activated, function()
			local userId = other.UserId
			if busy[userId] then
				return
			end
			busy[userId] = true
			Kit.setEnabled(button, false)
			button.Text = "SENDING..."
			task.spawn(function()
				local result = ClientState.requestMode("Versus", userId)
				if not alive or not button.Parent then
					busy[userId] = nil
					return
				end
				if result and result.ok then
					button.Text = "SENT ✓"
					handle.TextColor3 = Theme.Color.Field
					handle.Text = "Challenge sent. Heading to the Lot..."
					if gui then
						Toast.show(gui, `Challenge sent to {other.DisplayName}`, "success")
					end
					task.delay(6, function()
						if alive and button.Parent then
							button.Text = "CHALLENGE"
							Kit.setEnabled(button, true)
							handle.Text = `@{other.Name}`
							handle.TextColor3 = Theme.Color.TextDim
						end
						busy[userId] = nil
					end)
				else
					button.Text = "CHALLENGE"
					Kit.setEnabled(button, true)
					handle.TextColor3 = Theme.Color.Danger
					handle.Text = (result and result.error) or "Couldn't send the challenge. Try again."
					busy[userId] = nil
				end
			end)
		end)

		local function showFriend(isFriend: boolean)
			friendBadge.Visible = isFriend
			row.LayoutOrder = (if isFriend then 0 else 1000) + index
		end
		local cached = friendCache[other.UserId]
		if cached ~= nil then
			showFriend(cached)
		else
			task.spawn(function()
				local ok, isFriend = pcall(function()
					return localPlayer:IsFriendsWith(other.UserId)
				end)
				local value = ok and isFriend == true
				friendCache[other.UserId] = value
				if alive and row.Parent then
					showFriend(value)
				end
			end)
		end
		return row
	end

	local function rebuildList()
		for _, child in scroller:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end
		local others: { Player } = {}
		for _, p in Players:GetPlayers() do
			if p ~= localPlayer then
				table.insert(others, p)
			end
		end
		table.sort(others, function(a, b)
			return string.lower(a.DisplayName) < string.lower(b.DisplayName)
		end)
		for i, p in others do
			local row = makeRow(p, i)
			local scale = Kit.new("UIScale", { Scale = 0.9, Parent = row }) :: UIScale
			task.delay(i * 0.04, function()
				if row.Parent then
					Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })
				end
			end)
		end
		empty.Visible = #others == 0
		scroller.Visible = #others > 0
	end
	connect(Players.PlayerAdded, function()
		task.defer(rebuildList)
	end)
	connect(Players.PlayerRemoving, function(p: Player)
		friendCache[p.UserId] = nil
		task.defer(rebuildList)
	end)
	rebuildList()

	-- Layout -----------------------------------------------------------------

	local lastArt = Vector2.zero
	local function layout()
		local size = root.AbsoluteSize
		if size.X < 10 or size.Y < 10 then
			return
		end
		local w, h = size.X, size.Y
		local portrait = h > w * 1.05
		local top = 8 + 44 + 10
		local bottom = h * (if portrait then 0.84 else 0.86)
		if portrait then
			local artH = math.clamp(h * 0.3, 150, 250)
			artPanel.Position = UDim2.fromOffset(12, top)
			artPanel.Size = UDim2.new(1, -24, 0, artH)
			listPanel.Position = UDim2.fromOffset(12, top + artH + 12)
			listPanel.Size = UDim2.new(1, -24, 0, bottom - (top + artH + 12))
		else
			-- the list is kept clear of the bottom corners (touch controls)
			local artW = math.clamp(w * 0.4, 240, 460)
			artPanel.Position = UDim2.fromOffset(12, top)
			artPanel.Size = UDim2.new(0, artW, 0, bottom - top)
			listPanel.Position = UDim2.fromOffset(12 + artW + 12, top)
			listPanel.Size = UDim2.new(0, math.min(w - artW - 36, 640), 0, bottom - top)
		end
		local artSize = artPanel.AbsoluteSize
		if artSize.X > 10 and artSize.Y > 10 and artSize ~= lastArt then
			lastArt = artSize
			buildArt(artSize.X, artSize.Y)
		end
	end
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(layout)
	end)
	connect(artPanel:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(layout)
	end)
	layout()

	return function()
		alive = false
		for _, c in connections do
			c:Disconnect()
		end
		for _, tween in artLoops do
			tween:Cancel()
		end
	end
end
