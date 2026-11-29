local GameSession = require "necro.client.GameSession"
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
local FIXED_SEED = 20240101

-- Ticks since the suite loaded, counted by the TestFrameworkTimers handler.
-- The Synchrony sandbox has no os library (os.clock and os.time are missing),
-- so durations are in ticks, which run over 1000 a second.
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
tests: queued via registerTest(), and run one at a time, each in its own
fixed-seed GameSession. A test is a table:
  name (string, required) - unique id, prefixes this test's PASS/FAIL lines;
    registering the same name again replaces the earlier test
  zone (integer?)         - procedural zone number to generate the level in
  character (string?)     - entity type name to play as (default "Cadence");
    without a default, a test would play whoever the previous test played
  expectFail (boolean?)   - marks this test as expected to fail (default: false).
    A failing/crashing onLoad is then logged as XFAIL instead of FAIL (still an
    overall suite success), and an onLoad that runs to completion without
    failing is logged as XPASS (an anomaly worth investigating: either the
    bug this test guards against got fixed, or the test itself broke)
  noBeat (boolean?)       - plays in no-beat mode, where beats pass only when
    the player acts, so a test can step enemies one action at a time; delayed
    effects such as traps still land in real time (AuthoredDocs/Src/testing.md,
    "No-beat mode")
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
  timeoutTicks (integer?) - overrides TEST_TIMEOUT_TICKS, the ticks the test
    may take from its "Running" line, level load included, before it fails
    with "timed out" and the next test runs
  onLoad (function(fixedSeed, finish), required)
    - runs once the level has loaded, and is passed the seed the level was
      generated with; call the builtin assert(condition, reason) once per
      assertion. A failing assert aborts the rest of this test's onLoad
      (later assertions in the same test are skipped, since they may rely on
      the failed one having held). To report a value, call
      api.observe(key, value) (defined below). Any other Lua error raised from onLoad
      (e.g. a bad API call) is caught and treated the same as a failing
      assert
]]
-- The character a test plays unless it names one.
local DEFAULT_CHARACTER = "Cadence"

local tests = {}
-- The running suite's remaining tests, copies of those in `tests`, so a
-- suite can run again in the same load.
local queue = {}
-- Whether a suite is running, from its run call to its completion line.
local running = false
-- The `run` call of the running suite, which its end replies to.
local suiteCall = nil
local currentTest = nil
local suiteStartedAt = nil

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

-- Splits a list of basenames into a set.
local function basenameSet(list)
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
-- A test with no file does not count as a match for a file selector.
local function selectTests(selectors, testList)
	local selected = {}
	local matched = {}
	local unmatched = {}
	for _, test in ipairs(testList) do
		local keep = #selectors == 0
		for _, selector in ipairs(selectors) do
			if selects(selector, test) then
				keep = true
				matched[selector] = matched[selector] or test.file ~= nil or not selector:match("%.lua$")
			end
		end
		if keep then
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
-- The set of files whose survey tests keep their full sample: nil until the
-- suite starts, and for a run at full size.
local fullSampleFiles = nil

-- Whether the running survey test should take its small sample: a few runs or
-- trials that exercise the same code, with the assertions that need the full
-- sample skipped. The `run` procedure's smallSamplesExcept asks for it, as
-- `itj-impure-tests --small-samples` does when only the harness changed
-- (ADR 0008). A test with no file tag keeps its full sample.
local function smallSample()
	assert(currentTest, "smallSample may only be called from a running test")
	return fullSampleFiles ~= nil and currentTest.file ~= nil and not fullSampleFiles[currentTest.file]
end

local function observe(key, value)
	assert(currentTest, "observe may only be called from a running test's onLoad")
	print(string.format("[TestFramework] OBSERVED %s %s=%s", currentTest.name, key, tostring(value)))
end

local function registerTest(test)
	assert(type(test.name) == "string", "registerTest requires a name")
	assert(type(test.onLoad) == "function", "registerTest requires an onLoad callback")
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

-- Defined once and reused for every queued test's session (Tick.delay's
-- result must be bound to a global variable, and re-created wrapper closures
-- reusing that same global confuse its binding check).
-- luacheck: globals TestFramework_startGameSession
TestFramework_startGameSession = Tick.delay(function()
	-- Force every extra mode off, since e.g. All Characters Mode replaces
	-- the level's exit with one staircase per remaining character, which
	-- would break stairs-marker-based assertions.
	for _, mode in pairs(ExtraMode.Type) do
		if mode ~= ExtraMode.Type.NONE then
			ExtraMode.setActive(mode, false)
		end
	end

	if currentTest and currentTest.noBeat then
		ExtraMode.setActive(ExtraMode.Type.NO_BEAT, true)
	end

	-- The level generator's initialCharacters alone leaves the player as the
	-- menu's selected character, so select the test's character too.
	Player.setCharacterType(1, currentTest and currentTest.character or DEFAULT_CHARACTER)

	GameSession.start({
		mode = GameSession.Mode.SingleZone,
	})
end)

local function runNextTest()
	currentTest = table.remove(queue, 1)
	if not currentTest then
		running = false
		-- Leave Cadence selected, so the game's next run, or a framework
		-- that predates setCharacterType, does not play the last test's
		-- character.
		Player.setCharacterType(1, DEFAULT_CHARACTER)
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
	currentTest.startedAt = tickCount
	print(string.format("[TestFramework] Running %s", currentTest.name))
	TestFramework_startGameSession()
end

-- A function(options) that returns the seed to generate a level with in
-- place of FIXED_SEED, or nil; see setSeedOverride.
local seedOverride

-- Pins the seed every test's level is generated with, which is what
-- CurrentLevel.getSeed() reports and what determines level layout, and
-- applies the current test's zone/character overrides, if any.
event.levelGenerate.add("TestFrameworkConfigureLevel", {}, function(ev)
	if not ev.options then
		return
	end
	ev.options.seed = seedOverride and seedOverride(ev.options) or FIXED_SEED
	if currentTest and currentTest.zone then
		ev.options.zone = currentTest.zone
	end
	if currentTest then
		ev.options.initialCharacters = { [1] = currentTest.character or DEFAULT_CHARACTER }
	end
end)

-- Logs one test's outcome: err is nil when it passed. An expectFail test logs
-- XFAIL for a failure and XPASS for a pass.
local function report(test, err)
	local elapsed = tickCount - test.startedAt
	if err == nil then
		if test.expectFail then
			failureCount = failureCount + 1
			log("XPASS", test.name, "expected this test to fail, but it passed", elapsed)
		else
			log("PASS", test.name, nil, elapsed)
		end
	elseif test.expectFail then
		log("XFAIL", test.name, tostring(err), elapsed)
	else
		failureCount = failureCount + 1
		log("FAIL", test.name, tostring(err), elapsed)
	end
end

-- Ends the running async test, once; later calls (e.g. a stray callback
-- after a failure) do nothing.
local function finishAsync(test, err)
	if currentTest ~= test or test.finished then
		return
	end
	test.finished = true
	report(test, err)
	runNextTest()
end

-- Runs fn; an error in it fails the running test instead of vanishing into the
-- game's event loop.
local function guarded(fn, ...)
	local test = currentTest
	local ok, err = pcall(fn, ...)
	if not ok and test and test.async then
		finishAsync(test, err)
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

event.tick.add("TestFrameworkTimers", { order = "invokeLater" }, function()
	tickCount = tickCount + 1
	updateBeatGrid()
	local test = currentTest
	if test and tickCount - test.startedAt >= (test.timeoutTicks or TEST_TIMEOUT_TICKS) then
		-- Does nothing for a test that already finished.
		finishAsync(test, "timed out")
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
		guarded(timer.fn)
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
between beats. Music time moves every tick, so the call lands within about a
millisecond of its target. A change of tempo (e.g. a tempo trap) is not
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

-- Runs one test's onLoad, which asserts its expectations with the builtin
-- assert(condition, reason). Any Lua error it raises (a failing assert, or
-- any other error, e.g. a bad API call) is caught here and logged as FAIL,
-- or XFAIL if the test declares expectFail; otherwise the test passed. An
-- async test's outcome is logged when it calls finish instead.
local function runTest(test)
	local tempo = test.tempo or DEFAULT_TEMPO
	if not test.noBeat and tempo ~= 1 then
		-- From time 0: at level load the music time is still the previous
		-- song's, and the new song restarts it near 0.
		TimeScale.addInfiniteRegion(0, tempo, 0)
	end
	if test.async then
		local ok, err = pcall(test.onLoad, FIXED_SEED, function(message)
			finishAsync(test, message)
		end)
		if not ok then
			finishAsync(test, err)
		end
		return
	end
	local ok, err = pcall(test.onLoad, FIXED_SEED)
	report(test, not ok and err or nil)
end

-- How many times a test's session restarts when its player spawned as the
-- wrong character.
local CHARACTER_RETRIES = 3

event.levelLoad.add("TestFrameworkRunOnLoad", { order = "extraEntities", sequence = 1 }, function()
	local test = currentTest
	-- With no current test, the suite has not started (runSuite starts the
	-- first test itself) or has finished, so the level is not the framework's.
	-- Running the queue here would print the completion line again on every
	-- level the player loads, which reads as a fresh suite passing.
	if not test then
		return
	end
	if test.started then
		-- A level change during an async test is part of that test.
		return
	end
	-- A session started just as a reload regenerates the entity schema can
	-- spawn the player as Cadence, even though the test's character, say one a
	-- mod defines, is valid by the time the level loads. Restart the session
	-- then, rather than run the test as the wrong character.
	local retries = test.characterRetries or 0
	local spawnedAs = Player.getCharacterType(1)
	if spawnedAs ~= (test.character or DEFAULT_CHARACTER) and retries < CHARACTER_RETRIES then
		test.characterRetries = retries + 1
		print(string.format("[TestFramework] Restarting %s: the player spawned as %s", test.name, tostring(spawnedAs)))
		TestFramework_startGameSession()
		return
	end
	test.started = true
	runTest(test)
	if not test.async then
		runNextTest()
	end
end)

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

-- Queues copies of the installed tests the selectors select (see selects),
-- then runs them. A test whose file is no longer installed stays registered
-- when its mod is removed without a reload of this module, and is skipped.
local function runSuite(selectors)
	local installed = {}
	for _, test in ipairs(tests) do
		if not test.source or FileIO.exists(test.source) then
			installed[#installed + 1] = test
		end
	end
	local selected, unmatched = selectTests(selectors, installed)
	queue = {}
	for _, test in ipairs(selected) do
		local copy = {}
		for key, value in pairs(test) do
			copy[key] = value
		end
		table.insert(queue, copy)
	end
	for _, selector in ipairs(unmatched) do
		failureCount = failureCount + 1
		log("FAIL", selector, "no registered test matches this selector")
	end
	startQueue()
end

--[[
The `run` procedure: runs a suite, and replies when it ends with {failures,
ticks}, or with {stopped = true, reason, failures} when stopped. params:
  select ({string}?)             - selectors (see selects); none selects
    every test
  expect ({string}?)             - basenames of the files that must have
    registered a test before the suite starts; one that has not after
    EXPECT_TIMEOUT_TICKS fails the run
  smallSamplesExcept ({string}?) - when given, every survey test takes its
    small sample (smallSample), except those of these files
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
	fullSampleFiles = params.smallSamplesExcept and basenameSet(params.smallSamplesExcept)
	waitForFiles(basenameSet(params.expect or {}), tests, EXPECT_TIMEOUT_TICKS, function()
		runSuite(params.select or {})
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

-- Makes the levels generated from now on use seedFunction(options) as their
-- seed instead of the fixed seed, until called again with nil. A handler of
-- its own cannot do this: the framework's handler may run after it.
local function setSeedOverride(seedFunction)
	seedOverride = seedFunction
end

return {
	afterTicks = afterTicks,
	atBeat = atBeat,
	atMusicTime = atMusicTime,
	callerFile = callerFile,
	missingFiles = missingFiles,
	observe = observe,
	play = play,
	registerTest = registerTest,
	selectTests = selectTests,
	send = send,
	setSeedOverride = setSeedOverride,
	smallSample = smallSample,
	waitForFiles = waitForFiles,
}
