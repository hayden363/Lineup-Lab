--!strict
-- HeroService: hero packs, the hero lineup, Hero XP and hero boosts.
-- The rules (ratings, XP sources, tiers, boosts) live in Shared/Heroes.
--
-- Hooks (already wired):
--   * ChallengeService.recordEvent forwards every gameplay event here, the
--     same way it does for Play Mastery. GameEnd commits the game: every
--     hero in the lineup gets Reps XP, a win bonus and its Big Play XP.
--   * The first won game gives the Rookie Heroes pack, once.
--   * ChallengeService calls awardStars when a challenge earns new stars.
--
-- API for the game:
--   HeroService.getBoosts(player, playType) -> { { stat, amount, label } }
--       the lineup's boosts for a play of that type (also folded into the
--       GetPlayBoosts bindable, capped with Play Mastery at Heroes.STAT_CAP)
--   HeroService.grantPack(player, packId, count?)
--   HeroService.openPack(player, packId) -> HeroPackResult
--   HeroService.setLineup(player, role, heroId?) -> { ok, error? }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Heroes = require(Shared:WaitForChild("Heroes"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Net = require(Shared:WaitForChild("Net"))

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Collection = require(script.Parent:WaitForChild("Collection"))

local HeroService = {}

type GameState = {
	xp: { [string]: number }, -- role -> Big Play XP this game (before the cap)
	rushYards: number, -- carried over between rushes for the per-10-yards XP
	lastPlayType: Types.PlayType?,
	startedAt: number,
}

local STALE_SECONDS = 3 * 60 * 60
local MAX_YARDS = 110
local MAX_STARS_PER_CALL = 9

local rng = Random.new()
local games: { [Player]: GameState } = {}
local initialized = false

-- Helpers -----------------------------------------------------------------

local function isPlayer(value: any): boolean
	return typeof(value) == "Instance" and value:IsA("Player")
end

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function cleanYards(value: any): number
	if not finite(value) then
		return 0
	end
	return math.clamp(math.floor(value), -MAX_YARDS, MAX_YARDS)
end

local function newGame(): GameState
	return { xp = {}, rushYards = 0, lastPlayType = nil, startedAt = os.clock() }
end

local function currentGame(player: Player): GameState?
	local state = games[player]
	if state and os.clock() - state.startedAt > STALE_SECONDS then
		games[player] = nil
		return nil
	end
	return state
end

local function gameFor(player: Player): GameState
	local state = currentGame(player)
	if state then
		return state
	end
	local fresh = newGame()
	games[player] = fresh
	return fresh
end

local function addFeat(state: GameState, role: Types.HeroRole, amount: number)
	state.xp[role] = (state.xp[role] or 0) + amount
end

local function isPlayType(value: any): boolean
	return value == "Deep" or value == "Medium" or value == "Short" or value == "Run"
end

-- Adds XP to one owned hero. Returns the HeroUp if its rating went up.
local function giveXp(owned: Types.OwnedHero, heroId: string, amount: number, source: string): Types.HeroUp?
	if amount <= 0 or owned.rating >= Heroes.MAX_RATING then
		return nil
	end
	local from = owned.rating
	local rating, xp = Heroes.addXp(owned.rating, owned.xp, amount)
	owned.rating = rating
	owned.xp = xp
	if rating == from then
		return nil
	end
	local fromTier = Heroes.tierFor(from)
	local toTier = Heroes.tierFor(rating)
	return {
		heroId = heroId,
		from = from,
		to = rating,
		xpGained = amount,
		source = source,
		newTier = if toTier.name ~= fromTier.name then toTier.name else nil,
	}
end

local function announce(player: Player, ups: { Types.HeroUp })
	if #ups == 0 or not player.Parent then
		return
	end
	Net.event(Net.EVENTS.HeroUp):FireClient(player, ups)
end

-- Picks a hero of `role` (any role if nil) using the hero odds. Prefers
-- heroes not in `exclude`; when `strict` it returns nil rather than repeat.
local function rollHero(
	role: Types.HeroRole?,
	minimum: Types.Rarity?,
	exclude: { [string]: boolean },
	strict: boolean
): Types.HeroDef?
	local rarity = Rarity.pick(rng:NextNumber(0, 100), minimum, Heroes.ODDS)
	-- walk down (then up) from the rolled rarity until a hero is available
	local start = Rarity.rank(rarity)
	local order: { number } = {}
	for i = start, 1, -1 do
		table.insert(order, i)
	end
	for i = start + 1, #Rarity.ORDER do
		table.insert(order, i)
	end
	local floor = if minimum then Rarity.rank(minimum) else 1
	for _, rank in order do
		if rank >= floor then
			local candidates = {}
			for _, def in Heroes.pool(role, Rarity.ORDER[rank]) do
				if not exclude[def.id] then
					table.insert(candidates, def)
				end
			end
			if #candidates > 0 then
				return candidates[rng:NextInteger(1, #candidates)]
			end
		end
	end
	if strict then
		return nil
	end
	-- everything at or above the floor is owned: repeat one of those, so a
	-- guaranteed Rare never comes out Common
	local repeats = {}
	for _, def in Heroes.pool(role, nil) do
		if Rarity.rank(def.rarity) >= floor then
			table.insert(repeats, def)
		end
	end
	if #repeats == 0 then
		repeats = Heroes.pool(role, nil)
	end
	return if #repeats > 0 then repeats[rng:NextInteger(1, #repeats)] else nil
end

-- Public API -------------------------------------------------------------

function HeroService.init()
	if initialized then
		return
	end
	initialized = true
	Net.event(Net.EVENTS.HeroUp)
	Net.event(Net.EVENTS.HeroPackEarned)
	Players.PlayerRemoving:Connect(function(player)
		games[player] = nil
	end)
end

function HeroService.beginGame(player: Player)
	if isPlayer(player) then
		games[player] = newGame()
	end
end

function HeroService.abandonGame(player: Player)
	games[player] = nil
end

function HeroService.grantPack(player: Player, packId: string, count: number?)
	if not isPlayer(player) or not Heroes.getPack(packId) then
		return
	end
	local n = if finite(count) then math.clamp(math.floor(count :: number), 0, 99) else 1
	if n < 1 then
		return
	end
	PlayerData.update(player, function(data)
		data.heroPacks[packId] = math.min((data.heroPacks[packId] or 0) + n, 999)
	end)
end

-- Counts one gameplay event toward Hero XP; GameEnd commits the game.
function HeroService.recordEvent(
	player: Player,
	event: Types.GameEventName,
	value: number?,
	details: Types.GameEventDetails?
)
	if not isPlayer(player) or not player.Parent then
		return
	end
	local info: Types.GameEventDetails = if typeof(details) == "table" then details else {}
	local playType: Types.PlayType? = if isPlayType(info.playType) then info.playType else nil

	if event == "GameEnd" then
		HeroService.commitGame(player, info.won == true)
		return
	end

	local state = gameFor(player)
	local bp = Heroes.BIG_PLAYS
	if event == "PlayCalled" then
		state.lastPlayType = playType
	elseif event == "PassComplete" then
		local kind = playType or state.lastPlayType
		local yards = cleanYards(value)
		local long = yards >= 20
		addFeat(state, "QB", bp.QB.completion + (if long then bp.QB.longCompletion else 0))
		local receiver: Types.HeroRole = if info.receiverRole == "TE"
			then "TE"
			elseif info.receiverRole == "RB" then "RB"
			elseif info.receiverRole == "WR" then "WR"
			elseif kind == "Short" then "TE"
			else "WR"
		if receiver == "WR" then
			addFeat(state, "WR", bp.WR.catch + (if long then bp.WR.longCatch else 0))
		elseif receiver == "TE" then
			addFeat(state, "TE", bp.TE.catch)
		else
			-- a catch out of the backfield counts as yards for the back
			state.rushYards += math.max(0, yards)
		end
	elseif event == "Rush" then
		state.rushYards += math.max(0, cleanYards(value))
	elseif event == "FirstDown" then
		local kind = playType or state.lastPlayType
		if kind == "Run" then
			addFeat(state, "RB", bp.RB.firstDown)
		else
			addFeat(state, "TE", bp.TE.firstDown)
		end
	elseif event == "Touchdown" then
		local kind = playType or state.lastPlayType
		if kind == "Run" then
			addFeat(state, "RB", bp.RB.touchdown)
		elseif kind then
			addFeat(state, "QB", bp.QB.touchdown)
			local receiver = info.receiverRole
			if receiver == "TE" or (receiver == nil and kind == "Short") then
				addFeat(state, "TE", bp.TE.touchdown)
			elseif receiver == "RB" then
				addFeat(state, "RB", bp.RB.touchdown)
			else
				addFeat(state, "WR", bp.WR.touchdown)
			end
		end
	end
end

-- Ends the current game: gives the lineup its XP and, on the player's first
-- win, the Rookie Heroes pack. Safe to call when no game was counted.
function HeroService.commitGame(player: Player, won: boolean)
	local state = currentGame(player)
	games[player] = nil
	local ups: { Types.HeroUp } = {}
	local earnedFirstPack = false
	PlayerData.update(player, function(data)
		if state then
			local bp = Heroes.BIG_PLAYS
			local rbXp = math.floor(state.rushYards / 10) * bp.RB.per10Yards
			for role, heroId in data.heroLineup do
				local owned = data.heroes[heroId]
				local def = Heroes.get(heroId)
				if owned and def and def.role == role then
					local feats = (state.xp[role] or 0) + (if role == "RB" then rbXp else 0)
					local amount = Heroes.XP.REPS
						+ (if won then Heroes.XP.WIN else 0)
						+ math.min(feats, Heroes.XP.BIG_PLAY_CAP)
					owned.games += 1
					local up = giveXp(owned, heroId, amount, "Game")
					if up then
						table.insert(ups, up)
					end
				end
			end
		end
		if won and not data.firstWinHeroPack then
			data.firstWinHeroPack = true
			data.heroPacks.hero_first = (data.heroPacks.hero_first or 0) + 1
			earnedFirstPack = true
		end
	end)
	announce(player, ups)
	if earnedFirstPack and player.Parent then
		Net.event(Net.EVENTS.HeroPackEarned):FireClient(player, "hero_first", "FirstWin")
		Collection.toast(player, "First win! Three heroes want to sign with you.", "success")
	end
end

-- New challenge stars: Coach's Trust XP for every hero in the lineup.
function HeroService.awardStars(player: Player, stars: number)
	if not isPlayer(player) or not finite(stars) or stars <= 0 then
		return
	end
	local amount = math.min(math.floor(stars), MAX_STARS_PER_CALL) * Heroes.XP.STAR
	local ups: { Types.HeroUp } = {}
	PlayerData.update(player, function(data)
		for role, heroId in data.heroLineup do
			local owned = data.heroes[heroId]
			local def = Heroes.get(heroId)
			if owned and def and def.role == role then
				local up = giveXp(owned, heroId, amount, "Stars")
				if up then
					table.insert(ups, up)
				end
			end
		end
	end)
	announce(player, ups)
end

local function packFail(message: string): Types.HeroPackResult
	return { ok = false, error = message }
end

function HeroService.openPack(player: Player, packId: string): Types.HeroPackResult
	local pack = if typeof(packId) == "string" then Heroes.getPack(packId) else nil
	if not pack then
		return packFail("That pack doesn't exist.")
	end
	local data = PlayerData.get(player)
	if not data then
		return packFail("Your profile is still loading.")
	end
	if (data.heroPacks[pack.id] or 0) <= 0 then
		return packFail("You don't have that pack.")
	end

	-- no new heroes slip into the lineup during a match (boosts are live)
	local inGame = Collection.isInGame(player)
	local pulls: { Types.HeroPull } = {}
	local saved = PlayerData.update(player, function(d)
		if (d.heroPacks[pack.id] or 0) <= 0 then
			return
		end

		-- which heroes to give
		local picked: { Types.HeroDef } = {}
		local exclude: { [string]: boolean } = {}
		if pack.noDuplicates then
			for id in d.heroes do
				exclude[id] = true
			end
		end
		-- one entry per hero: its role, or false for any role
		local slots: { Types.HeroRole | false } = {}
		if pack.roles then
			for _, role in pack.roles do
				table.insert(slots, role)
			end
		else
			for _ = 1, pack.count or 1 do
				table.insert(slots, false)
			end
		end
		-- the guaranteed Rare+ goes to a random slot
		local rareSlot = if pack.guaranteeRare then rng:NextInteger(1, #slots) else 0
		for i, slot in slots do
			local role: Types.HeroRole? = if slot then slot else nil
			local minimum: Types.Rarity? = if i == rareSlot then "Rare" else pack.minimumRarity
			local def = rollHero(role, minimum, exclude, false)
			if def then
				exclude[def.id] = true
				table.insert(picked, def)
			end
		end

		if #picked == 0 then
			return
		end
		-- only now that the heroes are rolled is the pack used up
		local left = (d.heroPacks[pack.id] or 0) - 1
		d.heroPacks[pack.id] = if left > 0 then left else nil

		for _, def in picked do
			local owned = d.heroes[def.id]
			local pull: Types.HeroPull
			if owned then
				owned.copies += 1
				local from = owned.rating
				local gained = if owned.rating >= Heroes.MAX_RATING then 0 else Heroes.XP.DUPLICATE
				-- the pack screen shows the rating jump, so no HeroUp screen
				giveXp(owned, def.id, gained, "Duplicate")
				pull = {
					heroId = def.id,
					rarity = def.rarity,
					isNew = false,
					xpGained = gained,
					ratingFrom = from,
					ratingTo = owned.rating,
					equipped = false,
				}
			else
				local start = Heroes.START_RATING[def.rarity]
				d.heroes[def.id] = { rating = start, xp = 0, copies = 1, games = 0 }
				local equip = not inGame and d.heroLineup[def.role] == nil
				if equip then
					d.heroLineup[def.role] = def.id
				end
				pull = {
					heroId = def.id,
					rarity = def.rarity,
					isNew = true,
					xpGained = 0,
					ratingFrom = start,
					ratingTo = start,
					equipped = equip,
				}
			end
			table.insert(pulls, pull)
		end
	end)
	if not saved or #pulls == 0 then
		return packFail("The pack couldn't be opened. Try again.")
	end
	return { ok = true, packId = pack.id, heroes = pulls }
end

function HeroService.setLineup(player: Player, role: any, heroId: any): { ok: boolean, error: string? }
	if not Heroes.isRole(role) then
		return { ok = false, error = "That isn't a lineup slot." }
	end
	if Collection.isInGame(player) then
		return { ok = false, error = "You can change your heroes after this game." }
	end
	local data = PlayerData.get(player)
	if not data then
		return { ok = false, error = "Your profile is still loading." }
	end
	if heroId == nil then
		PlayerData.update(player, function(d)
			d.heroLineup[role] = nil
		end)
		return { ok = true }
	end
	if typeof(heroId) ~= "string" or not data.heroes[heroId] then
		return { ok = false, error = "You don't have that hero." }
	end
	local def = Heroes.get(heroId)
	if not def or def.role ~= role then
		return { ok = false, error = "That hero plays a different position." }
	end
	PlayerData.update(player, function(d)
		d.heroLineup[role] = heroId
	end)
	return { ok = true }
end

-- The lineup's boosts for a play of `playType`.
function HeroService.getBoosts(player: Player, playType: any): { { stat: string, amount: number, label: string } }
	local list = {}
	if not isPlayer(player) or not isPlayType(playType) then
		return list
	end
	local data = PlayerData.get(player)
	if not data then
		return list
	end
	for role, heroId in data.heroLineup do
		local owned = data.heroes[heroId]
		local def = Heroes.get(heroId)
		if owned and def and def.role == role and Heroes.helps(def.role, playType) then
			for _, boost in Heroes.boostsAt(def.role, owned.rating) do
				if boost.amount > 0 then
					table.insert(list, boost)
				end
			end
		end
	end
	return list
end

-- Adds hero boosts to Play Mastery boosts and caps each stat at
-- Heroes.STAT_CAP (situational boosts are capped on their own).
function HeroService.combine(
	mastery: { { stat: string, amount: number, situational: string? } },
	heroes: { { stat: string, amount: number, label: string } }
): { { stat: string, amount: number, situational: string?, label: string? } }
	local totals: { [string]: number } = {}
	local order: { string } = {}
	local labels: { [string]: string } = {}
	local function add(stat: string, situational: string?, amount: number)
		local key = stat .. "|" .. (situational or "")
		if totals[key] == nil then
			totals[key] = 0
			table.insert(order, key)
		end
		totals[key] += amount
	end
	for _, boost in mastery do
		add(boost.stat, boost.situational, boost.amount)
		local label = (boost :: any).label
		if typeof(label) == "string" then
			labels[boost.stat .. "|" .. (boost.situational or "")] = label
		end
	end
	for _, boost in heroes do
		add(boost.stat, nil, boost.amount)
	end
	local out = {}
	for _, key in order do
		local stat, situational = string.match(key, "^(.-)|(.*)$")
		table.insert(out, {
			stat = stat or key,
			amount = math.min(totals[key], Heroes.STAT_CAP),
			situational = if situational and situational ~= "" then situational else nil,
			label = labels[key],
		})
	end
	return out
end

-- Studio only (DevService): adds XP to one owned hero.
function HeroService.debugAddXp(player: Player, heroId: string, amount: number): boolean
	if not isPlayer(player) or typeof(heroId) ~= "string" or not finite(amount) then
		return false
	end
	local ups: { Types.HeroUp } = {}
	local changed = false
	PlayerData.update(player, function(data)
		local owned = data.heroes[heroId]
		if owned then
			changed = true
			local up = giveXp(owned, heroId, math.clamp(math.floor(amount), 0, 1e6), "Studio")
			if up then
				table.insert(ups, up)
			end
		end
	end)
	announce(player, ups)
	return changed
end

return HeroService
