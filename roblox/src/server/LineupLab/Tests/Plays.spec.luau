--!strict
-- Plays: unique ids, sane card data, route points on the drawing, and the
-- chapter signature plays registered (but never in packs).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Plays = require(Shared:WaitForChild("Plays"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Chapters = require(Shared:WaitForChild("Chapters"))

-- y below the line of scrimmage is allowed (backfield), down to this.
local MIN_Y = -0.5

return function(t: any)
	local seen: { [string]: boolean } = {}
	local badPoints = 0
	for _, def in Plays.LIST do
		t.ok(not seen[def.id], `play id {def.id} is unique`)
		seen[def.id] = true
		t.ok(Plays.get(def.id) == def, `Plays.get finds {def.id}`)
		t.ok(#def.name > 0 and #def.formation > 0 and #def.blurb > 0, `{def.id} has name, formation and blurb`)
		t.ok(table.find(Plays.TYPE_ORDER, def.type) ~= nil, `{def.id} has a real type`)
		t.ok(table.find(Rarity.ORDER, def.rarity) ~= nil, `{def.id} has a real rarity`)
		t.ok(#def.routes > 0, `{def.id} has routes`)
		for i, route in def.routes do
			t.ok(#route.points >= 2, `{def.id} route {i} has at least 2 points`)
			for j, point in route.points do
				local inRange = typeof(point) == "Vector2"
					and point.X == point.X
					and point.Y == point.Y
					and point.X >= -1
					and point.X <= 1
					and point.Y >= MIN_Y
					and point.Y <= 1
				if not inRange then
					badPoints += 1
					t.ok(false, `{def.id} route {i} point {j} is off the drawing ({tostring(point)})`)
				end
			end
		end
	end
	t.eq(badPoints, 0, "every route point is on the drawing")

	-- Every type has a Common play, so the Rookie pack and pools work.
	for _, playType in Plays.TYPE_ORDER do
		local found = false
		for _, def in Plays.packPool("Common") do
			if def.type == playType then
				found = true
			end
		end
		t.ok(found, `there is a Common {playType} play`)
	end

	-- Signature plays: one per chapter, registered, flagged, never in packs.
	for _, chapter in Chapters.LIST do
		local def = Plays.get(chapter.signaturePlayId)
		t.ok(def ~= nil, `signature play {chapter.signaturePlayId} is registered`)
		if def then
			t.eq(def.signature, true, `{def.id} is flagged as a signature play`)
			for _, packDef in Plays.packPool(def.rarity) do
				if packDef.id == def.id then
					t.ok(false, `{def.id} must not be in the {def.rarity} pack pool`)
				end
			end
		end
	end

	-- Old levelling tables still line up (kept for old saves).
	t.eq(#Plays.LEVEL_BOOST, Plays.MAX_LEVEL, "one level boost per level")
	t.eq(#Plays.XP_TO_LEVEL, Plays.MAX_LEVEL - 1, "XP steps between levels")
	t.eq(Plays.xpForNextLevel(Plays.MAX_LEVEL), nil, "no XP step past max level")
end
