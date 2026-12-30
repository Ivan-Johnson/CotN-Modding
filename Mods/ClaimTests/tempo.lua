local Beatmap = require "necro.audio.Beatmap"
local CurrentLevel = require "necro.game.level.CurrentLevel"
local ExtraMode = require "necro.game.data.modifier.ExtraMode"
local GameSession = require "necro.client.GameSession"

local testsApi = require "TestFramework.api"

-- Each test reads the player's beatmap, the music time of each of its beats,
-- and checks the tempo in beats per minute. Music time is the song's position,
-- so a beat lasts as many seconds of it at any test tempo. The beatmap holds
-- every beat of the song from the tick the level's song starts, so a test
-- reads it at once, with no wait that load could stretch past the player's
-- death, which empties it (testing.md, "Clocks").

-- Calls done(bpm) with the tempo of the given level, averaged over the whole
-- song: its first beats can come out a few percent off.
local function measure(level, done)
	local waited = 0
	local function poll()
		-- The level, the song and the beatmap change on the same tick; the
		-- beatmap is empty until the song starts.
		local beatmap = Beatmap.getPrimary()
		local count = beatmap:getBeatCount()
		if CurrentLevel.getNumber() ~= level or count < 2 then
			local message = string.format("level %d's song still not playing after %d ticks, on level %d", level, waited,
				CurrentLevel.getNumber())
			assert(waited < 10000, message)
			waited = waited + 1
			testsApi.afterTicks(1, poll)
			return
		end
		done(60 * (count - 1) / (beatmap.getBeatAt(count) - beatmap.getBeatAt(1)))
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
		levelGen = {
			type = "natural",
			seed = 20240101,
			zone = fields.zone,
			extraMode = fields.extraMode,
			mode = "SingleZone",
		},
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

levelsTest("tempoDoubleTempoModeDoubles", { extraMode = ExtraMode.Type.DOUBLE_TEMPO }, { 230 })
