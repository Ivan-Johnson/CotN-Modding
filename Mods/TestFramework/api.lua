local CurrentLevel = require "necro.game.level.CurrentLevel"
local Entities = require "system.game.Entities"
local GameSession = require "necro.client.GameSession"
local Object = require "necro.game.object.Object"
local Tile = require "necro.game.tile.Tile"
local ExtraMode = require "necro.game.data.modifier.ExtraMode"
local Tick = require "necro.cycles.Tick"
local Action = require "necro.game.system.Action"
local Input = require "necro.client.Input"
local Turn = require "necro.cycles.Turn"
local Player = require "necro.game.character.Player"
local Beatmap = require "necro.audio.Beatmap"
local Music = require "necro.audio.Music"
local TimeScale = require "necro.audio.TimeScale"
local FileIO = require "system.game.FileIO"
local Ipc = require "IpcFramework.ipc"

--[[
Generic, reusable test-running framework. Any mod may contribute test cases
by requiring this module and calling registerTest() at load-time - see the
registerTest doc comment below for the test table's shape. This module
deliberately never requires (or otherwise depends on) any particular mod
under test: the dependency direction runs the other way, with each mod under
test optionally requiring *this* module. That keeps this test framework
reusable across multiple mods, and means a mod under test never needs to
declare a dependency on this test-only mod, so players installing it don't
need this mod installed too.
]]
-- The run seed of every empty-level run. A natural levelGen names its own,
-- with no default (Docs/Adr/0016).
local EMPTY_RUN_SEED = 20240101

-- Ticks since the suite loaded, counted by the TestFrameworkTimers handler.
-- Test durations are in ticks, which run over 1000 a second on an idle
-- machine and slow down on a loaded one (testing.md, "Clocks").
local tickCount = 0

-- Prints a PASS/FAIL/XFAIL/XPASS line, which
-- `Mods/LiveGame/itj-impure-tests.bash` parses into the run's results.
-- elapsedTicks is optional; when given, the line ends with the duration.
local function log(status, name, reason, elapsedTicks)
	local line = string.format("[TestFramework] %s %s", status, name)
	if reason then
		line = line .. ": " .. reason
	end
	if elapsedTicks then
		line = string.format("%s (%d ticks)", line, elapsedTicks)
	end
	print(line)
end

--[[
tests: queued via registerTest(), and run one at a time, each in a run of its
own that the framework starts (Docs/Adr/0012). A test is a table:
  name (string, required) - unique id, prefixes this test's PASS/FAIL lines;
    registering the same name again replaces the earlier test
  levelGen (table?)       - the run the test plays. Without it, or with
    { type = "empty", mode = ... }, the test plays the empty level: the
    run's first floor, every tile LevelBorder but the player's own Floor, no
    entity but the player and what it holds. mode is as below. Carve floor
    with fixtures.openArena. Every later level the run loads, e.g. through
    GameSession.goToLevel, is emptied the same way in the framework's
    levelLoad handler, and its late entities deleted within a few ticks: a
    test that waits for the level's number and then lets it settle, as the
    emptyRunLaterLevelIsEmpty self-test does, finds it empty. With
    { type = "natural", ... }, it plays the levels the game generates, from
    these fields:
      seed (integer, required): the run seed. The run's level sequence
        (each level's secret room, its bosses) and every level in it are
        generated from it, so one seed plays the same run every time.
        Copies hypothesis's @seed, with no default (Docs/Adr/0016);
      zone (default 1), floor (default 1): the level the test starts on;
      mode: "AllZones" (default) or "SingleZone";
      secretRoom: e.g. "TravelRune2", the secret room of the run's first
        level, which no later level then has;
      boss: a Boss.Type for every boss level;
      extraMode: an ExtraMode.Type to play in; every other extra mode is off.
    Each applies to this test's runs only, however the test ends.
  character (string?)     - entity type name to play as (default "Cadence");
    without a default, a test would play whoever the previous test played
  expectFail (boolean|string?) - marks this test as expected to fail (default:
    false). A failing/crashing onLoad is then logged as XFAIL instead of FAIL
    (still an overall suite success), and an onLoad that runs to completion
    without failing is logged as XPASS (an anomaly worth investigating: either
    the bug this test guards against got fixed, or the test itself broke). A
    string is a Lua pattern the failure's message must match: a failure it
    does not match is FAIL. Copies pytest's xfail(strict=True); a Lua error
    has no type for raises= to narrow by, so the string matches the message,
    as pytest.raises's match= does
  noBeat (boolean?)       - plays in no-beat mode, where beats pass only when
    the player acts, so a test can step enemies one action at a time; delayed
    effects such as traps still land in real time (AuthoredDocs/Src/testing.md,
    "No-beat mode")
  statistical (boolean?)  - marks a statistical test (Mods/GLOSSARY.md):
    it plays only in a run that names it or asks for statistical tests
    (`test-harness run --statistical`), and always at its full sample.
    Copies a custom pytest marker with the `--runslow` option of pytest's
    "Control skipping of tests according to command line option" example,
    which adds the marked tests to a run that otherwise skips them; unlike
    it, a run that names the test plays it (Docs/Adr/0017)
  tempo (number?)         - how many times its normal speed a beat-mode test
    plays the music, and with it the game (default 8, the most the game
    allows); 1 plays it at normal speed, e.g. to measure a tempo trap.
    No-beat tests ignore it. It is never removed mid-test, since removing it
    stalls the beat; a session the test starts itself plays at normal speed
  async (boolean?)        - lets onLoad outlive its own return: the test then
    ends only when onLoad's second argument, finish, is called (finish() passes,
    finish(message) fails). Drive the game with afterTicks and play below; an
    error raised inside any callback they run fails the test
  file (string?)          - the basename of the file that registers this test,
    e.g. "weapons.lua"; registerTest fills it in from its caller, with the
    fields mod (the mod's name) and source (its installed path), so set
    them only when a shared helper module registers the test for another
    file (a helper can pass the three values api.callerFile() returns).
    A test with no file matches every file selector (see selects)
  stallSeconds (number?)  - the longest a tick of an async test may take, in
    seconds of the song's raw time (Music.getRawTime), which keeps to the
    wall clock; default DEFAULT_STALL_SECONDS. Copies pytest-rerunfailures'
    @pytest.mark.flaky(reruns=2, condition=...), its reruns logged as
    RERUN lines as that plugin reports them, but the condition is the
    framework's own: a failure after a tick stall (Mods/GLOSSARY.md), a
    tick longer than this outside a level load (Docs/Adr/0018). A timeout,
    which ticks count, and an expectFail test are not rerun
  timeoutTicks (integer?) - overrides TEST_TIMEOUT_TICKS, the ticks the test
    may take from its "Running" line, level load included, before it fails
    with "timed out" and the next test runs
  beforeRun (function(test)?) - runs when the test is next, before its run
    starts, on a copy of the test table that it may change: set any field
    above, and onLoad. It must not touch the game, which still holds the
    last test's level; only a self-test of this framework that needs the
    game left in some state may. An error in it fails the test without
    starting a run
  onLoad (function(seed, finish), required unless beforeRun sets it)
    - runs once the level has loaded (and, for the empty level, emptied),
      and is passed its run's seed: its levelGen's, or the empty level's
      fixed one; call the builtin assert(condition, reason) once per
      assertion. A failing assert aborts the rest of this test's onLoad
      (later assertions in the same test are skipped, since they may rely on
      the failed one having held). To report a value, call
      api.observe(key, value) (defined below). Any other Lua error raised from onLoad
      (e.g. a bad API call) is caught and treated the same as a failing
      assert
]]
-- The character a test plays unless it names one.
local DEFAULT_CHARACTER = "Cadence"

-- The character a test plays: its own, or the default. test may be nil.
local function testCharacter(test)
	return test and test.character or DEFAULT_CHARACTER
end

-- The GameSession.Mode name a run plays: its levelGen's mode, or AllZones
-- for a test with no levelGen or no mode.
local function runMode(run)
	return run and run.mode or "AllZones"
end

-- Whether a run (a levelGen, or nil) plays the levels the game generates
-- rather than the empty level.
local function isNatural(run)
	return run ~= nil and run.type == "natural"
end

-- The seed a run (a levelGen, or nil) is generated from.
local function runSeed(run)
	return isNatural(run) and run.seed or EMPTY_RUN_SEED
end

local tests = {}
-- The running suite's remaining tests, as registered when it started;
-- runNextTest runs a copy of each one's latest registration.
local queue = {}
-- Whether a suite is running, from its run call to its completion line.
local running = false
-- The `run` call of the running suite, which its end replies to.
local suiteCall = nil
local currentTest = nil
local suiteStartedAt = nil
-- The longest tick a test may take unless it sets stallSeconds: over twice
-- the longest an idle machine takes outside a level load, about 45 ms.
local DEFAULT_STALL_SECONDS = 0.1
-- The failure of a test that took over its timeoutTicks.
local TIMED_OUT = "timed out"
-- How many times in all a test that fails after a tick stall plays.
local STALL_ATTEMPTS = 3
-- How many times each test of the running suite has played after a tick stall.
local stallAttempts = {}

-- The basename of the file whose code called the function that calls this
-- (registerTest, or a helper that registers tests for its caller, like
-- fixtures.scene), then its mod's name and its path as FileIO names it, from
-- the location prefix of a Lua error ("<Bundle>/<Mod>/<file>.lua:N: ...").
-- Level 5 is that caller: 1 is the function below, 2 is pcall, 3 is
-- callerFile, 4 is the function that calls it.
-- (A caller that tail-calls registerTest drops out of the stack; set `file`
-- explicitly there.) Returns nil if the message has an unexpected shape, which
-- makes the test match every file selector.
local function callerFile()
	local _, message = pcall(function()
		error("x", 5)
	end)
	local location = message:match("^(.-):%d+: x$")
	if not location then
		return nil
	end
	return location:match("([^/]*)$"), location:match("^[^/]+/([^/]+)/"), "mods/" .. location
end

-- The set of a list's strings.
local function setOf(list)
	local files = {}
	for _, file in ipairs(list) do
		files[file] = true
	end
	return files
end

-- Whether a selector of the `run` procedure selects the test: "MOD#STEM"
-- selects the tests of MOD/STEM.lua, a basename ending in ".lua" the tests
-- of every file with that name, and anything else the test of that name and
-- every test of the mod of that name. A test with no file is selected by
-- every file selector (fail safe).
local function selects(selector, test)
	local mod, stem = selector:match("^([^#]+)#(.+)$")
	if mod then
		return test.mod == mod and test.file == stem .. ".lua"
	elseif selector:match("%.lua$") then
		return test.file == nil or test.file == selector
	end
	return test.name == selector or test.mod == selector
end

-- The tests of testList that any of selectors selects, in order (all of
-- them when selectors is empty), then the selectors that select no test.
-- A statistical test is left out unless statistical is set or a selector is
-- its name, though it still counts as a match. A test with no file does not
-- count as a match for a file selector.
local function selectTests(selectors, testList, statistical)
	local selected = {}
	local matched = {}
	local unmatched = {}
	for _, test in ipairs(testList) do
		local keep = #selectors == 0
		local named = false
		for _, selector in ipairs(selectors) do
			if selects(selector, test) then
				keep = true
				matched[selector] = matched[selector] or test.file ~= nil or not selector:match("%.lua$")
			end
			named = named or selector == test.name
		end
		if keep and (statistical or named or not test.statistical) then
			selected[#selected + 1] = test
		end
	end
	for _, selector in ipairs(selectors) do
		if not matched[selector] then
			unmatched[#unmatched + 1] = selector
		end
	end
	return selected, unmatched
end

-- Counts both regular failures and unexpected passes (XPASS)
local failureCount = 0

-- Reports a value the running test observed, as an "OBSERVED" line beside
-- the test's PASS/FAIL line, so a test can answer a question about the game
-- instead of only asserting. Call it from onLoad; value is printed with
-- tostring().
local function observe(key, value)
	assert(currentTest, "observe may only be called from a running test's onLoad")
	print(string.format("[TestFramework] OBSERVED %s %s=%s", currentTest.name, key, tostring(value)))
end

-- Why an empty levelGen is malformed: a field other than type and mode, which
-- only a natural levelGen reads. nil if it is well formed.
local function emptyLevelGenExtra(levelGen)
	for key in pairs(levelGen) do
		if key ~= "type" and key ~= "mode" then
			return "an empty levelGen takes only mode, not " .. tostring(key)
		end
	end
	return nil
end

local function isInteger(value)
	return type(value) == "number" and value % 1 == 0
end

-- Why a test's levelGen (or nil) is malformed, or nil if it is well formed.
local function levelGenError(levelGen)
	if levelGen == nil then
		return nil
	elseif levelGen.type == "empty" then
		return emptyLevelGenExtra(levelGen)
	elseif levelGen.type ~= "natural" then
		return 'levelGen.type must be "natural" or "empty"'
	elseif not isInteger(levelGen.seed) then
		return "a natural levelGen names its run seed: levelGen.seed, an integer"
	end
	return nil
end

-- Why a test table is malformed, or nil if it is well formed. Exported for
-- the framework's self-tests.
local function malformedReason(test)
	local expectFailType = type(test.expectFail)
	return test.zone ~= nil and "zone is levelGen.zone now"
		or levelGenError(test.levelGen)
		or expectFailType ~= "nil"
			and expectFailType ~= "boolean"
			and expectFailType ~= "string"
			and "expectFail must be a boolean or a pattern string"
		or nil
end

local function registerTest(test)
	assert(type(test.name) == "string", "registerTest requires a name")
	assert(
		type(test.onLoad) == "function" or type(test.beforeRun) == "function",
		"registerTest requires an onLoad or beforeRun callback"
	)
	-- A malformed test fails when it runs, rather than stopping its file's
	-- other tests from registering.
	local malformed = malformedReason(test)
	if malformed then
		test.expectFail = nil
		test.levelGen = nil
		test.onLoad = function()
			error(malformed, 0)
		end
	end
	if not test.file then
		test.file, test.mod, test.source = callerFile()
	end
	-- A reload can run a mod's load-time registerTest() calls again against
	-- this same module instance, so a repeated name replaces its earlier
	-- test instead of queueing a second run of it.
	for index, existing in ipairs(tests) do
		if existing.name == test.name then
			tests[index] = test
			return
		end
	end
	table.insert(tests, test)
end

-- The levelGen of the run the current test plays: its own, or the one it
-- last passed to newRun; nil for the empty level and between tests.
local currentRun = nil
-- The level sequence of the current run, as the game finished it.
local sequenceSeen = nil
-- Level loads since this module loaded, counted by TestFrameworkRunOnLoad.
local levelLoads = 0
-- levelLoads when the game last accepted a run start, a test's own or
-- newRun's, so that the next load is that run's first level. newRun clears it
-- until its own start is accepted.
local runStartLoads = nil

-- Turns every extra mode off, so a test's mode does not outlive it.
local function extraModesOff()
	for _, mode in pairs(ExtraMode.Type) do
		if mode ~= ExtraMode.Type.NONE then
			ExtraMode.setActive(mode, false)
		end
	end
end

-- Defined once and reused for every queued test's session (Tick.delay's
-- result must be bound to a global variable, and re-created wrapper closures
-- reusing that same global confuse its binding check).
TestFramework_startGameSession = Tick.delay(function()
	-- Force every extra mode off, since e.g. All Characters Mode replaces
	-- the level's exit with one staircase per remaining character, which
	-- would break stairs-marker-based assertions.
	extraModesOff()

	if currentTest and currentTest.noBeat then
		ExtraMode.setActive(ExtraMode.Type.NO_BEAT, true)
	end
	if currentRun and currentRun.extraMode then
		ExtraMode.setActive(currentRun.extraMode, true)
	end

	-- The level generator's initialCharacters alone leaves the player as the
	-- menu's selected character, so select the test's character too.
	Player.setCharacterType(1, testCharacter(currentTest))

	sequenceSeen = nil
	local started = GameSession.start({
		mode = GameSession.Mode[runMode(currentRun)],
	})
	-- Only a load after a start the game accepted belongs to the test: one a
	-- previous test or module instance left pending would hand it that run's
	-- level and player. A refused start fails the test on the next tick.
	if currentTest then
		currentTest.runStart = started and "accepted" or "refused"
	end
	if started then
		runStartLoads = levelLoads
	end
end)

-- Whether the current test's run starts on the next tick with no level
-- loading and no pending transition, so that a level change or run start
-- left pending lands before the run starts rather than in it. A reload of
-- this module just after GameSession.start leaves one: the game then
-- refuses a new start until the old run's level has loaded, although
-- CurrentLevel.isLoading() is still false.
local startWhenIdle = false

-- A copy of the test registered under queued's name now, or of queued if no
-- test is. A reload of a test file during a suite, but not of this module,
-- registers its tests again, along with new event handlers whose state only
-- the new registration's closures share; the copy lets a suite run again in
-- the same load.
local function latestCopy(queued)
	local test = queued
	for _, registered in ipairs(tests) do
		if registered.name == queued.name then
			test = registered
		end
	end
	local copy = {}
	for key, value in pairs(test) do
		copy[key] = value
	end
	return copy
end

-- Logs one test's outcome: err is nil when it passed. An expectFail test logs
-- XFAIL for a failure and XPASS for a pass; an expected failure that does not
-- match its pattern is FAIL.
local function report(test, err)
	local elapsed = tickCount - test.startedAt
	local expected = test.expectFail
	if err == nil then
		if expected then
			failureCount = failureCount + 1
			log("XPASS", test.name, "expected this test to fail, but it passed", elapsed)
		else
			log("PASS", test.name, nil, elapsed)
		end
		return
	end
	local message = tostring(err)
	if type(expected) ~= "string" then
		if expected then
			log("XFAIL", test.name, message, elapsed)
		else
			failureCount = failureCount + 1
			log("FAIL", test.name, message, elapsed)
		end
		return
	end
	-- A malformed pattern makes find throw; that test fails rather than the
	-- suite.
	local valid, found = pcall(string.find, message, expected)
	if valid and found then
		log("XFAIL", test.name, message, elapsed)
	else
		failureCount = failureCount + 1
		log("FAIL", test.name, string.format('expected a failure matching "%s", got: %s', expected, message), elapsed)
	end
end

-- Runs test's beforeRun, if any; returns the error that fails the test, or nil.
local function prepareTest(test)
	if not test.beforeRun then
		return nil
	end
	local ok, err = pcall(test.beforeRun, test)
	if not ok then
		return err
	end
	if type(test.onLoad) ~= "function" then
		return "beforeRun set no onLoad"
	end
	return malformedReason(test)
end

local function runNextTest()
	while true do
		currentTest = queue[1] and latestCopy(table.remove(queue, 1))
		if not currentTest then
			break
		end
		currentTest.startedAt = tickCount
		print(string.format("[TestFramework] Running %s", currentTest.name))
		local err = prepareTest(currentTest)
		if not err then
			break
		end
		report(currentTest, err)
	end
	currentRun = currentTest and currentTest.levelGen
	if not currentTest then
		running = false
		-- Leave Cadence selected, so the game's next run, or a framework
		-- that predates setCharacterType, does not play the last test's
		-- character, nor in the last test's extra mode.
		Player.setCharacterType(1, DEFAULT_CHARACTER)
		extraModesOff()
		print(string.format(
			"[TestFramework] Test suite completed: %d failure(s) (took %d ticks)",
			failureCount,
			tickCount - suiteStartedAt
		))
		if suiteCall then
			suiteCall.reply({ failures = failureCount, ticks = tickCount - suiteStartedAt })
			suiteCall = nil
		end
		return
	end
	startWhenIdle = true
end

-- Applies the current run's levelGen and the test's character to each level.
-- A handler of a test file's own could run before or after this one, so a
-- test changes generation only through its levelGen.
event.levelGenerate.add("TestFrameworkConfigureLevel", {}, function(ev)
	local options = ev.options
	if not options or not currentTest then
		return
	end
	local run = currentRun or {}
	local zone = run.zone or (runMode(run) == "SingleZone" and 1 or nil)
	if zone then
		options.zone = zone
	end
	options.initialCharacters = { [1] = testCharacter(currentTest) }
	if run.secretRoom and options.number == 1 then
		options.secretRoom = run.secretRoom
	end
	if run.boss and options.boss then
		options.boss = run.boss
	end
end)

-- Pins the run seed of every test's run, so the run's level sequence and
-- every level in it are the same each time. It must run before the game's
-- initSeed, which builds the sequence's random generator from options.seed;
-- GameSession.start's seed is ignored in AllZones and SingleZone runs. With
-- no test running, the player's own runs stay random.
event.levelSequenceUpdate.add("TestFrameworkSeedRun", { order = "initSeed", sequence = -1000 }, function(ev)
	if not currentTest or not ev.options then
		return
	end
	ev.options.seed = runSeed(currentRun)
end)

-- Applies the current run's secretRoom, after the game has placed its own
-- secret rooms.
event.levelSequenceUpdate.add("TestFrameworkConfigureSequence", { order = "secretRooms", sequence = 1000 }, function(ev)
	local run = currentTest and currentRun
	if not run then
		return
	end
	if run.secretRoom then
		for index, level in ipairs(ev.sequence) do
			level.secretRoom = index == 1 and run.secretRoom or nil
		end
	end
end)

event.levelSequenceUpdate.add("TestFrameworkSeeSequence", { order = "markFinal", sequence = 1000 }, function(ev)
	sequenceSeen = ev.sequence
end)

-- Ends the running test, once; later calls (e.g. a stray callback after a
-- failure) do nothing.
local function finishTest(test, err)
	if currentTest ~= test or test.finished then
		return
	end
	test.finished = true
	local limit = test.stallSeconds or DEFAULT_STALL_SECONDS
	local stall = test.longestTick or 0
	if err ~= nil and err ~= TIMED_OUT and stall > limit and not test.expectFail then
		local attempt = (stallAttempts[test.name] or 1) + 1
		local why = string.format("a tick took %.0f ms, over the test's %.0f ms", stall * 1000, limit * 1000)
		if attempt <= STALL_ATTEMPTS then
			stallAttempts[test.name] = attempt
			log("RERUN", test.name, string.format(
				"%s; playing it again (attempt %d of %d) after: %s",
				why, attempt, STALL_ATTEMPTS, tostring(err)
			))
			table.insert(queue, 1, test)
			runNextTest()
			return
		end
		err = string.format("%s (after %d attempts; in the last, %s)", tostring(err), STALL_ATTEMPTS, why)
	end
	report(test, err)
	runNextTest()
end

-- Runs fn; an error in it fails the running test instead of vanishing into the
-- game's event loop.
local function guarded(fn, ...)
	local test = currentTest
	local ok, err = pcall(fn, ...)
	if not ok and test and test.async then
		finishTest(test, err)
	end
end

local timers = {}

--[[
The beat grid, for atBeat: beat is the music time of a beat (the beatmap's
next beat, whose index getCurrentBeat gives), and interval the seconds
between beats, from two beats' times and indexes. The next beat time stays on
a beat until its late window has passed, so it says nothing by itself about
where the beats fall now. A new level restarts the music, so a step back
restarts the grid.
]]
local beatGrid = {}

local function updateBeatGrid()
	local beatmap = Beatmap.getPrimary()
	if not beatmap then
		return
	end
	local index = beatmap:getCurrentBeat()
	local time = beatmap:getNextBeatTime()
	if beatGrid.index and index > beatGrid.index then
		local interval = (time - beatGrid.beat) / (index - beatGrid.index)
		beatGrid.interval = interval > 0.05 and interval or nil
	elseif beatGrid.index ~= index then
		beatGrid.interval = nil
	end
	beatGrid.index = index
	beatGrid.beat = time
end

-- Ticks a test may take, from its "Running" line to its result, level load
-- included, before it fails as timed out. Set to about 3x the slowest test's
-- measured time: controlsDiagonalsAreIgnored took 6127 ticks (full run,
-- 53176 ticks in all), so 18000.
local TEST_TIMEOUT_TICKS = 18000

-- Runs fn after at least n ticks. Ticks run over 1000 times a second.
local function afterTicks(n, fn)
	timers[#timers + 1] = { ticks = n, fn = fn, test = currentTest }
end

-- Records in test.longestTick the most raw time any one tick of the running
-- test took once its onLoad ran. Ticks during a level load and the first
-- after it are left out. A new song restarts raw time, which then steps
-- back: that tick's negative time never becomes the longest.
local function trackLongestTick(test)
	if not test or not test.loaded then
		return
	end
	local raw = Music.getRawTime()
	local level = CurrentLevel.getNumber()
	if CurrentLevel.isLoading() then
		test.lastRaw = nil
		return
	end
	if test.lastRaw and test.lastLevel == level then
		local took = raw - test.lastRaw
		if took > (test.longestTick or 0) then
			test.longestTick = took
		end
	end
	test.lastRaw = raw
	test.lastLevel = level
end

event.tick.add("TestFrameworkTimers", { order = "invokeLater" }, function()
	tickCount = tickCount + 1
	updateBeatGrid()
	if startWhenIdle and not CurrentLevel.isLoading() and not GameSession.hasPendingTransition() then
		startWhenIdle = false
		TestFramework_startGameSession()
	end
	local test = currentTest
	trackLongestTick(test)
	if test and test.runStart == "refused" then
		finishTest(test, "the game refused to start this test's run")
	end
	if test and tickCount - test.startedAt >= (test.timeoutTicks or TEST_TIMEOUT_TICKS) then
		-- Does nothing for a test that already finished.
		finishTest(test, TIMED_OUT)
	end
	local due = {}
	local waiting = {}
	for _, timer in ipairs(timers) do
		timer.ticks = timer.ticks - 1
		-- A timer left by a test that has ended is dropped.
		if timer.test == currentTest then
			if timer.ticks <= 0 then
				due[#due + 1] = timer
			else
				waiting[#waiting + 1] = timer
			end
		end
	end
	timers = waiting
	for _, timer in ipairs(due) do
		-- A timer due in the tick its test finished is dropped too: run, it
		-- could set a timer of its own, which would belong to the next test.
		if not (timer.test and timer.test.finished) then
			guarded(timer.fn)
		end
	end
end)

local ACTIONS = {
	right = Action.Direction.RIGHT,
	up_right = Action.Direction.UP_RIGHT,
	up = Action.Direction.UP,
	up_left = Action.Direction.UP_LEFT,
	left = Action.Direction.LEFT,
	down_left = Action.Direction.DOWN_LEFT,
	down = Action.Direction.DOWN,
	down_right = Action.Direction.DOWN_RIGHT,
	idle = Action.Special.IDLE,
	item1 = Action.Special.ITEM_1,
	item2 = Action.Special.ITEM_2,
	bomb = Action.Special.BOMB,
	spell1 = Action.Special.SPELL_1,
	spell2 = Action.Special.SPELL_2,
}

-- Ticks to wait after an action resolves before the next one, since enemies
-- skip moves when inputs are queued back to back.
local SETTLE_TICKS = 30
-- Ticks to wait for an action to advance the turn before giving up on it.
local RESOLVE_TIMEOUT_TICKS = 1500
-- Outside no-beat mode, an input waits until the next beat is this close (in
-- seconds of music time), since one sent a fixed number of ticks after the
-- last drifts off the beat and, over about 0.22 s early, becomes a missed beat.
local BEAT_WINDOW_SECONDS = 0.04

-- Sends player 1's actions one at a time, naming them as the keys of ACTIONS
-- (e.g. "right", "idle", "bomb"). After each action resolves and settles,
-- calls afterEach(index, name, resolved) (resolved is false when the turn never
-- advanced, e.g. a diagonal input), then finished() after the last.
local function play(names, afterEach, finished)
	local index = 0
	local nextAction
	local function resolved(didResolve)
		if afterEach then
			afterEach(index, names[index], didResolve)
		end
		nextAction()
	end
	nextAction = function()
		index = index + 1
		if index > #names then
			if finished then
				finished()
			end
			return
		end
		local action = assert(ACTIONS[names[index]], "unknown action " .. tostring(names[index]))
		local turnBefore
		local waited = 0
		local function waitForTurn()
			waited = waited + 1
			if Turn.getCurrentTurnID() ~= turnBefore then
				afterTicks(SETTLE_TICKS, function()
					resolved(true)
				end)
			elseif waited >= RESOLVE_TIMEOUT_TICKS then
				resolved(false)
			else
				afterTicks(1, waitForTurn)
			end
		end
		local beatWaited = 0
		local function sendOnBeat()
			beatWaited = beatWaited + 1
			local onBeat = currentTest and currentTest.noBeat
				or math.abs(Beatmap.getPrimary():getNextBeatTime() - Music.getMusicTime()) <= BEAT_WINDOW_SECONDS
			if onBeat or beatWaited >= RESOLVE_TIMEOUT_TICKS then
				turnBefore = Turn.getCurrentTurnID()
				Input.add(action, 1)
				afterTicks(1, waitForTurn)
			else
				afterTicks(1, sendOnBeat)
			end
		end
		sendOnBeat()
	end
	-- An input sent on the tick the level loaded is dropped.
	afterTicks(1, nextAction)
end

-- Sends player 1's action now, named as in ACTIONS, without waiting for the
-- beat; for sub-beat timing, call it from atBeat or atMusicTime.
local function send(name)
	Input.add(assert(ACTIONS[name], "unknown action " .. tostring(name)), 1)
end

-- Calls fn() on the first tick at or after the music time `time`.
local function atMusicTime(time, fn)
	if Music.getMusicTime() >= time then
		fn()
	else
		afterTicks(1, function()
			atMusicTime(time, fn)
		end)
	end
end

--[[
Calls fn(beat, interval) on the first tick at or after `offset` seconds of
music time from a beat (negative: before it), choosing the earliest beat whose
target is at least `lead` seconds (default 0; negative allows a target in the
past) from now. beat is that beat's music time and interval the seconds
between beats. Music time moves every tick, so the call lands within a tick of
its target (testing.md, "Clocks"). A change of tempo (e.g. a tempo trap) is not
followed.
]]
local function atBeat(offset, fn, lead)
	local function waitForGrid()
		if not beatGrid.interval then
			afterTicks(1, waitForGrid)
			return
		end
		local interval = beatGrid.interval
		local behind = Music.getMusicTime() + (lead or 0) - (beatGrid.beat + offset)
		local beat = beatGrid.beat + math.ceil(behind / interval) * interval
		atMusicTime(beat + offset, function()
			fn(beat, interval)
		end)
	end
	waitForGrid()
end

-- A beat-mode test's tempo unless it sets one; see the tempo field above.
local DEFAULT_TEMPO = 8

-- Speeds a beat-mode test up to its tempo. Called as its level loads: added
-- 3 ticks later, after the empty level settles, tempoDefaultsToEight found
-- the music's pitch above 8 in 5 of 8 runs, the game catching the music up
-- with the audio clock.
local function applyTempo(test)
	local tempo = test.tempo or DEFAULT_TEMPO
	if not test.noBeat and tempo ~= 1 then
		-- From time 0: at level load the music time is still the previous
		-- song's, and the new song restarts it near 0.
		TimeScale.addInfiniteRegion(0, tempo, 0)
	end
end

-- Runs one test's onLoad, which asserts its expectations with the builtin
-- assert(condition, reason). Any Lua error it raises (a failing assert, or
-- any other error, e.g. a bad API call) is caught here and logged as FAIL,
-- or XFAIL if the test declares expectFail; otherwise the test passed. An
-- async test's outcome is logged when it calls finish instead.
local function runTest(test)
	if test.async then
		local ok, err = pcall(test.onLoad, runSeed(test.levelGen), function(message)
			finishTest(test, message)
		end)
		if not ok then
			finishTest(test, err)
		end
		return
	end
	local ok, err = pcall(test.onLoad, runSeed(test.levelGen))
	report(test, not ok and err or nil)
end

-- Ticks from emptying the level to the test's onLoad: Object.delete takes
-- effect a tick or two later, and until then the deleted entities are still
-- listed.
local EMPTY_SETTLE_TICKS = 3

-- Deletes every entity but the player and what it holds, and returns how
-- many it deleted.
local function deleteAllButThePlayer()
	local player = Player.getPlayerEntity(1)
	local doomed = {}
	for entity in Entities.entitiesWithComponents({ "position" }) do
		local held = entity.item and entity.item.holder == player.id
		if entity.id ~= player.id and not held then
			doomed[#doomed + 1] = entity.id
		end
	end
	for _, id in ipairs(doomed) do
		local entity = Entities.getEntityByID(id)
		if entity then
			Object.delete(entity)
		end
	end
	return #doomed
end

-- Turns the loaded level into the empty level (see the levelGen field).
local function emptyLevel()
	local player = Player.getPlayerEntity(1)
	local px, py = player.position.x, player.position.y
	local x0, y0, width, height = Tile.getLevelBounds()
	for y = y0, y0 + height - 1 do
		for x = x0, x0 + width - 1 do
			Tile.setType(x, y, (x == px and y == py) and "Floor" or "LevelBorder")
		end
	end
	deleteAllButThePlayer()
end

-- The level number a natural run's levelGen starts the test on.
local function startLevel(run)
	local floor = run.floor or 1
	if runMode(run) == "AllZones" then
		return 4 * ((run.zone or 1) - 1) + floor
	end
	return floor
end

local function startTest(test)
	test.loaded = true
	runTest(test)
	if not test.async then
		runNextTest()
	end
end

-- How many times whenEmptied deletes late entities before it calls back
-- anyway, so that the test's own checks see what is left.
local EMPTY_RETRIES = 10

-- Calls andThen once the emptied level holds only the player. An all-zones
-- run's intro label, LabelFadingIntroductory, spawns after the level loads,
-- so delete again whatever appeared while the deletions took effect.
local function whenEmptied(andThen, retries)
	afterTicks(EMPTY_SETTLE_TICKS, function()
		retries = retries or 0
		if retries < EMPTY_RETRIES and deleteAllButThePlayer() > 0 then
			whenEmptied(andThen, retries + 1)
			return
		end
		andThen()
	end)
end

event.levelLoad.add("TestFrameworkRunOnLoad", { order = "extraEntities", sequence = 1 }, function()
	levelLoads = levelLoads + 1
	local test = currentTest
	-- With no current test, the suite has not started (runSuite starts the
	-- first test itself) or has finished, so the level is not the framework's.
	-- Running the queue here would print the completion line again on every
	-- level the player loads, which reads as a fresh suite passing.
	if not test or test.runStart ~= "accepted" then
		return
	end
	local run = currentRun
	if test.started then
		-- A level change during an async test is part of that test, and on
		-- an empty run the new level is empty too.
		if not isNatural(run) then
			emptyLevel()
			-- Nothing waits on it: the test polls for the level itself.
			whenEmptied(function() end)
		end
		return
	end
	-- Fail a test whose player is the wrong character, rather than run it as
	-- that character, where a test that never reads its character would pass,
	-- or restart it, which would hide whatever spawned the wrong character.
	local character = testCharacter(test)
	local spawnedAs = Player.getCharacterType(1)
	if spawnedAs ~= character then
		finishTest(test, string.format("the player spawned as %s, not %s", tostring(spawnedAs), character))
		return
	end
	if run and CurrentLevel.getNumber() ~= startLevel(run) then
		-- A level change issued during the load is lost, so wait a little.
		if not test.levelRequested then
			test.levelRequested = true
			afterTicks(10, function()
				GameSession.goToLevel(startLevel(run))
			end)
		end
		return
	end
	test.started = true
	applyTempo(test)
	if isNatural(run) then
		startTest(test)
		return
	end
	emptyLevel()
	whenEmptied(function()
		startTest(test)
	end)
end)

--[[
Starts a new run from levelGen, a natural levelGen (see the test table) that
starts on floor 1, in place of the run the test plays, and calls andThen()
once its first level has loaded and no transition is pending. Use it for a
test that plays several runs, such as a zone census, each from a seed of its
own: such a test takes them from fixtures.seedRange or names them, and a
natural test that passes its onLoad's seed replays its own run. levelGen
applies until the test ends or calls newRun again.
]]
local function newRun(levelGen, andThen)
	assert(currentTest and currentTest.started, "newRun may only be called from a running test")
	assert(levelGen.type == "natural", "newRun takes a natural levelGen")
	assert(isInteger(levelGen.seed), "newRun takes a run seed, levelGen.seed: give each run its own")
	assert((levelGen.floor or 1) == 1, "newRun starts on floor 1")
	currentRun = levelGen
	-- The test may have left a level change pending, and its level loads
	-- before this run starts; so count only a load after the game accepts
	-- this run's start.
	runStartLoads = nil
	startWhenIdle = true
	local function poll()
		if not runStartLoads or levelLoads == runStartLoads or CurrentLevel.isLoading()
			or GameSession.hasPendingTransition() then
			afterTicks(10, poll)
			return
		end
		andThen()
	end
	afterTicks(10, poll)
end

-- The level sequence of the current run, as the game finished it: one
-- LevelGenerator.Options per level.
local function levelSequence()
	return sequenceSeen
end

-- One install reloads the game in several batches, and a mod new to the
-- bundle can load in a later batch than this framework. So the suite waits,
-- up to this long, for each expected file to register a test.
local EXPECT_TIMEOUT_TICKS = 10000

-- The expected files that no test in testList comes from, sorted.
local function missingFiles(expected, testList)
	local registered = {}
	for _, test in ipairs(testList) do
		if test.file then
			registered[test.file] = true
		end
	end
	local missing = {}
	for file in pairs(expected) do
		if not registered[file] then
			missing[#missing + 1] = file
		end
	end
	table.sort(missing)
	return missing
end

-- Rechecks testList every tick until each expected file has registered a
-- test, then calls onReady(); after timeoutTicks it calls onTimeout(missing)
-- instead. The callbacks run through afterTicks, so inside an async test an
-- error in them fails that test.
local function waitForFiles(expected, testList, timeoutTicks, onReady, onTimeout)
	local waitStartedAt = tickCount
	local function check()
		local missing = missingFiles(expected, testList)
		if #missing == 0 then
			onReady()
		elseif tickCount - waitStartedAt >= timeoutTicks then
			onTimeout(missing)
		else
			afterTicks(1, check)
		end
	end
	check()
end

local function startQueue()
	print("[TestFramework] Starting test suite")
	suiteStartedAt = tickCount
	runNextTest()
end

-- Queues the installed tests the selectors select (see selectTests), then
-- runs them. A test whose file is no longer installed stays registered
-- when its mod is removed without a reload of this module, and is skipped.
local function runSuite(selectors, statistical)
	local installed = {}
	for _, test in ipairs(tests) do
		if not test.source or FileIO.exists(test.source) then
			installed[#installed + 1] = test
		end
	end
	local selected, unmatched = selectTests(selectors, installed, statistical)
	queue = selected
	stallAttempts = {}
	for _, selector in ipairs(unmatched) do
		failureCount = failureCount + 1
		log("FAIL", selector, "no registered test matches this selector")
	end
	startQueue()
end

--[[
The `run` procedure: runs a suite, and replies when it ends with {failures,
ticks}, or with {stopped = true, reason, failures} when stopped. params:
  select ({string}?)     - selectors (see selects); none selects every test
  expect ({string}?)     - basenames of the files that must have registered
    a test before the suite starts; one that has not after
    EXPECT_TIMEOUT_TICKS fails the run
  statistical (boolean?) - adds the statistical tests (registerTest) the
    selectors select, as pytest's `--runslow` example does; without it only
    a selector naming one plays it
Fails while a suite runs.
]]
local function run(call, params)
	if running then
		call.fail("a suite is already running")
		return
	end
	running = true
	suiteCall = call
	failureCount = 0
	waitForFiles(setOf(params.expect or {}), tests, EXPECT_TIMEOUT_TICKS, function()
		runSuite(params.select or {}, params.statistical == true)
	end, function(missing)
		failureCount = failureCount + 1
		log("FAIL", "expectedFiles", "no test registered from " .. table.concat(missing, " "))
		queue = {}
		startQueue()
	end)
end

-- Abandons the running suite: the current test ends without a result, the
-- queue empties and every pending timer is dropped. The game session the test
-- started stays as it is. Returns whether a suite was running.
local function stop(reason)
	if not running then
		return false
	end
	running = false
	queue = {}
	timers = {}
	if currentTest then
		currentTest.finished = true
		log("STOPPED", currentTest.name, reason)
	end
	currentTest = nil
	currentRun = nil
	startWhenIdle = false
	extraModesOff()
	print("[TestFramework] Test suite stopped: " .. reason)
	if suiteCall then
		suiteCall.reply({ stopped = true, reason = reason, failures = failureCount })
		suiteCall = nil
	end
	return true
end

-- The channel of `Mods/TestFramework/HostOnly/test-harness.py`. Its `stop`
-- procedure replies {stopped}, whether a suite was running. A session that
-- ends stops its suite.
Ipc.rpc({
	name = "test-harness",
	procedures = {
		run = run,
		stop = function(call)
			call.reply({ stopped = stop("stop requested") })
		end,
	},
	onClose = function(_, reason)
		stop("session " .. reason)
	end,
})

---@class TestFramework.api
local M = {
	afterTicks = afterTicks,
	atBeat = atBeat,
	atMusicTime = atMusicTime,
	callerFile = callerFile,
	missingFiles = missingFiles,
	observe = observe,
	play = play,
	registerTest = registerTest,
	selectTests = selectTests,
	levelSequence = levelSequence,
	newRun = newRun,
	send = send,
	malformedReason = malformedReason,
	waitForFiles = waitForFiles,
}

return M
