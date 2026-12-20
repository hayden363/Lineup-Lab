--!strict
-- Draws a play diagram on a small dark-green field: mowing stripes, faint
-- yard lines and hash marks, the line of scrimmage, the offensive line as
-- five rings, a QB, and every route as connected line segments with an
-- arrowhead. The primary read is brighter, thicker, glows and uses the play
-- type's colour. Runs are a thicker solid path.
--
-- Route points use the shared play space: x from -1 to 1 across, y from 0
-- (line of scrimmage) to 1 (deep), negative y behind the line. The line of
-- scrimmage sits 70% of the way down the drawing.
--
-- Segments are thin rotated Frames placed by Scale, sized in pixels from the
-- canvas's AbsoluteSize, and redrawn (debounced) whenever that size changes.
-- The redraw connection lives on the canvas, so it goes away with it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)

local PlayArt = {}

export type Options = { dim: boolean? }

local LOS_Y = 0.7 -- line of scrimmage, as a fraction of the height
local DEEP_SPAN = 0.6 -- y = 1 sits this far above the line
local X_SPAN = 0.43 -- x = +-1 sits this far from the centre

local FIELD_TOP = Theme.Color.Field:Lerp(Theme.Color.Black, 0.62)
local FIELD_BOTTOM = Theme.Color.Field:Lerp(Theme.Color.Black, 0.8)
local CHALK = Theme.Color.White

local function toScale(p: Vector2): Vector2
	return Vector2.new(0.5 + p.X * X_SPAN, LOS_Y - p.Y * DEEP_SPAN)
end

local function rule(parent: Instance, y: number, transparency: number, thicknessPx: number, name: string)
	Kit.new("Frame", {
		Name = name,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, y),
		Size = UDim2.new(1, 0, 0, thicknessPx),
		BackgroundColor3 = CHALK,
		BackgroundTransparency = transparency,
		BorderSizePixel = 0,
		Parent = parent,
	})
end

-- The parts of the field that only use Scale, drawn once.
local function drawField(canvas: Frame)
	-- Mowing stripes
	for i = 0, 9 do
		if i % 2 == 0 then
			Kit.new("Frame", {
				Name = "Stripe",
				Position = UDim2.fromScale(0, i / 10),
				Size = UDim2.fromScale(1, 0.1),
				BackgroundColor3 = CHALK,
				BackgroundTransparency = 0.965,
				BorderSizePixel = 0,
				Parent = canvas,
			})
		end
	end
	-- Yard lines every 0.25 of play depth, both sides of the line
	for step = -1, 4 do
		if step ~= 0 then
			local y = LOS_Y - step * 0.25 * DEEP_SPAN
			if y > 0.02 and y < 0.98 then
				rule(canvas, y, 0.88, 1, "YardLine")
				-- hash marks
				for _, hx in { 0.32, 0.68 } do
					Kit.new("Frame", {
						Name = "Hash",
						AnchorPoint = Vector2.new(0.5, 0.5),
						Position = UDim2.fromScale(hx, y - 0.125 * DEEP_SPAN),
						Size = UDim2.new(0.035, 0, 0, 1),
						BackgroundColor3 = CHALK,
						BackgroundTransparency = 0.85,
						BorderSizePixel = 0,
						Parent = canvas,
					})
				end
			end
		end
	end
	-- Line of scrimmage: a soft band with a bright core
	Kit.new("Frame", {
		Name = "ScrimmageBand",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, LOS_Y),
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundColor3 = Theme.Color.Accent,
		BackgroundTransparency = 0.88,
		BorderSizePixel = 0,
		Parent = canvas,
	})
	rule(canvas, LOS_Y, 0.45, 1, "Scrimmage")
	-- A gentle vignette from the top so the routes pop
	local shade = Kit.new("Frame", {
		Name = "Vignette",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.Black,
		BorderSizePixel = 0,
		Parent = canvas,
	}) :: Frame
	Kit.new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(0.35, 1),
			NumberSequenceKeypoint.new(1, 0.7),
		}),
		Parent = shade,
	})
end

type Pen = {
	parent: Instance,
	size: Vector2, -- canvas size in pixels
}

-- One straight stroke between two pixel points, rounded at both ends so
-- joints look clean. Placed by Scale so it stays put if the canvas moves.
local function stroke(
	pen: Pen,
	a: Vector2,
	b: Vector2,
	thickness: number,
	color: Color3,
	transparency: number,
	z: number
)
	local d = b - a
	local length = d.Magnitude
	if length < 0.5 then
		return
	end
	local mid = (a + b) / 2
	Kit.new("Frame", {
		Name = "Ink",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(mid.X / pen.size.X, mid.Y / pen.size.Y),
		Size = UDim2.fromOffset(length + thickness, thickness),
		Rotation = math.deg(math.atan2(d.Y, d.X)),
		BackgroundColor3 = color,
		BackgroundTransparency = transparency,
		BorderSizePixel = 0,
		ZIndex = z,
		Parent = pen.parent,
	}, {
		Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
	})
end

local function dot(pen: Pen, at: Vector2, diameter: number, fill: Color3, ring: Color3?, ringPx: number?, z: number)
	local frame = Kit.new("Frame", {
		Name = "Player",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(at.X / pen.size.X, at.Y / pen.size.Y),
		Size = UDim2.fromOffset(diameter, diameter),
		BackgroundColor3 = fill,
		BorderSizePixel = 0,
		ZIndex = z,
		Parent = pen.parent,
	}, {
		Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
	}) :: Frame
	if ring then
		Kit.stroke(ring, ringPx or 1).Parent = frame
	end
end

local function rotate(v: Vector2, degrees: number): Vector2
	local r = math.rad(degrees)
	local c, s = math.cos(r), math.sin(r)
	return Vector2.new(v.X * c - v.Y * s, v.X * s + v.Y * c)
end

type Style = {
	color: Color3,
	thickness: number,
	glow: boolean,
	z: number,
}

local function drawRoute(pen: Pen, route: Types.Route, style: Style)
	local pts: { Vector2 } = {}
	for _, p in route.points do
		local s = toScale(p)
		table.insert(pts, Vector2.new(s.X * pen.size.X, s.Y * pen.size.Y))
	end
	if #pts < 2 then
		return
	end
	for i = 1, #pts - 1 do
		if style.glow then
			stroke(pen, pts[i], pts[i + 1], style.thickness * 3.2, style.color, 0.8, style.z - 1)
		end
		stroke(pen, pts[i], pts[i + 1], style.thickness, style.color, 0, style.z)
	end

	-- End cap: an arrowhead, or a T for a block
	local tip = pts[#pts]
	local from = pts[#pts - 1]
	local dir = tip - from
	if dir.Magnitude < 0.5 then
		return
	end
	dir = dir.Unit
	local headLength = math.max(5, style.thickness * 3.4)
	if route.kind == "Block" then
		local across = rotate(dir, 90) * headLength * 0.8
		stroke(pen, tip - across, tip + across, style.thickness, style.color, 0, style.z)
	else
		for _, angle in { 150, -150 } do
			stroke(pen, tip, tip + rotate(dir, angle) * headLength, style.thickness, style.color, 0, style.z)
		end
	end
end

local function redraw(ink: Frame, size: Vector2, def: Types.PlayDef, dim: boolean)
	ink:ClearAllChildren()
	if size.X < 8 or size.Y < 8 then
		return
	end
	local pen: Pen = { parent = ink, size = size }
	local unit = math.min(size.X, size.Y * 1.3)
	local typeColor: Color3 = Theme.PlayTypeColor[def.type]
	local dimMix = if dim then 0.55 else 0

	local primaryColor = typeColor:Lerp(FIELD_BOTTOM, dimMix)
	local secondaryColor = CHALK:Lerp(FIELD_TOP, 0.28 + dimMix * 0.6)
	local thin = math.max(1.5, unit * 0.017)
	local thick = math.max(2.5, unit * 0.028)
	local runThick = math.max(3.5, unit * 0.04)

	-- Secondary routes first, primary on top
	local ordered: { Types.Route } = {}
	for _, route in def.routes do
		if not route.primary then
			table.insert(ordered, route)
		end
	end
	for _, route in def.routes do
		if route.primary then
			table.insert(ordered, route)
		end
	end

	for _, route in ordered do
		local isRun = route.kind == "Run"
		local style: Style
		if isRun and def.type == "Run" then
			style = { color = primaryColor, thickness = runThick, glow = not dim, z = 6 }
		elseif isRun then
			-- a run fake inside a pass play
			style = {
				color = Theme.PlayTypeColor.Run:Lerp(FIELD_TOP, 0.35 + dimMix * 0.4),
				thickness = thick,
				glow = false,
				z = 4,
			}
		elseif route.primary then
			style = { color = primaryColor, thickness = thick, glow = not dim, z = 6 }
		else
			style = { color = secondaryColor, thickness = thin, glow = false, z = 4 }
		end
		drawRoute(pen, route, style)
	end

	-- Players: the five linemen as rings, the QB, and a filled dot where
	-- each route starts.
	local ringColor = CHALK:Lerp(FIELD_TOP, 0.15 + dimMix * 0.5)
	local lineman = math.max(5, unit * 0.06)
	local ringPx = math.max(1, unit * 0.008)
	for i = -2, 2 do
		local s = toScale(Vector2.new(i * 0.12, -0.035))
		dot(pen, Vector2.new(s.X * size.X, s.Y * size.Y), lineman, FIELD_BOTTOM, ringColor, ringPx, 8)
	end
	local qb = toScale(Vector2.new(0, -0.11))
	dot(pen, Vector2.new(qb.X * size.X, qb.Y * size.Y), lineman * 0.9, ringColor, nil, nil, 8)

	local skill = math.max(4, unit * 0.05)
	for _, route in def.routes do
		local first = route.points[1]
		if first then
			local s = toScale(first)
			local fill = if route.primary then primaryColor else secondaryColor
			dot(pen, Vector2.new(s.X * size.X, s.Y * size.Y), skill, fill, FIELD_BOTTOM, ringPx, 9)
		end
	end
end

-- Draws `def` filling `parent`. Returns the canvas frame (destroy it, or its
-- parent, to remove the drawing).
function PlayArt.draw(parent: Frame, def: Types.PlayDef, opts: Options?): Frame
	local dim = (opts and opts.dim) == true

	local canvas = Kit.new("Frame", {
		Name = "PlayArt",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Color.White,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, {
		Kit.gradient(FIELD_TOP, FIELD_BOTTOM),
		Kit.corner(Theme.Radius.Button - 2),
	}) :: Frame

	drawField(canvas)

	local ink = Kit.new("Frame", {
		Name = "Routes",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = canvas,
	}) :: Frame

	local drawnSize = Vector2.zero
	local pending = false
	local function refresh()
		local size = canvas.AbsoluteSize
		if size == drawnSize then
			return
		end
		drawnSize = size
		redraw(ink, size, def, dim)
	end
	canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if pending then
			return
		end
		pending = true
		task.delay(0.03, function()
			pending = false
			if canvas.Parent then
				refresh()
			end
		end)
	end)

	canvas.Parent = parent
	refresh()
	return canvas
end

return PlayArt
