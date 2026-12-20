--!strict
-- The main menu: a night-stadium concourse. A starry sky, light towers with
-- pulsing beams, a far stand full of camera flashes, a glowing field, the
-- crowd's heads in the foreground, and four big tiles on top:
--   Next Game, Play a Friend, Challenges, My Team.
-- Everything is drawn from Frames and gradients (no images).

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

type ChaptersModule = {
	LIST: { Types.ChapterDef },
	isUnlocked: (data: Types.PlayerData, challengeId: string) -> (boolean, string?),
}

local function loadChapters(): ChaptersModule?
	local module = Shared:FindFirstChild("Chapters")
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and typeof(result) == "table" and typeof((result :: any).LIST) == "table" then
		return result :: any
	end
	return nil
end

local LOOP_SLOW = function(seconds: number): TweenInfo
	return TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
end

-- Is a radial UIGradient available in this Roblox build? If not, glows fall
-- back to soft concentric circles.
local RADIAL_OK = pcall(function()
	local probe = Instance.new("UIGradient")
	local ok = pcall(function()
		(probe :: any).Type = (Enum :: any).UIGradientType.Radial
	end)
	probe:Destroy()
	assert(ok, "no radial gradients")
end)

local function commas(n: number): string
	local s = tostring(math.floor(n + 0.5))
	local out = (string.gsub(string.reverse(s), "(%d%d%d)", "%1,"))
	out = string.reverse(out)
	if string.sub(out, 1, 1) == "," then
		out = string.sub(out, 2)
	end
	return out
end

local function utcDay(): number
	return math.floor(os.time() / 86400)
end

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
	}, {
		round(UDim.new(0.5, 0)),
		Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
	})
end

-- A soft round glow.
local function glow(parent: Instance, color: Color3, size: UDim2, position: UDim2, strength: number, z: number): Frame
	if RADIAL_OK then
		local g = circle(parent, color, size, position, z)
		local gradient = Kit.new("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1 - strength),
				NumberSequenceKeypoint.new(0.45, 1 - strength * 0.45),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = g,
		}) :: UIGradient
		pcall(function()
			(gradient :: any).Type = (Enum :: any).UIGradientType.Radial
		end)
		return g
	end
	local holder = frame({
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = size,
		Position = position,
		ZIndex = z,
		Parent = parent,
	}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
	for i, scale in { 1, 0.66, 0.36 } do
		local ring = circle(holder, color, UDim2.fromScale(scale, scale), UDim2.fromScale(0.5, 0.5), z)
		ring.BackgroundTransparency = 1 - strength * (0.18 + 0.1 * i)
	end
	return holder
end

return function(root: Frame, _params: any?): () -> ()
	local connections: { RBXScriptConnection } = {}
	local loops: { Tween } = {}
	local stadiumLoops: { Tween } = {}
	local alive = true
	local localPlayer = Players.LocalPlayer

	local function loop(list: { Tween }, instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
		local tween = TweenService:Create(instance, info, goal)
		tween:Play()
		table.insert(list, tween)
		return tween
	end

	local function connect(signal: RBXScriptSignal, handler: (...any) -> ())
		table.insert(connections, signal:Connect(handler))
	end

	-- Sky ------------------------------------------------------------------

	local sky =
		frame({ Name = "Sky", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 1, Parent = root })
	local rng = Random.new(20261220)
	for i = 1, 46 do
		local size = if rng:NextNumber() < 0.2 then 3 else 2
		local star = frame({
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = rng:NextNumber(0.15, 0.6),
			Size = UDim2.fromOffset(size, size),
			Position = UDim2.fromScale(rng:NextNumber(), rng:NextNumber(0.01, 0.5)),
			ZIndex = 1,
			Parent = sky,
		}, { round(UDim.new(0.5, 0)) })
		if i % 3 == 0 then
			loop(loops, star, LOOP_SLOW(rng:NextNumber(1.4, 3.2)), { BackgroundTransparency = 0.9 })
		end
	end
	-- the light haze stadiums throw into the night sky
	frame({
		Name = "Haze",
		BackgroundColor3 = Color3.fromHex("#9CC4FF"),
		Position = UDim2.new(0, -200, 0.38, 0),
		Size = UDim2.new(1, 400, 0.34, 0),
		ZIndex = 1,
		Parent = sky,
	}, {
		Kit.new("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.7, 0.86),
				NumberSequenceKeypoint.new(1, 0.93),
			}),
		}),
	})

	-- Stadium (rebuilt when the screen size changes) -------------------------

	local stadium: Frame? = nil

	local function buildStadium(w: number, h: number)
		for _, tween in stadiumLoops do
			tween:Cancel()
		end
		table.clear(stadiumLoops)
		if stadium then
			stadium:Destroy()
		end
		local s = frame({
			Name = "Stadium",
			BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,
			Parent = root,
		})
		stadium = s
		local portrait = h > w

		-- Far stand: the top of a huge circle, so its rim dips gently at the
		-- sides like a real bowl seen from the concourse.
		local farTop = h * 0.6
		local dip = h * 0.05
		local radius = math.max((w * 0.5) ^ 2 / (2 * dip), w * 0.6)
		local function arc(top: number, extra: number, color: Color3, z: number): Frame
			return frame({
				BackgroundColor3 = color,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, top - extra),
				Size = UDim2.fromOffset(radius * 2 + extra * 2, radius * 2 + extra * 2),
				ZIndex = z,
				Parent = s,
			}, { round(UDim.new(0.5, 0)) })
		end
		arc(farTop, 3, Color3.fromHex("#2B4180"), 2) -- lit rim
		local far = arc(farTop, 0, Color3.fromHex("#0A1230"), 3)
		Kit.new("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(Color3.fromHex("#13204A"), Color3.fromHex("#05091A")),
			Transparency = NumberSequence.new(0),
			Parent = far,
		})

		-- tiers of seats: faint arcs
		for tier = 1, 3 do
			local t = arc(farTop + h * 0.045 * tier, 0, Color3.fromHex("#000000"), 3)
			t.BackgroundTransparency = 0.72 - tier * 0.06
		end

		-- the crowd: dots in team colours, a few of them flash like cameras
		local crowdColors = {
			Color3.fromHex("#3B4A7A"),
			Color3.fromHex("#5A3B3B"),
			Color3.fromHex("#3B5A4A"),
			Color3.fromHex("#6B5A2A"),
			Color3.fromHex("#4A4A5A"),
		}
		local dots: { Frame } = {}
		local count = math.clamp(math.floor(w / 9), 40, 150)
		local crowdRng = Random.new(7)
		for _ = 1, count do
			local x = crowdRng:NextNumber(0.01, 0.99)
			local dx = (x - 0.5) * w
			local rimY = farTop + (radius - math.sqrt(math.max(radius * radius - dx * dx, 0)))
			local y = crowdRng:NextNumber(rimY + 6, h * 0.785)
			if y > rimY + 4 then
				local dot = frame({
					BackgroundColor3 = crowdColors[crowdRng:NextInteger(1, #crowdColors)],
					BackgroundTransparency = 0.15,
					Size = UDim2.fromOffset(3, 3),
					Position = UDim2.fromOffset(x * w, y),
					ZIndex = 4,
					Parent = s,
				}, { round(UDim.new(0.5, 0)) })
				table.insert(dots, dot)
			end
		end

		-- LED ribbon board along the stand: the field-green accent, with a
		-- highlight that drifts across it
		local ribbon = frame({
			Name = "Ribbon",
			BackgroundColor3 = Theme.Color.Field,
			Position = UDim2.new(0, -40, 0, h * 0.792),
			Size = UDim2.new(1, 80, 0, math.max(4, h * 0.011)),
			ZIndex = 5,
			Parent = s,
		})
		local ribbonGradient = Kit.new("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.55),
				NumberSequenceKeypoint.new(0.45, 0.4),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(0.55, 0.4),
				NumberSequenceKeypoint.new(1, 0.55),
			}),
			Offset = Vector2.new(-0.6, 0),
			Parent = ribbon,
		}) :: UIGradient
		loop(
			stadiumLoops,
			ribbonGradient,
			TweenInfo.new(4.5, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1, false),
			{ Offset = Vector2.new(0.6, 0) }
		)

		-- the field, with mowing stripes and yard lines running to a vanishing point
		local fieldTop = h * 0.803
		local fieldH = h * 0.125
		local field = frame({
			Name = "Field",
			BackgroundColor3 = Color3.fromHex("#1A7F43"),
			Position = UDim2.new(0, -40, 0, fieldTop),
			Size = UDim2.new(1, 80, 0, fieldH),
			ZIndex = 4,
			Parent = s,
		}, { Kit.gradient(Color3.fromHex("#0F5A2E"), Color3.fromHex("#22A356")) })
		for stripe = 0, 4 do
			if stripe % 2 == 0 then
				frame({
					BackgroundColor3 = Theme.Color.White,
					BackgroundTransparency = 0.93,
					Position = UDim2.fromScale(0, stripe / 5),
					Size = UDim2.fromScale(1, 1 / 5),
					ZIndex = 4,
					Parent = field,
				})
			end
		end
		local vanishX = w * 0.5
		local vanishY = fieldTop - fieldH * 2.2
		local lines = if portrait then 7 else 11
		for i = 0, lines - 1 do
			local bottomX = w * (-0.15 + 1.3 * i / (lines - 1))
			local topX = vanishX + (bottomX - vanishX) * ((fieldTop - vanishY) / (fieldTop + fieldH - vanishY))
			local dx = bottomX - topX
			local len = math.sqrt(dx * dx + fieldH * fieldH)
			frame({
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.55,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset((bottomX + topX) / 2, fieldTop + fieldH / 2),
				Size = UDim2.fromOffset(2, len),
				Rotation = math.deg(math.atan2(-dx, fieldH)),
				ZIndex = 4,
				Parent = s,
			})
		end
		-- a soft green glow drifting over the grass
		local fieldGlow = glow(
			s,
			Theme.Color.Field,
			UDim2.fromOffset(w * 0.55, w * 0.55),
			UDim2.fromOffset(w * 0.35, fieldTop + fieldH * 0.4),
			0.35,
			5
		)
		loop(stadiumLoops, fieldGlow, LOOP_SLOW(7), { Position = UDim2.fromOffset(w * 0.65, fieldTop + fieldH * 0.4) })

		-- light towers
		local towerXs = if portrait then { 0.07, 0.93 } else { 0.035, 0.965 }
		local headW = math.clamp(w * 0.055, 34, 78)
		local headH = headW * 0.55
		local headY = h * (if portrait then 0.16 else 0.2)
		local target = Vector2.new(w * 0.5, fieldTop + fieldH * 0.5)
		for index, tx in towerXs do
			local hx = tx * w
			local pole = frame({
				BackgroundColor3 = Color3.fromHex("#141C3C"),
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromOffset(hx, headY),
				Size = UDim2.fromOffset(math.max(3, headW * 0.08), farTop + dip - headY + h * 0.05),
				ZIndex = 3,
				Parent = s,
			})
			pole.Name = "Pole"
			glow(
				s,
				Color3.fromHex("#FFF1C9"),
				UDim2.fromOffset(headW * 3.2, headW * 3.2),
				UDim2.fromOffset(hx, headY),
				0.45,
				3
			)
			local head = frame({
				Name = "Head",
				BackgroundColor3 = Color3.fromHex("#1B2347"),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(hx, headY),
				Size = UDim2.fromOffset(headW, headH),
				ZIndex = 6,
				Parent = s,
			}, {
				round(UDim.new(0, 3)),
				Kit.new("UIPadding", {
					PaddingTop = UDim.new(0, 2),
					PaddingBottom = UDim.new(0, 2),
					PaddingLeft = UDim.new(0, 2),
					PaddingRight = UDim.new(0, 2),
				}),
				Kit.new("UIGridLayout", {
					CellSize = UDim2.new(0.25, -2, 0.5, -2),
					CellPadding = UDim2.fromOffset(2, 2),
				}),
			})
			for _ = 1, 8 do
				frame(
					{ BackgroundColor3 = Color3.fromHex("#FFF8E1"), ZIndex = 7, Parent = head },
					{ round(UDim.new(0, 2)) }
				)
			end
			-- beams: three stacked widths make a soft-edged cone
			local d = target - Vector2.new(hx, headY)
			local len = d.Magnitude * 2
			local rotation = math.deg(math.atan2(-d.X, d.Y))
			for b, widthScale in { 1.5, 0.9, 0.4 } do
				local beam = frame({
					Name = "Beam",
					BackgroundColor3 = Color3.fromHex("#FFF3D6"),
					BackgroundTransparency = 0.25,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset(hx, headY),
					Size = UDim2.fromOffset(headW * widthScale, len),
					Rotation = rotation,
					ZIndex = 3,
					Parent = s,
				}, {
					Kit.new("UIGradient", {
						Rotation = 90,
						Transparency = NumberSequence.new({
							NumberSequenceKeypoint.new(0, 1),
							NumberSequenceKeypoint.new(0.499, 1),
							NumberSequenceKeypoint.new(0.5, 0.78 - b * 0.03),
							NumberSequenceKeypoint.new(0.8, 0.95),
							NumberSequenceKeypoint.new(1, 1),
						}),
					}),
				})
				loop(stadiumLoops, beam, LOOP_SLOW(2.4 + index * 0.35 + b * 0.2), { BackgroundTransparency = 0.6 })
			end
		end

		-- foreground crowd: heads and shoulders of the fans in front of you
		local front = frame({
			Name = "FrontRow",
			BackgroundColor3 = Color3.fromHex("#02030A"),
			Position = UDim2.new(0, -40, 0, h * 0.95),
			Size = UDim2.new(1, 80, 0, h * 0.1),
			ZIndex = 8,
			Parent = s,
		})
		front.Name = "FrontRow"
		local headSize = math.clamp(w / 24, 18, 44)
		local fanRng = Random.new(31)
		local x = -headSize * 0.5
		local fanIndex = 0
		while x < w + headSize do
			fanIndex += 1
			local size = headSize * fanRng:NextNumber(0.85, 1.15)
			local fan = frame({
				Name = "Fan",
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromOffset(x, h * 0.965),
				Size = UDim2.fromOffset(size * 1.6, size * 1.6),
				ZIndex = 8,
				Parent = s,
			})
			frame({
				BackgroundColor3 = Color3.fromHex("#03050D"),
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0),
				Size = UDim2.fromOffset(size, size),
				ZIndex = 8,
				Parent = fan,
			}, { round(UDim.new(0.5, 0)) })
			frame({
				BackgroundColor3 = Color3.fromHex("#03050D"),
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, size * 0.8),
				Size = UDim2.fromOffset(size * 1.6, size),
				ZIndex = 8,
				Parent = fan,
			}, { round(UDim.new(0.35, 0)) })
			-- a few fans with an arm up
			if fanIndex % 7 == 3 then
				frame({
					BackgroundColor3 = Color3.fromHex("#03050D"),
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.new(0.82, 0, 0, size * 1.1),
					Size = UDim2.fromOffset(size * 0.28, size * 1.5),
					Rotation = 14,
					ZIndex = 8,
					Parent = fan,
				}, { round(UDim.new(0.5, 0)) })
			end
			if fanIndex % 3 == 0 then
				loop(
					stadiumLoops,
					fan,
					LOOP_SLOW(fanRng:NextNumber(0.35, 0.6)),
					{ Position = UDim2.fromOffset(x, h * 0.965 - size * 0.12) }
				)
			end
			x += size * fanRng:NextNumber(1.05, 1.4)
		end

		-- camera flashes in the stand
		task.spawn(function()
			local flashRng = Random.new()
			while alive and stadium == s do
				task.wait(flashRng:NextNumber(0.08, 0.3) * (if Kit.lowGraphics() then 3 else 1))
				if #dots > 0 and alive and stadium == s then
					local dot = dots[flashRng:NextInteger(1, #dots)]
					local original = dot.BackgroundColor3
					dot.BackgroundColor3 = Theme.Color.White
					dot.BackgroundTransparency = 0
					dot.Size = UDim2.fromOffset(5, 5)
					local fade = TweenService:Create(dot, TweenInfo.new(0.35), {
						BackgroundColor3 = original,
						BackgroundTransparency = 0.15,
						Size = UDim2.fromOffset(3, 3),
					})
					fade:Play()
				end
			end
		end)
	end

	-- Top bar ----------------------------------------------------------------

	local topBar = frame({
		Name = "TopBar",
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 14, 0, 8),
		Size = UDim2.new(1, -28, 0, 52),
		ZIndex = 30,
		Parent = root,
	})

	local playerChip = Kit.panel({
		Name = "Player",
		Size = UDim2.new(0, 230, 1, 0),
		ZIndex = 30,
		Parent = topBar,
	})
	playerChip.BackgroundColor3 = Theme.Color.Panel
	local avatar = circle(playerChip, Theme.Color.Accent, UDim2.fromOffset(40, 40), UDim2.new(0, 26, 0.5, 0), 31)
	Kit.gradient(Theme.Color.Accent, Color3.fromHex("#FF7A1A"), 135).Parent = avatar
	Kit.stroke(Theme.Color.White, 2, 0.2).Parent = avatar
	Kit.label(string.upper(string.sub(localPlayer.DisplayName, 1, 1)), "Display", 22, {
		Size = UDim2.fromScale(1, 1),
		TextColor3 = Color3.fromHex("#1A1200"),
		ZIndex = 32,
		Parent = avatar,
	})
	Kit.label(localPlayer.DisplayName, "Heading", 20, {
		Position = UDim2.new(0, 54, 0, 6),
		Size = UDim2.new(1, -62, 0, 22),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 31,
		Parent = playerChip,
	})
	Kit.label("PLAY-CALLER · LINEUP LAB", "BodyBold", 13, {
		Position = UDim2.new(0, 54, 0, 28),
		Size = UDim2.new(1, -62, 0, 16),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Theme.Color.TextDim,
		ZIndex = 31,
		Parent = playerChip,
	})

	local coinPill = Kit.panel({
		Name = "Coins",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 140, 1, 0),
		ZIndex = 30,
		Parent = topBar,
	})
	local coin = circle(coinPill, Theme.Color.Accent, UDim2.fromOffset(30, 30), UDim2.new(0, 24, 0.5, 0), 31)
	Kit.gradient(Color3.fromHex("#FFE27A"), Color3.fromHex("#F59E0B"), 135).Parent = coin
	local coinRing = circle(coin, Theme.Color.Accent, UDim2.fromScale(0.62, 0.62), UDim2.fromScale(0.5, 0.5), 32)
	coinRing.BackgroundTransparency = 1
	Kit.stroke(Color3.fromHex("#B45309"), 2, 0.1).Parent = coinRing
	local coinLabel = Kit.label("0", "Display", 24, {
		Position = UDim2.new(0, 46, 0, 0),
		Size = UDim2.new(1, -56, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 31,
		Parent = coinPill,
	})
	local coinValue = Kit.new("NumberValue", { Value = 0, Parent = coinPill }) :: NumberValue
	connect(coinValue.Changed, function(value: number)
		coinLabel.Text = commas(value)
	end)

	local dailyChip = Kit.panel({
		Name = "DailyDrive",
		Size = UDim2.new(0, 330, 0, 40),
		ZIndex = 30,
		Parent = root,
	})
	dailyChip.BackgroundColor3 = Theme.Color.Raised
	local dailyDot = circle(dailyChip, Theme.Color.Accent, UDim2.fromOffset(22, 22), UDim2.new(0, 22, 0.5, 0), 31)
	local dailyGlyph = Kit.label("", "Heading", 14, {
		Size = UDim2.fromScale(1, 1),
		TextColor3 = Theme.Color.Background,
		ZIndex = 32,
		Parent = dailyDot,
	})
	local dailyText = Kit.label("", "BodyBold", 16, {
		Position = UDim2.new(0, 42, 0, 0),
		Size = UDim2.new(1, -52, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 31,
		Parent = dailyChip,
	})
	local dailyPulse = loop(loops, dailyDot, LOOP_SLOW(0.8), { BackgroundTransparency = 0.5 })

	-- Tiles ------------------------------------------------------------------

	local grid = frame({
		Name = "Tiles",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		ZIndex = 20,
		Parent = root,
	})
	local gridLayout = Kit.new("UIGridLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Parent = grid,
	}) :: UIGridLayout

	type TileRefs = { button: TextButton, subtitle: TextLabel, chip: TextLabel, badge: Frame?, badgeText: TextLabel? }

	local navigating = false

	local function makeTile(
		order: number,
		title: string,
		colors: { Color3 },
		chipText: string,
		draw: (box: Frame) -> (),
		onPress: () -> ()
	): TileRefs
		local cell =
			frame({ Name = title, BackgroundTransparency = 1, LayoutOrder = order, ZIndex = 20, Parent = grid })
		local scale = Kit.new("UIScale", { Scale = 0.7 }) :: UIScale
		local button = Kit.new("TextButton", {
			Name = "Tile",
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = Theme.Color.White,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			Position = UDim2.new(0, 0, 0, 40),
			ZIndex = 20,
			Parent = cell,
		}, {
			round(UDim.new(0, 18)),
			Kit.new("UIGradient", { Color = ColorSequence.new(colors[1], colors[2]), Rotation = 125 }),
			Kit.stroke(Theme.Color.White, 2, 0.6),
			scale,
		}) :: TextButton

		-- soft light in the top corner
		local light = glow(button, Theme.Color.White, UDim2.fromScale(0.9, 0.9), UDim2.fromScale(0.82, 0.12), 0.35, 21)
		light.Name = "Light"

		local art = frame({
			Name = "Art",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.33),
			Size = UDim2.fromScale(0.62, 0.5),
			ZIndex = 22,
			Parent = button,
		}, { Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }) })
		draw(art)

		-- darker bottom so the title always reads
		frame({
			Name = "Shade",
			BackgroundColor3 = Theme.Color.Black,
			Position = UDim2.fromScale(0, 0.5),
			Size = UDim2.fromScale(1, 0.5),
			ZIndex = 24,
			Parent = button,
		}, {
			round(UDim.new(0, 18)),
			Kit.new("UIGradient", {
				Rotation = 90,
				Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.5, 0.55),
					NumberSequenceKeypoint.new(1, 0.3),
				}),
			}),
		})

		local titleLabel = Kit.label(string.upper(title), "Display", 30, {
			Name = "Title",
			Position = UDim2.fromScale(0.08, 0.64),
			Size = UDim2.fromScale(0.84, 0.17),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 25,
			Parent = button,
		})
		Kit.new("UIStroke", { Color = Theme.Color.Black, Thickness = 1.5, Transparency = 0.55, Parent = titleLabel })
		local subtitle = Kit.label("", "BodyBold", 16, {
			Name = "Subtitle",
			Position = UDim2.fromScale(0.08, 0.81),
			Size = UDim2.fromScale(0.84, 0.12),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = Color3.fromHex("#E6ECFF"),
			ZIndex = 25,
			Parent = button,
		})

		local chipFrame = frame({
			Name = "Chip",
			BackgroundColor3 = Theme.Color.Black,
			BackgroundTransparency = 0.35,
			Position = UDim2.new(0, 10, 0, 10),
			Size = UDim2.new(0, 0, 0, 24),
			AutomaticSize = Enum.AutomaticSize.X,
			ZIndex = 25,
			Parent = button,
		}, {
			round(UDim.new(0.5, 0)),
			Kit.new("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
		})
		local chip = Kit.new("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(0, 0, 1, 0),
			AutomaticSize = Enum.AutomaticSize.X,
			Text = chipText,
			FontFace = Theme.Font.BodyBold,
			TextSize = 14,
			TextColor3 = Theme.Color.White,
			ZIndex = 26,
			Parent = chipFrame,
		}) :: TextLabel

		-- shine sweep
		local shine = frame({
			Name = "Shine",
			BackgroundColor3 = Theme.Color.White,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 27,
			Parent = button,
		}, { round(UDim.new(0, 18)) })
		local shineGradient = Kit.new("UIGradient", {
			Rotation = 25,
			Offset = Vector2.new(-1, 0),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.4, 1),
				NumberSequenceKeypoint.new(0.5, 0.7),
				NumberSequenceKeypoint.new(0.6, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = shine,
		}) :: UIGradient
		task.spawn(function()
			task.wait(1 + order * 0.6)
			while alive do
				shineGradient.Offset = Vector2.new(-1, 0)
				TweenService:Create(shineGradient, Theme.Motion.Shine, { Offset = Vector2.new(1, 0) }):Play()
				-- low graphics: sweep half as often
				task.wait(if Kit.lowGraphics() then 9 else 4.5)
			end
		end)

		-- press feel
		connect(button.MouseButton1Down, function()
			Kit.tween(scale, Theme.Motion.Press, { Scale = 0.95 })
		end)
		local function release()
			Kit.tween(scale, Theme.Motion.Release, { Scale = 1 })
		end
		connect(button.MouseButton1Up, release)
		connect(button.MouseLeave, release)
		connect(button.Activated, function()
			if navigating then
				return
			end
			navigating = true
			scale.Scale = 0.95
			Kit.tween(scale, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.04 })
			task.delay(0.12, function()
				if alive then
					onPress()
				end
				navigating = false
			end)
		end)

		-- staggered entrance
		task.delay(0.08 + order * 0.07, function()
			if alive then
				Kit.tween(scale, Theme.Motion.Reveal, { Scale = 1 })
				Kit.tween(button, Theme.Motion.Reveal, { Position = UDim2.fromScale(0, 0) })
			end
		end)

		return { button = button, subtitle = subtitle, chip = chip }
	end

	-- Tile art -----------------------------------------------------------------

	local function drawFootball(box: Frame)
		for i = 1, 3 do
			frame({
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.35 + i * 0.12,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.fromScale(0.3 - i * 0.02, 0.42 + i * 0.1),
				Size = UDim2.fromScale(0.34 - i * 0.06, 0.045),
				Rotation = -28,
				ZIndex = 22,
				Parent = box,
			}, { round(UDim.new(0.5, 0)) })
		end
		local ball = frame({
			Name = "Ball",
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.55, 0.5),
			Size = UDim2.fromScale(0.86, 0.5),
			Rotation = -28,
			ZIndex = 23,
			Parent = box,
		}, {
			round(UDim.new(0.5, 0)),
			Kit.gradient(Color3.fromHex("#B8682F"), Color3.fromHex("#5E2E0E")),
			Kit.stroke(Color3.fromHex("#3B1C06"), 2, 0.2),
		})
		for _, x in { 0.2, 0.8 } do
			frame({
				BackgroundColor3 = Theme.Color.White,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(x, 0.5),
				Size = UDim2.fromScale(0.05, 0.86),
				ZIndex = 24,
				Parent = ball,
			})
		end
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.3),
			Size = UDim2.fromScale(0.36, 0.07),
			ZIndex = 24,
			Parent = ball,
		}, { round(UDim.new(0.5, 0)) })
		for i = 0, 3 do
			frame({
				BackgroundColor3 = Theme.Color.White,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.36 + i * 0.093, 0.3),
				Size = UDim2.fromScale(0.035, 0.22),
				ZIndex = 24,
				Parent = ball,
			}, { round(UDim.new(0.5, 0)) })
		end
		loop(loops, ball, LOOP_SLOW(1.6), { Rotation = -20, Position = UDim2.fromScale(0.57, 0.46) })
	end

	local function drawVersus(box: Frame)
		local function helmet(x: number, shell: Color3, stripe: Color3, facing: number)
			local h = circle(box, shell, UDim2.fromScale(0.48, 0.48), UDim2.fromScale(x, 0.5), 23)
			Kit.gradient(shell, shell:Lerp(Color3.new(0, 0, 0), 0.35), 110).Parent = h
			Kit.stroke(Theme.Color.Black, 2, 0.5).Parent = h
			frame({
				BackgroundColor3 = stripe,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5 - facing * 0.08, 0.02),
				Size = UDim2.fromScale(0.13, 0.5),
				ZIndex = 24,
				Parent = h,
			}, { round(UDim.new(0.5, 0)) })
			circle(h, Theme.Color.Black, UDim2.fromScale(0.16, 0.16), UDim2.fromScale(0.5 + facing * 0.05, 0.56), 24).BackgroundTransparency =
				0.3
			local mask = frame({
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5 + facing * 0.42, 0.66),
				Size = UDim2.fromScale(0.36, 0.4),
				ZIndex = 25,
				Parent = h,
			}, { round(UDim.new(0.3, 0)), Kit.stroke(Color3.fromHex("#D1D5DB"), 3) })
			frame({
				BackgroundColor3 = Color3.fromHex("#D1D5DB"),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.new(1, 0, 0, 3),
				ZIndex = 25,
				Parent = mask,
			})
		end
		helmet(0.27, Color3.fromHex("#F3F4F6"), Color3.fromHex("#2563EB"), 1)
		helmet(0.73, Color3.fromHex("#1F2937"), Color3.fromHex("#22D3EE"), -1)
		local badge = frame({
			BackgroundColor3 = Theme.Color.Accent,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.26, 0.26),
			Rotation = 45,
			ZIndex = 26,
			Parent = box,
		}, {
			round(UDim.new(0, 4)),
			Kit.new("UIAspectRatioConstraint", { AspectRatio = 1 }),
			Kit.stroke(Theme.Color.White, 2),
			Kit.gradient(Color3.fromHex("#FFE27A"), Color3.fromHex("#F59E0B")),
		})
		Kit.label("VS", "Display", 22, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.52),
			Size = UDim2.fromScale(0.22, 0.16),
			TextColor3 = Color3.fromHex("#1A1200"),
			ZIndex = 27,
			Parent = box,
		})
		loop(loops, badge, LOOP_SLOW(0.9), { Size = UDim2.fromScale(0.3, 0.3) })
	end

	local function drawTrophy(box: Frame)
		local gold1, gold2 = Color3.fromHex("#FFE27A"), Color3.fromHex("#E08A00")
		for _, x in { 0.27, 0.73 } do
			local handle = circle(box, gold1, UDim2.fromScale(0.24, 0.24), UDim2.fromScale(x, 0.34), 22)
			handle.BackgroundTransparency = 1
			Kit.stroke(gold2, 5).Parent = handle
		end
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.16),
			Size = UDim2.fromScale(0.48, 0.2),
			ZIndex = 23,
			Parent = box,
		}, { round(UDim.new(0, 4)), Kit.gradient(gold1, gold2, 0) })
		local bowl = circle(box, Theme.Color.White, UDim2.fromScale(0.48, 0.48), UDim2.fromScale(0.5, 0.32), 23)
		Kit.gradient(gold1, gold2, 0).Parent = bowl
		frame({
			BackgroundColor3 = gold2,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.55),
			Size = UDim2.fromScale(0.09, 0.16),
			ZIndex = 23,
			Parent = box,
		})
		frame({
			BackgroundColor3 = Theme.Color.White,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.69),
			Size = UDim2.fromScale(0.36, 0.09),
			ZIndex = 23,
			Parent = box,
		}, { round(UDim.new(0, 4)), Kit.gradient(gold1, gold2, 0) })
		frame({
			BackgroundColor3 = Color3.fromHex("#3A2A0A"),
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5, 0.78),
			Size = UDim2.fromScale(0.46, 0.08),
			ZIndex = 23,
			Parent = box,
		}, { round(UDim.new(0, 3)) })
		frame({
			BackgroundColor3 = Theme.Color.White,
			BackgroundTransparency = 0.4,
			Position = UDim2.fromScale(0.34, 0.2),
			Size = UDim2.fromScale(0.05, 0.3),
			Rotation = 12,
			ZIndex = 24,
			Parent = box,
		}, { round(UDim.new(0.5, 0)) })
		for i, spot in { Vector2.new(0.12, 0.12), Vector2.new(0.86, 0.06), Vector2.new(0.9, 0.62) } do
			local star = Kit.label("★", "Heading", 26, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(spot.X, spot.Y),
				Size = UDim2.fromScale(0.2, 0.2),
				TextColor3 = Theme.Color.White,
				ZIndex = 24,
				Parent = box,
			})
			loop(loops, star, LOOP_SLOW(0.7 + i * 0.25), { TextTransparency = 0.7, Rotation = 18 })
		end
	end

	local function drawCards(box: Frame)
		local tiers: { Types.Rarity } = { "Rare", "Epic", "Legendary" }
		local cards: { Frame } = {}
		for i, tier in tiers do
			local card = frame({
				BackgroundColor3 = Theme.Color.White,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.2 + i * 0.15, 0.52 - (if i == 3 then 0.04 else 0)),
				Size = UDim2.fromScale(0.5, 0.7),
				Rotation = (i - 2) * 16,
				ZIndex = 22 + i,
				Parent = box,
			}, {
				round(UDim.new(0.1, 0)),
				Kit.gradient(Rarity.COLOR[tier], Rarity.COLOR_2[tier], 135),
				Kit.stroke(Theme.Color.White, 2, 0.1),
			})
			local inner = frame({
				BackgroundColor3 = Color3.fromHex("#0E2A1A"),
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.1),
				Size = UDim2.fromScale(0.78, 0.55),
				ZIndex = 22 + i,
				Parent = card,
			}, { round(UDim.new(0.1, 0)) })
			-- a tiny route drawing
			for r, route in { { 0.25, 0.8, 0.25, 0.3, 0 }, { 0.75, 0.8, 0.75, 0.45, -40 }, { 0.5, 0.8, 0.5, 0.2, 0 } } do
				local len = route[2] - route[4]
				frame({
					BackgroundColor3 = if r == 3 then Theme.Color.Accent else Theme.Color.White,
					AnchorPoint = Vector2.new(0.5, 1),
					Position = UDim2.fromScale(route[1], route[2]),
					Size = UDim2.new(0, 2, len, 0),
					Rotation = route[5],
					ZIndex = 22 + i,
					Parent = inner,
				})
			end
			frame({
				BackgroundColor3 = Theme.Color.White,
				BackgroundTransparency = 0.25,
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.fromScale(0.5, 0.74),
				Size = UDim2.fromScale(0.66, 0.08),
				ZIndex = 22 + i,
				Parent = card,
			}, { round(UDim.new(0.5, 0)) })
			table.insert(cards, card)
		end
		loop(loops, cards[1], LOOP_SLOW(1.8), { Rotation = -20 })
		loop(loops, cards[3], LOOP_SLOW(1.8), { Rotation = 20 })
	end

	local tiles: { [string]: TileRefs } = {}
	tiles.NextGame = makeTile(
		1,
		"Next Game",
		{
			Color3.fromHex("#FFB020"),
			Color3.fromHex("#F2461C"),
		},
		"● TONIGHT",
		drawFootball,
		function()
			Router.show("Matchup")
		end
	)
	tiles.Friend = makeTile(
		2,
		"Play a Friend",
		{
			Color3.fromHex("#22D3EE"),
			Color3.fromHex("#1D4ED8"),
		},
		"THE LOT",
		drawVersus,
		function()
			Router.show("FriendPicker")
		end
	)
	tiles.Challenges = makeTile(
		3,
		"Challenges",
		{
			Color3.fromHex("#E879F9"),
			Color3.fromHex("#6D28D9"),
		},
		"6 LEGENDS",
		drawTrophy,
		function()
			Router.show("Challenges")
		end
	)
	tiles.MyTeam = makeTile(
		4,
		"My Team",
		{
			Color3.fromHex("#34D399"),
			Color3.fromHex("#047857"),
		},
		"PLAYBOOK",
		drawCards,
		function()
			Router.show("MyTeam")
		end
	)
	tiles.NextGame.subtitle.Text = "Season 1 at Lineup Lab Stadium"
	tiles.MyTeam.subtitle.Text = "Your plays, packs and Playbook"

	-- pack badge on My Team
	local badge =
		circle(tiles.MyTeam.button, Theme.Color.Danger, UDim2.fromOffset(30, 30), UDim2.new(1, -20, 0, 20), 28)
	Kit.stroke(Theme.Color.White, 2).Parent = badge
	local badgeText = Kit.label("", "Display", 16, { Size = UDim2.fromScale(1, 1), ZIndex = 29, Parent = badge })
	badge.Visible = false

	-- Live info ----------------------------------------------------------------

	local function updatePlayersHere()
		local others = #Players:GetPlayers() - 1
		tiles.Friend.subtitle.Text = if others <= 0
			then "Same field, smaller stands, louder crowd"
			elseif others == 1 then "1 other player here now"
			else `{others} other players here now`
		tiles.Friend.chip.Text = if others > 0 then `● {others} HERE` else "THE LOT"
	end
	connect(Players.PlayerAdded, updatePlayersHere)
	connect(Players.PlayerRemoving, function()
		task.defer(updatePlayersHere)
	end)
	updatePlayersHere()

	local chapters = loadChapters()
	local lastPacks = -1
	local firstProfile = true

	local function applyProfile(profile: Types.Profile)
		-- coins count up
		if firstProfile then
			coinValue.Value = 0
		end
		Kit.tween(
			coinValue,
			TweenInfo.new(if firstProfile then 1.1 else 0.7, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Value = profile.coins }
		)
		if not firstProfile and profile.coins ~= coinValue.Value then
			Kit.pop(coinPill)
		end
		firstProfile = false

		-- Daily Drive
		local done = profile.dailyDriveDay == utcDay()
		if done then
			dailyText.Text = "Daily Drive done. Next pack tomorrow"
			dailyGlyph.Text = "✓"
			dailyDot.BackgroundColor3 = Theme.Color.Field
			dailyPulse:Cancel()
			dailyDot.BackgroundTransparency = 0
		else
			dailyText.Text = "Finish today's Daily Drive for a play pack"
			dailyGlyph.Text = "!"
			dailyDot.BackgroundColor3 = Theme.Color.Accent
			dailyPulse:Play()
		end

		-- Challenges progress
		if chapters and #chapters.LIST > 0 then
			local current = chapters.LIST[#chapters.LIST]
			for _, chapter in chapters.LIST do
				local progress = profile.chapters and profile.chapters[chapter.id]
				if not (progress and progress.mastered) then
					current = chapter
					break
				end
			end
			local stars = 0
			for _, challenge in current.challenges do
				local p = profile.challenges and profile.challenges[challenge.id]
				if p then
					stars += (if p.stars.clear then 1 else 0) + (if p.stars.bonus then 1 else 0) + (if p.stars.mastery
						then 1
						else 0)
				end
			end
			tiles.Challenges.subtitle.Text = `Chapter {current.order} · {stars}/{#current.challenges * 3} stars`
			tiles.Challenges.chip.Text = `CHAPTER {current.order}`
		else
			tiles.Challenges.subtitle.Text = "Six Lab Legends, new plays to earn"
		end

		-- unopened packs
		local packs = 0
		for _, n in profile.packs do
			packs += n
		end
		badge.Visible = packs > 0
		badgeText.Text = if packs > 9 then "9+" else tostring(packs)
		if packs > 0 and packs ~= lastPacks then
			Kit.pop(badge)
		end
		tiles.MyTeam.chip.Text = if packs > 0 then `{packs} NEW PACK{if packs == 1 then "" else "S"}` else "PLAYBOOK"
		lastPacks = packs
	end

	-- Layout -------------------------------------------------------------------

	local lastSize = Vector2.zero
	local function layout()
		local size = root.AbsoluteSize
		if size.X < 10 or size.Y < 10 or size == lastSize then
			return
		end
		lastSize = size
		local w, h = size.X, size.Y
		local portrait = h > w * 1.05
		buildStadium(w, h)

		-- top bar and Daily Drive chip
		local barH = if h < 420 then 46 else 52
		topBar.Size = UDim2.new(1, -28, 0, barH)
		local playerW = math.clamp(w * 0.32, 150, 260)
		local coinW = if w < 400 then 116 else 140
		playerChip.Size = UDim2.new(0, playerW, 1, 0)
		coinPill.Size = UDim2.new(0, coinW, 1, 0)
		-- the Daily Drive chip sits between the name and the coins when it
		-- fits, otherwise on its own row under the top bar
		local gapLeft = 14 + playerW + 12
		local gapRight = w - 14 - coinW - 12
		local top
		if portrait or gapRight - gapLeft < 230 then
			dailyChip.AnchorPoint = Vector2.new(0.5, 0)
			dailyChip.Position = UDim2.new(0.5, 0, 0, 8 + barH + 8)
			dailyChip.Size = UDim2.new(0, math.min(w - 28, 420), 0, 40)
			top = 8 + barH + 8 + 40 + (if portrait then 16 else 10)
		else
			local chipW = math.min(gapRight - gapLeft, 380)
			dailyChip.AnchorPoint = Vector2.new(0.5, 0)
			dailyChip.Position = UDim2.new(0, (gapLeft + gapRight) / 2, 0, 8 + (barH - 40) / 2)
			dailyChip.Size = UDim2.new(0, chipW, 0, 40)
			top = 8 + barH + 14
		end
		local maxW = 1100

		-- tiles: four across in landscape, two by two in portrait. They stop
		-- above the bottom corners where Roblox's touch controls sit.
		local columns = if portrait then 2 else 4
		local rows = if portrait then 2 else 1
		local gap = math.clamp(w * 0.018, 10, 18)
		local marginX = if portrait then 14 else math.max(16, w * 0.07)
		local bottom = h * (if portrait then 0.8 else 0.74)
		local availW = math.min(w - marginX * 2, maxW)
		local availH = math.max(bottom - top, 120)
		local aspect = if portrait then 0.86 else 0.82
		local cellW = math.min((availW - gap * (columns - 1)) / columns, ((availH - gap * (rows - 1)) / rows) * aspect)
		local cellH = cellW / aspect
		gridLayout.CellSize = UDim2.fromOffset(cellW, cellH)
		gridLayout.CellPadding = UDim2.fromOffset(gap, gap)
		local gridW = cellW * columns + gap * (columns - 1)
		local gridH = cellH * rows + gap * (rows - 1)
		grid.Size = UDim2.fromOffset(gridW, gridH)
		grid.Position = UDim2.new(0.5, 0, 0, top + math.max(0, (availH - gridH) * 0.4))
	end
	connect(root:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(layout)
	end)
	layout()

	local unsubscribe = ClientState.subscribe(function(profile)
		if alive then
			applyProfile(profile)
		end
	end)
	if not ClientState.get() then
		dailyText.Text = "Loading your locker..."
		tiles.Challenges.subtitle.Text = "Six Lab Legends, new plays to earn"
	end

	return function()
		alive = false
		unsubscribe()
		for _, c in connections do
			c:Disconnect()
		end
		for _, tween in loops do
			tween:Cancel()
		end
		for _, tween in stadiumLoops do
			tween:Cancel()
		end
	end
end
