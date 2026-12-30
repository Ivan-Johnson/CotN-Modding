local Boss = require "necro.game.level.Boss"
local Damage = require "necro.game.system.Damage"
local Tile = require "necro.game.tile.Tile"

local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Each test plays a fixtures.timeline on an open arena, on one or more songs
-- whose beats come at different rates. Times are seconds of music from a
-- beat; offsets that depend on the beat are fractions of its interval i.
-- "Right" steps onto (1,0), where the test puts a trap or the stairs. Health
-- starts at 10 of 20, so heals show.

local player = fixtures.player
local eventsOf = fixtures.eventsOf

-- 1-1 at 0.52 s per beat, the Death Metal fight at 0.34 s, and Bolt on 1-1 at
-- 0.26 s.
local SONGS = {
	{ name = "OneOne" },
	{
		name = "DeathMetal",
		levelGen = { type = "natural", seed = 20240101, zone = 1, floor = 4, boss = Boss.Type.DEATH_METAL },
	},
	{ name = "Bolt", character = "Bolt" },
}
local ONE_ONE = SONGS[1]
local DEATH_METAL = SONGS[2]
local BOLT = SONGS[3]

-- The tempo that plays the music at its normal speed.
local NORMAL_SPEED = 1

-- How far after a beat, in beats, a press surely counts for the next beat.
local NEXT_BEAT = 0.7

local WATCH = {
	health = fixtures.health,
	x = function()
		return player().position.x
	end,
	descending = function()
		return player().descent.active
	end,
}

-- The longest tick these tests allow (stallSeconds): a tick longer than 19 ms
-- spans more than MAX_SPAN of music at tempo 8, and an idle machine's ticks
-- here take up to about 10 ms.
local STALL_SECONDS = 0.01

-- Registers a test played on song. steps is a function of the beat interval
-- returning the timeline's steps. Played at the default tempo unless tempo is
-- given.
local function timingTest(name, song, prepare, steps, check, tempo)
	testsApi.registerTest({
		name = name .. song.name,
		levelGen = song.levelGen,
		character = song.character,
		tempo = tempo,
		stallSeconds = STALL_SECONDS,
		async = true,
		timeoutTicks = 20000,
		onLoad = function(_, finish)
			fixtures.openArena(6)
			player().health.maxHealth = 20
			player().health.health = 10
			if prepare then
				prepare()
			end
			-- Waits out the invincibility and the rhythm leniency a level starts
			-- with; the invincibility is set a tick after onLoad.
			local function settled()
				return player().invincibility.remainingTurns == 0 and player().rhythmLeniency.remainingTurns == 0
			end
			local function start()
				if not settled() then
					testsApi.afterTicks(10, start)
					return
				end
				fixtures.timeline(steps, WATCH, 3, function(events, lastAt)
					check(events, lastAt)
					finish()
				end)
			end
			testsApi.afterTicks(10, start)
		end,
	})
end

local function moves(events)
	return #eventsOf(events, "x")
end

local function misses(events)
	return #eventsOf(events, "missedBeat")
end

-- The health change from the start to the end of the timeline.
local function healthChange(events)
	local changes = eventsOf(events, "health")
	if #changes == 0 then
		return 0
	end
	return changes[#changes].value - 10
end

local function spikes()
	fixtures.spawn("SpikeTrap", 1, 0)
end

local function trapdoor()
	fixtures.spawn("Trapdoor", 1, 0)
end

-- A travel rune that sends the player to (-3,-3).
local function rune()
	local entity = fixtures.spawn("TravelRune6", 1, 0)
	entity.trapTravel.x = -3
	entity.trapTravel.y = -3
end

local function stairs()
	Tile.setType(1, 0, "Stairs")
end

local function granting(itemType)
	return function()
		fixtures.grant({ itemType })
	end
end

-- Steps: one press of "right" at fraction of a beat from the beat.
local function pressAt(fraction)
	return function(i)
		return { { fraction * i, "right" } }
	end
end

local function both(first, second)
	return function()
		first()
		second()
	end
end

-- A lone press counts wherever it falls between beats.
for _, song in ipairs(SONGS) do
	for _, step in ipairs({ { "Early", -0.45 }, { "Late", 0.45 } }) do
		timingTest("timingLonePress" .. step[1], song, nil, pressAt(step[2]), function(events)
			assert(moves(events) == 1, "the press moved, got " .. moves(events) .. " moves")
			assert(misses(events) == 0, "no missed beat")
		end)
	end
end

-- The x positions of the player, in order, e.g. "1,0" after a step right and
-- back.
local function path(events)
	local xs = {}
	for _, event in ipairs(eventsOf(events, "x")) do
		xs[#xs + 1] = tostring(event.value)
	end
	return table.concat(xs, ",")
end
-- What the two presses did, for a failure message.
local function outcome(events)
	return string.format("x %s, %d missed beats", path(events), misses(events))
end

-- After a beat's press, another press up to 0.25 of a beat after the beat is
-- a missed beat; from 0.7 of a beat it counts for the next beat. The boundary
-- lies between 0.5 and 0.6 of a beat, and the beatmap's clock drift moves
-- it. Bolt's same-beat press plays at normal speed: at tempo 8 the game now
-- and then drops it.
for _, song in ipairs(SONGS) do
	timingTest("timingSecondPressSameBeat", song, nil, function(i)
		return { { 0, "right" }, { 0.25 * i, "left" } }
	end, function(events)
		assert(moves(events) == 1 and misses(events) == 1, "still the same beat: " .. outcome(events))
	end, song == BOLT and NORMAL_SPEED or nil)
	timingTest("timingSecondPressNextBeat", song, nil, function(i)
		return { { 0, "right" }, { NEXT_BEAT * i, "left" } }
	end, function(events)
		assert(moves(events) == 2 and misses(events) == 0, "counts for the next beat: " .. outcome(events))
	end)
end

-- A trap strikes, and a travel rune sends you, 0.2 s of music after you land,
-- wherever in the beat you step. The timeline sees each change by the end of
-- a tick, and at tempo 8 a slow tick spans several hundredths of a second of
-- music, so the fuse is bounded by the ticks before and after each change.
-- MAX_SPAN rejects only a measurement too coarse to time a fuse.
local TICK_SLACK = 0.02
local MAX_SPAN = 0.15
local function assertFuse(events, key, nth)
	local landed = eventsOf(events, "x")[1]
	local struck = eventsOf(events, key)[nth or 1]
	assert(landed and struck, "the trap struck")
	local shortest = struck.since - landed.at
	local longest = struck.at - landed.since
	assert(longest - shortest < MAX_SPAN, string.format("the ticks spanned %.3f to %.3f s", shortest, longest))
	assert(
		shortest < 0.2 + TICK_SLACK and longest > 0.2 - TICK_SLACK,
		string.format("the trap struck %.3f to %.3f s after landing", shortest, longest)
	)
end
for _, song in ipairs(SONGS) do
	for _, step in ipairs({ { "Early", -0.4 }, { "Late", 0.4 } }) do
		timingTest("timingSpikeFuse" .. step[1], song, spikes, pressAt(step[2]), function(events)
			local hit = eventsOf(events, "health")[1]
			assert(hit and hit.value == 6, "the spikes hit for 4")
			assertFuse(events, "health")
		end)
		timingTest("timingTravelRuneFuse" .. step[1], song, rune, pressAt(step[2]), function(events)
			local sent = eventsOf(events, "x")[2]
			assert(sent and sent.value == -3, "the rune sent the player")
			assertFuse(events, "x", 2)
		end)
	end
	timingTest("timingTrapdoorFuse", song, trapdoor, pressAt(0), function(events)
		assertFuse(events, "descending")
	end)
end

-- Seconds from the step onto a trap to the press during its fuse.
local FUSE_PRESS = 0.13
-- Steps onto the trap, then presses action during the fuse, at NEXT_BEAT so
-- that it counts for the next beat.
local function inFuse(action)
	return function(i)
		local press = NEXT_BEAT * i
		return { { press - FUSE_PRESS, "right" }, { press, action } }
	end
end
-- Asserts that the trap struck at once on the press that inFuse sends.
local function assertSprung(events, key)
	local struck = eventsOf(events, key)[1]
	assert(struck, "the trap still struck")
	local press = eventsOf(events, "x")[1].at + FUSE_PRESS
	-- Left alone, the trap would strike 0.07 s later.
	assert(struck.since - press < 0.05, string.format("the press sprang the trap at once, at %.3f", struck.at))
end

-- Acting during the fuse springs the trap at once, and it still gets you.
for _, song in ipairs(SONGS) do
	timingTest("timingSpikeStepOffStillHits", song, spikes, inFuse("left"), function(events)
		assert(moves(events) == 2, "stepped on and off")
		local hit = eventsOf(events, "health")[1]
		assert(hit and hit.value == 6, "stepping off still costs 4")
		assertSprung(events, "health")
	end)
	timingTest("timingTrapdoorStepOffStillDrops", song, trapdoor, inFuse("left"), function(events)
		assertSprung(events, "descending")
	end)
end

-- Food or the heal spell used during the fuse blocks the spikes.
local function blocked(name, song, item, steps, expected)
	timingTest(name, song, both(spikes, granting(item)), steps, function(events)
		assert(misses(events) == 0, "no missed beat")
		local change = healthChange(events)
		assert(change == expected, string.format("expected a health change of %d, got %d", expected, change))
	end)
end
for _, song in ipairs(SONGS) do
	blocked("timingSpikeFoodBlocks", song, "Food1", inFuse("item1"), 2)
	blocked("timingSpikeHealBlocks", song, "SpellHeal", inFuse("spell1"), 1)
	-- A cast a beat earlier puts the spell on cooldown.
	blocked("timingSpikeHealOnCooldownBlocks", song, "SpellHeal", function(i)
		local steps = inFuse("spell1")(i)
		table.insert(steps, 1, { -i, "spell1" })
		return steps
	end, 0)
end
-- Stepped on the beat, the press comes too late. On 1-1 it comes 0.16 s after
-- the spikes strike; on the Death Metal fight only 0.04 s, which a press
-- landing late once closed.
blocked("timingSpikeFoodOnBeatTooLate", ONE_ONE, "Food1", function(i)
	return { { 0, "right" }, { NEXT_BEAT * i, "item1" } }
end, -2)

-- The level ends 0.6 s after you step onto the stairs, wherever in the beat.
-- At a higher tempo only part of that wait speeds up, so these play at normal
-- speed. The wait varies by a few hundredths of a second.
local DESCENT_CASES = {
	{ name = "Early", song = ONE_ONE, at = -0.4 },
	{ name = "Late", song = DEATH_METAL, at = 0.4 },
	{ name = "OnBeat", song = BOLT, at = 0 },
}
for _, case in ipairs(DESCENT_CASES) do
	timingTest("timingStairsDescent" .. case.name, case.song, stairs, pressAt(case.at), function(events, lastAt)
		assert(eventsOf(events, "level")[1], "the stairs took the player down")
		local descent = lastAt - eventsOf(events, "x")[1].at
		assert(descent > 0.55 and descent < 0.67, string.format("the level ended %.3f s after the step", descent))
	end, NORMAL_SPEED)
end

-- Nothing hurts you during the descent.
local function hit()
	Damage.inflict({
		victim = player(),
		attacker = fixtures.spawn("Slime", -4, -4),
		damage = 3,
		type = Damage.Type.PHYSICAL,
	})
end
local function hitAfterStep()
	return { { 0, "right" }, { 0.5, hit } }
end
-- Asserts that the stairs ended the level after the step at `at` ran.
local function endedAfter(events, lastAt, at)
	assert(eventsOf(events, "level")[1], "the stairs took the player down")
	assert(lastAt > at + 0.01, string.format("the level ended at %.3f, before the step at %.2f", lastAt, at))
end

for _, song in ipairs(SONGS) do
	timingTest("timingStairsDescentNoDamage", song, stairs, hitAfterStep, function(events, lastAt)
		endedAfter(events, lastAt, 0.5)
		assert(healthChange(events) == 0, "the hit did nothing")
	end)
end
timingTest("timingFloorHitControl", ONE_ONE, nil, hitAfterStep, function(events)
	assert(healthChange(events) == -3, "the same hit lands off the stairs")
end)

-- The heal spell on cooldown costs health, except during the descent, up to
-- about 0.4 s after the step; a press 0.5 s after it does nothing.
timingTest("timingHealOnCooldownCosts", ONE_ONE, granting("SpellHeal"), function(i)
	return { { 0, "spell1" }, { i, "spell1" } }
end, function(events)
	assert(healthChange(events) == 0, "+1, then -1 on cooldown")
end)
local function stairsCast(at)
	return function(i)
		return { { -i, "spell1" }, { 0, "right" }, { at, "spell1" } }
	end
end
for _, song in ipairs(SONGS) do
	local prepare = both(stairs, granting("SpellHeal"))
	timingTest("timingStairsHealOnCooldownFree", song, prepare, stairsCast(0.37), function(events, lastAt)
		endedAfter(events, lastAt, 0.37)
		assert(healthChange(events) == 2, "both casts healed 1")
	end)
	timingTest("timingStairsLatePressIgnored", song, prepare, stairsCast(0.5), function(events, lastAt)
		endedAfter(events, lastAt, 0.5)
		assert(healthChange(events) == 1, "only the first cast did anything")
		assert(misses(events) == 0, "the late press is not a missed beat either")
	end)
end
