--!strict
-- Shared types for Lineup Lab's play cards, packs, playbook and Challenges.
-- Every other module builds on these, so change them with care.

export type PlayType = "Deep" | "Medium" | "Short" | "Run"
export type Rarity = "Common" | "Uncommon" | "Rare" | "Epic" | "Legendary"

-- One route on a play card. Points are on a small field drawing:
-- x from -1 (left sideline) to 1 (right sideline), y from 0 (line of
-- scrimmage) to 1 (deep downfield). Negative y is behind the line.
export type Route = {
	points: { Vector2 },
	primary: boolean?, -- the main read, drawn brighter
	kind: ("Route" | "Run" | "Block")?,
}

export type PlayDef = {
	id: string,
	name: string,
	type: PlayType,
	rarity: Rarity,
	formation: string, -- shown on the card, e.g. "Shotgun Trips"
	blurb: string, -- one short line of flavour/advice
	routes: { Route },
	signature: boolean?, -- only from a Challenges chapter
}

-- A play the player owns.
export type OwnedPlay = {
	count: number,
	-- Older duplicate levelling, kept so saved data still loads. Mastery
	-- (below) is the upgrade system now.
	level: number,
	xp: number,
	-- Play Mastery (see Mastery.luau): tiers earned by doing things with
	-- this play in real games, not with coins.
	tier: number?, -- 0 (none) to Mastery.MAX_TIER
	progress: number?, -- progress on the current tier's task
	filmStudy: number?, -- tokens from duplicates: double progress for a game
	finish: string?, -- cosmetic finish rolled from duplicates after max tier
}

export type StarFlags = { clear: boolean, bonus: boolean, mastery: boolean }

export type ChallengeProgress = {
	stars: StarFlags,
	attempts: number,
}

export type ChapterProgress = {
	bossCleared: boolean,
	starRewardsClaimed: { [string]: boolean }, -- "6", "12"
	mastered: boolean,
}

export type GauntletRun = {
	active: boolean,
	wins: number,
	losses: number,
	bestWins: number,
	completed: boolean,
}

export type PendingChoice = {
	id: string,
	source: string, -- e.g. "chapter:grandma" or "gauntlet"
	options: { string }, -- play ids, choose one
}

-- Heroes ------------------------------------------------------------------

export type HeroRole = "QB" | "WR" | "RB" | "TE"

-- How a hero's card portrait is drawn (UI/HeroArt). Every hero is an
-- original character; none is based on a real person.
export type HeroArt = {
	primary: Color3, -- jersey and helmet
	secondary: Color3, -- trim, stripes, numbers
	accent: Color3, -- glow, motif and background energy
	skin: Color3,
	helmet: "Classic" | "Visor" | "Stripe" | "Wings" | "Flame" | "Retro",
	face: "Grin" | "Focus" | "Shades" | "Beard" | "Mustache" | "Wink",
	motif: "Bolt" | "Star" | "Flame" | "Comet" | "Crown" | "Wave" | "Gear" | "Moon" | "Rocket" | "Waffle",
	backdrop: "Rays" | "Grid" | "Stripes" | "Halftone" | "Burst" | "Aurora",
	imageId: string?, -- optional uploaded art (rbxassetid://...) drawn instead
}

export type HeroDef = {
	id: string,
	name: string, -- full name on the card
	nickname: string, -- short name, e.g. "Cannon"
	role: HeroRole,
	rarity: Rarity,
	number: number, -- jersey number
	tagline: string, -- one funny line on the back of the card
	art: HeroArt,
}

export type OwnedHero = {
	rating: number, -- the hero's level: starts by rarity, max Heroes.MAX_RATING (99)
	xp: number, -- toward the next rating point
	copies: number, -- times pulled from packs
	games: number, -- finished games played in the lineup
}

export type HeroPull = {
	heroId: string,
	rarity: Rarity,
	isNew: boolean,
	xpGained: number, -- duplicates only
	ratingFrom: number,
	ratingTo: number,
	equipped: boolean, -- went straight into an empty lineup slot
}

export type HeroPackResult = {
	ok: boolean,
	error: string?,
	packId: string?,
	heroes: { HeroPull }?,
}

-- One hero's rating going up, sent to the client for the level-up screen.
export type HeroUp = {
	heroId: string,
	from: number,
	to: number,
	xpGained: number,
	source: string, -- "Game", "Duplicate", "Stars" or "Studio"
	newTier: string?, -- set when the hero reached a new tier (Pro, Star ...)
}

export type PlayerData = {
	version: number,
	coins: number,
	plays: { [string]: OwnedPlay },
	packs: { [string]: number }, -- unopened packs by pack id
	playbook: { string }, -- play ids
	starterGranted: boolean,
	dailyDriveDay: number, -- UTC day number of the last Daily Drive reward
	challenges: { [string]: ChallengeProgress },
	chapters: { [string]: ChapterProgress },
	gauntlet: GauntletRun,
	pendingChoices: { PendingChoice },
	-- Owned plays the catalogue no longer has, kept so they come back if the
	-- play returns. The server fills this when it loads a save; never shown.
	retiredPlays: { [string]: OwnedPlay }?,
	-- Heroes (see Heroes.luau)
	heroes: { [string]: OwnedHero }, -- by hero id
	heroLineup: { [string]: string }, -- HeroRole -> hero id
	heroPacks: { [string]: number }, -- unopened hero packs by pack id
	firstWinHeroPack: boolean, -- the first-win Hero pack has been given
}

-- What a player sees when a card comes out of a pack.
export type PackCard = {
	playId: string,
	rarity: Rarity,
	isNew: boolean,
	xpGained: number, -- duplicates only
	leveledUpTo: number?, -- set when this duplicate levelled the play up
}

export type PackResult = {
	ok: boolean,
	error: string?,
	packId: string?,
	cards: { PackCard }?,
}

-- Challenges ------------------------------------------------------------

-- Gameplay events the game reports to the server (see ChallengeService).
export type GameEventName =
	"PassComplete" -- value = yards; details.playType
	| "Rush" -- value = yards; details.playType = "Run"
	| "Touchdown" -- details.playType
	| "FirstDown"
	| "Sack" -- defense got a sack
	| "Turnover" -- defense forced a turnover
	| "DefensiveStop" -- opponent drive ended without points
	| "PointsAllowed" -- value = points
	| "PlayCalled" -- details.playType, details.playId
	| "GameEnd" -- details.won, details.margin

export type GameEventDetails = {
	playType: PlayType?,
	playId: string?, -- the play card that was called, if any
	won: boolean?,
	margin: number?,
	down: number?, -- 1 to 4, the down the play started on
	quarter: number?, -- 1 to 4 (5 for overtime)
	twoMinute: boolean?, -- true inside the last two minutes of a half
	-- who caught a completed pass, for Hero XP: "WR", "TE" or "RB". If it's
	-- left out, Deep and Medium catches count for the WR hero and Short
	-- catches for the TE hero.
	receiverRole: string?,
}

-- A counter a challenge objective checks. Counted per attempt.
export type Stat =
	"touchdowns"
	| "passTouchdowns"
	| "runTouchdowns"
	| "completions"
	| "deepCompletions" -- completed Deep pass plays
	| "longCompletions" -- completions of 20+ yards
	| "passYards"
	| "rushYards"
	| "firstDowns"
	| "sacks"
	| "turnovers"
	| "stops"
	| "pointsAllowed" -- objective passes when at or BELOW target
	| "playsCalled"
	| "wins"
	| "margin" -- winning margin of the attempt's game

export type Objective = {
	text: string, -- shown to the player, e.g. "Complete 2 Deep passes"
	stat: Stat,
	target: number,
	atMost: boolean?, -- pass when stat <= target (e.g. points allowed)
}

-- How the game should set up the attempt. The game applies these.
export type Scenario = {
	kind: "Drive" | "Half" | "Game",
	side: ("Offense" | "Defense")?, -- defaults to Offense
	startYardLine: number?, -- own yard line, 1 to 99
	scoreDiff: number?, -- player's score minus opponent's at kickoff
	clockSeconds: number?,
	maxPlays: number?,
	onlyPlayTypes: { PlayType }?, -- restrict the playbook
	opponentStyle: string?, -- e.g. "BlitzHeavy", "Prevent"
}

export type ChallengeDef = {
	id: string,
	chapterId: string,
	order: number, -- 1 to 5 challenges, 6 = boss
	isBoss: boolean,
	title: string,
	intro: string, -- the character's line before the attempt
	scenario: Scenario,
	clear: Objective, -- 1 star
	bonus: Objective, -- 2nd star
	mastery: Objective, -- 3rd star
	firstClearCoins: number,
}

export type Character = {
	id: string,
	name: string, -- original parody characters only, never a real name
	title: string, -- e.g. "Retired Lineman, Current Loudmouth"
	catchphrase: string,
	colors: { Color3 }, -- 2 colours for their portrait card
	initials: string,
}

export type ChapterDef = {
	id: string,
	order: number,
	character: Character,
	theme: string, -- what the chapter teaches
	signaturePlayId: string,
	challenges: { ChallengeDef },
}

export type ChallengeResult = {
	challengeId: string,
	completed: boolean,
	newStars: { string }, -- "clear" / "bonus" / "mastery" earned this time
	coins: number,
	packs: { string },
	choiceId: string?,
	chapterMastered: boolean,
	stats: { [string]: number },
}

-- What the client gets about its own profile. Same shape as PlayerData.
export type Profile = PlayerData

return {}
