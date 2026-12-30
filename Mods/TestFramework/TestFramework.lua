local Boss = require "necro.game.level.Boss"
local CurrentLevel = require "necro.game.level.CurrentLevel"
local Entities = require "system.game.Entities"
local Music = require "necro.audio.Music"
local ExtraMode = require "necro.game.data.modifier.ExtraMode"
local GameSession = require "necro.client.GameSession"
local Map = require "necro.game.object.Map"
local Object = require "necro.game.object.Object"
local Tile = require "necro.game.tile.Tile"
local Timer = require "system.utils.Timer"

local api = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"
local steps = require "TestFramework.steps"

-- Self-tests exercising the framework itself (api.lua's expectFail/crash
-- recovery machinery), not any particular mod under test.
api.registerTest({
	name = "checkFailureExpected",
	expectFail = true,
	onLoad = function()
		assert(false, "deliberately failing to exercise expectFail")
	end,
})

api.registerTest({
	name = "crashExpected",
	expectFail = true,
	onLoad = function()
		-- Deliberately calls a Synchrony API with invalid arguments, to
		-- exercise the framework recovering from an onLoad that crashes
		-- outright rather than failing an explicit assert().
		Map.getAll(nil, nil)
	end,
})

-- A test that never finishes must time out and let the next test run: the
-- tests after this one only run if it does.
api.registerTest({
	name = "frameworkTimeoutFailsAndContinues",
	expectFail = true,
	async = true,
	timeoutTicks = 200,
	onLoad = function() end,
})

-- A test that fails after a tick longer than its stallSeconds plays again.
-- With a limit of 0 every tick is a tick stall, so the first attempt fails and
-- the second passes. The count goes on across suites, so each suite plays two,
-- unless a suite stopped between them: then the next passes without a rerun.
local stallRetryAttempts = 0
api.registerTest({
	name = "frameworkStallRetryPlaysAgain",
	async = true,
	stallSeconds = 0,
	onLoad = function(_, finish)
		stallRetryAttempts = stallRetryAttempts + 1
		local first = stallRetryAttempts % 2 == 1
		api.afterTicks(5, function()
			finish(first and "the first attempt fails" or nil)
		end)
	end,
})

-- A timer due in the tick its test finishes never runs, so a chain of
-- timers ends with its test; the second test checks the first's.
local timerOutlivedItsTest = false
api.registerTest({
	name = "timersEndWithTheirTest",
	async = true,
	onLoad = function(_, finish)
		api.afterTicks(1, finish)
		api.afterTicks(1, function()
			timerOutlivedItsTest = true
		end)
	end,
})
api.registerTest({
	name = "timersEndWithTheirTestChecked",
	onLoad = function()
		assert(not timerOutlivedItsTest, "a timer ran in the tick its test finished")
	end,
})

-- Exercises observe(): the entrypoint's output must show this value next to
-- the PASS line. Also the quickest named test to run alone. The empty level
-- comes from a fixed run seed too.
api.registerTest({
	name = "observesFixedSeed",
	onLoad = function(seed)
		api.observe("seed", seed)
		assert(CurrentLevel.getSeed() == seed, "the level was not generated from the run seed")
	end,
})

-- The run seed of the natural levels here, and another one.
local SEED = 20240101
local OTHER_SEED = 777

-- Calls fn(x, y) for each tile within the loaded level's bounds.
local function forEachTile(fn)
	local x0, y0, width, height = Tile.getLevelBounds()
	for y = y0, y0 + height - 1 do
		for x = x0, x0 + width - 1 do
			fn(x, y)
		end
	end
end

-- Asserts that no entity is left but the player and what it holds.
-- Fails unless the run is in the mode GameSession.Mode names id.
local function assertMode(id)
	assert(GameSession.getCurrentModeID() == id, "playing " .. tostring(GameSession.getCurrentModeID()))
end

local function assertOnlyThePlayer()
	local player = fixtures.player()
	for entity in Entities.entitiesWithComponents({ "position" }) do
		local held = entity.item and entity.item.holder == player.id
		assert(entity.id == player.id or held, "an entity was left: " .. entity.name)
	end
end

-- Asserts that the level is empty: every tile LevelBorder but the player's
-- Floor, and no entity but the player and what it holds.
local function assertEmptyLevel()
	local player = fixtures.player()
	local others = {}
	forEachTile(function(x, y)
		local name = fixtures.tileName(x, y)
		local expected = (x == player.position.x and y == player.position.y) and "Floor" or "LevelBorder"
		if name ~= expected then
			others[#others + 1] = string.format("%s@%d,%d", name, x, y)
		end
	end)
	assert(#others == 0, "tiles: " .. table.concat(others, " ", 1, math.min(#others, 10)))
	assertOnlyThePlayer()
end

-- Without a levelGen, a test plays the empty level.
api.registerTest({
	name = "emptyLevelHoldsOnlyThePlayer",
	onLoad = function()
		assertEmptyLevel()
		assert(CurrentLevel.getNumber() == 1, "on level " .. CurrentLevel.getNumber())
	end,
})

-- A test plays an all-zones run unless its levelGen names a mode.
api.registerTest({
	name = "runsAreAllZonesByDefault",
	onLoad = function()
		assertMode("AllZones")
	end,
})

-- An empty levelGen plays the empty level in the mode it names.
api.registerTest({
	name = "emptyLevelGenSetsTheMode",
	levelGen = { type = "empty", mode = "SingleZone" },
	onLoad = function()
		assertMode("SingleZone")
		assertOnlyThePlayer()
	end,
})

-- A test plays its own run even when another run's start is still pending,
-- as a reload just after GameSession.start leaves one. Its beforeRun touches
-- the game, which only a self-test of the framework may, to leave that start.
api.registerTest({
	name = "runStartsAfterAPendingOne",
	levelGen = { type = "empty", mode = "SingleZone" },
	beforeRun = function()
		assert(GameSession.start({ mode = GameSession.Mode.AllZones }), "the leftover start was refused")
		assert(GameSession.hasPendingTransition(), "the leftover start left nothing pending")
	end,
	onLoad = function()
		assertMode("SingleZone")
	end,
})

-- The player lives on the empty level, and walks the floor openArena carves.
api.registerTest({
	name = "emptyLevelIsPlayable",
	noBeat = true,
	async = true,
	onLoad = function(_, finish)
		local health = fixtures.health()
		api.play({ "idle", "idle" }, nil, function()
			assert(fixtures.health() == health, "the player lost health on the empty level")
			fixtures.openArena(2)
			fixtures.movePlayer(2, 2)
			fixtures.assertAt(fixtures.player(), 2, 2, "movePlayer")
			api.play({ "left", "up" }, nil, function()
				fixtures.assertAt(fixtures.player(), 1, 1, "walking the carved floor")
				finish()
			end)
		end)
	end,
})

-- A natural levelGen plays the generated level, from its run seed.
api.registerTest({
	name = "naturalLevelIsGenerated",
	levelGen = { type = "natural", seed = SEED },
	onLoad = function(seed)
		local floors = 0
		forEachTile(function(x, y)
			local info = Tile.getInfo(x, y)
			if info and info.isFloor then
				floors = floors + 1
			end
		end)
		api.observe("floors", floors)
		assert(floors > 50, "only " .. floors .. " floor tiles")
		assert(seed == SEED, "onLoad was passed seed " .. seed)
		assert(CurrentLevel.getSeed() == seed, "the level was not generated from the run seed")
	end,
})

-- fixtures.priceTag finds a shop ware's price tag, and nil for an item with
-- none; fixtures.forSale says whether the ware has a tag and it is active.
api.registerTest({
	name = "priceTagAndForSale",
	levelGen = { type = "natural", seed = SEED },
	onLoad = function()
		local ware
		for entity in Entities.entitiesWithComponents({ "sale" }) do
			local tag = fixtures.priceTag(entity)
			if tag then
				assert(tag.id == entity.sale.priceTag, "the tag is the ware's own")
				ware = ware or entity
			end
		end
		assert(ware, "the level's shop has wares")
		assert(fixtures.forSale(ware) == true, "a shop ware is for sale")
		fixtures.priceTag(ware).priceTag.active = false
		assert(fixtures.forSale(ware) == false, "a ware whose tag is inactive is not for sale")
		local free = fixtures.spawn("Food1", 0, 0)
		assert(fixtures.priceTag(free) == nil, "a spawned item has no tag")
		assert(fixtures.forSale(free) == false, "a spawned item is not for sale")
	end,
})

-- zone and floor start the test there: zone 2's third floor, level 7 of
-- an all-zones run. Every level of the run carries the run seed.
api.registerTest({
	name = "levelGenStartsOnItsFloor",
	levelGen = { type = "natural", seed = SEED, zone = 2, floor = 3 },
	onLoad = function(seed)
		assert(CurrentLevel.getNumber() == 7, "on level " .. CurrentLevel.getNumber())
		assert(CurrentLevel.getZone() == 2, "in zone " .. CurrentLevel.getZone())
		assert(CurrentLevel.getSeed() == seed, "level 7 came from seed " .. CurrentLevel.getSeed())
	end,
})

-- secretRoom forces the run's first level's secret room, here the arena.
api.registerTest({
	name = "levelGenForcesSecretRoom",
	levelGen = { type = "natural", seed = SEED, secretRoom = "TravelRune2" },
	onLoad = function()
		local runes = 0
		for entity in Entities.entitiesWithComponents({ "trapTravel" }) do
			if entity.name == "TravelRune2" then
				runes = runes + 1
			end
		end
		assert(runes == 2, runes .. " arena runes")
		assert(api.levelSequence()[1].secretRoom == "TravelRune2", "the sequence lacks the arena")
	end,
})

-- A levelGen ends with its test, even one that times out: the next test's
-- run comes from its own seed.
api.registerTest({
	name = "runSeedTimesOut",
	levelGen = { type = "natural", seed = OTHER_SEED },
	expectFail = true,
	async = true,
	timeoutTicks = 300,
	onLoad = function()
		api.observe("seed", CurrentLevel.getSeed())
	end,
})

api.registerTest({
	name = "runSeedEndsWithItsTest",
	levelGen = { type = "natural", seed = SEED },
	onLoad = function(seed)
		assert(CurrentLevel.getSeed() == seed, "the level came from seed " .. CurrentLevel.getSeed())
	end,
})

-- newRun starts a run of the test's own, from its levelGen.
api.registerTest({
	name = "newRunStartsARun",
	async = true,
	onLoad = function(_, finish)
		api.newRun({ type = "natural", seed = OTHER_SEED }, function()
			assert(CurrentLevel.getSeed() == OTHER_SEED, "the run came from seed " .. CurrentLevel.getSeed())
			assert(CurrentLevel.getNumber() == 1, "on level " .. CurrentLevel.getNumber())
			finish()
		end)
	end,
})

-- newRun takes a run seed, so a test of several runs cannot replay one run by accident.
api.registerTest({
	name = "newRunRequiresASeed",
	onLoad = function()
		local ok, err = pcall(api.newRun, { type = "natural" }, function() end)
		assert(not ok and tostring(err):find("newRun takes a run seed", 1, true), "newRun ran without a seed")
	end,
})

-- The run's level sequence and its first level, as a string.
local function runFingerprint()
	local parts = {}
	local sequence = assert(api.levelSequence(), "the run has a level sequence")
	for index, level in ipairs(sequence) do
		parts[#parts + 1] = string.format("%d:%s/%s", index, tostring(level.secretRoom), tostring(level.boss))
	end
	local tiles = {}
	forEachTile(function(x, y)
		tiles[#tiles + 1] = fixtures.tileName(x, y):sub(1, 2)
	end)
	return table.concat(parts, ",") .. " " .. table.concat(tiles)
end

-- One run seed plays the same run every time, in either mode: the same level
-- sequence (secret rooms, bosses) and the same first level. Another seed
-- plays another run.
api.registerTest({
	name = "runSeedFixesTheRun",
	async = true,
	timeoutTicks = 30000,
	onLoad = function(_, finish)
		local runs = {
			{ mode = "AllZones", seed = OTHER_SEED },
			{ mode = "AllZones", seed = OTHER_SEED },
			{ mode = "SingleZone", seed = OTHER_SEED },
			{ mode = "SingleZone", seed = OTHER_SEED },
			{ mode = "AllZones", seed = OTHER_SEED + 1 },
		}
		local prints = {}
		local function nextRun(index)
			if index > #runs then
				assert(prints[1] == prints[2], "an all-zones run seed played two different runs")
				assert(prints[3] == prints[4], "a single-zone run seed played two different runs")
				assert(prints[1] ~= prints[5], "two run seeds played the same run")
				finish()
				return
			end
			local run = runs[index]
			api.newRun({ type = "natural", seed = run.seed, mode = run.mode }, function()
				prints[index] = runFingerprint()
				nextRun(index + 1)
			end)
		end
		nextRun(1)
	end,
})

-- A natural levelGen names its run seed, an integer; an empty one takes none.
-- Each malformed levelGen fails its test before the run starts.
for name, case in pairs({
	NoSeed = { levelGen = { type = "natural" }, error = "names its run seed" },
	FractionalSeed = { levelGen = { type = "natural", seed = 1.5 }, error = "names its run seed" },
	SeedFunction = {
		levelGen = {
			type = "natural",
			seed = function()
				return SEED
			end,
		},
		error = "names its run seed",
	},
	EmptyWithSeed = { levelGen = { type = "empty", seed = SEED }, error = "takes only mode, not seed" },
}) do
	api.registerTest({
		name = "levelGenSeedRules" .. name,
		expectFail = case.error,
		beforeRun = function(test)
			test.levelGen = case.levelGen
			test.onLoad = function() end
		end,
	})
end

-- A later level of an empty run is empty too, once it has settled.
api.registerTest({
	name = "emptyRunLaterLevelIsEmpty",
	levelGen = { type = "empty", mode = "SingleZone" },
	noBeat = true,
	async = true,
	onLoad = function(_, finish)
		-- A level change requested as the first level loads is dropped.
		api.afterTicks(30, function()
			GameSession.goToLevel(2)
			local function whenLoaded()
				if CurrentLevel.isLoading() or CurrentLevel.getNumber() ~= 2 then
					api.afterTicks(10, whenLoaded)
					return
				end
				api.afterTicks(100, function()
					assertEmptyLevel()
					finish()
				end)
			end
			whenLoaded()
		end)
	end,
})

-- newRun calls back on its own run's first level, even when the test left a
-- level change pending, whose level loads before that run starts.
api.registerTest({
	name = "newRunWaitsOutAPendingLevelChange",
	async = true,
	onLoad = function(_, finish)
		GameSession.goToLevel(2)
		assert(GameSession.hasPendingTransition(), "the level change left nothing pending")
		api.newRun({ type = "natural", seed = OTHER_SEED }, function()
			assert(CurrentLevel.getSeed() == OTHER_SEED, "the run came from seed " .. CurrentLevel.getSeed())
			assert(CurrentLevel.getNumber() == 1, "on level " .. CurrentLevel.getNumber())
			assert(not GameSession.hasPendingTransition(), "a transition is still pending")
			finish()
		end)
	end,
})

-- registerTest tags each test with the file that called it, and a file
-- selection keeps the tests of its files. Tests registered in a loop share the
-- tag of the file whose loop made them.
local selfTagged = {}
for index = 1, 2 do
	local test = {
		name = "fileTagFromLoop" .. index,
		onLoad = function()
			api.observe("file", selfTagged[index].file)
			-- Not a plain "<mod>.lua" string, which install-mods would try to rewrite.
			assert(selfTagged[index].file == "TestFramework" .. ".lua", "a loop-registered test has the wrong file tag")
		end,
	}
	selfTagged[index] = test
	api.registerTest(test)
end

local explicitFileTest
explicitFileTest = {
	name = "fileTagExplicit",
	file = "other-tests.lua",
	onLoad = function()
		assert(explicitFileTest.file == "other-tests.lua", "registerTest overwrote an explicit file")
	end,
}
api.registerTest(explicitFileTest)

-- Lists the names of the tests that selectors select from testList, then
-- the selectors that select none, as "a b | c".
local function selection(selectors, testList, statistical)
	local selected, unmatched = api.selectTests(selectors, testList, statistical)
	local result = {}
	for _, test in ipairs(selected) do
		result[#result + 1] = test.name
	end
	return table.concat(result, " ") .. " | " .. table.concat(unmatched, " ")
end

-- The selectors of the `run` procedure: a name, a mod, a basename, MOD#STEM.
api.registerTest({
	name = "selectorMatching",
	onLoad = function()
		local a = { name = "a", mod = "Alpha", file = "a-tests.lua" }
		local b = { name = "b", mod = "Beta", file = "b-tests.lua" }
		local untagged = { name = "untagged" }
		local testList = { a, b, untagged }
		local function check(selectors, expected)
			local actual = selection(selectors, testList)
			assert(actual == expected, table.concat(selectors, ",") .. " selected " .. actual)
		end
		check({}, "a b untagged | ")
		check({ "a-tests.lua" }, "a untagged | ")
		check({ "b" }, "b | ")
		check({ "Alpha" }, "a | ")
		check({ "Beta#b-tests" }, "b | ")
		check({ "Alpha#b-tests" }, " | Alpha#b-tests")
		check({ "a", "Beta" }, "a b | ")
		check({ "nobody" }, " | nobody")
		-- An untagged test alone does not satisfy a file selector.
		check({ "c-tests.lua" }, "untagged | c-tests.lua")
	end,
})

-- A statistical test plays only in a run that asks for statistical tests,
-- or that names it; a file or mod selector that selects only statistical
-- tests still matches.
api.registerTest({
	name = "statisticalSelection",
	onLoad = function()
		local plain = { name = "plain", mod = "Alpha", file = "a-tests.lua" }
		local odds = { name = "odds", mod = "Alpha", file = "a-tests.lua", statistical = true }
		local lone = { name = "lone", mod = "Beta", file = "b-tests.lua", statistical = true }
		local testList = { plain, odds, lone }
		local function check(selectors, statistical, expected)
			local actual = selection(selectors, testList, statistical)
			local what = table.concat(selectors, ",") .. (statistical and " with statistical" or "")
			assert(actual == expected, what .. " selected " .. actual)
		end
		check({}, false, "plain | ")
		check({}, true, "plain odds lone | ")
		check({ "a-tests.lua" }, false, "plain | ")
		check({ "a-tests.lua" }, true, "plain odds | ")
		check({ "odds" }, false, "odds | ")
		check({ "Alpha" }, false, "plain | ")
		check({ "b-tests.lua" }, false, " | ")
		check({ "Beta" }, false, " | ")
		check({ "Beta#b-tests" }, true, "lone | ")
	end,
})

-- registerTest tags a test with its file's mod too.
local modTagged
modTagged = {
	name = "modTagFromCaller",
	onLoad = function()
		assert(modTagged.mod == "TestFramework", "the mod tag is " .. tostring(modTagged.mod))
	end,
}
api.registerTest(modTagged)

-- A reload of a test file during a suite, without one of api.lua, registers
-- the file's tests again; the suite must run the new registration, whose
-- closures share state with the event handlers the reload added. The first
-- test re-registers the second, as such a reload does.
local reregistered = false
api.registerTest({
	name = "suiteRunsReregisteredTest",
	onLoad = function()
		reregistered = true
		api.registerTest({
			name = "suiteRunsReregisteredTestAfter",
			onLoad = function() end,
		})
	end,
})
api.registerTest({
	name = "suiteRunsReregisteredTestAfter",
	onLoad = function()
		assert(not reregistered, "the suite ran the registration from before the reload")
	end,
})

api.registerTest({
	name = "missingExpectedFiles",
	onLoad = function()
		local expected = { ["a.lua"] = true, ["b.lua"] = true, ["c.lua"] = true }
		local missing = api.missingFiles(expected, { { file = "b.lua" }, { name = "untagged" } })
		assert(table.concat(missing, " ") == "a.lua c.lua", "missing: " .. table.concat(missing, " "))
		assert(#api.missingFiles({}, {}) == 0, "nothing expected, yet something is missing")
	end,
})

-- A file that registers after the wait began ends the wait.
api.registerTest({
	name = "expectWaitSeesLateFile",
	async = true,
	onLoad = function(_, finish)
		local testList = {}
		local registered = false
		api.waitForFiles({ ["late.lua"] = true }, testList, 1000, function()
			finish(not registered and "ready before late.lua registered" or nil)
		end, function()
			finish("timed out with late.lua registered")
		end)
		api.afterTicks(10, function()
			registered = true
			table.insert(testList, { file = "late.lua" })
		end)
	end,
})

-- An expected file that never registers ends the wait after its timeout.
api.registerTest({
	name = "expectWaitTimesOut",
	async = true,
	onLoad = function(_, finish)
		local waited = false
		api.waitForFiles({ ["never.lua"] = true }, {}, 50, function()
			finish("ready with never.lua missing")
		end, function(missing)
			assert(table.concat(missing, " ") == "never.lua", "missing: " .. table.concat(missing, " "))
			finish(not waited and "timed out early" or nil)
		end)
		api.afterTicks(40, function()
			waited = true
		end)
	end,
})

-- Asserts that the test's tempo set the music's speed to expected, and that
-- the music plays at about that speed: within 2%, since the game's own
-- corrections hold the pitch up to about 1% off (fixtures.musicSpeed).
local function assertSpeed(expected)
	local speed = fixtures.musicSpeed()
	assert(speed == expected, string.format("the tempo is %s, not %s", tostring(speed), tostring(expected)))
	local pitch = Music.getEffectivePitch()
	assert(math.abs(pitch / expected - 1) < 0.02, "the music plays at " .. pitch .. " times its speed")
end

-- Spawns a Slime3, which moves once per beat, and passes done the moves the
-- slime made in the given ticks.
local function slimeMoves(ticks, done)
	fixtures.openArena(6)
	local slime = fixtures.spawn("Slime3", 3, 3)
	local moves = 0
	local lastX = slime.position.x
	local lastY = slime.position.y
	local ticksLeft = ticks
	local function sample()
		if slime.position.x ~= lastX or slime.position.y ~= lastY then
			moves = moves + 1
			lastX = slime.position.x
			lastY = slime.position.y
		end
		ticksLeft = ticksLeft - 1
		if ticksLeft > 0 then
			api.afterTicks(1, sample)
		else
			done(moves)
		end
	end
	sample()
end

-- Beat-mode tests play at 8 times the music's speed unless they set tempo.
-- At normal speed a Slime3 moves about twice in 1000 ticks.
api.registerTest({
	name = "tempoDefaultsToEight",
	async = true,
	onLoad = function(_, finish)
		slimeMoves(1000, function(moves)
			api.observe("moves", moves)
			assertSpeed(8)
			assert(moves >= 8, "the slime moved only " .. moves .. " times")
			finish()
		end)
	end,
})

-- tempo = 1 plays a beat-mode test at the music's normal speed.
api.registerTest({
	name = "tempoOneIsNormalSpeed",
	tempo = 1,
	async = true,
	onLoad = function(_, finish)
		slimeMoves(1000, function(moves)
			api.observe("moves", moves)
			assertSpeed(1)
			assert(moves <= 3, "the slime moved " .. moves .. " times")
			finish()
		end)
	end,
})

-- No-beat tests keep the music at its normal speed.
api.registerTest({
	name = "tempoIgnoredInNoBeat",
	noBeat = true,
	async = true,
	onLoad = function(_, finish)
		api.afterTicks(100, function()
			assertSpeed(1)
			finish()
		end)
	end,
})

-- A steps scene runs its recorded steps in order, on an arena carved first.
steps.noBeat.scene("stepsRunInOrder", function(s)
	local slime = s.spawn("Slime", 2, 0)
	s.expect(slime, { position = { 2, 0 }, health = 1, type = "Slime" })
	for x = 1, 2 do
		s.player.right()
		s.expect(s.player, { position = { 1, 0 } })
		s.expect(slime, x == 1 and { position = { 2, 0 } } or s.gone)
	end
	s.player.left()
	s.expect(s.player, { position = { 0, 0 } })
	local blocker = s.spawn("Slime", -1, 0)
	s.later(Object).delete(blocker)
	s.expect(blocker, s.gone)
	local start
	s.call(function()
		start = Timer.getGlobalTime()
	end)
	s.delay(300)
	s.call(function()
		local waited = Timer.getGlobalTime() - start
		assert(waited >= 0.3, string.format("s.delay(300) waited %.3f s", waited))
		assert(s.player.entity == fixtures.player(), "s.player.entity is the player in s.call")
	end)
	-- More steps that finish at once than pcalls can nest.
	-- An all-zones run starts Cadence at 6 health.
	for _ = 1, 300 do
		s.expect(s.player, { health = 6 })
	end
end)

-- The builder sets the run: the character plays as it says.
steps.noBeat.scene("stepsBuilderSetsTheCharacter", function(s)
	s.character("Dove")
	s.expect(s.player, { type = "Dove" })
end)

-- A failing step fails the test, naming the builder's line and step number.
steps.noBeat.scene("stepsFailureNamesItsLine", function(s)
	s.expectFail("TestFramework%.lua:%d+: step 1: expected the player at")
	s.expect(s.player, { position = { 1, 1 } })
end)

-- Reading a handle in the builder fails the test before its run starts.
steps.noBeat.scene("stepsBuilderCannotReadTheGame", function(s)
	s.expectFail("TestFramework%.lua:%d+: the Slime spawned at %(1,0%) has no field position while the builder runs")
	local slime = s.spawn("Slime", 1, 0)
	assert(slime.position)
end)

steps.noBeat.scene("stepsBuilderCannotReadThePlayer", function(s)
	s.expectFail("TestFramework%.lua:%d+: the player has no field position while the builder runs")
	assert(s.player.position)
end)

-- An error in an s.call fails the test, naming the builder's line too.
steps.noBeat.scene("stepsCallErrorNamesItsLine", function(s)
	s.expectFail("TestFramework%.lua:%d+: step 1: .*TestFramework%.lua:%d+: deliberate")
	s.call(function()
		error("deliberate")
	end)
end)

-- A scene runs each check after the action at its index settles, given the
-- setup's state and whether the action resolved. The second check fails on
-- purpose, so a scene that never runs its checks XPASSes, and one that runs
-- them at the wrong index fails another way.
local sceneChecksRun = {}
fixtures.scene({
	name = "sceneRunsChecksByIndex",
	actions = { "right", "right", "left" },
	expectFail = "check 2 ran after check 1 at %(2,0%), resolved, with the setup's state",
	setup = function()
		sceneChecksRun = {}
		return { fromSetup = true }
	end,
	checks = {
		[1] = function()
			sceneChecksRun[#sceneChecksRun + 1] = 1
		end,
		[2] = function(state, resolved)
			local position = fixtures.player().position
			error(string.format(
				"check 2 ran after check %s at (%d,%d), %s, with %s",
				table.concat(sceneChecksRun, ","),
				position.x,
				position.y,
				resolved and "resolved" or "unresolved",
				state.fromSetup and "the setup's state" or "another state"
			))
		end,
	},
})

-- play calls afterEach with each action's index and name, and whether the
-- turn advanced: a diagonal, which Cadence ignores, does not. Then finished.
api.registerTest({
	name = "playReportsEachAction",
	noBeat = true,
	async = true,
	onLoad = function(_, finish)
		fixtures.openArena(3)
		local seen = {}
		api.play({ "right", "up_right", "left" }, function(index, name, resolved)
			seen[#seen + 1] = string.format("%d:%s:%s", index, name, tostring(resolved))
		end, function()
			local got = table.concat(seen, " ")
			assert(got == "1:right:true 2:up_right:false 3:left:true", "afterEach saw " .. got)
			finish()
		end)
	end,
})

-- The item helpers: grant gives the player items, which carried, carries,
-- countCarried and slotItem then see, and itemsAt and itemsNear find the
-- unheld items on the floor, not the held ones.
api.registerTest({
	name = "itemHelpers",
	onLoad = function()
		fixtures.openArena(3)
		local before = fixtures.carried()
		assert(not fixtures.carries("RingCourage"), "the player starts with a ring: " .. before)
		assert(fixtures.slotItem("ring") == "none", "the ring slot holds " .. fixtures.slotItem("ring"))
		fixtures.grant({ "RingCourage", "Food1" })
		assert(fixtures.carries("RingCourage"), "grant gave no ring: " .. fixtures.carried())
		local rings = fixtures.countCarried("RingCourage")
		assert(rings == 1, "the player carries " .. rings .. " rings")
		assert(fixtures.countCarried("Torch2") == 0, "countCarried counts an item the player lacks")
		assert(fixtures.slotItem("ring") == "RingCourage", "the ring slot holds " .. fixtures.slotItem("ring"))
		local names = {}
		for name in (before .. ",Food1,RingCourage"):gmatch("[^,]+") do
			names[#names + 1] = name
		end
		table.sort(names)
		local expected = table.concat(names, ",")
		assert(fixtures.carried() == expected, "carried " .. fixtures.carried() .. ", not " .. expected)
		fixtures.spawn("Food2", 2, 0)
		fixtures.spawn("Food3", -1, 1)
		fixtures.spawn("Food3", -1, 1)
		local here = table.concat(fixtures.itemsAt(-1, 1), ",")
		assert(here == "Food3,Food3", "items at (-1,1): " .. here)
		assert(#fixtures.itemsAt(0, 0) == 0, "itemsAt saw the player's held items")
		local near = table.concat(fixtures.itemsNear(1), " ")
		assert(near == "Food3@-1,1 Food3@-1,1", "items near: " .. near)
		near = table.concat(fixtures.itemsNear(2), " ")
		assert(near == "Food2@2,0 Food3@-1,1 Food3@-1,1", "items within 2: " .. near)
	end,
})

-- levelGen.boss sets the boss of a boss level: Death Metal in zone 1, whose
-- boss level holds King Conga unless told otherwise.
api.registerTest({
	name = "levelGenSetsTheBoss",
	levelGen = { type = "natural", seed = SEED, floor = 4, mode = "SingleZone", boss = Boss.Type.DEATH_METAL },
	onLoad = function()
		local bosses = {}
		for entity in Entities.entitiesWithComponents({ "boss" }) do
			bosses[#bosses + 1] = entity.name
		end
		table.sort(bosses)
		local found = table.concat(bosses, ",")
		assert(found == "Deathmetal", "the boss level holds " .. found)
	end,
})

-- levelGen.extraMode plays the run in that extra mode, and not in no-beat mode.
api.registerTest({
	name = "levelGenSetsTheExtraMode",
	levelGen = { type = "natural", seed = SEED, extraMode = ExtraMode.Type.NO_RETURN },
	onLoad = function()
		assert(ExtraMode.isActive(ExtraMode.Type.NO_RETURN), "the run is not in no-return mode")
		assert(not ExtraMode.isActive(ExtraMode.Type.NO_BEAT), "the run is in no-beat mode too")
	end,
})

-- What beforeRun changes is checked as registerTest checks a test: a zone
-- outside levelGen fails the test before its run starts.
api.registerTest({
	name = "beforeRunIsChecked",
	expectFail = "zone is levelGen.zone now",
	beforeRun = function(test)
		test.zone = 2
		test.onLoad = function() end
	end,
})

-- registerTest turns a malformed test into one that fails with why it is
-- malformed, so the rest of its file still registers; malformedReason says why.
-- A self-test cannot register a malformed test, which would stay registered
-- and fail every later suite, so this checks malformedReason itself.
api.registerTest({
	name = "malformedTestsAreRejected",
	onLoad = function()
		local cases = {
			{ test = { zone = 2 }, error = "zone is levelGen.zone now" },
			{ test = { levelGen = { type = "generated" } }, error = 'levelGen.type must be "natural" or "empty"' },
			{ test = { levelGen = { type = "empty", floor = 2 } }, error = "an empty levelGen takes only mode, not floor" },
			{ test = { expectFail = 1 }, error = "expectFail must be a boolean or a pattern string" },
			{ test = { levelGen = { type = "natural", seed = SEED }, expectFail = "x" }, error = nil },
		}
		for _, case in ipairs(cases) do
			local got = api.malformedReason(case.test)
			assert(got == case.error, string.format("expected %s, got %s", tostring(case.error), tostring(got)))
		end
	end,
})

print("[TestFramework] ready")
