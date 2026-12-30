local Beatmap = require "necro.audio.Beatmap"
local Damage = require "necro.game.system.Damage"
local Entities = require "system.game.Entities"
local Music = require "necro.audio.Music"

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

-- Music time is the song's raw playback time times the tempo, at tempo 8 and
-- at normal speed, measured once the level's song has started.
for _, tempo in ipairs({ 8, 1 }) do
	testsApi.registerTest({
		name = "testingMusicTimeIsRawTimeTimesTempo" .. tempo,
		tempo = tempo,
		async = true,
		onLoad = function(_, finish)
			testsApi.afterTicks(500, function()
				local music = Music.getMusicTime()
				local raw = Music.getRawTime()
				testsApi.afterTicks(2000, function()
					local ratio = (Music.getMusicTime() - music) / (Music.getRawTime() - raw)
					testsApi.observe("ratio", string.format("%.4f", ratio))
					assert(
						math.abs(ratio / tempo - 1) < 0.005,
						string.format("music time ran %.4f times raw time", ratio)
					)
					finish()
				end)
			end)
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
