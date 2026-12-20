--!strict
-- Plays, packs, coins, reward choices and the Playbook. Everything random
-- is rolled here on the server with one Random object; the client only
-- ever asks.
--
-- There is no Quick Slants starter pack anymore: new players get the
-- "rookie" pack, and opening it sets their first playbook.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Net = require(Shared:WaitForChild("Net"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Plays = require(Shared:WaitForChild("Plays"))
local Packs = require(Shared:WaitForChild("Packs"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))
local Mastery = require(Shared:WaitForChild("Mastery"))

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))

local Collection = {}

local STARTER_PACK = "rookie"
local DAILY_DRIVE_PACK = "daily_drive"
local MAX_PENDING_CHOICES = 20

local rng = Random.new()

local inGame: { [Player]: boolean } = {}
local pendingPlaybook: { [Player]: { string } } = {}

-- Helpers ----------------------------------------------------------------

function Collection.toast(player: Player, text: string, kind: string?)
	if player.Parent then
		Net.event(Net.EVENTS.Toast):FireClient(player, text, kind or "info")
	end
end

local function utcDay(): number
	return math.floor(os.time() / 86400)
end

-- A cosmetic finish for a max-tier play, never the one it already has (so
-- every duplicate shows something new).
local function rollFinish(current: string?): string
	local options: { string } = {}
	for _, finish in Mastery.FINISHES do
		if finish ~= current then
			table.insert(options, finish)
		end
	end
	if #options == 0 then
		return current or Mastery.FINISHES[1]
	end
	return options[rng:NextInteger(1, #options)]
end

-- Adds one copy of a play to `data` and says what happened. No yields.
--
-- Duplicates feed Play Mastery (see Mastery.luau) instead of coin-free XP:
-- below max tier a duplicate is +1 Film Study (the next game with that play
-- counts double); at max tier it rolls a new cosmetic finish. PackCard keeps
-- its shape, so for a duplicate xpGained is 0 and leveledUpTo is nil; the
-- client reads the play's tier, filmStudy and finish from the profile.
-- The old level/xp fields are left alone for old saves.
local function applyPlay(data: Types.PlayerData, playId: string): Types.PackCard
	local def = Plays.get(playId)
	local rarity: Types.Rarity = if def then def.rarity else "Common"
	local owned = data.plays[playId]
	if not owned then
		data.plays[playId] = { count = 1, level = 1, xp = 0, tier = 0, progress = 0 }
		return { playId = playId, rarity = rarity, isNew = true, xpGained = 0 }
	end

	owned.count += 1
	local tier = Mastery.tierOf(owned)
	if typeof(tier) ~= "number" or tier ~= tier then
		tier = 0
	end
	if tier < Mastery.MAX_TIER then
		local film = owned.filmStudy
		local current = if typeof(film) == "number" and film == film then math.max(0, math.floor(film)) else 0
		owned.filmStudy = current + 1
	else
		owned.finish = rollFinish(owned.finish)
	end

	return {
		playId = playId,
		rarity = rarity,
		isNew = false,
		xpGained = 0,
		leveledUpTo = nil,
	}
end

-- A random pack-pool play of `rarity`, falling back to the nearest tier that
-- has plays (down first, then up) so a thin tier never breaks a pack.
local function randomPlayOf(rarity: Types.Rarity, exclude: { [string]: boolean }?): string?
	local rank = Rarity.rank(rarity)
	local order: { number } = { rank }
	for offset = 1, #Rarity.ORDER do
		if rank - offset >= 1 then
			table.insert(order, rank - offset)
		end
		if rank + offset <= #Rarity.ORDER then
			table.insert(order, rank + offset)
		end
	end
	for _, tierRank in order do
		local candidates = {}
		for _, def in Plays.packPool(Rarity.ORDER[tierRank]) do
			if not (exclude and exclude[def.id]) then
				table.insert(candidates, def.id)
			end
		end
		if #candidates > 0 then
			return candidates[rng:NextInteger(1, #candidates)]
		end
	end
	return nil
end

-- Like randomPlayOf, but never below `minimum`.
local function randomPlayAtLeast(rarity: Types.Rarity, minimum: Types.Rarity, exclude: { [string]: boolean }): string?
	local rank = math.max(Rarity.rank(rarity), Rarity.rank(minimum))
	local order: { number } = { rank }
	for offset = 1, #Rarity.ORDER do
		if rank + offset <= #Rarity.ORDER then
			table.insert(order, rank + offset)
		end
		if rank - offset >= Rarity.rank(minimum) then
			table.insert(order, rank - offset)
		end
	end
	for _, tierRank in order do
		local candidates = {}
		for _, def in Plays.packPool(Rarity.ORDER[tierRank]) do
			if not exclude[def.id] then
				table.insert(candidates, def.id)
			end
		end
		if #candidates > 0 then
			return candidates[rng:NextInteger(1, #candidates)]
		end
	end
	return nil
end

local function rollPackPlays(pack: Packs.PackDef): { string }
	if pack.fixed then
		return table.clone(pack.fixed)
	end
	local ids = {}
	for _ = 1, pack.cards or 1 do
		local rarity = Rarity.pick(rng:NextNumber(0, 100), pack.minimumRarity)
		local id = randomPlayOf(rarity)
		if id then
			table.insert(ids, id)
		end
	end
	return ids
end

local function fail(message: string): Types.PackResult
	return { ok = false, error = message }
end

-- Grants -----------------------------------------------------------------

local MAX_PACK_GRANT = 100
local MAX_COIN_GRANT = 1_000_000
local MAX_COINS = 1e9

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function Collection.grantPack(player: Player, packId: string, count: number?)
	local raw = if count == nil then 1 else count
	if not finite(raw) then
		return
	end
	local amount = math.min(math.floor(raw), MAX_PACK_GRANT)
	if amount <= 0 or not Packs.get(packId) then
		return
	end
	PlayerData.update(player, function(data)
		data.packs[packId] = (data.packs[packId] or 0) + amount
	end)
end

function Collection.grantCoins(player: Player, amount: number)
	if not finite(amount) then
		return
	end
	local whole = math.clamp(math.floor(amount), -MAX_COIN_GRANT, MAX_COIN_GRANT)
	PlayerData.update(player, function(data)
		data.coins = math.clamp(data.coins + whole, 0, MAX_COINS)
	end)
end

function Collection.grantPlay(player: Player, playId: string): Types.PackCard
	local card: Types.PackCard? = nil
	PlayerData.update(player, function(data)
		card = applyPlay(data, playId)
	end)
	local def = Plays.get(playId)
	return card
		or {
			playId = playId,
			rarity = if def then def.rarity else "Common",
			isNew = false,
			xpGained = 0,
		}
end

-- Gives the Rookie Playbook pack once per player.
function Collection.grantStarter(player: Player)
	local data = PlayerData.get(player)
	if not data or data.starterGranted then
		return
	end
	PlayerData.update(player, function(d)
		if d.starterGranted then
			return
		end
		d.starterGranted = true
		d.packs[STARTER_PACK] = (d.packs[STARTER_PACK] or 0) + 1
	end)
	Collection.toast(player, "Welcome to the Lab, rookie! Your first ten plays are in My Team.", "reward")
end

-- Packs ------------------------------------------------------------------

function Collection.openPack(player: Player, packId: string): Types.PackResult
	local pack = Packs.get(packId)
	if not pack then
		return fail("That pack doesn't exist.")
	end
	local data = PlayerData.get(player)
	if not data then
		return fail("Your profile is still loading.")
	end
	if (data.packs[packId] or 0) < 1 then
		return fail("You don't have that pack.")
	end

	local playIds = rollPackPlays(pack)
	if #playIds == 0 then
		return fail("That pack has no plays right now.")
	end

	local cards: { Types.PackCard } = {}
	local ok = PlayerData.update(player, function(d)
		local left = (d.packs[packId] or 0) - 1
		if left < 0 then
			return
		end
		d.packs[packId] = if left > 0 then left else nil
		for _, id in playIds do
			table.insert(cards, applyPlay(d, id))
		end
		if packId == STARTER_PACK and pack.fixed and #d.playbook == 0 then
			d.playbook = table.clone(pack.fixed)
		end
	end)
	if not ok or #cards == 0 then
		return fail("Couldn't open that pack. Try again.")
	end
	return { ok = true, packId = packId, cards = cards }
end

function Collection.buyPack(player: Player, packId: string): Types.PackResult
	local pack = Packs.get(packId)
	if not pack then
		return fail("That pack doesn't exist.")
	end
	local price = pack.coinPrice
	if not price then
		return fail("That pack can't be bought.")
	end
	local data = PlayerData.get(player)
	if not data then
		return fail("Your profile is still loading.")
	end
	if data.coins < price then
		return fail(`You need {price - data.coins} more coins.`)
	end

	local paid = false
	PlayerData.update(player, function(d)
		if d.coins < price then
			return
		end
		d.coins -= price
		d.packs[packId] = (d.packs[packId] or 0) + 1
		paid = true
	end)
	if not paid then
		return fail("Not enough coins.")
	end
	-- The pack is now owned, so even if opening fails it isn't lost.
	return Collection.openPack(player, packId)
end

-- Reward choices ---------------------------------------------------------

function Collection.offerChoice(player: Player, source: string, minimumRarity: Types.Rarity, count: number): string?
	if not PlayerData.get(player) then
		return nil
	end
	local options: { string } = {}
	local picked: { [string]: boolean } = {}
	for _ = 1, math.max(1, math.floor(count)) do
		local rarity = Rarity.pick(rng:NextNumber(0, 100), minimumRarity)
		local id = randomPlayAtLeast(rarity, minimumRarity, picked)
		if id then
			picked[id] = true
			table.insert(options, id)
		end
	end
	if #options == 0 then
		return nil
	end

	local choiceId = HttpService:GenerateGUID(false)
	local stored = PlayerData.update(player, function(data)
		table.insert(data.pendingChoices, { id = choiceId, source = source, options = options })
		while #data.pendingChoices > MAX_PENDING_CHOICES do
			table.remove(data.pendingChoices, 1)
		end
	end)
	return if stored then choiceId else nil
end

function Collection.choose(
	player: Player,
	choiceId: string,
	playId: string
): { ok: boolean, error: string?, card: Types.PackCard? }
	local data = PlayerData.get(player)
	if not data then
		return { ok = false, error = "Your profile is still loading." }
	end
	local index: number? = nil
	for i, choice in data.pendingChoices do
		if choice.id == choiceId then
			index = i
			break
		end
	end
	if not index then
		return { ok = false, error = "That reward isn't available anymore." }
	end
	if not table.find(data.pendingChoices[index].options, playId) then
		return { ok = false, error = "Pick one of the plays on offer." }
	end

	local card: Types.PackCard? = nil
	PlayerData.update(player, function(d)
		for i, choice in d.pendingChoices do
			if choice.id == choiceId then
				table.remove(d.pendingChoices, i)
				card = applyPlay(d, playId)
				break
			end
		end
	end)
	if not card then
		return { ok = false, error = "Couldn't claim that reward. Try again." }
	end
	return { ok = true, card = card }
end

-- Daily Drive ------------------------------------------------------------

-- Once per UTC day. Returns true if the pack was given.
function Collection.grantDailyDrive(player: Player): boolean
	local data = PlayerData.get(player)
	local today = utcDay()
	if not data or data.dailyDriveDay >= today then
		return false
	end
	local granted = false
	PlayerData.update(player, function(d)
		if d.dailyDriveDay >= today then
			return
		end
		d.dailyDriveDay = today
		d.packs[DAILY_DRIVE_PACK] = (d.packs[DAILY_DRIVE_PACK] or 0) + 1
		granted = true
	end)
	if granted then
		Collection.toast(player, "Daily Drive done! A Daily Drive Pack is waiting in My Team.", "reward")
	end
	return granted
end

-- Playbook ---------------------------------------------------------------

-- The playbook the next game should use.
function Collection.getPlaybook(player: Player): { string }
	local data = PlayerData.get(player)
	return if data then table.clone(data.playbook) else {}
end

local function applyPending(player: Player)
	local pending = pendingPlaybook[player]
	if not pending then
		return
	end
	pendingPlaybook[player] = nil
	local data = PlayerData.get(player)
	if not data or not PlaybookRules.check(pending, data.plays).ok then
		return
	end
	PlayerData.update(player, function(d)
		d.playbook = pending
	end)
end

function Collection.savePlaybook(
	player: Player,
	ids: { string }
): { ok: boolean, problems: { string }, pending: boolean? }
	local data = PlayerData.get(player)
	if not data then
		return { ok = false, problems = { "Your profile is still loading." } }
	end
	local check = PlaybookRules.check(ids, data.plays)
	if not check.ok then
		return { ok = false, problems = check.problems }
	end
	local copy = table.clone(ids)
	if inGame[player] then
		pendingPlaybook[player] = copy
		Collection.toast(player, "Playbook saved. You'll run it from your next game.", "info")
		return { ok = true, problems = {}, pending = true }
	end
	pendingPlaybook[player] = nil
	PlayerData.update(player, function(d)
		d.playbook = copy
	end)
	return { ok = true, problems = {} }
end

function Collection.setInGame(player: Player, value: boolean)
	-- the client hides the menus while this is true (see App.client.luau)
	player:SetAttribute("LineupLabInMatch", value)
	if value then
		inGame[player] = true
	else
		inGame[player] = nil
		applyPending(player)
	end
end

function Collection.isInGame(player: Player): boolean
	return inGame[player] == true
end

-- A playbook saved mid-game is kept if the player leaves before the game
-- ends.
PlayerData.onRelease(function(player)
	inGame[player] = nil
	applyPending(player)
end)

Players.PlayerRemoving:Connect(function(player)
	task.defer(function()
		inGame[player] = nil
		pendingPlaybook[player] = nil
	end)
end)

return Collection
