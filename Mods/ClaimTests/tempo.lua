local Beatmap = require "necro.audio.Beatmap"
local CurrentLevel = require "necro.game.level.CurrentLevel"
local ExtraMode = require "necro.game.data.modifier.ExtraMode"
local GameSession = require "necro.client.GameSession"
local Music = require "necro.audio.Music"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok, testsApi = pcall(require, "TestFramework.api")
if not ok then
	return
end

-- Each test reads the beat's length in seconds of music from the beatmap and
-- checks the tempo in beats per minute. Music time is the song's own clock,
-- which the 8 times speed-up of a test played to the beat leaves unchanged.

-- Beats the tempo is averaged over: one beat measured alone can come out a
-- few percent off.
local BEATS = 8

-- Calls done(bpm) with the tempo of the given level. It waits 1000 ticks after
-- the level loads, for the new song to start and the old one's beats to clear.
local function measure(level, done)
	local waited = 0
	local function wait(fn)
		local message = string.format("level %d's tempo still unmeasured after %d ticks, on level %d at music time %.2f",
			level, waited, CurrentLevel.getNumber(), Music.getMusicTime())
		assert(waited < 10000, message)
		waited = waited + 10
		testsApi.afterTicks(10, fn)
	end
	local function poll()
		if CurrentLevel.getNumber() ~= level then
			wait(poll)
			return
		end
		testsApi.afterTicks(1000, function()
			local index = Beatmap.getPrimary():getCurrentBeat()
			local time = Beatmap.getPrimary():getNextBeatTime()
			local function await()
				local beats = Beatmap.getPrimary():getCurrentBeat() - index
				assert(beats >= 0, "the song restarted")
				if beats < BEATS then
					wait(await)
					return
				end
				done(60 * beats / (Beatmap.getPrimary():getNextBeatTime() - time))
			end
			await()
		end)
	end
	poll()
end

local function assertBpm(label, bpm, expected)
	testsApi.observe(label, string.format("%.1f", bpm))
	local message = string.format("%s plays at %.1f bpm, expected %d", label, bpm, expected)
	assert(math.abs(bpm - expected) < 1, message)
end

local function tempoTest(name, fields, onLoad)
	testsApi.registerTest({
		name = name,
		character = fields.character,
		zone = fields.zone,
		async = true,
		timeoutTicks = 30000,
		onLoad = function(_, finish)
			onLoad(finish)
		end,
	})
end

-- Checks each level's tempo in turn, from level 1, changing level after each.
local function levelsTest(name, fields, expected)
	tempoTest(name, fields, function(finish)
		local function check(level)
			measure(level, function(bpm)
				assertBpm("level " .. level, bpm, expected[level])
				if level == #expected then
					finish()
					return
				end
				GameSession.goToLevel(level + 1)
				check(level + 1)
			end)
		end
		check(1)
	end)
end

levelsTest("tempoZoneOneLevels", {}, { 115, 130, 140 })

-- A single-zone run of each later zone.
for _, case in ipairs({ { 2, 130 }, { 3, 135 }, { 4, 130 }, { 5, 130 } }) do
	levelsTest("tempoZone" .. case[1] .. "FirstLevel", { zone = case[1] }, { case[2] })
end

levelsTest("tempoBoltDoubles", { character = "Bolt" }, { 230 })
levelsTest("tempoCodaDoubles", { character = "Coda" }, { 230 })
levelsTest("tempoAriaKeepsCadences", { character = "Aria" }, { 115 })

-- The framework turns every extra mode off before each test; this one turns
-- its mode off too, so the game is left in no extra mode after the suite.
tempoTest("tempoDoubleTempoModeDoubles", {}, function(finish)
	ExtraMode.setActive(ExtraMode.Type.DOUBLE_TEMPO, true)
	GameSession.start({ mode = GameSession.Mode.SingleZone })
	-- Waits for the new session to replace the old one's level 1, which measure
	-- would otherwise take for the new one's.
	testsApi.afterTicks(1500, function()
		measure(1, function(bpm)
			ExtraMode.setActive(ExtraMode.Type.DOUBLE_TEMPO, false)
			assertBpm("double tempo", bpm, 230)
			finish()
		end)
	end)
end)
