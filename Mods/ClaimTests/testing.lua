local Beatmap = require "necro.audio.Beatmap"
local Damage = require "necro.game.system.Damage"
local Entities = require "system.game.Entities"
local Music = require "necro.audio.Music"
local Tile = require "necro.game.tile.Tile"
local Timer = require "system.utils.Timer"

local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Backs testing.md's "Clocks" and "No-beat mode" sections.

local player = fixtures.player
local health = fixtures.health
local assertAt = fixtures.assertAt

local function exists(typeName)
	for entity in Entities.entitiesWithComponents({ "position" }) do
		if entity.name == typeName then
			return true
		end
	end
	return false
end

-- Polls every 10 ticks until done() holds, up to limit ticks, then calls
-- andThen with whether it held.
local function waitFor(done, limit, andThen, waited)
	waited = waited or 0
	if done() or waited >= limit then
		andThen(done())
		return
	end
	testsApi.afterTicks(10, function()
		waitFor(done, limit, andThen, waited + 10)
	end)
end

local function noBeatTest(name, body)
	testsApi.registerTest({ name = name, noBeat = true, async = true, timeoutTicks = 30000, onLoad = body })
end

local function confused()
	return player().confusable.remainingTurns > 0
end

-- A trap's effect lands a moment after the step onto it, in real time and
-- without another input: later than api.play's settle.
local LANDED = {
	ConfusionTrap = confused,
	TeleportTrap = function()
		local position = player().position
		return position.x ~= 1 or position.y ~= 0
	end,
}
for trapType, landed in pairs(LANDED) do
	noBeatTest("testingNoBeatDelayLandsWithoutInput" .. trapType, function(_, finish)
		fixtures.openArena(8)
		fixtures.spawn(trapType, 1, 0)
		testsApi.play({ "idle", "right" }, nil, function()
			assertAt(player(), 1, 0, "on the trap")
			assert(not landed(), "the effect has not landed when api.play returns")
			waitFor(landed, 1000, function(held)
				assert(held, "the effect lands within 1000 ticks, with no further input")
				finish()
			end)
		end)
	end)
end

-- An input sent before the delay runs out lands the pending effect first:
-- the confusion reverses the very input that follows the step.
noBeatTest("testingNoBeatNextInputLandsPendingDelay", function(_, finish)
	fixtures.openArena(8)
	fixtures.spawn("ConfusionTrap", 1, 0)
	testsApi.play({ "idle", "right", "right" }, nil, function()
		assert(confused(), "confused")
		assertAt(player(), 0, 0, "the second right moved left")
		finish()
	end)
end)

-- Waiting ticks passes no beats: the invincibility a level starts with
-- outlasts the wait, so a spike trap stepped onto first costs nothing, and the
-- next step onto one costs 4.
noBeatTest("testingNoBeatTickWaitKeepsLevelStartInvincibility", function(_, finish)
	fixtures.openArena(8)
	local start = health()
	testsApi.afterTicks(3000, function()
		assert(player().invincibility.remainingTurns > 0, "still invincible after 3000 ticks")
		fixtures.spawn("SpikeTrap", 1, 0)
		fixtures.spawn("SpikeTrap", 1, 1)
		testsApi.play({ "right" }, nil, function()
			testsApi.afterTicks(1000, function()
				assert(health() == start, "the first step's spikes cost nothing")
				testsApi.play({ "down" }, nil, function()
					testsApi.afterTicks(1000, function()
						assert(health() == start - 4, "the second step's spikes cost 4, lost " .. start - health())
						finish()
					end)
				end)
			end)
		end)
	end)
end)

-- A bomb's fuse counts beats, so waiting ticks never sets it off; idles do.
noBeatTest("testingNoBeatTickWaitKeepsBombLit", function(_, finish)
	fixtures.openArena(8)
	testsApi.play({ "idle", "bomb" }, nil, function()
		testsApi.afterTicks(3000, function()
			assert(exists("BombLit"), "the bomb is still lit after 3000 ticks")
			testsApi.play(fixtures.repeated("idle", 4), nil, function()
				assert(not exists("BombLit"), "four idles set it off")
				finish()
			end)
		end)
	end)
end)

-- Spins in the calling tick until ms of wall time have passed.
local function spinFor(ms)
	local start = Timer.getGlobalTime()
	while Timer.getGlobalTime() - start < ms / 1000 do
	end
end

-- Makes every tick from now on last at least ms longer, as a loaded machine
-- does, until stop() or the end of the test. widest() is the most music time
-- seen to pass from one tick to the next.
local function slowEveryTick(ms)
	local stopped = false
	local last = Music.getMusicTime()
	local widestStep = 0
	local function spin()
		if stopped then
			return
		end
		local now = Music.getMusicTime()
		widestStep = math.max(widestStep, now - last)
		last = now
		spinFor(ms)
		testsApi.afterTicks(1, spin)
	end
	spin()
	local function stop()
		stopped = true
	end
	local function widest()
		return widestStep
	end
	return stop, widest
end

-- Ms of wall time a test with slow ticks spends in each, under the default
-- stallSeconds, so that its own ticks are no tick stalls.
local SLOW_TICK_MS = 20
local TEMPO = 8

-- Measures the clocks over a second of raw time, once the level's song has
-- started, with each tick slowed by ms, then calls
-- check({ ticks, raw, music, wall }, finish) with how far each moved.
local function clocksTest(name, tempo, ms, check)
	testsApi.registerTest({
		name = name,
		tempo = tempo,
		async = true,
		onLoad = function(_, finish)
			testsApi.afterTicks(500, function()
				local stop = slowEveryTick(ms)
				local wall = Timer.getGlobalTime()
				local raw = Music.getRawTime()
				local music = Music.getMusicTime()
				local ticks = 0
				local function poll()
					ticks = ticks + 1
					if Music.getRawTime() - raw < 1 then
						testsApi.afterTicks(1, poll)
						return
					end
					stop()
					check({
						ticks = ticks,
						raw = Music.getRawTime() - raw,
						music = Music.getMusicTime() - music,
						wall = Timer.getGlobalTime() - wall,
					}, finish)
				end
				testsApi.afterTicks(1, poll)
			end)
		end,
	})
end

-- Music time is the song's raw playback time times the tempo, at tempo 8 and
-- at normal speed, however slow the ticks.
for _, tempo in ipairs({ TEMPO, 1 }) do
	for _, ticks in ipairs({ { suffix = "", ms = 0 }, { suffix = "SlowTicks", ms = SLOW_TICK_MS } }) do
		local name = "testingMusicTimeIsRawTimeTimesTempo" .. tempo .. ticks.suffix
		clocksTest(name, tempo, ticks.ms, function(moved, finish)
			local ratio = moved.music / moved.raw
			testsApi.observe("ratio", string.format("%.4f", ratio))
			assert(math.abs(ratio / tempo - 1) < 0.005, string.format("music time ran %.4f times raw time", ratio))
			finish()
		end)
	end
end

-- Raw time keeps to the wall clock, however slow the ticks.
clocksTest("testingRawTimeKeepsToTheWallClockSlowTicks", TEMPO, SLOW_TICK_MS, function(moved, finish)
	local ratio = moved.raw / moved.wall
	assert(math.abs(ratio - 1) < 0.005, string.format("raw time ran %.4f times the wall clock", ratio))
	finish()
end)

-- A tick lasts at least as long as the mod code in it. How much longer
-- depends on the machine.
clocksTest("testingTickLastsAsLongAsItsModCode", TEMPO, SLOW_TICK_MS, function(moved, finish)
	local rate = moved.ticks / moved.raw
	testsApi.observe("ticksPerSecond", string.format("%.1f", rate))
	assert(rate <= 1000 / SLOW_TICK_MS, string.format("%.1f ticks a second", rate))
	finish()
end)

-- Within a tick, raw time moves on with the wall clock, and music time holds.
testsApi.registerTest({
	name = "testingMusicTimeHoldsWithinATick",
	async = true,
	onLoad = function(_, finish)
		testsApi.afterTicks(500, function()
			local raw = Music.getRawTime()
			local music = Music.getMusicTime()
			spinFor(SLOW_TICK_MS)
			local rawMoved = Music.getRawTime() - raw
			assert(rawMoved > 0.9 * SLOW_TICK_MS / 1000, string.format("raw time moved %.4f s", rawMoved))
			assert(Music.getMusicTime() == music, "music time held")
			finish()
		end)
	end,
})

-- A wait counted in ticks covers at least the ticks' length in raw time,
-- times the tempo in music.
testsApi.registerTest({
	name = "testingTickWaitCoversMoreMusicWhenSlow",
	tempo = TEMPO,
	async = true,
	onLoad = function(_, finish)
		testsApi.afterTicks(500, function()
			local stop = slowEveryTick(SLOW_TICK_MS)
			local start = Music.getMusicTime()
			testsApi.afterTicks(100, function()
				stop()
				local covered = Music.getMusicTime() - start
				testsApi.observe("covered", string.format("%.3f", covered))
				local least = 100 * SLOW_TICK_MS / 1000 * TEMPO
				assert(covered >= least, string.format("100 slow ticks covered %.3f s", covered))
				finish()
			end)
		end)
	end,
})

local eventsOf = fixtures.eventsOf

local WATCH = {
	health = fixtures.health,
	x = function()
		return player().position.x
	end,
}

--[[
Registers a test that plays a fixtures.timeline on an open arena, after
test.prepare(): it steps "right" onto (1,0), 0.4 of a beat before the beat,
then plays test.extra's steps, each { seconds after that press, action }, and
records for test.seconds of music from the beat. Each tick is slowed by
test.slowMs. Then it calls test.check(events, lastAt, widest), with widest
the most music time seen to pass from one tick to the next.
]]
local function slowTimelineTest(test)
	testsApi.registerTest({
		name = test.name,
		tempo = test.tempo,
		async = true,
		timeoutTicks = 20000,
		onLoad = function(_, finish)
			fixtures.openArena(6)
			test.prepare()
			local stop, widest = slowEveryTick(test.slowMs or 0)
			fixtures.timeline(function(i)
				local press = -0.4 * i
				local steps = { { press, "right" } }
				for _, step in ipairs(test.extra or {}) do
					steps[#steps + 1] = { press + step[1], step[2] }
				end
				return steps
			end, WATCH, test.seconds, function(events, lastAt)
				stop()
				test.check(events, lastAt, widest())
				finish()
			end)
		end,
	})
end

local function spikes()
	fixtures.spawn("SpikeTrap", 1, 0)
end

-- The landing and the strike, asserting that the spikes struck 0.2 s of music
-- after the landing, give or take a tick either side. Slow ticks widen that
-- bracket, but a fuse counted in ticks or in raw time would still miss it.
local function assertFuse(events)
	local landed = eventsOf(events, "x")[1]
	local struck = eventsOf(events, "health")[1]
	assert(landed and struck, "the spikes struck")
	local shortest = struck.since - landed.at
	local longest = struck.at - landed.since
	assert(
		shortest < 0.22 and longest > 0.18,
		string.format("the spikes struck %.3f to %.3f s after landing", shortest, longest)
	)
	return landed, struck
end

-- A trap's fuse keeps its length in music time when every tick is slow, and
-- each change's span widens by at least a tick's length.
slowTimelineTest({
	name = "testingSlowTicksKeepTheFuse",
	tempo = TEMPO,
	slowMs = SLOW_TICK_MS,
	prepare = spikes,
	seconds = 1,
	check = function(events)
		local landed, struck = assertFuse(events)
		local tick = SLOW_TICK_MS / 1000 * TEMPO
		for _, change in ipairs({ landed, struck }) do
			local span = change.at - change.since
			assert(span >= tick, string.format("a %.3f s span, under a tick's %.3f s", span, tick))
		end
	end,
})

-- One long tick during the fuse spans at least LONG_TICK_SECONDS of raw
-- time, times the tempo in music, and the trap strikes on the tick after it.
-- The long tick is timed from the first tick that sees the player on the
-- trap, so that it straddles the strike FUSE_SECONDS of music after the
-- landing: its middle is at the strike, or, when it lasts longer than twice
-- the fuse, it runs on that tick. Timed from the press instead, a slow tick
-- before the landing could put it before the landing, and the fuse after it.
local LONG_TICK_SECONDS = 0.08
local FUSE_SECONDS = 0.2
local function spinOnceLanded(tempo)
	return function()
		local function poll()
			if player().position.x ~= 1 then
				testsApi.afterTicks(1, poll)
				return
			end
			local start = math.max(0, FUSE_SECONDS - LONG_TICK_SECONDS * tempo / 2)
			testsApi.atMusicTime(Music.getMusicTime() + start, function()
				spinFor(LONG_TICK_SECONDS * 1000)
			end)
		end
		poll()
	end
end
for _, tempo in ipairs({ TEMPO, 1 }) do
	slowTimelineTest({
		name = "testingOneLongTickWidensTheSpanTempo" .. tempo,
		tempo = tempo,
		prepare = spikes,
		seconds = 1,
		extra = { { 0, spinOnceLanded(tempo) } },
		check = function(events)
			local _, struck = assertFuse(events)
			local span = struck.at - struck.since
			testsApi.observe("span", string.format("%.3f", span))
			assert(span >= LONG_TICK_SECONDS * tempo, string.format("the strike's span was %.3f s", span))
		end,
	})
end

-- The stairs' descent lasts 0.2 s of raw time and 0.4 s of music when every
-- tick is slow: 2.0 s of music at tempo 8, and 0.6 s at normal speed. It
-- varies by a few hundredths of a second at normal speed
-- (sub-beat-timing.lua), and ends within a few ticks of when it is due.
for _, tempo in ipairs({ TEMPO, 1 }) do
	local descent = 0.2 * tempo + 0.4
	slowTimelineTest({
		name = "testingSlowTicksKeepTheDescentTempo" .. tempo,
		tempo = tempo,
		slowMs = SLOW_TICK_MS,
		prepare = function()
			Tile.setType(1, 0, "Stairs")
		end,
		seconds = descent + 1,
		check = function(events, lastAt, widest)
			assert(eventsOf(events, "level")[1], "the stairs took the player down")
			local landed = eventsOf(events, "x")[1]
			local shortest = lastAt - landed.at
			local longest = lastAt - landed.since
			testsApi.observe("descent", string.format("%.3f to %.3f", shortest, longest))
			assert(
				shortest > descent - 0.05 - widest and longest < descent + 0.07 + 3 * widest,
				string.format("the level ended %.3f to %.3f s after the step, %.3f s a tick", shortest, longest, widest)
			)
		end,
	})
end

-- Once the player dies, the beatmap reads beat 0 at time 0 while the music
-- plays on.
testsApi.registerTest({
	name = "testingDeathStopsTheBeatmap",
	async = true,
	onLoad = function(_, finish)
		testsApi.afterTicks(500, function()
			assert(Beatmap.getPrimary():getCurrentBeat() > 0, "the beats advance while the player lives")
			Damage.inflict({ victim = player(), damage = 100, type = Damage.Type.SELF_DESTRUCT })
			local music = Music.getMusicTime()
			testsApi.afterTicks(1000, function()
				local beatmap = Beatmap.getPrimary()
				assert(player() == nil or player().health.health == 0, "the player died")
				assert(Music.getMusicTime() > music + 1, "the music plays on")
				assert(
					beatmap:getCurrentBeat() == 0 and beatmap:getNextBeatTime() == 0,
					string.format("beat %d at %.3f", beatmap:getCurrentBeat(), beatmap:getNextBeatTime())
				)
				finish()
			end)
		end)
	end,
})

-- From the tick the level's song starts, the beatmap holds every beat of it,
-- the player's beats: Bolt's come twice as often as the song's.
testsApi.registerTest({
	name = "testingBeatmapHoldsTheWholeSong",
	character = "Bolt",
	levelGen = { type = "natural", seed = 20240101, mode = "SingleZone" },
	async = true,
	onLoad = function(_, finish)
		local function poll()
			local beatmap = Beatmap.getPrimary()
			local count = beatmap:getBeatCount()
			if count == 0 then
				testsApi.afterTicks(1, poll)
				return
			end
			local song = Music.getBeatmap()
			local message = string.format("%d beats, the song %d", count, #song)
			assert(count == 2 * #song, message)
			-- getBeatAt is called without self.
			message = string.format("beat 3 at %.3f, the song's beat 2 at %.3f", beatmap.getBeatAt(3), song[2])
			assert(beatmap.getBeatAt(3) == song[2], message)
			message = string.format("last beat at %.3f, the song's at %.3f", beatmap.getBeatAt(count), song[#song])
			assert(beatmap.getBeatAt(count) >= song[#song], message)
			finish()
		end
		poll()
	end,
})
