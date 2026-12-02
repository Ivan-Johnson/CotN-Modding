local Entities = require "system.game.Entities"
local Timer = require "system.utils.Timer"
local api = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

--[[
No-beat tests written as a list of **Steps** (Mods/GLOSSARY.md; ADRs 0013
and 0014): a builder function records the steps, and the framework runs
them in order once the test's level has loaded. The builder runs before the
test's run starts, from api.lua's beforeRun, so it never sees the game: an
entity is a handle there, which raises an error if read, and a step reads
the entity only when it runs.

  t.noBeat.scene("slimeBlueBounces", function(s)
      local slime = s.spawn("Slime2", 3, 3)
      s.player.idle()
      s.expect(slime, { position = { 3, 4 } })
  end)

The builder's s:
  s.player: the handle of player 1's entity; s.player.<action>(count?)
    records count (default 1) raw inputs, named as an api.play action
    (right, up_left, idle, bomb, item1, spell1, ...), which assert nothing
    about what they did;
  s.spawn(typeName, x, y): records spawning an entity, as fixtures.spawn
    does, and returns its handle;
  s.find(typeName, x, y): records finding the entity of that type on that
    tile, such as one a natural level starts with, and returns its handle;
  s.expect(handle, expected): records a check of the handle's entity, where
    expected is s.gone (the entity no longer exists) or a table of any of
    position = { x, y }, health = n, type = "EntityType";
  s.delay(ms): records letting ms milliseconds of real time pass, for effects
    that land after a real-time delay, such as a trap's;
  s.later(Module).fn(...): records the call Module.fn(...), with each handle
    among its arguments replaced by its entity when the step runs;
  s.call(fn): records a call of fn(), for anything else; handle.entity is
    the handle's entity there;
  s.character(name), s.level(levelGen): the run to play, as api.lua's
    character and levelGen fields. A scene on the empty level first carves
    an arena of radius 10 (fixtures.openArena);
  s.expectFail(pattern): marks the test as expected to fail, as api.lua's
    expectFail field; with a pattern, only a failure whose message matches
    it counts as expected.

Any error in a step fails the test, prefixed with the line that recorded the
step and its step number, since a loop records several steps from one line.
That line is the one that called s.*: in a helper that records steps for the
builder, the helper's.
]]

local ARENA_RADIUS = 10

-- What s.expect(handle, gone) expects: no entity.
local GONE = setmetatable({}, {
	__tostring = function()
		return "gone"
	end,
})

local EXPECTED_FIELDS = { position = true, health = true, type = true }

-- "file:line: " of the builder's line that called a recorder: 1 is the
-- function below, 2 pcall, 3 where, 4 the recorder, 5 the builder, with
-- depth more levels between where and the recorder.
local function where(depth)
	local _, message = pcall(function()
		error("", 5 + (depth or 0))
	end)
	return message
end

-- The names api.play accepts, as s.player's methods.
local ACTIONS = {
	"right", "up_right", "up", "up_left", "left", "down_left", "down", "down_right",
	"idle", "item1", "item2", "bomb", "spell1", "spell2",
}

-- Runs steps in order, then calls finish(), or finish(err) at the first error.
-- A loop rather than recursion, so a long run of steps that finish at once
-- never nests pcalls deep enough to overflow the C stack.
local function runSteps(steps, finish)
	local index = 0
	local resume
	local function runFrom()
		while true do
			index = index + 1
			local step = steps[index]
			if not step then
				finish()
				return
			end
			local continued = false
			local waiting = false
			resume = function()
				continued = true
				if waiting then
					runFrom()
				end
			end
			local failed = false
			local function fail(message)
				failed = true
				error(string.format("%sstep %d: %s", step.where, index, message), 0)
			end
			local ok, err = pcall(step.run, fail, resume)
			if not ok then
				finish(failed and err or string.format("%sstep %d: %s", step.where, index, tostring(err)))
				return
			end
			if not continued then
				waiting = true
				return
			end
		end
	end
	runFrom()
end

-- Runs a scene's builder and returns the test's onLoad.
local function build(test, builder)
	local steps = {}
	local building = true
	local handles = {}

	local function record(run)
		steps[#steps + 1] = { where = where(1), run = run }
	end

	-- A handle with the given fields, whose .entity is resolve() once the
	-- builder has run; reading any other field raises an error.
	local function newHandle(label, resolve, fields)
		local handle = fields or {}
		setmetatable(handle, {
			__index = function(_, key)
				if key == "entity" and not building then
					return resolve()
				end
				error(string.format(
					"%s has no field %s while the builder runs; read the game in s.expect or s.call",
					label,
					key
				), 2)
			end,
			__tostring = function()
				return label
			end,
		})
		handles[handle] = true
		return handle
	end

	local actions = {}
	for _, name in ipairs(ACTIONS) do
		actions[name] = function(count)
			local here = where()
			for _ = 1, count or 1 do
				steps[#steps + 1] = {
					where = here,
					run = function(_, nextStep)
						api.play({ name }, nil, nextStep)
					end,
				}
			end
		end
	end

	local s = { gone = GONE, player = newHandle("the player", fixtures.player, actions) }

	-- A handle of the entity whose ID the step bind(fail) returns, stored by
	-- ID since an entity wrapper goes stale when the entity despawns.
	local function boundHandle(label, bind)
		local id = nil
		local handle = newHandle(label, function()
			return id and Entities.getEntityByID(id)
		end)
		steps[#steps + 1] = {
			where = where(1),
			run = function(fail, nextStep)
				id = bind(fail)
				nextStep()
			end,
		}
		return handle
	end

	-- Neither returns boundHandle's result directly: a tail call would drop
	-- the recorder from the stack, and where() would miss the builder's line.
	function s.spawn(typeName, x, y)
		local handle = boundHandle(string.format("the %s spawned at (%d,%d)", typeName, x, y), function()
			return fixtures.spawn(typeName, x, y).id
		end)
		return handle
	end

	function s.find(typeName, x, y)
		local handle = boundHandle(string.format("the %s found at (%d,%d)", typeName, x, y), function(fail)
			for entity in Entities.entitiesWithComponents({ "position" }) do
				if entity.name == typeName and entity.position.x == x and entity.position.y == y then
					return entity.id
				end
			end
			fail(string.format("no %s at (%d,%d)", typeName, x, y))
		end)
		return handle
	end

	-- Builder-time misuse raises at the builder's line (level 2), not here.
	function s.expect(handle, expected)
		if not handles[handle] then
			error("s.expect takes a handle, from s.spawn, s.find or s.player", 2)
		end
		if expected ~= GONE then
			if type(expected) ~= "table" then
				error("s.expect takes s.gone or a table of expected fields", 2)
			end
			for key in pairs(expected) do
				if not EXPECTED_FIELDS[key] then
					error("s.expect cannot check " .. tostring(key), 2)
				end
			end
		end
		record(function(fail, nextStep)
			local entity = handle.entity
			if expected == GONE then
				if entity and Entities.entityExists(entity.id) then
					fail(string.format("expected %s gone, but it is a %s", tostring(handle), entity.name))
				end
				return nextStep()
			end
			if not entity then
				fail(string.format("expected %s, but it is gone", tostring(handle)))
			end
			local position = expected.position
			if position and (entity.position.x ~= position[1] or entity.position.y ~= position[2]) then
				fail(string.format(
					"expected %s at (%d,%d), got (%d,%d)",
					tostring(handle),
					position[1],
					position[2],
					entity.position.x,
					entity.position.y
				))
			end
			if expected.health then
				if not entity.health then
					fail(string.format("expected %s at %d health, but it has no health", tostring(handle), expected.health))
				end
				if entity.health.health ~= expected.health then
					fail(string.format(
						"expected %s at %d health, got %d",
						tostring(handle),
						expected.health,
						entity.health.health
					))
				end
			end
			if expected.type and entity.name ~= expected.type then
				fail(string.format("expected %s to be a %s, got %s", tostring(handle), expected.type, entity.name))
			end
			nextStep()
		end)
	end

	function s.delay(ms)
		record(function(_, nextStep)
			local start = Timer.getGlobalTime()
			local function poll()
				if Timer.getGlobalTime() - start >= ms / 1000 then
					nextStep()
				else
					api.afterTicks(1, poll)
				end
			end
			poll()
		end)
	end

	function s.later(module)
		return setmetatable({}, {
			__index = function(_, key)
				local fn = module[key]
				if type(fn) ~= "function" then
					error("s.later: no function " .. tostring(key), 2)
				end
				return function(...)
					local args = { ... }
					local count = select("#", ...)
					record(function(_, nextStep)
						local resolved = {}
						for index = 1, count do
							local arg = args[index]
							if handles[arg] then
								arg = arg.entity
							end
							resolved[index] = arg
						end
						fn(unpack(resolved, 1, count))
						nextStep()
					end)
				end
			end,
		})
	end

	function s.call(fn)
		record(function(_, nextStep)
			fn()
			nextStep()
		end)
	end

	function s.character(name)
		test.character = name
	end

	function s.level(levelGen)
		if type(levelGen) ~= "table" or (levelGen.type ~= "natural" and levelGen.type ~= "empty") then
			error('s.level takes a levelGen of type "natural" or "empty"', 2)
		end
		test.levelGen = levelGen
	end

	function s.expectFail(pattern)
		test.expectFail = pattern or true
	end

	builder(s)
	building = false

	return function(_, finish)
		if not test.levelGen or test.levelGen.type == "empty" then
			fixtures.openArena(ARENA_RADIUS)
		end
		runSteps(steps, finish)
	end
end

-- Registers a no-beat test whose builder(s) records its steps (see above).
local function noBeatScene(name, builder)
	local file, mod, source = api.callerFile()
	api.registerTest({
		name = name,
		file = file,
		mod = mod,
		source = source,
		noBeat = true,
		async = true,
		beforeRun = function(test)
			test.onLoad = build(test, builder)
		end,
	})
end

---@class TestFramework.steps
local M = {
	noBeat = { scene = noBeatScene },
}

return M
