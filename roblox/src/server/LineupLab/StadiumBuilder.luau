--!strict
-- StadiumBuilder: builds a stadium AROUND the existing football field.
--
--   local StadiumBuilder = require(ServerScriptService.Server.LineupLab.StadiumBuilder)
--   local field = StadiumBuilder.findField()
--   if field then
--       local stadium = StadiumBuilder.build(field, "Grand") -- or "Lot"
--       local restore = StadiumBuilder.applyNightLighting("Grand") -- optional
--       StadiumBuilder.setScore(stadium, 7, 3)
--       StadiumBuilder.setMessage(stadium, "WELCOME, ROOKIE") -- "" shows the score again
--   end
--
-- Styles
--   "Grand" (Next Game): a three-tier bowl on all four sides with corner gaps,
--       two-colour seating, stair aisles with handrails, a block crowd that
--       leaves the aisles clear (some fans on their feet, arms up or holding
--       signs, a few empty seats, a patchier upper deck), luxury boxes, LED
--       ribbon and field-level ad boards, four light towers with lamp grids and
--       catwalks, two framed scoreboards, padded goal posts, end-zone wordmarks
--       and pylons, sideline team areas, end-zone banner walls and a
--       Neon-arched walk-out tunnel (lit ceiling, team stripe and signs inside).
--   "Lot" (Play a Friend): one low tier of aluminium bleachers per sideline,
--       a capped chain-link fence, string lights, a hand-flip scoreboard, a food
--       truck with an awning and menu board, parked cars, cones, fence banners
--       and a graffiti container.
--
-- The field itself is never moved, resized or changed: everything is built in
-- the field's local frame and parented to a separate model in Workspace:
-- "LineupLabStadium" for Grand and "LineupLabStadiumLot" for Lot. A rebuild
-- replaces only the model of the same style, so both can stand at once.
--
-- The Lot gets its own field so a Play a Friend game never takes over the
-- main stadium: findLotField(mainField) returns a part with attribute
-- LineupLabLotField = true (place one by hand to choose where it goes), or
-- makes a copy of the main field off to one side.
--
-- For the cutscene system the model holds invisible, anchored marker parts
-- (no collision, query or touch), each facing where the camera should look:
--   WalkOutStart:      the tunnel mouth (Grand) or the gate (Lot), facing the field.
--   WalkOutEnd:        the 20-yard line in front of the tunnel, facing downfield.
--   WalkOutTunnelBack: deep in the tunnel / behind the gate.
--   (the three walk-out markers sit 3 studs above the ground, about root-part height)
--   CamAerial:     high above the back of the tunnel / gate end zone, looking
--                  down the field.
--   CamScoreboard: in front of the main scoreboard (the end facing the tunnel),
--                  looking at it.
--   CamCrowd:      low on the home sideline, looking up into the stands.
--   CamTunnel:     inside the tunnel / behind the gate, behind the walker,
--                  looking out at the field.
--   CamEndZone:    at the back of the far end zone, low, looking upfield.
-- The same CFrames are also CFrame attributes on the model, plus AerialView.
-- setMessage writes on the big scoreboards' TextLabel "ScoreLine" (both ends
-- of the Grand, so whichever one a camera sees shows it) or the Lot's chalk slate.
--
-- Yards: 1 yard = field length / 120 (the field part is taken to include both
-- end zones). Set a number attribute StudsPerYard on the field to override.

local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")

local StadiumBuilder = {}

export type Style = "Grand" | "Lot"

export type BuildOptions = {
	homeColor: Color3?,
	awayColor: Color3?,
	seed: number?,
}

local MODEL_NAMES = { Grand = "LineupLabStadium", Lot = "LineupLabStadiumLot" }
local LOT_FIELD_NAME = "LineupLabLotField"
local FIELD_NAMES: { [string]: boolean } = { Field = true, FootballField = true, Pitch = true }

local BLACK = Color3.new(0, 0, 0)
local WHITE = Color3.fromRGB(244, 246, 255)
local INK = Color3.fromHex("#0A0F1E")
local GOLD = Color3.fromHex("#FFC83D")
local CYAN = Color3.fromRGB(61, 224, 255)
local PINK = Color3.fromRGB(255, 70, 170)
local CONCRETE = Color3.fromRGB(150, 150, 156)
local CORE = Color3.fromRGB(66, 70, 84)
local STEEL = Color3.fromRGB(92, 96, 108)
local PAD = Color3.fromRGB(22, 28, 48)
local WARM_LIGHT = Color3.fromRGB(255, 244, 225)
local DEFAULT_HOME = Color3.fromRGB(32, 92, 230)
local DEFAULT_AWAY = Color3.fromRGB(255, 186, 40)
local POST_YELLOW = Color3.fromRGB(255, 214, 46)
local PYLON_ORANGE = Color3.fromRGB(255, 104, 28)
local LAMP_HOUSING = Color3.fromRGB(40, 44, 54)

-- Field-level LED ad boards: original slogans only.
local AD_SLOGANS = { "LINEUP LAB", "THE LAB", "SEASON 1", "CALL THE PLAYS", "BUILD THE PLAYBOOK", "OWN THE FIELD" }

local DISPLAY_FONT = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.Black)

local WALKER_HEIGHT = 3 -- marker parts sit this far above the ground
-- build() yields for a frame after this many parts so a rebuild never
-- hitches the server. The model isn't parented until it's finished, so
-- nobody sees a half-built stadium.
local PARTS_PER_FRAME = 300

--------------------------------------------------------------------------------
-- Types
--------------------------------------------------------------------------------

type Ctx = {
	base: CFrame, -- top centre of the field; X runs along the length
	halfL: number,
	halfW: number,
	X0: number, -- half extents of the inner rectangle (barrier / fence line)
	Z0: number,
	sideMargin: number,
	endMargin: number,
	yard: number,
	endZone: number, -- end zone depth in studs
	rng: Random,
	count: number,
	sinceYield: number,
	home: Color3,
	away: Color3,
}

-- A side of the stadium. In its frame: x runs along the side (row direction),
-- y is up, z (called d below) points away from the field. d = 0 is the
-- barrier / fence line. A part placed with the frame's rotation has its Front
-- face looking at the field, so SurfaceGuis use NormalId.Front.
type Side = {
	name: string,
	frame: CFrame,
	half: number,
	isEnd: boolean,
	tunnel: boolean,
	folder: Folder,
}

type PartOpts = {
	collide: boolean?,
	shadow: boolean?,
	transparency: number?,
	shape: Enum.PartType?,
}

type Tier = {
	d0: number,
	rows: number,
	depth: number,
	rise: number,
	base: number,
	ground: number,
	lastTo: number?,
}

type CrowdSlot = {
	side: Side,
	xa: number,
	xb: number,
	top: number,
	nose: number,
	weight: number,
	aisles: { number }, -- x of each stair aisle in this row: the crowd leaves them clear
	sparse: boolean, -- upper deck: whole sections may be empty
}

--------------------------------------------------------------------------------
-- Part helpers
--------------------------------------------------------------------------------

local function newFolder(parent: Instance, name: string): Folder
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = parent
	return f
end

local function newPart(
	ctx: Ctx,
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material,
	opts: PartOpts?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanTouch = false
	p.CanQuery = false
	p.CanCollide = if opts and opts.collide then true else false
	p.CastShadow = not (opts and opts.shadow == false)
	if material == Enum.Material.Neon then
		p.CastShadow = false
	end
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if opts and opts.shape then
		p.Shape = opts.shape
	end
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Transparency = if opts and opts.transparency then opts.transparency else 0
	p.Parent = parent
	ctx.count += 1
	ctx.sinceYield += 1
	if ctx.sinceYield >= PARTS_PER_FRAME then
		ctx.sinceYield = 0
		task.wait()
	end
	return p
end

-- A box given by its bounds in a side's frame (x along the row, y up, d out).
local function sideBox(
	ctx: Ctx,
	side: Side,
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	d0: number,
	d1: number,
	color: Color3,
	material: Enum.Material,
	opts: PartOpts?
): Part?
	local sx, sy, sz = math.abs(x1 - x0), y1 - y0, d1 - d0
	if sx < 0.02 or sy < 0.02 or sz < 0.02 then
		return nil
	end
	local cf = side.frame * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, (d0 + d1) / 2)
	return newPart(ctx, parent, name, Vector3.new(sx, sy, sz), cf, color, material, opts)
end

-- A box given by its bounds in the field frame (x along the length, z across).
local function baseBox(
	ctx: Ctx,
	parent: Instance,
	name: string,
	x0: number,
	x1: number,
	y0: number,
	y1: number,
	z0: number,
	z1: number,
	color: Color3,
	material: Enum.Material,
	opts: PartOpts?
): Part?
	local sx, sy, sz = math.abs(x1 - x0), y1 - y0, math.abs(z1 - z0)
	if sx < 0.02 or sy < 0.02 or sz < 0.02 then
		return nil
	end
	local cf = ctx.base * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
	return newPart(ctx, parent, name, Vector3.new(sx, sy, sz), cf, color, material, opts)
end

-- A slanted strip in a side's frame from (x, y0, d0) up to (x, y1, d1).
local function sideSlant(
	ctx: Ctx,
	side: Side,
	parent: Instance,
	name: string,
	x: number,
	width: number,
	thickness: number,
	y0: number,
	d0: number,
	y1: number,
	d1: number,
	color: Color3,
	material: Enum.Material
): Part
	local dy, dd = y1 - y0, d1 - d0
	local length = math.sqrt(dy * dy + dd * dd)
	local angle = math.atan2(dy, dd)
	local cf = side.frame * CFrame.new(x, (y0 + y1) / 2, (d0 + d1) / 2) * CFrame.Angles(-angle, 0, 0)
	return newPart(ctx, parent, name, Vector3.new(width, thickness, length), cf, color, material)
end

-- An upright cylinder standing on `bottom` (a CFrame on the ground).
local function uprightCylinder(
	ctx: Ctx,
	parent: Instance,
	name: string,
	bottom: CFrame,
	height: number,
	diameter: number,
	color: Color3,
	material: Enum.Material
): Part
	local cf = bottom * CFrame.new(0, height / 2, 0) * CFrame.Angles(0, 0, math.pi / 2)
	return newPart(
		ctx,
		parent,
		name,
		Vector3.new(height, diameter, diameter),
		cf,
		color,
		material,
		{ shape = Enum.PartType.Cylinder }
	)
end

local function shade(color: Color3, amount: number): Color3
	return color:Lerp(BLACK, amount)
end

local function addSpotLight(part: BasePart, face: Enum.NormalId, angle: number, brightness: number)
	local light = Instance.new("SpotLight")
	light.Face = face
	light.Angle = angle
	light.Range = 60
	light.Brightness = brightness
	light.Color = WARM_LIGHT
	light.Shadows = false
	light.Parent = part
end

local function addPointLight(part: BasePart, color: Color3, range: number, brightness: number)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = part
end

--------------------------------------------------------------------------------
-- SurfaceGui helpers
--------------------------------------------------------------------------------

local function addSurfaceGui(part: BasePart, pixelsPerStud: number): SurfaceGui
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Display"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pixelsPerStud
	gui.LightInfluence = 0 -- glows at night like an LED panel
	gui.Brightness = 1.4
	gui.ClipsDescendants = true
	gui.Parent = part
	return gui
end

-- Pixels per stud for a panel `width` studs wide, kept to a sane canvas size.
local function ppsFor(width: number, maxPps: number): number
	return math.max(4, math.min(maxPps, math.floor(2000 / math.max(width, 1))))
end

local function addFrame(parent: Instance, name: string, color: Color3, pos: UDim2, size: UDim2): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.Position = pos
	f.Size = size
	f.Parent = parent
	return f
end

local function addLabel(parent: Instance, name: string, text: string, color: Color3, pos: UDim2, size: UDim2): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Text = text
	l.TextColor3 = color
	l.TextScaled = true
	l.FontFace = DISPLAY_FONT
	l.Position = pos
	l.Size = size
	l.Parent = parent
	return l
end

local function addGradient(parent: Instance, a: Color3, b: Color3, rotation: number)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(a, b)
	g.Rotation = rotation
	g.Parent = parent
end

local function addStroke(parent: Instance, color: Color3, thickness: number)
	local s = Instance.new("UIStroke")
	s.Color = color
	s.Thickness = thickness
	s.Parent = parent
end

local FULL = UDim2.fromScale(1, 1)

-- A long LED ribbon board panel with a repeating slogan.
local function ribbonGui(part: BasePart, width: number, height: number, text: string, a: Color3, b: Color3)
	local pps = ppsFor(width, 14)
	local gui = addSurfaceGui(part, pps)
	local bg = addFrame(gui, "Ribbon", WHITE, UDim2.new(), FULL)
	addGradient(bg, a, b, 0)
	local l = addLabel(bg, "Slogan", string.rep(text, 12), WHITE, UDim2.new(), FULL)
	l.TextScaled = false
	l.TextSize = math.max(8, math.floor(height * pps * 0.62))
	l.TextXAlignment = Enum.TextXAlignment.Left
	addStroke(l, INK, 1.5)
end

--------------------------------------------------------------------------------
-- Field frame
--------------------------------------------------------------------------------

local function makeCtx(
	field: BasePart,
	sideMargin: number,
	endMargin: number,
	options: BuildOptions?,
	seed: number
): Ctx
	local size = field.Size
	local length = math.max(size.X, size.Z)
	local width = math.min(size.X, size.Z)
	local base = field.CFrame * CFrame.new(0, size.Y / 2, 0)
	if size.Z > size.X then
		base = base * CFrame.Angles(0, math.pi / 2, 0)
	end
	local yardAttr = field:GetAttribute("StudsPerYard")
	local yard = if typeof(yardAttr) == "number" and yardAttr > 0 then yardAttr else length / 120
	local endZone = math.max(0, (length - 100 * yard) / 2)
	local halfL, halfW = length / 2, width / 2
	local sm = sideMargin
	local em = endMargin
	return {
		base = base,
		halfL = halfL,
		halfW = halfW,
		X0 = halfL + em,
		Z0 = halfW + sm,
		sideMargin = sm,
		endMargin = em,
		yard = yard,
		endZone = endZone,
		rng = Random.new(if options and options.seed then options.seed else seed),
		count = 0,
		sinceYield = 0,
		home = if options and options.homeColor then options.homeColor else DEFAULT_HOME,
		away = if options and options.awayColor then options.awayColor else DEFAULT_AWAY,
	}
end

local function makeSides(ctx: Ctx, parent: Instance, names: { string }): { Side }
	local b = ctx.base
	local frames = {
		b * CFrame.new(0, 0, ctx.Z0),
		b * CFrame.new(0, 0, -ctx.Z0) * CFrame.Angles(0, math.pi, 0),
		b * CFrame.new(ctx.X0, 0, 0) * CFrame.Angles(0, math.pi / 2, 0),
		b * CFrame.new(-ctx.X0, 0, 0) * CFrame.Angles(0, -math.pi / 2, 0),
	}
	local sides: { Side } = {}
	for i = 1, 4 do
		local isEnd = i >= 3
		table.insert(sides, {
			name = names[i],
			frame = frames[i],
			half = if isEnd then ctx.Z0 else ctx.X0,
			isEnd = isEnd,
			tunnel = i == 4,
			folder = newFolder(parent, names[i]),
		})
	end
	return sides
end

-- Collidable ground between the field and the barrier, flush with the field top.
local function buildApron(ctx: Ctx, parent: Instance, color: Color3, material: Enum.Material)
	local X, Z, L, W = ctx.X0 + 2, ctx.Z0 + 2, ctx.halfL, ctx.halfW
	baseBox(ctx, parent, "Apron", -X, X, -2, 0, W, Z, color, material, { collide = true })
	baseBox(ctx, parent, "Apron", -X, X, -2, 0, -Z, -W, color, material, { collide = true })
	baseBox(ctx, parent, "Apron", L, X, -2, 0, -W, W, color, material, { collide = true })
	baseBox(ctx, parent, "Apron", -X, -L, -2, 0, -W, W, color, material, { collide = true })
end

-- Invisible marker parts for the cutscene system.
local function markerPart(ctx: Ctx, parent: Instance, name: string, cf: CFrame): Part
	local p = newPart(ctx, parent, name, Vector3.new(2, 2, 2), cf, CYAN, Enum.Material.SmoothPlastic, {
		transparency = 1,
		shadow = false,
	})
	return p
end

local function addMarkers(ctx: Ctx, model: Model, startCf: CFrame, backCf: CFrame)
	local b = ctx.base
	local downfield = b.XVector
	local endPos = (b * CFrame.new(-ctx.halfL + ctx.endZone + 20 * ctx.yard, WALKER_HEIGHT, 0)).Position
	local endCf = CFrame.lookAt(endPos, endPos + downfield, b.YVector)
	markerPart(ctx, model, "WalkOutStart", startCf)
	markerPart(ctx, model, "WalkOutEnd", endCf)
	markerPart(ctx, model, "WalkOutTunnelBack", backCf)
	model:SetAttribute("WalkOutStart", startCf)
	model:SetAttribute("WalkOutEnd", endCf)
	model:SetAttribute("WalkOutTunnelBack", backCf)
	local aerialPos = (b * CFrame.new(-ctx.X0 * 1.35, math.max(160, ctx.X0 * 0.9), ctx.Z0 * 1.9)).Position
	model:SetAttribute("AerialView", CFrame.lookAt(aerialPos, b.Position, b.YVector))
end

-- A camera marker: an invisible part at `from` (a CFrame whose position is
-- used) looking at `at`, both in world space; also a CFrame attribute.
type CamSpec = { name: string, from: CFrame, at: CFrame }

local function addCameraMarkers(ctx: Ctx, model: Model, specs: { CamSpec })
	local up = ctx.base.YVector
	for _, spec in specs do
		local cf = CFrame.lookAt(spec.from.Position, spec.at.Position, up)
		markerPart(ctx, model, spec.name, cf)
		model:SetAttribute(spec.name, cf)
	end
end

--------------------------------------------------------------------------------
-- Shared crowd colours
--------------------------------------------------------------------------------

local function crowdPalettes(ctx: Ctx): ({ Color3 }, { Color3 })
	local muted = {
		Color3.fromRGB(38, 44, 66),
		Color3.fromRGB(56, 56, 62),
		Color3.fromRGB(88, 40, 50),
		Color3.fromRGB(70, 78, 98),
		Color3.fromRGB(104, 88, 70),
		Color3.fromRGB(46, 62, 58),
		Color3.fromRGB(78, 64, 86),
		Color3.fromRGB(96, 100, 108),
		shade(ctx.home, 0.45),
		shade(ctx.away, 0.5),
		shade(ctx.home, 0.3),
		shade(ctx.home, 0.6),
	}
	-- Shirts: mostly the two teams' colours (home a little ahead), then a mix.
	local bright = {
		ctx.home,
		ctx.home,
		ctx.home,
		ctx.home:Lerp(WHITE, 0.25),
		ctx.away,
		ctx.away,
		ctx.away:Lerp(WHITE, 0.2),
		WHITE,
		WHITE,
		Color3.fromRGB(255, 77, 94),
		Color3.fromRGB(30, 215, 96),
		Color3.fromRGB(20, 20, 26),
		Color3.fromRGB(255, 132, 40),
		Color3.fromRGB(170, 90, 255),
		Color3.fromRGB(240, 220, 200),
		Color3.fromRGB(64, 196, 212),
		Color3.fromRGB(140, 34, 52),
		Color3.fromRGB(150, 156, 168),
	}
	return muted, bright
end

-- Hand-held signs and foam fingers.
local function signPalette(ctx: Ctx): { Color3 }
	return { WHITE, WHITE, GOLD, ctx.home, ctx.away, CYAN, PINK }
end

local function pick(rng: Random, list: { Color3 }): Color3
	return list[rng:NextInteger(1, #list)]
end

--------------------------------------------------------------------------------
-- GRAND
--------------------------------------------------------------------------------

local SIDE_TIER1: Tier = { d0 = 1.5, rows = 9, depth = 3.2, rise = 1.6, base = 2.4, ground = 0, lastTo = 34 }
local END_TIER1: Tier = { d0 = 1.5, rows = 8, depth = 3.2, rise = 1.6, base = 5.6, ground = 0, lastTo = 34 }
local TIER2: Tier = { d0 = 34, rows = 7, depth = 3.2, rise = 2, base = 22, ground = 22 }
local TIER3: Tier = { d0 = 57, rows = 11, depth = 3.4, rise = 2.6, base = 50, ground = 50 }
local STAND_BACK = 57 + 11 * 3.4 -- 94.4
local TIER2_BACK = 34 + 7 * 3.2 -- 56.4
local TIER3_TOP = 50 + 11 * 2.6 -- 78.6
local CANOPY_Y = 95
local TUNNEL_W = 18
local TUNNEL_H = 12

local GRAND_CROWD_FANS = 960 -- brighter blocks standing up out of the crowd
local ARMS_UP = 0.045 -- share of standing fans with both arms up
local SIGNS = 0.03 -- and holding up a sign or foam finger
local EMPTY_SEATS = 0.08 -- share of crowd sections with empty seats at one end
local UPPER_EMPTY = 0.3 -- share of upper-deck sections left empty
local UPPER_ROWS = 8 -- upper-deck rows that get a crowd (the top rows stay empty)
local AISLE_CLEAR = 1.7 -- the crowd stays this far from an aisle's centre line

local function buildRows(ctx: Ctx, side: Side, parent: Instance, tier: Tier, xa: number, xb: number, color: Color3)
	for r = 1, tier.rows do
		local nose = tier.d0 + (r - 1) * tier.depth
		local back = if r == tier.rows and tier.lastTo then tier.lastTo else nose + tier.depth
		local top = tier.base + r * tier.rise
		local c = if r % 2 == 0 then shade(color, 0.16) else color
		sideBox(ctx, side, parent, "Row", xa, xb, tier.ground, top, nose, back, c, Enum.Material.SmoothPlastic)
	end
end

-- The x of each stair aisle in a run of rows from xa to xb.
local function aisleXs(xa: number, xb: number, count: number): { number }
	local xs = {}
	for k = 1, count do
		table.insert(xs, xa + k * (xb - xa) / (count + 1))
	end
	return xs
end

-- Concrete stair aisles up a tier, each with a steel handrail down the middle.
local function buildAisles(ctx: Ctx, side: Side, parent: Instance, tier: Tier, aisles: { number })
	local thickness = tier.rise * 0.5 + 0.3
	local y0 = tier.base + tier.rise * 0.5
	local y1 = tier.base + (tier.rows + 0.5) * tier.rise
	local d1 = tier.d0 + tier.rows * tier.depth
	for _, x in aisles do
		sideSlant(ctx, side, parent, "Aisle", x, 2.4, thickness, y0, tier.d0, y1, d1, CONCRETE, Enum.Material.Concrete)
		sideSlant(
			ctx,
			side,
			parent,
			"Handrail",
			x,
			0.2,
			0.2,
			y0 + 2.4,
			tier.d0,
			y1 + 2.4,
			d1,
			STEEL,
			Enum.Material.Metal
		)
	end
end

-- A glass balustrade with a steel cap along the front edge of an upper tier.
local function buildFasciaRail(ctx: Ctx, side: Side, parent: Instance, tier: Tier, h: number)
	local floor = tier.base + tier.rise
	sideBox(
		ctx,
		side,
		parent,
		"RailGlass",
		-h,
		h,
		floor,
		floor + 1.2,
		tier.d0 + 0.05,
		tier.d0 + 0.25,
		Color3.fromRGB(150, 190, 220),
		Enum.Material.Glass,
		{ transparency = 0.6, shadow = false }
	)
	sideBox(
		ctx,
		side,
		parent,
		"RailCap",
		-h,
		h,
		floor + 1.2,
		floor + 1.45,
		tier.d0,
		tier.d0 + 0.3,
		STEEL,
		Enum.Material.Metal
	)
end

local function addCrowdSlots(
	slots: { CrowdSlot },
	side: Side,
	tier: Tier,
	xa: number,
	xb: number,
	weight: number,
	aisles: { number },
	maxRows: number?,
	sparse: boolean?
)
	for r = 1, math.min(tier.rows, maxRows or tier.rows) do
		table.insert(slots, {
			side = side,
			xa = xa,
			xb = xb,
			top = tier.base + r * tier.rise,
			nose = tier.d0 + (r - 1) * tier.depth,
			weight = weight,
			aisles = aisles,
			sparse = sparse == true,
		})
	end
end

local function nearAisle(x: number, halfWidth: number, aisles: { number }): boolean
	for _, ax in aisles do
		if math.abs(x - ax) < AISLE_CLEAR + halfWidth then
			return true
		end
	end
	return false
end

local function buildGrandCrowd(ctx: Ctx, parent: Instance, slots: { CrowdSlot })
	local rng = ctx.rng
	local muted, bright = crowdPalettes(ctx)
	local signs = signPalette(ctx)
	local totalWeight = 0
	for _, s in slots do
		totalWeight += (s.xb - s.xa) * s.weight
	end
	if totalWeight <= 0 then
		return
	end
	for _, s in slots do
		-- Seated crowd: one muted strip per section between the aisles, a few
		-- with empty seats at one end; whole upper-deck sections may be empty.
		local edges = { s.xa }
		for _, ax in s.aisles do
			table.insert(edges, ax)
		end
		table.insert(edges, s.xb)
		for i = 1, #edges - 1 do
			local a = edges[i] + (if i > 1 then AISLE_CLEAR else 0.3)
			local b = edges[i + 1] - (if i < #edges - 1 then AISLE_CLEAR else 0.3)
			local skip = s.sparse and rng:NextNumber() < UPPER_EMPTY
			if not skip and b - a > 1 then
				if rng:NextNumber() < EMPTY_SEATS then
					local cut = (b - a) * rng:NextNumber(0.2, 0.45)
					if rng:NextNumber() < 0.5 then
						a += cut
					else
						b -= cut
					end
				end
				sideBox(
					ctx,
					s.side,
					parent,
					"Crowd",
					a,
					b,
					s.top,
					s.top + rng:NextNumber(1.8, 2.3),
					s.nose + 0.4,
					s.nose + 2.2,
					pick(rng, muted),
					Enum.Material.SmoothPlastic,
					{ shadow = false }
				)
			end
		end
		-- Fans on their feet: bright blocks poking up out of the crowd, never
		-- in an aisle. A few have both arms up or hold up a sign.
		local fans = math.floor(GRAND_CROWD_FANS * (s.xb - s.xa) * s.weight / totalWeight + 0.5)
		for _ = 1, fans do
			local w = rng:NextNumber(1.3, 2.6)
			local x = rng:NextNumber(s.xa + 1, s.xb - 1)
			for _ = 1, 3 do
				if not nearAisle(x, w / 2, s.aisles) then
					break
				end
				x = rng:NextNumber(s.xa + 1, s.xb - 1)
			end
			if nearAisle(x, w / 2, s.aisles) then
				continue
			end
			local shirt = pick(rng, bright)
			local head = s.top + rng:NextNumber(2.7, 3.8)
			sideBox(
				ctx,
				s.side,
				parent,
				"Fan",
				x - w / 2,
				x + w / 2,
				s.top + 0.8,
				head,
				s.nose + 0.7,
				s.nose + 1.9,
				shirt,
				Enum.Material.SmoothPlastic,
				{ shadow = false }
			)
			local look = rng:NextNumber()
			if look < ARMS_UP then
				for _, ax in { x - w / 2 + 0.05, x + w / 2 - 0.4 } do
					sideBox(
						ctx,
						s.side,
						parent,
						"Arm",
						ax,
						ax + 0.35,
						head - 0.6,
						head + 1.4,
						s.nose + 1.1,
						s.nose + 1.45,
						shirt,
						Enum.Material.SmoothPlastic,
						{ shadow = false }
					)
				end
			elseif look < ARMS_UP + SIGNS then
				sideBox(
					ctx,
					s.side,
					parent,
					"Sign",
					x - w / 2 - 0.5,
					x + w / 2 + 0.5,
					head + 0.3,
					head + 1.7,
					s.nose + 0.5,
					s.nose + 0.65,
					pick(rng, signs),
					Enum.Material.SmoothPlastic,
					{ shadow = false }
				)
			end
		end
	end
end

local function buildBannerWall(ctx: Ctx, side: Side, parent: Instance, xa: number, xb: number, color: Color3)
	local wall = sideBox(ctx, side, parent, "BannerWall", xa, xb, 0, 7, -1, 0, INK, Enum.Material.SmoothPlastic, {
		collide = true,
	})
	sideBox(ctx, side, parent, "BannerTrim", xa, xb, 7, 7.5, -1, 0, color, Enum.Material.Neon)
	sideBox(ctx, side, parent, "BannerTrim", xa, xb, 0.2, 0.7, -1.25, -1, color, Enum.Material.Neon)
	if wall then
		local w = math.abs(xb - xa)
		local gui = addSurfaceGui(wall, ppsFor(w, 16))
		local bg = addFrame(gui, "Banner", WHITE, UDim2.new(), FULL)
		addGradient(bg, shade(color, 0.55), shade(color, 0.1), 0)
		local l = addLabel(bg, "Title", "LINEUP LAB", WHITE, UDim2.fromScale(0.05, 0.12), UDim2.fromScale(0.9, 0.76))
		addStroke(l, INK, 3)
	end
end

local function buildScoreboard(ctx: Ctx, side: Side, parent: Instance, trim: Color3, left: Color3, right: Color3)
	local f = newFolder(parent, "Scoreboard")
	local y0, y1 = TIER3_TOP + 5.4, TIER3_TOP + 35.4
	local board = sideBox(ctx, side, f, "Board", -32, 32, y0, y1, 89, 92, INK, Enum.Material.SmoothPlastic)
	sideBox(ctx, side, f, "Leg", -23, -19, 0, y1 - 6, STAND_BACK + 0.4, STAND_BACK + 3.4, STEEL, Enum.Material.Metal)
	sideBox(ctx, side, f, "Leg", 19, 23, 0, y1 - 6, STAND_BACK + 0.4, STAND_BACK + 3.4, STEEL, Enum.Material.Metal)
	sideBox(ctx, side, f, "Brace", -25, 25, y1 - 12, y1 - 6, 91.5, STAND_BACK + 3.4, STEEL, Enum.Material.Metal)
	-- a Neon bezel all the way round
	sideBox(ctx, side, f, "Trim", -33, 33, y1, y1 + 1.2, 88.6, 89.6, trim, Enum.Material.Neon)
	sideBox(ctx, side, f, "Trim", -33, 33, y0 - 1.2, y0, 88.6, 89.6, trim, Enum.Material.Neon)
	sideBox(ctx, side, f, "Trim", -33, -32, y0, y1, 88.6, 89.6, trim, Enum.Material.Neon)
	sideBox(ctx, side, f, "Trim", 32, 33, y0, y1, 88.6, 89.6, trim, Enum.Material.Neon)
	-- a crest on top and speaker clusters hung underneath
	local crest =
		sideBox(ctx, side, f, "Crest", -12, 12, y1 + 1.2, y1 + 6.6, 89.2, 90.4, INK, Enum.Material.SmoothPlastic)
	if crest then
		local gui = addSurfaceGui(crest, 30)
		local bg = addFrame(gui, "Crest", WHITE, UDim2.new(), FULL)
		addGradient(bg, shade(trim, 0.35), INK, 90)
		local l = addLabel(bg, "Title", "THE LAB", GOLD, UDim2.fromScale(0.06, 0.12), UDim2.fromScale(0.88, 0.76))
		addStroke(l, BLACK, 2)
	end
	for _, sx in { -1, 1 } do
		sideBox(
			ctx,
			side,
			f,
			"Speaker",
			sx * 25.5,
			sx * 30.5,
			y0 - 5.2,
			y0 - 1.3,
			89.7,
			91.5,
			Color3.fromRGB(30, 32, 40),
			Enum.Material.Metal
		)
	end
	if board then
		local gui = addSurfaceGui(board, 20)
		local bg = addFrame(gui, "Screen", WHITE, UDim2.new(), FULL)
		addGradient(bg, Color3.fromRGB(20, 28, 54), INK, 90)
		addLabel(bg, "Title", "LINEUP LAB", GOLD, UDim2.fromScale(0.05, 0.06), UDim2.fromScale(0.9, 0.38))
		addFrame(bg, "Divider", trim, UDim2.fromScale(0.06, 0.5), UDim2.fromScale(0.88, 0.014))
		-- the two teams' colours down the edges of the score line
		addFrame(bg, "LeftBar", left, UDim2.fromScale(0, 0.57), UDim2.fromScale(0.025, 0.34))
		addFrame(bg, "RightBar", right, UDim2.fromScale(0.975, 0.57), UDim2.fromScale(0.025, 0.34))
		addLabel(bg, "ScoreLine", "HOME 0 - 0 AWAY", WHITE, UDim2.fromScale(0.05, 0.57), UDim2.fromScale(0.9, 0.34))
	end
end

local function buildTunnel(ctx: Ctx, side: Side, parent: Instance, endTier: Tier)
	local f = newFolder(parent, "Tunnel")
	local hw = TUNNEL_W / 2
	local headerTop = endTier.base + endTier.rows * endTier.rise
	local dark = Color3.fromRGB(26, 30, 42)
	sideBox(ctx, side, f, "Floor", -hw, hw, -2, 0, 0, 34, Color3.fromRGB(34, 36, 44), Enum.Material.Slate, {
		collide = true,
	})
	sideBox(ctx, side, f, "Runner", -3, 3, 0, 0.06, -2.4, 33.4, shade(ctx.home, 0.2), Enum.Material.Fabric)
	sideBox(ctx, side, f, "Lining", -hw, -hw + 0.6, 0, TUNNEL_H, 0, 34, dark, Enum.Material.SmoothPlastic)
	sideBox(ctx, side, f, "Lining", hw - 0.6, hw, 0, TUNNEL_H, 0, 34, dark, Enum.Material.SmoothPlastic)
	sideBox(ctx, side, f, "Header", -hw, hw, TUNNEL_H, headerTop, 0, 34, CORE, Enum.Material.Concrete)
	sideBox(
		ctx,
		side,
		f,
		"CeilingStrip",
		-hw + 0.6,
		-hw + 1.2,
		TUNNEL_H - 0.6,
		TUNNEL_H,
		0.5,
		33,
		CYAN,
		Enum.Material.Neon
	)
	sideBox(
		ctx,
		side,
		f,
		"CeilingStrip",
		hw - 1.2,
		hw - 0.6,
		TUNNEL_H - 0.6,
		TUNNEL_H,
		0.5,
		33,
		CYAN,
		Enum.Material.Neon
	)
	-- A glowing back wall: players walk out as silhouettes.
	sideBox(
		ctx,
		side,
		f,
		"Glow",
		-hw + 0.6,
		hw - 0.6,
		0,
		TUNNEL_H,
		33.4,
		34,
		Color3.fromRGB(200, 236, 255),
		Enum.Material.Neon
	)
	local sign =
		sideBox(ctx, side, f, "Sign", -hw, hw, TUNNEL_H + 2, headerTop - 0.6, -0.4, 0, INK, Enum.Material.SmoothPlastic)
	if sign then
		local gui = addSurfaceGui(sign, 30)
		local l = addLabel(gui, "Title", "LINEUP LAB", GOLD, UDim2.fromScale(0.04, 0.1), UDim2.fromScale(0.92, 0.8))
		addStroke(l, BLACK, 2)
	end
	-- Two Neon arches, gold inside cyan.
	local ih = TUNNEL_H + 1.6
	sideBox(ctx, side, f, "Arch", -hw - 1.6, -hw, 0, ih, -1.4, 0, GOLD, Enum.Material.Neon)
	sideBox(ctx, side, f, "Arch", hw, hw + 1.6, 0, ih, -1.4, 0, GOLD, Enum.Material.Neon)
	sideBox(ctx, side, f, "Arch", -hw - 1.6, hw + 1.6, TUNNEL_H + 0.2, ih, -1.4, 0, GOLD, Enum.Material.Neon)
	local oh = headerTop + 1
	sideBox(ctx, side, f, "Arch", -hw - 2.6, -hw - 1.6, 0, oh, -2.2, -1.4, CYAN, Enum.Material.Neon)
	sideBox(ctx, side, f, "Arch", hw + 1.6, hw + 2.6, 0, oh, -2.2, -1.4, CYAN, Enum.Material.Neon)
	sideBox(ctx, side, f, "Arch", -hw - 2.6, hw + 2.6, oh - 1, oh, -2.2, -1.4, CYAN, Enum.Material.Neon)

	-- Inside: a team-colour stripe down both walls, lit ceiling panels and a
	-- sign on each wall, so the walk-out reads as a real players' tunnel.
	sideBox(ctx, side, f, "TeamStripe", -hw + 0.6, -hw + 0.75, 4.2, 5, 1, 33, ctx.home, Enum.Material.Neon)
	sideBox(ctx, side, f, "TeamStripe", hw - 0.75, hw - 0.6, 4.2, 5, 1, 33, ctx.home, Enum.Material.Neon)
	for i, d in { 6, 13, 20, 27 } do
		local panel = sideBox(
			ctx,
			side,
			f,
			"CeilingLight",
			-hw + 2.5,
			hw - 2.5,
			TUNNEL_H - 0.2,
			TUNNEL_H,
			d - 0.6,
			d + 0.6,
			Color3.fromRGB(235, 245, 255),
			Enum.Material.Neon
		)
		if panel and i == 2 then
			addPointLight(panel, Color3.fromRGB(220, 236, 255), 16, 1.1)
		end
	end
	-- A wall sign's Front face looks across the tunnel: -Z turned to +x or -x.
	for _, spec in
		{
			{ x = -hw + 0.66, turn = -math.pi / 2, text = "LINEUP LAB" },
			{ x = hw - 0.66, turn = math.pi / 2, text = "CALL THE PLAYS" },
		}
	do
		local wallSign = newPart(
			ctx,
			f,
			"WallSign",
			Vector3.new(14, 3, 0.1),
			side.frame * CFrame.new(spec.x, 7.6, 15) * CFrame.Angles(0, spec.turn, 0),
			INK,
			Enum.Material.SmoothPlastic,
			{ shadow = false }
		)
		local gui = addSurfaceGui(wallSign, 30)
		local bg = addFrame(gui, "Plate", WHITE, UDim2.new(), FULL)
		addGradient(bg, Color3.fromRGB(20, 28, 54), INK, 90)
		addFrame(bg, "Stripe", ctx.home, UDim2.fromScale(0, 0.86), UDim2.fromScale(1, 0.14))
		local l = addLabel(bg, "Title", spec.text, GOLD, UDim2.fromScale(0.04, 0.1), UDim2.fromScale(0.92, 0.7))
		addStroke(l, BLACK, 2)
	end
end

local function buildLightTowers(ctx: Ctx, parent: Instance)
	local f = newFolder(parent, "LightTowers")
	local b = ctx.base
	local height = 130
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local px, pz = sx * (ctx.X0 + 34), sz * (ctx.Z0 + 34)
			newPart(
				ctx,
				f,
				"Footing",
				Vector3.new(10, 3, 10),
				b * CFrame.new(px, 1.5, pz),
				CONCRETE,
				Enum.Material.Concrete
			)
			newPart(
				ctx,
				f,
				"Mast",
				Vector3.new(4, height, 4),
				b * CFrame.new(px, height / 2, pz),
				STEEL,
				Enum.Material.Metal
			)
			-- a service ladder up the outside of the mast
			newPart(
				ctx,
				f,
				"Ladder",
				Vector3.new(0.3, height - 6, 1.4),
				b * CFrame.new(px + sx * 2.15, (height - 6) / 2 + 3, pz),
				Color3.fromRGB(70, 74, 84),
				Enum.Material.DiamondPlate
			)
			local headPos = (b * CFrame.new(px, height + 6, pz)).Position
			local headCf = CFrame.lookAt(headPos, b.Position, b.YVector)
			newPart(ctx, f, "Head", Vector3.new(30, 16, 3), headCf, LAMP_HOUSING, Enum.Material.Metal)
			-- -Z of headCf points at the field: a dark lamp bank, a 4 x 3 grid of
			-- lamps in front of it and a hood over the top.
			local bank = newPart(
				ctx,
				f,
				"LampBank",
				Vector3.new(27, 13, 0.4),
				headCf * CFrame.new(0, 0, -1.7),
				Color3.fromRGB(24, 26, 32),
				Enum.Material.SmoothPlastic
			)
			addSpotLight(bank, Enum.NormalId.Front, 75, 5)
			for row = -1, 1 do
				for col = 0, 3 do
					newPart(
						ctx,
						f,
						"Lamp",
						Vector3.new(0.8, 3.4, 3.4),
						headCf * CFrame.new(-10.1 + col * 6.73, row * 4.3, -2.3) * CFrame.Angles(0, math.pi / 2, 0),
						WARM_LIGHT,
						Enum.Material.Neon,
						{ shape = Enum.PartType.Cylinder }
					)
				end
			end
			newPart(
				ctx,
				f,
				"Hood",
				Vector3.new(28, 0.4, 2.6),
				headCf * CFrame.new(0, 7.2, -2.7),
				LAMP_HOUSING,
				Enum.Material.Metal
			)
			-- a catwalk with a rail under the head
			newPart(
				ctx,
				f,
				"Catwalk",
				Vector3.new(30, 0.4, 4.4),
				headCf * CFrame.new(0, -9, -1.2),
				STEEL,
				Enum.Material.DiamondPlate
			)
			newPart(
				ctx,
				f,
				"CatwalkRail",
				Vector3.new(30, 0.25, 0.25),
				headCf * CFrame.new(0, -7.6, -3.3),
				STEEL,
				Enum.Material.Metal
			)
		end
	end
	-- SpotLights reach 60 studs at most, so the field itself is lit by eight
	-- hidden floods above it. 4 tower lights + 8 floods = 12 lights.
	for _, fz in { -0.45, 0.45 } do
		for _, fx in { -0.75, -0.25, 0.25, 0.75 } do
			local emitter = newPart(
				ctx,
				f,
				"Flood",
				Vector3.new(1, 1, 1),
				b * CFrame.new(fx * ctx.halfL, 42, fz * ctx.halfW),
				WARM_LIGHT,
				Enum.Material.SmoothPlastic,
				{ transparency = 1, shadow = false }
			)
			addSpotLight(emitter, Enum.NormalId.Bottom, 120, 2.4)
		end
	end
end

-- H-style goal posts just behind each end line, padded at the foot in the
-- end's team colour. The walk-out path (down the middle) passes between the
-- uprights and under the crossbar. Never collidable.
local function buildGoalPosts(ctx: Ctx, parent: Instance)
	local f = newFolder(parent, "GoalPosts")
	local b = ctx.base
	local yard = ctx.yard
	local half = 3.08 * yard -- 18 1/2 ft between the uprights
	local barY = 3.33 * yard -- crossbar 10 ft up
	local top = barY + 10 * yard -- uprights 30 ft above the bar
	for _, sx in { -1, 1 } do
		local x = sx * (ctx.halfL + 1)
		local padColor = if sx > 0 then ctx.home else ctx.away
		for _, sz in { -1, 1 } do
			local foot = b * CFrame.new(x, 0, sz * half)
			uprightCylinder(ctx, f, "Upright", foot, top, 0.7, POST_YELLOW, Enum.Material.SmoothPlastic)
			uprightCylinder(ctx, f, "Pad", foot, 2 * yard, 1.7, padColor, Enum.Material.SmoothPlastic)
			newPart(
				ctx,
				f,
				"Streamer",
				Vector3.new(1.2, 2.6, 0.08),
				b * CFrame.new(x + sx * 0.7, top - 1.5, sz * half),
				Color3.fromRGB(255, 84, 40),
				Enum.Material.Fabric,
				{ shadow = false }
			)
		end
		newPart(
			ctx,
			f,
			"Crossbar",
			Vector3.new(2 * half + 0.7, 0.8, 0.8),
			b * CFrame.new(x, barY, 0) * CFrame.Angles(0, math.pi / 2, 0),
			POST_YELLOW,
			Enum.Material.SmoothPlastic,
			{ shape = Enum.PartType.Cylinder }
		)
	end
end

-- A painted wordmark in each end zone and the eight orange pylons. The
-- wordmark is a see-through part just above the turf (the field is never
-- touched) whose Front face looks up, with its top edge toward the end line.
local function buildEndZoneMarks(ctx: Ctx, parent: Instance)
	if ctx.endZone < 6 then
		return
	end
	local f = newFolder(parent, "EndZones")
	local b = ctx.base
	for _, sx in { -1, 1 } do
		local pos = (b * CFrame.new(sx * (ctx.halfL - ctx.endZone / 2), 0.16, 0)).Position
		local cf = CFrame.lookAt(pos, pos + b.YVector, b.XVector * sx)
		local width = ctx.halfW * 2 * 0.78
		local mark = newPart(
			ctx,
			f,
			"Wordmark",
			Vector3.new(width, ctx.endZone * 0.6, 0.04),
			cf,
			WHITE,
			Enum.Material.SmoothPlastic,
			{ transparency = 1, shadow = false }
		)
		local gui = addSurfaceGui(mark, ppsFor(width, 16))
		gui.LightInfluence = 1 -- painted on the grass, not glowing
		gui.Brightness = 1
		local l = addLabel(
			gui,
			"Title",
			if sx < 0 then "LINEUP LAB" else "THE LAB",
			WHITE,
			UDim2.fromScale(0.02, 0.05),
			UDim2.fromScale(0.96, 0.9)
		)
		l.TextTransparency = 0.12
		addStroke(l, if sx < 0 then ctx.away else ctx.home, 4)
		for _, px in { ctx.halfL - ctx.endZone, ctx.halfL } do
			for _, sz in { -1, 1 } do
				baseBox(
					ctx,
					f,
					"Pylon",
					sx * px - 0.35,
					sx * px + 0.35,
					0,
					1.8,
					sz * (ctx.halfW + 0.1),
					sz * (ctx.halfW + 0.8),
					PYLON_ORANGE,
					Enum.Material.SmoothPlastic
				)
			end
		end
	end
end

-- A field-level LED ad board: a slogan on a team-colour gradient.
local function adBoardGui(part: BasePart, width: number, text: string, a: Color3, b: Color3)
	local gui = addSurfaceGui(part, ppsFor(width, 16))
	local bg = addFrame(gui, "Ad", WHITE, UDim2.new(), FULL)
	addGradient(bg, a, b, 0)
	addFrame(bg, "Edge", GOLD, UDim2.new(), UDim2.fromScale(1, 0.08))
	addFrame(bg, "Edge", GOLD, UDim2.fromScale(0, 0.92), UDim2.fromScale(1, 0.08))
	local l = addLabel(bg, "Slogan", text, WHITE, UDim2.fromScale(0.05, 0.16), UDim2.fromScale(0.9, 0.68))
	addStroke(l, INK, 2)
end

local function buildGrand(ctx: Ctx, model: Model)
	local sides = makeSides(ctx, model, { "Home", "Away", "EastEnd", "TunnelEnd" })
	local ground = newFolder(model, "Ground")
	local crowd = newFolder(model, "Crowd")
	local slots: { CrowdSlot } = {}

	-- Ground: a big plaza under everything, and turf out to the barrier.
	local outer = STAND_BACK + 60
	baseBox(
		ctx,
		ground,
		"Plaza",
		-(ctx.X0 + outer),
		ctx.X0 + outer,
		-1.2,
		-0.2,
		-(ctx.Z0 + outer),
		ctx.Z0 + outer,
		Color3.fromRGB(58, 60, 66),
		Enum.Material.Concrete
	)
	buildApron(ctx, ground, Color3.fromRGB(34, 104, 48), Enum.Material.Grass)

	for _, side in sides do
		local f = side.folder
		local h = side.half
		local isHomeish = side.name == "Home" or side.name == "EastEnd"
		local colors = if isHomeish then { ctx.home, ctx.away, ctx.home } else { ctx.away, ctx.home, ctx.away }
		local accent = if isHomeish then CYAN else GOLD
		local tier1 = if side.isEnd then END_TIER1 else SIDE_TIER1
		local aisleCount = if side.isEnd then 3 else 6

		-- Tier 1 (split around the tunnel), tiers 2 and 3.
		local lowSegments = if side.tunnel then { { -h, -TUNNEL_W / 2 }, { TUNNEL_W / 2, h } } else { { -h, h } }
		for _, seg in lowSegments do
			local lowAisles = aisleXs(seg[1], seg[2], if side.tunnel then 1 else aisleCount)
			buildRows(ctx, side, f, tier1, seg[1], seg[2], colors[1])
			buildAisles(ctx, side, f, tier1, lowAisles)
			addCrowdSlots(slots, side, tier1, seg[1], seg[2], 1.35, lowAisles)
		end
		local aisles = aisleXs(-h, h, aisleCount)
		buildRows(ctx, side, f, TIER2, -h, h, colors[2])
		buildAisles(ctx, side, f, TIER2, aisles)
		buildFasciaRail(ctx, side, f, TIER2, h)
		addCrowdSlots(slots, side, TIER2, -h, h, 1, aisles)
		buildRows(ctx, side, f, TIER3, -h, h, colors[3])
		buildAisles(ctx, side, f, TIER3, aisles)
		buildFasciaRail(ctx, side, f, TIER3, h)
		addCrowdSlots(slots, side, TIER3, -h, h, 0.45, aisles, UPPER_ROWS, true)

		-- Concrete core under tiers 2 and 3 (the concourse wall and the bowl's back).
		sideBox(ctx, side, f, "Core", -h, h, 0, TIER2.base, TIER2.d0, STAND_BACK, CORE, Enum.Material.Concrete)
		sideBox(
			ctx,
			side,
			f,
			"Core",
			-h,
			h,
			TIER2.base,
			TIER3.base,
			TIER2_BACK,
			STAND_BACK,
			CORE,
			Enum.Material.Concrete
		)

		-- Luxury boxes: dark glass, a glowing window strip and box dividers.
		sideBox(
			ctx,
			side,
			f,
			"SuiteGlass",
			-h,
			h,
			38.6,
			47.2,
			TIER2_BACK - 0.4,
			TIER2_BACK,
			Color3.fromRGB(18, 24, 38),
			Enum.Material.Glass
		)
		sideBox(
			ctx,
			side,
			f,
			"SuiteWindows",
			-h,
			h,
			40.2,
			45.6,
			TIER2_BACK - 0.6,
			TIER2_BACK - 0.4,
			Color3.fromRGB(255, 214, 150),
			Enum.Material.Neon
		)
		local dividers = if side.isEnd then 7 else 14
		for k = 1, dividers do
			local x = -h + k * (2 * h) / (dividers + 1)
			sideBox(
				ctx,
				side,
				f,
				"SuiteDivider",
				x - 0.45,
				x + 0.45,
				39.8,
				46,
				TIER2_BACK - 0.9,
				TIER2_BACK - 0.6,
				INK,
				Enum.Material.SmoothPlastic
			)
		end

		-- LED ribbon boards on the tier 2 and tier 3 fascias, in panels <= 100 studs.
		local pieces = math.max(1, math.ceil(2 * h / 100))
		local pieceLen = 2 * h / pieces
		for i = 0, pieces - 1 do
			local xa = -h + i * pieceLen
			local xb = xa + pieceLen
			local r2 = sideBox(
				ctx,
				side,
				f,
				"Ribbon",
				xa,
				xb,
				18.8,
				21.6,
				TIER2.d0 - 0.5,
				TIER2.d0,
				INK,
				Enum.Material.SmoothPlastic
			)
			if r2 then
				ribbonGui(
					r2,
					pieceLen,
					2.8,
					"LINEUP LAB   •   NEXT GAME   •   ",
					shade(colors[1], 0.2),
					shade(colors[2], 0.35)
				)
			end
			local r3 = sideBox(
				ctx,
				side,
				f,
				"Ribbon",
				xa,
				xb,
				47.6,
				50.2,
				TIER2_BACK - 0.5,
				TIER2_BACK,
				INK,
				Enum.Material.SmoothPlastic
			)
			if r3 then
				ribbonGui(
					r3,
					pieceLen,
					2.6,
					"LINEUP LAB   •   LET'S GO   •   ",
					shade(colors[2], 0.35),
					shade(colors[1], 0.2)
				)
			end
		end

		-- Exterior: ribs on the back wall and a Neon crown along the top.
		local ribs = if side.isEnd then 5 else 9
		local ribTop = if side.isEnd then TIER3_TOP + 1 else CANOPY_Y
		for k = 0, ribs - 1 do
			local x = -h + 2 + k * (2 * h - 4) / (ribs - 1)
			sideBox(
				ctx,
				side,
				f,
				"Rib",
				x - 1.5,
				x + 1.5,
				0,
				ribTop,
				STAND_BACK,
				STAND_BACK + 2,
				CONCRETE,
				Enum.Material.Concrete
			)
		end
		sideBox(
			ctx,
			side,
			f,
			"Crown",
			-h,
			h,
			TIER3_TOP,
			TIER3_TOP + 1,
			STAND_BACK - 0.6,
			STAND_BACK + 0.2,
			accent,
			Enum.Material.Neon
		)

		if not side.isEnd then
			-- Roof canopy over the upper tier, with a glowing front edge.
			sideBox(
				ctx,
				side,
				f,
				"Canopy",
				-h,
				h,
				CANOPY_Y,
				CANOPY_Y + 1.5,
				66,
				STAND_BACK + 2,
				Color3.fromRGB(46, 50, 60),
				Enum.Material.Metal
			)
			sideBox(
				ctx,
				side,
				f,
				"CanopyEdge",
				-h,
				h,
				CANOPY_Y - 0.3,
				CANOPY_Y + 1.8,
				65.4,
				66,
				accent,
				Enum.Material.Neon
			)

			-- Low padded barrier (collidable) with a Neon cap.
			sideBox(ctx, side, f, "Barrier", -(h - 1), h - 1, 0, 3.5, -1, 0, PAD, Enum.Material.SmoothPlastic, {
				collide = true,
			})
			sideBox(ctx, side, f, "BarrierCap", -(h - 1), h - 1, 3.5, 3.8, -1, 0, colors[1], Enum.Material.Neon)

			-- Field-level LED ad boards along the front of the barrier.
			local boards = 6
			local run = 2 * (h - 1) / boards
			for i = 0, boards - 1 do
				local xa = -(h - 1) + i * run + 0.4
				local xb = xa + run - 0.8
				local ad =
					sideBox(ctx, side, f, "AdBoard", xa, xb, 0.45, 3.05, -1.14, -1, INK, Enum.Material.SmoothPlastic)
				if ad then
					local slogan = AD_SLOGANS[(i + (if isHomeish then 0 else 3)) % #AD_SLOGANS + 1]
					adBoardGui(ad, xb - xa, slogan, shade(colors[1], 0.25), shade(colors[2], 0.45))
				end
			end

			-- Sideline team area: a mat, a bench and two coolers.
			local team = colors[1]
			local dIn, dOut = -(ctx.sideMargin - 3), -4
			sideBox(
				ctx,
				side,
				f,
				"TeamArea",
				-15 * ctx.yard,
				15 * ctx.yard,
				0,
				0.08,
				dIn,
				dOut,
				shade(team, 0.45),
				Enum.Material.SmoothPlastic
			)
			sideBox(
				ctx,
				side,
				f,
				"Bench",
				-12 * ctx.yard,
				12 * ctx.yard,
				0.08,
				1.6,
				-6.2,
				-4.6,
				PAD,
				Enum.Material.SmoothPlastic
			)
			sideBox(
				ctx,
				side,
				f,
				"BenchBack",
				-12 * ctx.yard,
				12 * ctx.yard,
				1.6,
				3.6,
				-4.6,
				-4.1,
				team,
				Enum.Material.SmoothPlastic
			)
			for _, cx in { -13.5 * ctx.yard, 13.5 * ctx.yard } do
				uprightCylinder(
					ctx,
					f,
					"Cooler",
					side.frame * CFrame.new(cx, 0.08, -8),
					2.4,
					2.2,
					team,
					Enum.Material.SmoothPlastic
				)
				uprightCylinder(
					ctx,
					f,
					"CoolerLid",
					side.frame * CFrame.new(cx, 2.48, -8),
					0.35,
					2.5,
					WHITE,
					Enum.Material.SmoothPlastic
				)
			end
			-- equipment trunks at each end of the team area, and the white
			-- coaching-box line along its front edge
			for _, tx in { -16.5 * ctx.yard, 16.5 * ctx.yard } do
				sideBox(
					ctx,
					side,
					f,
					"Trunk",
					tx - 2.2,
					tx + 2.2,
					0,
					2,
					-7.4,
					-5,
					shade(team, 0.55),
					Enum.Material.Fabric
				)
			end
			sideBox(
				ctx,
				side,
				f,
				"CoachLine",
				-15 * ctx.yard,
				15 * ctx.yard,
				0.08,
				0.12,
				dIn,
				dIn + 0.35,
				WHITE,
				Enum.Material.SmoothPlastic,
				{ shadow = false }
			)
		else
			-- End-zone banner walls (collidable) with Neon trim; the tunnel end
			-- leaves room for the arch.
			if side.tunnel then
				buildBannerWall(ctx, side, f, -h, -(TUNNEL_W / 2 + 1.6), colors[1])
				buildBannerWall(ctx, side, f, TUNNEL_W / 2 + 1.6, h, colors[1])
				buildTunnel(ctx, side, f, tier1)
			else
				buildBannerWall(ctx, side, f, -h, h, colors[1])
			end
			buildScoreboard(ctx, side, f, accent, colors[1], colors[2])
		end
	end

	buildLightTowers(ctx, model)
	buildGoalPosts(ctx, model)
	buildEndZoneMarks(ctx, model)
	buildGrandCrowd(ctx, crowd, slots)

	local tunnelSide = sides[4]
	local startCf = tunnelSide.frame * CFrame.new(0, WALKER_HEIGHT, 4)
	local backCf = tunnelSide.frame * CFrame.new(0, WALKER_HEIGHT, 28)
	addMarkers(ctx, model, startCf, backCf)

	-- Camera markers (see the header). The main scoreboard is the east end's,
	-- facing the tunnel; the crowd shot is from the home sideline.
	local b = ctx.base
	local east, home = sides[3], sides[1]
	addCameraMarkers(ctx, model, {
		{
			name = "CamAerial",
			from = b * CFrame.new(-(ctx.halfL + 10), math.max(145, ctx.X0 * 0.7), 0),
			at = b * CFrame.new(ctx.halfL * 0.3, 0, 0),
		},
		{
			name = "CamScoreboard",
			from = east.frame * CFrame.new(0, TIER3_TOP + 16, 34),
			at = east.frame * CFrame.new(0, TIER3_TOP + 20.4, 89),
		},
		{
			name = "CamCrowd",
			from = home.frame * CFrame.new(-20 * ctx.yard, 4, -8),
			at = home.frame * CFrame.new(-7 * ctx.yard, 30, 40),
		},
		{
			name = "CamTunnel",
			from = tunnelSide.frame * CFrame.new(1.5, 5.5, 13),
			at = tunnelSide.frame * CFrame.new(0, 4.5, -30),
		},
		{
			name = "CamEndZone",
			from = b * CFrame.new(ctx.halfL + 4, 3.5, 0),
			at = b * CFrame.new(0, 2.5, 0),
		},
	})
end

--------------------------------------------------------------------------------
-- LOT
--------------------------------------------------------------------------------

local GATE_W = 12
local LOT_CROWD = 140
local BLEACHER_ROWS = 5

local function buildCar(ctx: Ctx, parent: Instance, cf: CFrame, color: Color3)
	local f = newFolder(parent, "Car")
	newPart(ctx, f, "Body", Vector3.new(6, 2.6, 13), cf * CFrame.new(0, 2.2, 0), color, Enum.Material.SmoothPlastic)
	newPart(
		ctx,
		f,
		"Cabin",
		Vector3.new(5.4, 2.2, 7),
		cf * CFrame.new(0, 4.6, 0.8),
		Color3.fromRGB(24, 28, 36),
		Enum.Material.Glass
	)
	-- a painted roof over the glass cabin, so it reads as windows
	newPart(
		ctx,
		f,
		"Roof",
		Vector3.new(5.6, 0.3, 6.4),
		cf * CFrame.new(0, 5.85, 0.9),
		color,
		Enum.Material.SmoothPlastic
	)
	for _, wx in { -3.1, 3.1 } do
		for _, wz in { -4.2, 4.2 } do
			newPart(
				ctx,
				f,
				"Wheel",
				Vector3.new(1.2, 2.6, 2.6),
				cf * CFrame.new(wx, 1.3, wz),
				Color3.fromRGB(20, 20, 22),
				Enum.Material.SmoothPlastic,
				{ shape = Enum.PartType.Cylinder }
			)
			newPart(
				ctx,
				f,
				"Hubcap",
				Vector3.new(1.3, 1.4, 1.4),
				cf * CFrame.new(wx, 1.3, wz),
				Color3.fromRGB(190, 194, 202),
				Enum.Material.Metal,
				{ shape = Enum.PartType.Cylinder, shadow = false }
			)
		end
	end
	local trimColor = Color3.fromRGB(44, 46, 52)
	for _, bz in { -6.65, 6.65 } do
		newPart(
			ctx,
			f,
			"Bumper",
			Vector3.new(6.2, 0.7, 0.5),
			cf * CFrame.new(0, 1.5, bz),
			trimColor,
			Enum.Material.SmoothPlastic
		)
	end
	for _, hx in { -2.1, 2.1 } do
		newPart(
			ctx,
			f,
			"Headlight",
			Vector3.new(1.3, 0.6, 0.2),
			cf * CFrame.new(hx, 2.6, -6.55),
			WARM_LIGHT,
			Enum.Material.Neon
		)
		newPart(
			ctx,
			f,
			"TailLight",
			Vector3.new(1.1, 0.5, 0.2),
			cf * CFrame.new(hx, 2.8, 6.55),
			Color3.fromRGB(230, 30, 40),
			Enum.Material.Neon
		)
	end
end

local function buildFoodTruck(ctx: Ctx, parent: Instance, cf: CFrame)
	local f = newFolder(parent, "FoodTruck")
	local body = Color3.fromRGB(240, 240, 236)
	newPart(ctx, f, "Body", Vector3.new(18, 8.6, 8), cf * CFrame.new(-2, 5.6, 0), body, Enum.Material.SmoothPlastic)
	newPart(ctx, f, "Cab", Vector3.new(6, 5.6, 7.6), cf * CFrame.new(10, 4.1, 0), PINK, Enum.Material.SmoothPlastic)
	local window = newPart(
		ctx,
		f,
		"Window",
		Vector3.new(10, 3.2, 0.2),
		cf * CFrame.new(-3, 6.4, -4.05),
		Color3.fromRGB(255, 200, 120),
		Enum.Material.Neon
	)
	addPointLight(window, Color3.fromRGB(255, 200, 140), 14, 1)
	newPart(
		ctx,
		f,
		"Awning",
		Vector3.new(12, 0.3, 3),
		cf * CFrame.new(-3, 8.7, -5.3) * CFrame.Angles(math.rad(-14), 0, 0),
		CYAN,
		Enum.Material.Fabric
	)
	local sign = newPart(
		ctx,
		f,
		"Sign",
		Vector3.new(14, 2.8, 0.5),
		cf * CFrame.new(-2, 11.3, -1),
		INK,
		Enum.Material.SmoothPlastic
	)
	local gui = addSurfaceGui(sign, 40)
	local l = addLabel(gui, "Title", "TOUCHDOWN TACOS", GOLD, UDim2.fromScale(0.04, 0.08), UDim2.fromScale(0.92, 0.84))
	l.Font = Enum.Font.PermanentMarker

	-- The serving side faces the field (-Z): a counter under the window, white
	-- stripes on the awning and a menu board beside it.
	newPart(ctx, f, "Counter", Vector3.new(10.4, 0.3, 1.2), cf * CFrame.new(-3, 4.65, -4.6), STEEL, Enum.Material.Metal)
	for _, ax in { -6.5, -3, 0.5 } do
		newPart(
			ctx,
			f,
			"AwningStripe",
			Vector3.new(1.4, 0.04, 3),
			cf * CFrame.new(-3, 8.7, -5.3) * CFrame.Angles(math.rad(-14), 0, 0) * CFrame.new(ax + 3, 0.17, 0),
			WHITE,
			Enum.Material.Fabric,
			{ shadow = false }
		)
	end
	local menu = newPart(
		ctx,
		f,
		"MenuBoard",
		Vector3.new(4, 4.4, 0.2),
		cf * CFrame.new(4.6, 6.4, -4.12),
		INK,
		Enum.Material.SmoothPlastic,
		{ shadow = false }
	)
	local menuGui = addSurfaceGui(menu, 50)
	menuGui.LightInfluence = 0.3
	local board = addFrame(menuGui, "Menu", Color3.fromRGB(26, 30, 40), UDim2.new(), FULL)
	local head = addLabel(board, "Head", "MENU", GOLD, UDim2.fromScale(0.08, 0.04), UDim2.fromScale(0.84, 0.18))
	head.Font = Enum.Font.PermanentMarker
	for i, line in { "TACOS  3", "NACHOS  4", "LAB FRIES  3", "SODA  1" } do
		local item =
			addLabel(board, "Item", line, WHITE, UDim2.fromScale(0.08, 0.06 + i * 0.19), UDim2.fromScale(0.84, 0.15))
		item.Font = Enum.Font.PermanentMarker
		item.TextXAlignment = Enum.TextXAlignment.Left
	end
	-- cab glass, a roof vent and a warm light spilling out of the window
	local glass = Color3.fromRGB(24, 28, 36)
	newPart(
		ctx,
		f,
		"Windshield",
		Vector3.new(0.1, 2.4, 6.4),
		cf * CFrame.new(13.02, 5.4, 0),
		glass,
		Enum.Material.Glass
	)
	for _, wz in { -3.82, 3.82 } do
		newPart(
			ctx,
			f,
			"CabWindow",
			Vector3.new(3.2, 2, 0.1),
			cf * CFrame.new(10.4, 5.4, wz),
			glass,
			Enum.Material.Glass
		)
	end
	newPart(ctx, f, "Vent", Vector3.new(2.4, 0.9, 2.4), cf * CFrame.new(-7, 10.35, 1.6), STEEL, Enum.Material.Metal)
	for _, wx in { -8, 9 } do
		for _, wz in { -3.6, 3.6 } do
			newPart(
				ctx,
				f,
				"Wheel",
				Vector3.new(1.2, 2.8, 2.8),
				cf * CFrame.new(wx, 1.4, wz) * CFrame.Angles(0, math.pi / 2, 0),
				Color3.fromRGB(20, 20, 22),
				Enum.Material.SmoothPlastic,
				{ shape = Enum.PartType.Cylinder }
			)
		end
	end
end

local function buildCone(ctx: Ctx, parent: Instance, bottom: CFrame)
	local orange = Color3.fromRGB(255, 110, 20)
	newPart(
		ctx,
		parent,
		"ConeBase",
		Vector3.new(1.8, 0.25, 1.8),
		bottom * CFrame.new(0, 0.125, 0),
		orange,
		Enum.Material.SmoothPlastic
	)
	uprightCylinder(
		ctx,
		parent,
		"Cone",
		bottom * CFrame.new(0, 0.25, 0),
		1.5,
		1.25,
		orange,
		Enum.Material.SmoothPlastic
	)
	uprightCylinder(
		ctx,
		parent,
		"ConeTip",
		bottom * CFrame.new(0, 1.75, 0),
		0.9,
		0.7,
		WHITE,
		Enum.Material.SmoothPlastic
	)
end

-- A string of bulbs from a to b (world points), sagging in the middle.
local function buildStrand(ctx: Ctx, parent: Instance, a: Vector3, b: Vector3, bulbs: number, lightOn: boolean)
	local sag = 2.2
	local mid = (a + b) / 2 - Vector3.new(0, sag, 0)
	local wire = Color3.fromRGB(28, 28, 32)
	for _, pair in { { a, mid }, { mid, b } } do
		local p, q = pair[1], pair[2]
		local len = (q - p).Magnitude
		newPart(
			ctx,
			parent,
			"Wire",
			Vector3.new(0.12, 0.12, len),
			CFrame.lookAt((p + q) / 2, q),
			wire,
			Enum.Material.SmoothPlastic,
			{ shadow = false }
		)
	end
	local colors = { Color3.fromRGB(255, 226, 170), Color3.fromRGB(255, 170, 60), Color3.fromRGB(255, 226, 170), PINK }
	for k = 1, bulbs do
		local t = k / (bulbs + 1)
		local along = a:Lerp(b, t)
		local pos = along - Vector3.new(0, sag * 4 * t * (1 - t) + 0.45, 0)
		local color = colors[(k - 1) % #colors + 1]
		local bulb = newPart(
			ctx,
			parent,
			"Bulb",
			Vector3.new(0.8, 0.8, 0.8),
			CFrame.new(pos),
			color,
			Enum.Material.Neon,
			{ shape = Enum.PartType.Ball }
		)
		if lightOn and k == math.ceil(bulbs / 2) then
			addPointLight(bulb, Color3.fromRGB(255, 214, 160), 18, 1.4)
		end
	end
end

local function buildLot(ctx: Ctx, model: Model)
	local sides = makeSides(ctx, model, { "Home", "Away", "EastEnd", "GateEnd" })
	local ground = newFolder(model, "Ground")
	local props = newFolder(model, "Props")
	local crowd = newFolder(model, "Crowd")
	local lights = newFolder(model, "StringLights")
	local rng = ctx.rng
	local _, bright = crowdPalettes(ctx)

	baseBox(
		ctx,
		ground,
		"Lot",
		-(ctx.X0 + 70),
		ctx.X0 + 70,
		-1.2,
		-0.2,
		-(ctx.Z0 + 60),
		ctx.Z0 + 60,
		Color3.fromRGB(46, 46, 50),
		Enum.Material.Asphalt
	)
	buildApron(ctx, ground, Color3.fromRGB(64, 64, 68), Enum.Material.Asphalt)

	local hg = GATE_W / 2
	for _, side in sides do
		local f = side.folder
		local h = side.half
		local segments = if side.tunnel then { { -h, -hg }, { hg, h } } else { { -h, h } }
		local inset = if side.isEnd then 0 else 0.9 -- long sides stop short of the corners

		-- Jersey barrier (collidable), chain-link panel and top rail.
		for _, seg in segments do
			local xa = if seg[1] == -h then -h + inset else seg[1]
			local xb = if seg[2] == h then h - inset else seg[2]
			sideBox(
				ctx,
				side,
				f,
				"Barrier",
				xa,
				xb,
				0,
				2.2,
				-0.9,
				0,
				CONCRETE,
				Enum.Material.Concrete,
				{ collide = true }
			)
			sideBox(
				ctx,
				side,
				f,
				"ChainLink",
				xa,
				xb,
				2.2,
				8.4,
				-0.5,
				-0.4,
				Color3.fromRGB(170, 176, 184),
				Enum.Material.Metal,
				{
					transparency = 0.72,
					shadow = false,
				}
			)
			sideBox(
				ctx,
				side,
				f,
				"Rail",
				xa,
				xb,
				8.4,
				8.7,
				-0.6,
				-0.3,
				Color3.fromRGB(150, 156, 164),
				Enum.Material.Metal
			)
		end

		-- Fence posts, each with a round cap.
		local postXs: { number } = {}
		if side.isEnd then
			for i = 1, 5 do
				local x = -h + i * (2 * h) / 6
				if not (side.tunnel and math.abs(x) < hg + 1) then
					table.insert(postXs, x)
				end
			end
		else
			for i = 0, 14 do
				table.insert(postXs, math.clamp(-h + i * (2 * h) / 14, -h + 0.45, h - 0.45))
			end
		end
		for _, x in postXs do
			sideBox(ctx, side, f, "Post", x - 0.22, x + 0.22, 0, 9, -0.7, -0.25, STEEL, Enum.Material.Metal)
			newPart(
				ctx,
				f,
				"PostCap",
				Vector3.new(0.6, 0.6, 0.6),
				side.frame * CFrame.new(x, 9.1, -0.475),
				Color3.fromRGB(150, 156, 164),
				Enum.Material.Metal,
				{ shape = Enum.PartType.Ball, shadow = false }
			)
		end

		if not side.isEnd then
			-- Aluminium bleachers: three units of five rows.
			local span = math.min(2 * h * 0.82, 2 * h - 30)
			local unitLen = (span - 12) / 3
			local slotsByUnit: { { CrowdSlot } } = {}
			for u = -1, 1 do
				local ux = u * (unitLen + 6)
				local xa, xb = ux - unitLen / 2, ux + unitLen / 2
				local unitSlots: { CrowdSlot } = {}
				for r = 1, BLEACHER_ROWS do
					local nose = 2 + (r - 1) * 3
					local seatTop = 1 + r * 1.6
					sideBox(
						ctx,
						side,
						f,
						"Footboard",
						xa,
						xb,
						seatTop - 1.9,
						seatTop - 1.6,
						nose,
						nose + 1.5,
						Color3.fromRGB(176, 180, 188),
						Enum.Material.DiamondPlate
					)
					sideBox(
						ctx,
						side,
						f,
						"Seat",
						xa,
						xb,
						seatTop - 0.35,
						seatTop,
						nose + 1.5,
						nose + 2.9,
						Color3.fromRGB(206, 210, 218),
						Enum.Material.Metal
					)
					table.insert(unitSlots, { side = side, xa = xa, xb = xb, top = seatTop, nose = nose, weight = 1 })
				end
				for _, fx in { xa + 1, ux, xb - 1 } do
					sideSlant(ctx, side, f, "Stringer", fx, 0.4, 0.6, 0, 1.5, 9, 17.4, STEEL, Enum.Material.Metal)
					sideBox(ctx, side, f, "BackPost", fx - 0.2, fx + 0.2, 0, 11.6, 17, 17.4, STEEL, Enum.Material.Metal)
				end
				sideBox(ctx, side, f, "BackRail", xa, xb, 11.2, 11.6, 17, 17.4, STEEL, Enum.Material.Metal)
				table.insert(slotsByUnit, unitSlots)
			end

			-- A hand-painted banner along the front of the middle unit.
			local banner = sideBox(ctx, side, f, "Banner", -14, 14, 0.2, 2.4, 1.2, 1.4, WHITE, Enum.Material.Fabric)
			if banner then
				local gui = addSurfaceGui(banner, 30)
				local l = addLabel(
					gui,
					"Title",
					if side.name == "Home" then "LET'S GOOO!" else "WE RUN THIS LOT",
					if side.name == "Home" then ctx.home else Color3.fromRGB(230, 60, 80),
					UDim2.fromScale(0.03, 0.05),
					UDim2.fromScale(0.94, 0.9)
				)
				l.Font = Enum.Font.PermanentMarker
			end

			-- A rowdy crowd: more in the middle, some standing on the footboards.
			for u, unitSlots in slotsByUnit do
				local share = if u == 2 then 0.42 else 0.29
				local fans = math.floor(LOT_CROWD / 2 * share + 0.5)
				for _ = 1, fans do
					local s = unitSlots[rng:NextInteger(1, #unitSlots)]
					local mid, halfLen = (s.xa + s.xb) / 2, (s.xb - s.xa) / 2
					local x = mid + (rng:NextNumber() + rng:NextNumber() - 1) * (halfLen - 1)
					local w = rng:NextNumber(1.3, 2)
					local color = pick(rng, bright)
					if rng:NextNumber() < 0.32 then
						local foot = s.top - 1.6
						local head = foot + rng:NextNumber(4.2, 5)
						sideBox(
							ctx,
							side,
							crowd,
							"Fan",
							x - w / 2,
							x + w / 2,
							foot,
							head,
							s.nose + 0.2,
							s.nose + 1.4,
							color,
							Enum.Material.SmoothPlastic,
							{ shadow = false }
						)
						-- one in four standing fans has both arms up
						if rng:NextNumber() < 0.25 then
							for _, ax in { x - w / 2 + 0.05, x + w / 2 - 0.4 } do
								sideBox(
									ctx,
									side,
									crowd,
									"Arm",
									ax,
									ax + 0.35,
									head - 0.6,
									head + 1.3,
									s.nose + 0.6,
									s.nose + 0.95,
									color,
									Enum.Material.SmoothPlastic,
									{ shadow = false }
								)
							end
						end
					else
						sideBox(
							ctx,
							side,
							crowd,
							"Fan",
							x - w / 2,
							x + w / 2,
							s.top - 0.3,
							s.top + rng:NextNumber(2.4, 3),
							s.nose + 1.6,
							s.nose + 2.8,
							color,
							Enum.Material.SmoothPlastic,
							{ shadow = false }
						)
					end
				end
			end

			-- String lights zig-zagging between the fence and poles behind the bleachers.
			local H = h * 0.85
			local points: { Vector3 } = {}
			for i = 0, 6 do
				local x = -H + i * (2 * H) / 6
				local onFence = i % 2 == 0
				local d = if onFence then -1.4 else 19.6
				local top = if onFence then 14 else 16
				sideBox(
					ctx,
					side,
					lights,
					"Pole",
					x - 0.3,
					x + 0.3,
					0,
					top,
					d - 0.3,
					d + 0.3,
					Color3.fromRGB(110, 84, 60),
					Enum.Material.Wood
				)
				table.insert(points, (side.frame * CFrame.new(x, top - 0.3, d)).Position)
			end
			for i = 1, #points - 1 do
				buildStrand(ctx, lights, points[i], points[i + 1], 7, i ~= 2 and i ~= 5)
			end

			-- Folding bench inside the fence.
			local bd = -ctx.sideMargin * 0.55
			sideBox(
				ctx,
				side,
				f,
				"Bench",
				-8 * ctx.yard,
				8 * ctx.yard,
				0,
				1.6,
				bd - 0.8,
				bd + 0.8,
				Color3.fromRGB(150, 110, 70),
				Enum.Material.WoodPlanks
			)
		elseif side.tunnel then
			-- The gate the teams walk out through, flanked by parked cars.
			sideBox(ctx, side, f, "GatePost", -hg - 0.8, -hg, 0, 12.4, -0.9, 0, STEEL, Enum.Material.Metal)
			sideBox(ctx, side, f, "GatePost", hg, hg + 0.8, 0, 12.4, -0.9, 0, STEEL, Enum.Material.Metal)
			sideBox(ctx, side, f, "GateGlow", -hg - 0.8, hg + 0.8, 9, 9.4, -1.2, -0.9, PINK, Enum.Material.Neon)
			local sign = sideBox(
				ctx,
				side,
				f,
				"GateSign",
				-hg - 0.8,
				hg + 0.8,
				9.4,
				12.4,
				-1.2,
				-0.9,
				Color3.fromRGB(196, 160, 110),
				Enum.Material.WoodPlanks
			)
			if sign then
				local gui = addSurfaceGui(sign, 40)
				local l =
					addLabel(gui, "Title", "THE LOT", INK, UDim2.fromScale(0.05, 0.08), UDim2.fromScale(0.9, 0.84))
				l.Font = Enum.Font.PermanentMarker
			end
			for _, sx in { -1, 1 } do
				for k = 0, 2 do
					local x = sx * (hg + 3 + k * 8)
					sideBox(
						ctx,
						side,
						ground,
						"Stripe",
						x - 0.25,
						x + 0.25,
						-0.2,
						-0.14,
						4,
						18,
						WHITE,
						Enum.Material.SmoothPlastic,
						{ shadow = false }
					)
				end
			end
			buildCar(
				ctx,
				props,
				side.frame * CFrame.new(-(hg + 7), -0.2, 11) * CFrame.Angles(0, math.rad(4), 0),
				Color3.fromRGB(220, 50, 60)
			)
			buildCar(
				ctx,
				props,
				side.frame * CFrame.new(hg + 7, -0.2, 11) * CFrame.Angles(0, math.rad(-5), 0),
				Color3.fromRGB(40, 190, 200)
			)
			buildCar(
				ctx,
				props,
				side.frame * CFrame.new(-(hg + 15), -0.2, 11.4) * CFrame.Angles(0, math.rad(-3), 0),
				Color3.fromRGB(226, 228, 232)
			)
			buildCar(
				ctx,
				props,
				side.frame * CFrame.new(hg + 15, -0.2, 10.6) * CFrame.Angles(0, math.rad(2), 0),
				Color3.fromRGB(92, 52, 150)
			)
			-- Hand-painted banners zip-tied to the fence either side of the gate.
			for _, spec in
				{
					{ xa = -h + 10, xb = -hg - 6, text = "BRING YOUR PLAYBOOK" },
					{ xa = hg + 6, xb = h - 10, text = "WINNER STAYS ON" },
				}
			do
				local fenceBanner = sideBox(
					ctx,
					side,
					f,
					"FenceBanner",
					spec.xa,
					spec.xb,
					2.8,
					7.6,
					-0.8,
					-0.73,
					Color3.fromRGB(236, 232, 220),
					Enum.Material.Fabric,
					{ shadow = false }
				)
				if fenceBanner then
					local bannerGui = addSurfaceGui(fenceBanner, ppsFor(spec.xb - spec.xa, 24))
					bannerGui.LightInfluence = 0.5
					local paint = addLabel(
						bannerGui,
						"Paint",
						spec.text,
						if spec.xa < 0 then ctx.home else Color3.fromRGB(230, 60, 80),
						UDim2.fromScale(0.03, 0.1),
						UDim2.fromScale(0.94, 0.8)
					)
					paint.Font = Enum.Font.PermanentMarker
					addStroke(paint, BLACK, 2)
				end
			end
		else
			-- Hand-flip scoreboard, food truck and a graffiti container.
			local sf = newFolder(f, "Scoreboard")
			local wood = Color3.fromRGB(120, 88, 60)
			sideBox(ctx, side, sf, "Post", -8, -7.2, 0, 15, 6, 6.8, wood, Enum.Material.Wood)
			sideBox(ctx, side, sf, "Post", 7.2, 8, 0, 15, 6, 6.8, wood, Enum.Material.Wood)
			sideBox(ctx, side, sf, "Roof", -9.6, 9.6, 15, 15.6, 4.8, 6.8, wood, Enum.Material.WoodPlanks)
			sideBox(ctx, side, sf, "Brace", -7.2, 7.2, 2.6, 3.1, 6, 6.8, wood, Enum.Material.Wood)
			local frameWood = Color3.fromRGB(96, 70, 48)
			sideBox(ctx, side, sf, "Frame", -9.3, 9.3, 14.7, 15, 5, 5.2, frameWood, Enum.Material.Wood)
			sideBox(ctx, side, sf, "Frame", -9.3, 9.3, 6, 6.3, 5, 5.2, frameWood, Enum.Material.Wood)
			sideBox(ctx, side, sf, "Frame", -9.3, -9, 6, 15, 5, 5.2, frameWood, Enum.Material.Wood)
			sideBox(ctx, side, sf, "Frame", 9, 9.3, 6, 15, 5, 5.2, frameWood, Enum.Material.Wood)
			local header = sideBox(
				ctx,
				side,
				sf,
				"Header",
				-7,
				7,
				15.6,
				18,
				5.4,
				5.8,
				Color3.fromRGB(196, 160, 110),
				Enum.Material.WoodPlanks
			)
			if header then
				local headerGui = addSurfaceGui(header, 40)
				headerGui.LightInfluence = 0.6
				local title = addLabel(
					headerGui,
					"Title",
					"LOT SCRIMMAGE",
					INK,
					UDim2.fromScale(0.05, 0.1),
					UDim2.fromScale(0.9, 0.8)
				)
				title.Font = Enum.Font.PermanentMarker
			end
			local board = sideBox(
				ctx,
				side,
				sf,
				"Board",
				-9,
				9,
				6,
				15,
				5.2,
				6,
				Color3.fromRGB(28, 74, 52),
				Enum.Material.WoodPlanks
			)
			if board then
				local gui = addSurfaceGui(board, 40)
				gui.LightInfluence = 0.6
				local green = addFrame(gui, "Board", Color3.fromRGB(28, 74, 52), UDim2.new(), FULL)
				addLabel(green, "HomeTitle", "HOME", WHITE, UDim2.fromScale(0.06, 0.06), UDim2.fromScale(0.38, 0.2))
				addLabel(green, "AwayTitle", "AWAY", WHITE, UDim2.fromScale(0.56, 0.06), UDim2.fromScale(0.38, 0.2))
				for i, name in { "HomeScore", "AwayScore" } do
					local card = addFrame(
						green,
						name .. "Card",
						WHITE,
						UDim2.fromScale(if i == 1 then 0.1 else 0.6, 0.3),
						UDim2.fromScale(0.3, 0.46)
					)
					addFrame(
						card,
						"Hinge",
						Color3.fromRGB(60, 60, 60),
						UDim2.fromScale(0, 0.49),
						UDim2.fromScale(1, 0.02)
					)
					addLabel(card, name, "0", INK, UDim2.fromScale(0.05, 0.05), UDim2.fromScale(0.9, 0.9))
				end
				addLabel(green, "Quarter", "QTR 1", GOLD, UDim2.fromScale(0.04, 0.8), UDim2.fromScale(0.28, 0.16))
				-- a chalk slate for StadiumBuilder.setMessage
				local slate = addFrame(
					green,
					"Slate",
					Color3.fromRGB(20, 52, 38),
					UDim2.fromScale(0.36, 0.78),
					UDim2.fromScale(0.6, 0.17)
				)
				local chalk =
					addLabel(slate, "Message", "", WHITE, UDim2.fromScale(0.04, 0.08), UDim2.fromScale(0.92, 0.84))
				chalk.Font = Enum.Font.PermanentMarker
			end
			buildFoodTruck(ctx, props, side.frame * CFrame.new(h * 0.5, -0.2, 16))
			local cx = -h * 0.5
			local container = sideBox(
				ctx,
				side,
				props,
				"Container",
				cx - 12,
				cx + 12,
				-0.2,
				8.8,
				12,
				20,
				Color3.fromRGB(34, 120, 128),
				Enum.Material.CorrodedMetal
			)
			if container then
				local gui = addSurfaceGui(container, 40)
				gui.LightInfluence = 0.4
				local l = addLabel(
					gui,
					"Graffiti",
					"LINEUP LAB · THE LOT",
					WHITE,
					UDim2.fromScale(0.03, 0.14),
					UDim2.fromScale(0.94, 0.6)
				)
				l.Font = Enum.Font.PermanentMarker
				l.Rotation = -4
				addGradient(l, PINK, Color3.fromRGB(255, 200, 40), 0)
				addStroke(l, BLACK, 5)
				local tag = addLabel(
					gui,
					"Tag",
					"EST. 2026  ·  NO REFS",
					CYAN,
					UDim2.fromScale(0.5, 0.74),
					UDim2.fromScale(0.44, 0.18)
				)
				tag.Font = Enum.Font.PermanentMarker
				tag.Rotation = 3
				addStroke(tag, BLACK, 3)
			end
		end
	end

	-- Cones near the end zones (two of them line the walk-out path), at
	-- midfield and on the goal lines just off the sidelines.
	local b = ctx.base
	local ex = ctx.halfL + ctx.endMargin * 0.5
	local sz = ctx.halfW + 2.2
	local goal = ctx.halfL - ctx.endZone
	for _, spot in
		{
			{ -ex, 6 },
			{ -ex, -6 },
			{ -ex, ctx.halfW * 0.75 },
			{ -ex, -ctx.halfW * 0.75 },
			{ ex, ctx.halfW * 0.75 },
			{ ex, -ctx.halfW * 0.75 },
			{ 0, sz },
			{ 0, -sz },
			{ -goal, sz },
			{ goal, -sz },
		}
	do
		buildCone(ctx, props, b * CFrame.new(spot[1], 0, spot[2]))
	end

	local gateSide = sides[4]
	local startCf = gateSide.frame * CFrame.new(0, WALKER_HEIGHT, 3)
	local backCf = gateSide.frame * CFrame.new(0, WALKER_HEIGHT, 16)
	addMarkers(ctx, model, startCf, backCf)

	-- Camera markers (see the header): the scoreboard is the east end's
	-- hand-flip board, the crowd shot is from the home sideline.
	local east, home = sides[3], sides[1]
	addCameraMarkers(ctx, model, {
		{
			name = "CamAerial",
			from = b * CFrame.new(-(ctx.halfL + 10), 90, 0),
			at = b * CFrame.new(ctx.halfL * 0.25, 0, 0),
		},
		{
			name = "CamScoreboard",
			from = east.frame * CFrame.new(0, 8, -22),
			at = east.frame * CFrame.new(0, 10.5, 5.2),
		},
		{
			name = "CamCrowd",
			from = home.frame * CFrame.new(-13 * ctx.yard, 3, -4.5),
			at = home.frame * CFrame.new(-2 * ctx.yard, 8, 12),
		},
		{
			name = "CamTunnel",
			from = gateSide.frame * CFrame.new(1.2, 5.5, 12),
			at = gateSide.frame * CFrame.new(0, 4.5, -30),
		},
		{
			name = "CamEndZone",
			from = b * CFrame.new(ctx.halfL + 4, 3.5, 0),
			at = b * CFrame.new(0, 2.5, 0),
		},
	})
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

-- The Lot's own field (or something inside it): never the main field.
local function isLotField(inst: Instance): boolean
	local node: Instance? = inst
	while node and node ~= Workspace do
		if node.Name == LOT_FIELD_NAME or node:GetAttribute("LineupLabLotField") == true then
			return true
		end
		node = node.Parent
	end
	return false
end

-- The existing field: a BasePart with attribute LineupLabField = true, else the
-- largest part named Field, FootballField or Pitch, else nil.
function StadiumBuilder.findField(): BasePart?
	local best: BasePart? = nil
	local bestArea = -1
	for _, inst in Workspace:GetDescendants() do
		-- never pick the Lot's copy of the field (or anything inside it)
		if inst:IsA("BasePart") and not isLotField(inst) then
			if inst:GetAttribute("LineupLabField") == true then
				return inst
			end
			if FIELD_NAMES[inst.Name] then
				local s = inst.Size
				local dims = { s.X, s.Y, s.Z }
				table.sort(dims)
				local area = dims[2] * dims[3]
				if area > bestArea then
					best = inst
					bestArea = area
				end
			end
		end
	end
	return best
end

-- Builds the stadium of `style` around `field`, replacing any previous one.
-- Yields: parts are made in batches across frames (see PARTS_PER_FRAME).
-- The old stadium stays up until the new one is ready.
function StadiumBuilder.build(field: BasePart, style: Style, options: BuildOptions?): Model
	assert(typeof(field) == "Instance" and field:IsA("BasePart"), "StadiumBuilder.build needs the field part")
	assert(style == "Grand" or style == "Lot", 'style must be "Grand" or "Lot"')

	local size = field.Size
	local length = math.max(size.X, size.Z)
	local width = math.min(size.X, size.Z)
	local ctx = if style == "Grand"
		then makeCtx(field, math.max(16, width * 0.12), math.max(14, length * 0.05), options, 2026)
		else makeCtx(field, math.max(10, width * 0.08), math.max(10, length * 0.04), options, 77)

	local modelName = MODEL_NAMES[style]
	local model = Instance.new("Model")
	model.Name = modelName
	model:SetAttribute("Style", style)
	model:SetAttribute("FieldLength", length)
	model:SetAttribute("FieldWidth", width)
	model:SetAttribute("StudsPerYard", ctx.yard)

	if style == "Grand" then
		buildGrand(ctx, model)
	else
		buildLot(ctx, model)
	end

	model:SetAttribute("PartCount", ctx.count)
	local start = model:FindFirstChild("WalkOutStart")
	if start and start:IsA("BasePart") then
		model.PrimaryPart = start
	end
	for _, child in Workspace:GetChildren() do
		if child.Name == modelName then
			child:Destroy()
		end
	end
	model.Parent = Workspace
	return model
end

-- The name of the model build() makes for `style`.
function StadiumBuilder.modelName(style: Style): string
	return MODEL_NAMES[style]
end

-- The field the Lot is built around. Uses a part with attribute
-- LineupLabLotField = true if there is one; otherwise copies the main field
-- (its look, not its scripts) far enough to one side that the two stadiums
-- never overlap, and reuses that copy from then on.
function StadiumBuilder.findLotField(mainField: BasePart): BasePart
	for _, inst in Workspace:GetDescendants() do
		if inst:IsA("BasePart") and inst:GetAttribute("LineupLabLotField") == true then
			return inst
		end
	end

	local size = mainField.Size
	local length = math.max(size.X, size.Z)
	local width = math.min(size.X, size.Z)
	-- along the field's width, past the Grand bowl, its light towers and the
	-- Lot's own bleachers and car park
	local offset = (length + width) * 1.5
	local across = if size.Z > size.X then Vector3.xAxis else Vector3.zAxis
	local cf = mainField.CFrame * CFrame.new(across * offset)

	local copy: BasePart
	local okClone, cloned = pcall(function()
		return mainField:Clone()
	end)
	if okClone and cloned then
		copy = cloned
		for _, inst in copy:GetDescendants() do
			if inst:IsA("LuaSourceContainer") then
				inst:Destroy()
			end
		end
	else
		-- the field isn't Archivable: make a plain part that looks the same
		local part = Instance.new("Part")
		part.Size = size
		part.Color = mainField.Color
		part.Material = mainField.Material
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		copy = part
	end
	copy.Name = LOT_FIELD_NAME
	copy:SetAttribute("LineupLabField", nil)
	copy:SetAttribute("LineupLabLotField", true)
	copy.Anchored = true
	copy.CFrame = cf
	copy.Parent = Workspace
	return copy
end

-- Updates every scoreboard in a built stadium.
function StadiumBuilder.setScore(stadium: Model, home: number, away: number)
	stadium:SetAttribute("HomeScore", home)
	stadium:SetAttribute("AwayScore", away)
	for _, inst in stadium:GetDescendants() do
		if inst:IsA("TextLabel") then
			if inst.Name == "ScoreLine" then
				inst.Text = string.format("HOME %d - %d AWAY", home, away)
			elseif inst.Name == "HomeScore" then
				inst.Text = tostring(home)
			elseif inst.Name == "AwayScore" then
				inst.Text = tostring(away)
			end
		end
	end
end

-- Shows a message such as "WELCOME, ROOKIE" on the big scoreboards (the
-- TextLabel "ScoreLine"; on the Lot, the chalk slate under the scores).
-- An empty string puts the score back. The next setScore replaces it too.
function StadiumBuilder.setMessage(stadium: Model, text: string)
	if text == "" then
		local home = stadium:GetAttribute("HomeScore")
		local away = stadium:GetAttribute("AwayScore")
		StadiumBuilder.setScore(
			stadium,
			if typeof(home) == "number" then home else 0,
			if typeof(away) == "number" then away else 0
		)
		for _, inst in stadium:GetDescendants() do
			if inst:IsA("TextLabel") and inst.Name == "Message" then
				inst.Text = ""
			end
		end
		return
	end
	local shown = false
	for _, inst in stadium:GetDescendants() do
		if inst:IsA("TextLabel") and inst.Name == "ScoreLine" then
			inst.Text = text
			shown = true
		end
	end
	if shown then
		return
	end
	for _, inst in stadium:GetDescendants() do
		if inst:IsA("TextLabel") and inst.Name == "Message" then
			inst.Text = text
		end
	end
end

type AtmosphereState = {
	Density: number,
	Offset: number,
	Color: Color3,
	Decay: Color3,
	Glare: number,
	Haze: number,
}

-- Night (Grand) or dusk (Lot) lighting. Returns a function that puts the
-- previous lighting back. build() never calls this.
function StadiumBuilder.applyNightLighting(style: Style): () -> ()
	local saved = {
		ClockTime = Lighting.ClockTime,
		Ambient = Lighting.Ambient,
		OutdoorAmbient = Lighting.OutdoorAmbient,
		Brightness = Lighting.Brightness,
	}
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere") :: Atmosphere?
	local created = false
	local savedAtmosphere: AtmosphereState? = nil
	if atmosphere then
		savedAtmosphere = {
			Density = atmosphere.Density,
			Offset = atmosphere.Offset,
			Color = atmosphere.Color,
			Decay = atmosphere.Decay,
			Glare = atmosphere.Glare,
			Haze = atmosphere.Haze,
		}
	else
		local a = Instance.new("Atmosphere")
		a.Name = "LineupLabAtmosphere"
		atmosphere = a
		created = true
	end
	local atmo = atmosphere :: Atmosphere

	if style == "Lot" then
		Lighting.ClockTime = 18.7
		Lighting.Brightness = 1.8
		Lighting.Ambient = Color3.fromRGB(110, 92, 88)
		Lighting.OutdoorAmbient = Color3.fromRGB(150, 122, 112)
		atmo.Density = 0.36
		atmo.Offset = 0.2
		atmo.Color = Color3.fromRGB(255, 190, 150)
		atmo.Decay = Color3.fromRGB(120, 80, 96)
		atmo.Glare = 0.6
		atmo.Haze = 1.8
	else
		Lighting.ClockTime = 20.8
		Lighting.Brightness = 1.3
		Lighting.Ambient = Color3.fromRGB(70, 76, 96)
		Lighting.OutdoorAmbient = Color3.fromRGB(112, 118, 142)
		atmo.Density = 0.3
		atmo.Offset = 0.15
		atmo.Color = Color3.fromRGB(170, 182, 214)
		atmo.Decay = Color3.fromRGB(56, 66, 100)
		atmo.Glare = 0.4
		atmo.Haze = 1.2
	end
	atmo.Parent = Lighting

	local restored = false
	return function()
		if restored then
			return
		end
		restored = true
		Lighting.ClockTime = saved.ClockTime
		Lighting.Ambient = saved.Ambient
		Lighting.OutdoorAmbient = saved.OutdoorAmbient
		Lighting.Brightness = saved.Brightness
		if created then
			atmo:Destroy()
		elseif savedAtmosphere then
			atmo.Density = savedAtmosphere.Density
			atmo.Offset = savedAtmosphere.Offset
			atmo.Color = savedAtmosphere.Color
			atmo.Decay = savedAtmosphere.Decay
			atmo.Glare = savedAtmosphere.Glare
			atmo.Haze = savedAtmosphere.Haze
		end
	end
end

return StadiumBuilder
