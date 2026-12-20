--!strict
-- Every play card in the game. Plays are the cards: they come out of packs,
-- level up from duplicates, and go into the player's Playbook.
--
-- Route drawings use a small field: x from -1 (left sideline) to 1 (right
-- sideline), y from 0 (line of scrimmage) to 1 (deep). The helpers below
-- keep the shapes consistent from card to card.

local Types = require(script.Parent.Types)

local Plays = {}

Plays.MAX_LEVEL = 5
-- XP needed to go from level N to N+1
Plays.XP_TO_LEVEL = { 20, 40, 80, 160 }
-- A play's gameplay boost at each level, as a multiplier the game can use
-- (catch chance, blocking, etc.). Capped low so old favourites stay useful
-- without anyone running away with it.
Plays.LEVEL_BOOST = { 1.0, 1.02, 1.04, 1.06, 1.08 }

local TYPE_ORDER: { Types.PlayType } = { "Deep", "Medium", "Short", "Run" }

local TYPE_LABEL: { [Types.PlayType]: string } = {
	Deep = "Deep Pass",
	Medium = "Medium Pass",
	Short = "Short Pass",
	Run = "Run",
}

-- Receiver spots at the line
local X, SL, TE, SR, Z = -0.85, -0.5, 0.25, 0.5, 0.85
local RB = Vector2.new(0, -0.22)

local function v(x: number, y: number): Vector2
	return Vector2.new(math.clamp(x, -1, 1), y)
end

local function side(x: number): number
	return if x < 0 then -1 else 1
end

local function r(primary: boolean?, ...: Vector2): Types.Route
	return { points = { ... }, primary = primary, kind = "Route" }
end

local function run(...: Vector2): Types.Route
	return { points = { ... }, primary = true, kind = "Run" }
end

local function go(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 1))
end
local function post(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.5), v(x * 0.25, 0.95))
end
local function corner(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.45), v(x + side(x) * 0.35, 0.8))
end
local function slant(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.07), v(x * 0.35, 0.3))
end
local function hitch(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.24), v(x * 0.97, 0.19))
end
local function curl(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.4), v(x * 0.85, 0.34))
end
local function dig(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.42), v(-x * 0.25, 0.42))
end
local function out(x: number, depth: number, p: boolean?)
	return r(p, v(x, 0), v(x, depth), v(side(x) * 0.98, depth))
end
local function comeback(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.55), v(x + side(x) * 0.1, 0.46))
end
local function flat(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.04), v(side(x) * 0.97, 0.09))
end
local function cross(x: number, depth: number, p: boolean?)
	return r(p, v(x, 0), v(x, depth * 0.45), v(-x * 0.9, depth))
end
local function wheel(x: number, p: boolean?)
	return r(p, v(x * 0.2, -0.15), v(side(x) * 0.9, 0.04), v(side(x) * 0.93, 0.75))
end
local function screen(x: number, p: boolean?)
	return r(p, v(x, 0), v(x + side(x) * 0.08, -0.08))
end
local function rbFlat(dir: number, p: boolean?)
	return r(p, RB, v(dir * 0.6, -0.02), v(dir * 0.9, 0.05))
end

-- A seam: straight up the hash between the numbers and the middle.
local function seam(x: number, p: boolean?)
	return r(p, v(x, 0), v(x * 0.8, 0.3), v(x * 0.7, 1))
end
-- A whip: start inside, plant, snap back outside.
local function whip(x: number, p: boolean?)
	return r(p, v(x, 0), v(x * 0.6, 0.12), v(x * 1.35, 0.12))
end
-- A shallow cross just past the line.
local function shallow(x: number, p: boolean?)
	return r(p, v(x, 0), v(x * 0.8, 0.08), v(-x * 0.95, 0.14))
end
-- A snag: a few steps up, then settle inside.
local function snag(x: number, p: boolean?)
	return r(p, v(x, 0), v(x, 0.16), v(x * 0.75, 0.14))
end
-- The back runs to the flat, then cuts back up the middle.
local function angle(dir: number, p: boolean?)
	return r(p, RB, v(dir * 0.3, 0.02), v(dir * 0.08, 0.28))
end

local function play(
	id: string,
	name: string,
	playType: Types.PlayType,
	rarity: Types.Rarity,
	formation: string,
	blurb: string,
	routes: { Types.Route }
): Types.PlayDef
	return {
		id = id,
		name = name,
		type = playType,
		rarity = rarity,
		formation = formation,
		blurb = blurb,
		routes = routes,
	}
end

local LIST: { Types.PlayDef } = {
	-- Deep -----------------------------------------------------------------
	play(
		"four_verts",
		"Four Verticals",
		"Deep",
		"Common",
		"Shotgun Spread",
		"Stretch the safeties and find the open lane.",
		{
			go(X, true),
			go(SL),
			go(SR),
			go(Z),
		}
	),
	play(
		"post_wheel",
		"Post Wheel",
		"Deep",
		"Common",
		"Gun Doubles",
		"Post clears the middle, wheel wins the sideline.",
		{
			post(X),
			wheel(SL, true),
			curl(SR),
			go(Z),
		}
	),
	play("streak_go", "Streak Go", "Deep", "Uncommon", "Singleback Ace", "Pure speed. Throw it early.", {
		go(Z, true),
		curl(X),
		dig(TE),
		rbFlat(-1),
	}),
	play("deep_cross", "Deep Cross", "Deep", "Uncommon", "Gun Trips", "A crosser that runs away from man coverage.", {
		cross(X, 0.75, true),
		go(SR),
		curl(Z),
		rbFlat(1),
	}),
	play("skinny_post", "Skinny Post", "Deep", "Rare", "Gun Bunch", "Splits the safeties when they play wide.", {
		post(Z, true),
		out(SR, 0.2),
		hitch(X),
		rbFlat(-1),
	}),
	play("double_move", "Sluggo", "Deep", "Rare", "Gun Empty", "Sell the slant, then go.", {
		r(true, v(X, 0), v(X, 0.07), v(X * 0.8, 0.18), v(X * 0.8, 1)),
		slant(SL),
		slant(SR),
		go(Z),
	}),
	play("hail_mary", "Hail Mary", "Deep", "Epic", "Gun Empty", "Everybody to the end zone. Pray.", {
		go(X),
		post(SL, true),
		post(SR),
		go(Z),
	}),
	play("flea_flicker", "Flea Flicker", "Deep", "Epic", "Singleback", "Fake the run, pitch back, launch it.", {
		run(RB, v(0, 0.05), v(0, -0.25)),
		go(X, true),
		post(Z),
		curl(TE),
	}),
	play(
		"moonshot",
		"Moonshot",
		"Deep",
		"Legendary",
		"Gun Trips Over",
		"Four deep shots. One of them is always open.",
		{
			go(X),
			corner(SR),
			post(Z, true),
			wheel(SL),
		}
	),

	-- Medium ---------------------------------------------------------------
	play(
		"dig",
		"Dig",
		"Medium",
		"Common",
		"Singleback Ace",
		"Square in at 12 yards, right in front of the linebackers.",
		{
			dig(X, true),
			go(Z),
			curl(TE),
			rbFlat(1),
		}
	),
	play("comeback", "Comeback", "Medium", "Common", "Gun Doubles", "Sell deep, snap back to the sideline.", {
		comeback(Z, true),
		comeback(X),
		dig(SR),
		rbFlat(-1),
	}),
	play("curl_flat", "Curl Flat", "Medium", "Common", "Gun Trey", "Curl sits down, flat pulls the corner.", {
		curl(Z, true),
		flat(SR),
		curl(X),
		go(SL),
	}),
	play("smash", "Smash", "Medium", "Uncommon", "Gun Doubles", "Corner over a hitch: a high-low on the cornerback.", {
		corner(SR, true),
		hitch(Z),
		corner(SL),
		hitch(X),
	}),
	play("flood", "Flood", "Medium", "Uncommon", "Gun Trips", "Three levels to one side.", {
		go(Z),
		out(SR, 0.35, true),
		flat(TE),
		dig(X),
	}),
	play(
		"levels",
		"Levels",
		"Medium",
		"Rare",
		"Gun Trips",
		"In routes stacked at three depths. Read them low to high.",
		{
			dig(X),
			r(true, v(SR, 0), v(SR, 0.25), v(-0.1, 0.25)),
			r(false, v(Z, 0), v(Z, 0.45), v(0.1, 0.45)),
			rbFlat(-1),
		}
	),
	play(
		"y_cross",
		"Y-Cross",
		"Medium",
		"Rare",
		"Gun Y-Trips",
		"The tight end crosses deep while the post holds the safety.",
		{
			cross(TE, 0.5, true),
			post(X),
			curl(Z),
			rbFlat(1),
		}
	),
	play("mills", "Mills", "Medium", "Epic", "Gun Doubles", "Post over a dig. Beats almost every coverage.", {
		post(SR, true),
		dig(Z),
		go(X),
		rbFlat(-1),
	}),
	play("sail", "Sail", "Medium", "Epic", "Gun Bunch", "Go, out, flat: one side, three levels, no answer.", {
		go(Z),
		out(SR, 0.45, true),
		flat(TE),
		curl(X),
	}),
	play(
		"lab_experiment",
		"Lab Experiment",
		"Medium",
		"Legendary",
		"Gun Lab",
		"Lineup Lab's own: a switch release nobody has scouted.",
		{
			cross(SL, 0.45, true),
			cross(SR, 0.3),
			go(X),
			go(Z),
		}
	),

	-- Short ----------------------------------------------------------------
	play("quick_slants", "Quick Slants", "Short", "Common", "Gun Spread", "Ball out in under two seconds.", {
		slant(X, true),
		slant(SL),
		slant(SR),
		slant(Z),
	}),
	play("hitch", "Hitch", "Short", "Common", "Gun Doubles", "Five yards and turn. Easy completion.", {
		hitch(X, true),
		hitch(Z),
		flat(SL),
		flat(SR),
	}),
	play(
		"bubble_screen",
		"Bubble Screen",
		"Short",
		"Common",
		"Gun Trips",
		"Get it outside and let the blockers work.",
		{
			screen(SR, true),
			r(false, v(Z, 0), v(Z * 0.9, 0.12)),
			go(X),
			rbFlat(-1),
		}
	),
	play("mesh", "Mesh", "Short", "Uncommon", "Gun Spread", "Two shallow crossers rub off each other.", {
		cross(SL, 0.12, true),
		cross(SR, 0.16),
		go(X),
		corner(Z),
	}),
	play("stick", "Stick", "Short", "Uncommon", "Gun Trey", "Six yards, sit in the hole.", {
		hitch(TE, true),
		flat(SR),
		go(Z),
		slant(X),
	}),
	play("spot", "Spot", "Short", "Uncommon", "Gun Bunch", "A triangle read on one side of the field.", {
		r(true, v(SR, 0), v(SR, 0.2), v(SR * 0.9, 0.16)),
		flat(TE),
		corner(Z),
		go(X),
	}),
	play("drive", "Drive", "Short", "Rare", "Gun Doubles", "A shallow cross under a dig.", {
		cross(X, 0.1, true),
		dig(SR),
		go(Z),
		rbFlat(-1),
	}),
	play("tunnel_screen", "Tunnel Screen", "Short", "Epic", "Gun Trips", "Inside screen behind a wall of linemen.", {
		r(true, v(Z, 0), v(Z, -0.02), v(0.35, -0.06), v(0.3, 0.3)),
		go(X),
		go(SL),
	}),
	play(
		"zero_flash",
		"Zero Flash",
		"Short",
		"Legendary",
		"Gun Empty",
		"Instant throw against the blitz. Gone before they get there.",
		{
			slant(SR, true),
			hitch(Z),
			slant(SL),
			hitch(X),
		}
	),

	-- Run ------------------------------------------------------------------
	play("hb_dive", "HB Dive", "Run", "Common", "I-Form", "Straight ahead. Short yardage king.", {
		run(RB, v(0, -0.05), v(0.05, 0.35)),
	}),
	play("inside_zone", "Inside Zone", "Run", "Common", "Singleback", "Read the blocks, find the cutback.", {
		run(RB, v(0.12, -0.04), v(-0.05, 0.4)),
	}),
	play("power_o", "Power O", "Run", "Common", "I-Form Strong", "The guard pulls and leads the way.", {
		run(RB, v(-0.1, -0.1), v(0.2, 0.02), v(0.25, 0.4)),
	}),
	play(
		"outside_zone",
		"Outside Zone",
		"Run",
		"Uncommon",
		"Singleback Wide",
		"Stretch it to the edge, then turn up.",
		{
			run(RB, v(0.45, -0.08), v(0.6, 0.35)),
		}
	),
	play("counter", "Counter", "Run", "Uncommon", "Gun", "Step one way, run the other.", {
		run(RB, v(0.15, -0.2), v(-0.25, 0.02), v(-0.3, 0.4)),
	}),
	play(
		"qb_sneak",
		"QB Sneak",
		"Run",
		"Uncommon",
		"Under Center Jumbo",
		"One yard. Everybody knows. Nobody can stop it.",
		{
			run(v(0, -0.05), v(0, 0.12)),
		}
	),
	play("toss_sweep", "Toss Sweep", "Run", "Rare", "I-Form", "Pitch it wide and race the defense.", {
		run(RB, v(0.6, -0.15), v(0.85, 0.1), v(0.85, 0.45)),
	}),
	play("draw", "Draw", "Run", "Rare", "Gun Spread", "Looks like a pass, then hits the gap.", {
		run(RB, v(0, -0.25), v(0, 0.4)),
		go(X),
		go(Z),
	}),
	play("jet_sweep", "Jet Sweep", "Run", "Epic", "Gun Jet", "Motion man takes it at full speed.", {
		run(v(-0.7, -0.05), v(0.2, -0.05), v(0.8, 0.05), v(0.85, 0.5)),
	}),
	play(
		"statue_liberty",
		"Statue of Liberty",
		"Run",
		"Legendary",
		"Singleback",
		"Fake the throw, the back takes it from behind.",
		{
			run(RB, v(0.1, -0.15), v(-0.35, 0.02), v(-0.4, 0.5)),
			go(X),
			go(Z),
		}
	),
	-- New for the Hero update -----------------------------------------------
	play(
		"seams",
		"Seams",
		"Deep",
		"Common",
		"Gun Doubles",
		"Both slots up the seams. Hit whoever the safety leaves.",
		{
			seam(SL, true),
			seam(SR),
			out(X, 0.2),
			out(Z, 0.2),
		}
	),
	play("yankee", "Yankee", "Deep", "Uncommon", "Singleback Ace", "A deep post and a deep crosser off a hard fake.", {
		post(X, true),
		cross(Z, 0.7),
		run(RB, v(0, 0.02), v(0, -0.2)),
	}),
	play("scissors", "Scissors", "Deep", "Rare", "Gun Twins", "Post and corner crossing paths. Somebody gets lost.", {
		post(SL, true),
		corner(X),
		curl(Z),
		rbFlat(1),
	}),
	play(
		"lab_rocket",
		"Lab Rocket",
		"Deep",
		"Legendary",
		"Gun Quads",
		"Four go routes and a wheel. The Lab's loudest call.",
		{
			go(X),
			seam(SL),
			seam(SR, true),
			go(Z),
			wheel(-0.2),
		}
	),
	play(
		"dagger",
		"Dagger",
		"Medium",
		"Uncommon",
		"Gun Doubles",
		"The seam clears the linebacker, the dig sits in the hole.",
		{
			seam(SL),
			dig(X, true),
			curl(Z),
			rbFlat(1),
		}
	),
	play("drift", "Drift", "Medium", "Rare", "Gun Bunch", "A play-action drift behind the linebackers.", {
		r(true, v(SL, 0), v(SL, 0.2), v(-0.1, 0.48)),
		go(X),
		out(SR, 0.18),
		run(RB, v(0, 0.02), v(0, -0.2)),
	}),
	play("snag", "Snag", "Short", "Common", "Gun Trips", "Snag, corner and flat: a triangle on one side.", {
		snag(SR, true),
		corner(Z),
		flat(TE),
		hitch(X),
	}),
	play(
		"shallow_cross",
		"Shallow Cross",
		"Short",
		"Uncommon",
		"Gun Doubles",
		"Run away from man coverage just past the line.",
		{
			shallow(X, true),
			dig(SR),
			go(Z),
			rbFlat(-1),
		}
	),
	play("whip", "Whip", "Short", "Rare", "Gun Bunch", "Fake inside, snap back out. Unguardable in man.", {
		whip(SL, true),
		go(X),
		curl(Z),
		rbFlat(1),
	}),
	play("texas", "Texas", "Short", "Epic", "Gun Spread", "The back's angle route splits the linebackers.", {
		angle(1, true),
		go(X),
		dig(Z),
		curl(SL),
	}),
	play(
		"lab_special",
		"Lab Special",
		"Short",
		"Legendary",
		"Gun Empty",
		"Direct snap to the back. The quarterback sneaks out and catches it.",
		{
			r(true, v(0, -0.12), v(0.55, -0.02), v(0.8, 0.15)),
			run(RB, v(0.15, -0.1), v(0.2, -0.15)),
			go(X),
			go(Z),
		}
	),
	play("pin_pull", "Pin Pull", "Run", "Uncommon", "Singleback", "Linemen pull and lead the back around the edge.", {
		run(RB, v(0.45, -0.14), v(0.82, 0.08), v(0.85, 0.5)),
		go(X),
	}),
	play("read_option", "Read Option", "Run", "Rare", "Pistol", "The quarterback reads the end: give it or keep it.", {
		run(v(0, -0.12), v(-0.3, 0.02), v(-0.45, 0.5)),
		run(RB, v(0.1, -0.05), v(0.15, 0.45)),
		go(Z),
	}),
}

Plays.LIST = LIST

Plays.TYPE_ORDER = TYPE_ORDER
Plays.TYPE_LABEL = TYPE_LABEL

local byId: { [string]: Types.PlayDef } = {}
for _, def in LIST do
	assert(not byId[def.id], `duplicate play id {def.id}`)
	byId[def.id] = def
end

function Plays.get(id: string): Types.PlayDef?
	return byId[id]
end

-- Adds a chapter signature play (see Challenges). Signature plays are only
-- given by finishing a chapter, never by packs.
function Plays.addSignature(def: Types.PlayDef)
	def.signature = true
	assert(not byId[def.id], `duplicate play id {def.id}`)
	byId[def.id] = def
	table.insert(LIST, def)
end

-- All plays of a rarity that packs can give (signature plays excluded).
function Plays.packPool(rarity: Types.Rarity): { Types.PlayDef }
	local pool = {}
	for _, def in LIST do
		if def.rarity == rarity and not def.signature then
			table.insert(pool, def)
		end
	end
	return pool
end

function Plays.xpForNextLevel(level: number): number?
	return Plays.XP_TO_LEVEL[level]
end

return Plays
