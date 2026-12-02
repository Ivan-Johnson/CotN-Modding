--[[
Offline test for the suite verdicts of TestFramework/api.lua that a self-test
cannot show without failing the live suite: an XPASS, an expected failure
that does not match its pattern, a selector that selects nothing, and an
expected file that never registers. It loads the real api.lua beside stubs of
the game modules it requires, plays the game's part by calling its event
handlers, and reads the lines it prints and the replies of its `run`
procedure. Run from Mods/: luajit LiveGame/test-test-framework-api.lua
]]

-- A module or table whose every missing field is a function returning nil.
local function stub(fields)
	return setmetatable(fields or {}, {
		__index = function()
			return function() end
		end,
	})
end

-- The test-harness channel's spec, which api.lua passes to Ipc.rpc.
local harness
local stubs = {
	["necro.client.GameSession"] = stub({
		Mode = { AllZones = 1, SingleZone = 2 },
		start = function()
			return true
		end,
		hasPendingTransition = function()
			return false
		end,
	}),
	["necro.game.level.CurrentLevel"] = stub({
		getNumber = function()
			return 1
		end,
		isLoading = function()
			return false
		end,
	}),
	["necro.game.data.modifier.ExtraMode"] = stub({ Type = { NONE = 0, NO_BEAT = 13 } }),
	["necro.game.character.Player"] = stub({
		getCharacterType = function()
			return "Cadence"
		end,
	}),
	["necro.cycles.Tick"] = stub({
		delay = function(fn)
			return fn
		end,
	}),
	["necro.game.system.Action"] = stub({ Direction = stub(), Special = stub() }),
	["system.game.FileIO"] = stub({
		exists = function()
			return true
		end,
	}),
	["IpcFramework.ipc"] = stub({
		rpc = function(spec)
			harness = spec
		end,
	}),
}
for _, name in ipairs({
	"system.game.Entities",
	"necro.game.object.Object",
	"necro.game.tile.Tile",
	"necro.client.Input",
	"necro.cycles.Turn",
	"necro.audio.Beatmap",
	"necro.audio.Music",
	"necro.audio.TimeScale",
}) do
	stubs[name] = stub()
end
for name, module in pairs(stubs) do
	package.preload[name] = function()
		return module
	end
end

-- The handlers api.lua adds, by event, then by handler name.
local handlers = {}
event = setmetatable({}, {
	__index = function(_, eventName)
		handlers[eventName] = handlers[eventName] or {}
		return {
			add = function(name, _, fn)
				handlers[eventName][name] = fn
			end,
		}
	end,
})

-- The lines api.lua prints, as the game would log them.
local lines = {}
print = function(line)
	lines[#lines + 1] = line
end

local api = dofile("TestFramework/api.lua")

local failures = 0
local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL: ", message, "\n")
	end
end

-- Runs a suite through the channel's `run` procedure with params, playing
-- each test's level load, for at most maxTicks ticks. Returns its reply and
-- the lines it printed, as one string.
local function runSuite(params, maxTicks)
	local first = #lines + 1
	local reply
	harness.procedures.run({
		reply = function(result)
			reply = result
		end,
		fail = function(message)
			error("run failed: " .. message)
		end,
	}, params)
	for _ = 1, maxTicks or 100 do
		if reply then
			break
		end
		handlers.tick.TestFrameworkTimers()
		handlers.levelLoad.TestFrameworkRunOnLoad()
	end
	return reply, table.concat(lines, "\n", first)
end

-- Registers a natural test, which plays without emptying its level.
local function register(test)
	test.levelGen = { type = "natural", seed = 1 }
	test.file = "fake.lua"
	test.mod = "Fake"
	test.source = "mods/Fake/fake.lua"
	api.registerTest(test)
end

register({
	name = "passesUnexpectedly",
	expectFail = true,
	onLoad = function() end,
})
register({
	name = "failsAnotherWay",
	expectFail = "the expected failure",
	onLoad = function()
		error("another failure", 0)
	end,
})
register({
	name = "failsAsExpected",
	expectFail = "the expected failure",
	onLoad = function()
		error("the expected failure", 0)
	end,
})

-- An expectFail test that passes is an XPASS, which fails the suite.
local reply, output = runSuite({ select = { "passesUnexpectedly" } })
check(reply and reply.failures == 1, "an XPASS did not fail the suite")
check(
	output:find("[TestFramework] XPASS passesUnexpectedly: expected this test to fail, but it passed", 1, true),
	"no XPASS line:\n" .. output
)

-- A failure that does not match expectFail's pattern is a FAIL; one that
-- does is an XFAIL, which does not fail the suite.
reply, output = runSuite({ select = { "failsAnotherWay", "failsAsExpected" } })
check(reply and reply.failures == 1, "a failure unlike its pattern did not fail the suite")
check(
	output:find(
		'[TestFramework] FAIL failsAnotherWay: expected a failure matching "the expected failure", got: another failure',
		1,
		true
	),
	"no FAIL line for the unmatched pattern:\n" .. output
)
check(output:find("[TestFramework] XFAIL failsAsExpected: the expected failure", 1, true), "no XFAIL line:\n" .. output)

-- A selector that selects no test fails the suite.
reply, output = runSuite({ select = { "passesUnexpectedly", "noSuchTest" } })
check(reply and reply.failures == 2, "a selector that selects nothing did not fail the suite")
check(
	output:find("[TestFramework] FAIL noSuchTest: no registered test matches this selector", 1, true),
	"no FAIL line for the unmatched selector:\n" .. output
)

-- An expected file that never registers a test fails the suite once the wait
-- times out, and runs no test. The wait is api.lua's EXPECT_TIMEOUT_TICKS,
-- 10000.
reply, output = runSuite({ expect = { "fake.lua", "never.lua" } }, 20000)
check(reply and reply.failures == 1, "an expected file that never registered did not fail the suite")
check(
	output:find("[TestFramework] FAIL expectedFiles: no test registered from never.lua", 1, true),
	"no FAIL line for the missing file:\n" .. output
)
check(not output:find("Running", 1, true), "a test ran though an expected file never registered:\n" .. output)

if failures > 0 then
	os.exit(1)
end
io.stdout:write("test-framework-api test passed\n")
