local Beatmap = require "necro.audio.Beatmap"
local CurrentLevel = require "necro.game.level.CurrentLevel"
local Entities = require "system.game.Entities"
local GameSession = require "necro.client.GameSession"
local Inventory = require "necro.game.item.Inventory"
local Move = require "necro.game.system.Move"
local Music = require "necro.audio.Music"
local Object = require "necro.game.object.Object"
local Player = require "necro.game.character.Player"
local Tile = require "necro.game.tile.Tile"
local TimeScale = require "necro.audio.TimeScale"
local testsApi = require "TestFramework.api"

--[[
Scene setup and helpers for tests that play the game, shared by any mod's
tests. Like api.lua it never depends on a mod under test.
]]

local PLAYER_ID = 1

local function player()
	return Player.getPlayerEntity(PLAYER_ID)
end

-- Entities.despawn leaves an entity occupying its tile, so a later enemy
-- could never step there; Object.delete does the game's own cleanup.
local function deleteAll(entityIDs)
	for _, entityID in ipairs(entityIDs) do
		Object.delete(Entities.getEntityByID(entityID))
	end
end

-- Removes every enemy but the entities given, e.g. so that the enemies a
-- natural level starts with cannot get in the way of the ones under test.
local function removeEnemies(...)
	local kept = {}
	for _, entity in ipairs({ ... }) do
		kept[entity.id] = true
	end
	local doomed = {}
	for entity in Entities.entitiesWithComponents({ "ai" }) do
		if not kept[entity.id] then
			table.insert(doomed, entity.id)
		end
	end
	deleteAll(doomed)
end

local function isWall(entity)
	return entity.name:find("Wall", 1, true) ~= nil
end

-- Removes every enemy (except those named keepType, if given) and turns the square of tiles within radius of the
-- player into floor, so neither the random enemies nor the level's walls
-- skew a test. Entities attached to a wall (torches, spike traps) go with it.
local function openArena(radius, keepType)
	local kept = {}
	for entity in Entities.entitiesWithComponents({ "ai" }) do
		if entity.name == keepType then
			table.insert(kept, entity)
		end
	end
	removeEnemies(unpack(kept))

	local center = player().position
	for y = center.y - radius, center.y + radius do
		for x = center.x - radius, center.x + radius do
			local info = Tile.getInfo(x, y)
			if not (info and info.isFloor) then
				Tile.setType(x, y, "Floor")
			end
		end
	end

	local doomed = {}
	for entity in Entities.entitiesWithComponents({ "position" }) do
		local position = entity.position
		if
			isWall(entity)
			and not entity.item
			and not entity.attachment
			and math.abs(position.x - center.x) <= radius
			and math.abs(position.y - center.y) <= radius
		then
			table.insert(doomed, entity.id)
		end
	end
	deleteAll(doomed)
end

-- Moves the player to tile (x, y), which must be floor: on the empty level
-- that is a tile the test has carved.
local function movePlayer(x, y)
	Move.absolute(player(), x, y, Move.Type.TELEPORT)
end

-- Spawns at absolute tile coordinates. Spawned outside a turn, an entity would
-- stay invulnerable until the next turn, unlike the enemies a level starts with.
-- A Ghost spawned here stays frozen until the player's next move to a new tile.
local function spawn(typeName, x, y)
	local entity = Object.spawn(typeName, x, y)
	if entity.spawnInvincibility then
		entity.spawnInvincibility.active = false
	end
	return entity
end

-- The music's speed as its tempo regions set it: a test's tempo, a tempo
-- trap. Music.getEffectivePitch adds the game's own corrections, which keep
-- the music in step with the audio clock and can hold the pitch up to about
-- 1% off for many seconds.
local function musicSpeed()
	local _, scale = TimeScale.getTimeAndScale(Music.getRawTime())
	return scale
end

local function health()
	return player().health.health
end

-- Fills the tiles (x, firstY) to (x, lastY) with tileType.
local function wallColumn(x, firstY, lastY, tileType)
	for y = firstY, lastY do
		Tile.setType(x, y, tileType or "StoneWall")
	end
end

local function tileName(x, y)
	local info = Tile.getInfo(x, y)
	return info and info.name or "nil"
end

local function whenOnLevel(mode, number, andThen)
	if CurrentLevel.isLoading() or CurrentLevel.getNumber() ~= number or CurrentLevel.getMode().id ~= mode then
		testsApi.afterTicks(10, function()
			whenOnLevel(mode, number, andThen)
		end)
		return
	end
	testsApi.afterTicks(100, andThen)
end

local function countOnce(counts, seen, name)
	if not seen[name] then
		seen[name] = true
		counts[name] = (counts[name] or 0) + 1
	end
end

--[[
Surveys the regular levels (floors 1 to 3) of one zone, over one run per seed
in `seeds`, each started with api.newRun, and calls andThen(census). The runs
are all-zones runs, or single-zone runs if singleZone is set (zone 1 only):
census.levels is the number of levels surveyed, and census.tiles and
census.entities map each tile and entity type name to the number of those
levels that hold it. Give the test a timeoutTicks of about 1500 per run. Its
seeds copy pytest.mark.parametrize's explicit list of values, as seedRange
does.
]]
local function zoneCensus(zone, seeds, singleZone, andThen)
	local modeName = singleZone and "SingleZone" or "AllZones"
	local mode = GameSession.Mode[modeName]
	local census = { levels = 0, tiles = {}, entities = {} }
	local run, floor = 0, 3
	local function surveyLevel()
		local seen = {}
		for y = -80, 80 do
			for x = -80, 80 do
				local info = Tile.getInfo(x, y)
				if info and info.name then
					countOnce(census.tiles, seen, info.name)
				end
			end
		end
		for entity in Entities.entitiesWithComponents({ "position" }) do
			countOnce(census.entities, seen, entity.name)
		end
		census.levels = census.levels + 1
	end
	local nextLevel
	local function goToFloor()
		local number = singleZone and floor or 4 * (zone - 1) + floor
		if number ~= CurrentLevel.getNumber() then
			GameSession.goToLevel(number)
		end
		whenOnLevel(mode, number, function()
			surveyLevel()
			nextLevel()
		end)
	end
	nextLevel = function()
		floor = floor + 1
		if floor <= 3 then
			goToFloor()
			return
		end
		run = run + 1
		floor = 1
		if run > #seeds then
			andThen(census)
			return
		end
		testsApi.newRun({ type = "natural", mode = modeName, seed = seeds[run] }, function()
			whenOnLevel(mode, 1, goToFloor)
		end)
	end
	nextLevel()
end

-- The count seeds from first on, as a list, e.g. a zone census's runs. Copies
-- pytest.mark.parametrize's explicit list of values, as Python's
-- range(first, first + count) builds it; a test plays them inside itself
-- when its claim aggregates over the runs.
local function seedRange(first, count)
	local seeds = {}
	for index = 1, count do
		seeds[index] = first + index - 1
	end
	return seeds
end

-- Asserts that each of names is a key of counts, such as a zoneCensus map.
local function assertAllPresent(counts, names, what)
	local missing = {}
	for _, name in ipairs(names) do
		if not counts[name] then
			missing[#missing + 1] = name
		end
	end
	assert(#missing == 0, "no " .. what .. " " .. table.concat(missing, ", "))
end

-- A list of count copies of value, e.g. repeated("idle", 4).
local function repeated(value, count)
	local list = {}
	for index = 1, count do
		list[index] = value
	end
	return list
end

local function assertAt(entity, x, y, what)
	local position = entity.position
	assert(
		position.x == x and position.y == y,
		string.format("%s: expected %s at (%d,%d), got (%d,%d)", what, entity.name, x, y, position.x, position.y)
	)
end

-- Missed beats of the player, each recorded by a running timeline below.
local onMissedBeat = nil

event.objectMissedBeatAction.add("TestFrameworkMissedBeat", { order = "grooveChain", sequence = 1 }, function(ev)
	if onMissedBeat and ev.entity == player() then
		onMissedBeat()
	end
end)

--[[
Plays steps at fixed times around a beat, for timing finer than a beat (a
trap's fuse, the stairs' descent). It picks a beat B at least a second away
and calls steps(interval), with interval the seconds between beats, so that
offsets can count in beats. It returns the steps, in time order, each
{ t, action }, run at music time B + t: action is an api.play name to send,
or a function to call. Meanwhile it records, every tick, each change of
watch (a table of name = function returning a value) and each missed beat,
as { key, value, at, since } with at in seconds from B and key "missedBeat"
for a missed beat: it happened after since, the time of the tick before,
and by at, so a slow tick widens that span. It ends at B + seconds, or
when the level changes (recorded under key "level"): the music, and so its
time, restarts on a new level. Then it calls done(events, lastAt), where
lastAt is the last time seen on the starting level. Its offsets are in
music time, which a test's tempo speeds up together with the game's own
delays, such as a trap's fuse.

The game judges an input against its beatmap, not the music time. The
beatmap skips a beat no one pressed about 0.6 of a beat after it, but at
times it falls a beat or two behind the music for a while, and an input then
counts for a beat long gone. So each input step first checks that the
beatmap has kept up; if not, before the first step the timeline starts
over at a later beat, and after it the test fails.

Before all that, it waits out the invincibility and the rhythm leniency a
level starts with, so that it can be called from onLoad.
]]
local TIMELINE_ATTEMPTS = 5

local function playTimeline(steps, watch, seconds, done, attempt)
	testsApi.atBeat(-1, function(beat, interval)
		local events = {}
		local plan = steps(interval)
		local function record(key, value, since)
			events[#events + 1] = { key = key, value = value, at = Music.getMusicTime() - beat, since = since }
		end
		local last = {}
		for key, probe in pairs(watch) do
			last[key] = probe()
		end
		local level = CurrentLevel.getNumber()
		local lastAt = Music.getMusicTime() - beat
		local abandoned = false
		-- Kept up: the beatmap's next beat is less than 0.75 of a beat behind the
		-- music, past the skip at about 0.6 of a beat. A level about to end, as on
		-- the stairs, already has the next level's beatmap; that one is not
		-- checked.
		local beatmap = Beatmap.getPrimary()
		local function beatmapBehind()
			if Beatmap.getPrimary() ~= beatmap then
				return false
			end
			local behind = Music.getMusicTime() - beatmap:getNextBeatTime()
			return behind > 0.75 * interval and behind
		end
		local function runStep(index)
			local step = plan[index]
			if not step then
				return
			end
			testsApi.atMusicTime(beat + step[1], function()
				if abandoned then
					return
				end
				if type(step[2]) == "function" then
					step[2]()
				else
					local behind = beatmapBehind()
					if behind and index == 1 and attempt < TIMELINE_ATTEMPTS then
						print(string.format(
							"[TestFramework] timeline: the beatmap is %.3f s behind the music; starting over",
							behind
						))
						abandoned = true
						onMissedBeat = nil
						playTimeline(steps, watch, seconds, done, attempt + 1)
						return
					end
					assert(
						not behind,
						string.format("step %d: the beatmap is %.3f s behind the music", index, behind or 0)
					)
					testsApi.send(step[2])
				end
				runStep(index + 1)
			end)
		end
		runStep(1)
		onMissedBeat = function()
			record("missedBeat", true, lastAt)
		end
		local function poll()
			if abandoned then
				return
			end
			if CurrentLevel.getNumber() ~= level then
				record("level", CurrentLevel.getNumber(), lastAt)
				onMissedBeat = nil
				done(events, lastAt)
				return
			end
			local since = lastAt
			lastAt = Music.getMusicTime() - beat
			for key, probe in pairs(watch) do
				local value = probe()
				if value ~= last[key] then
					record(key, value, since)
					last[key] = value
				end
			end
			if lastAt < seconds then
				testsApi.afterTicks(1, poll)
			else
				onMissedBeat = nil
				done(events, lastAt)
			end
		end
		poll()
	end, 0.1)
end

-- The game sets the invincibility a tick after onLoad, so this first waits
-- 10 ticks.
local function timeline(steps, watch, seconds, done)
	local function start()
		local entity = player()
		if entity.invincibility.remainingTurns > 0 or entity.rhythmLeniency.remainingTurns > 0 then
			testsApi.afterTicks(10, start)
			return
		end
		playTimeline(steps, watch, seconds, done, 1)
	end
	testsApi.afterTicks(10, start)
end

-- The events of a timeline with the given key, in order.
local function eventsOf(events, key)
	local found = {}
	for _, item in ipairs(events) do
		if item.key == key then
			found[#found + 1] = item
		end
	end
	return found
end

-- Names of the items the player carries, sorted, as one string.
local function carried()
	local names = {}
	for _, item in ipairs(Inventory.getItems(player())) do
		table.insert(names, item.name)
	end
	table.sort(names)
	return table.concat(names, ",")
end

local function countCarried(name)
	local count = 0
	for _, item in ipairs(Inventory.getItems(player())) do
		if item.name == name then
			count = count + 1
		end
	end
	return count
end

local function carries(name)
	return countCarried(name) > 0
end

-- The name of the item in the player's slot (e.g. "weapon"), or "none".
local function slotItem(slot)
	local item = Inventory.getItemsInSlot(player(), slot)[1]
	return item and item.name or "none"
end

-- Gives the player each item in the list of names.
local function grant(names)
	for _, name in ipairs(names) do
		Inventory.grant(name, player())
	end
end

-- The price tag of ware, an entity with a sale component, or nil when it
-- has none.
---@param ware table
---@return table?
local function priceTag(ware)
	if ware.sale.priceTag == 0 then
		return nil
	end
	return Entities.getEntityByID(ware.sale.priceTag)
end

-- Whether ware has a price tag, and the tag is active: a ware that has gone
-- free keeps its tag, inactive.
---@param ware table
---@return boolean
local function forSale(ware)
	local tag = priceTag(ware)
	return tag ~= nil and tag.priceTag.active
end

-- Names of the unheld items on tile (x, y).
local function itemsAt(x, y)
	local names = {}
	for entity in Entities.entitiesWithComponents({ "item", "position" }) do
		if entity.item.holder == 0 and entity.position.x == x and entity.position.y == y then
			table.insert(names, entity.name)
		end
	end
	return names
end

-- Every unheld item within radius of (0,0), as sorted "name@x,y" strings.
local function itemsNear(radius)
	local found = {}
	for entity in Entities.entitiesWithComponents({ "item", "position" }) do
		local position = entity.position
		if entity.item.holder == 0 and math.abs(position.x) <= radius and math.abs(position.y) <= radius then
			table.insert(found, string.format("%s@%d,%d", entity.name, position.x, position.y))
		end
	end
	table.sort(found)
	return found
end

-- Asserts one unheld item on each of the three tiles in the row below (x, y).
local function assertRowBelow(x, y, what)
	for dx = -1, 1 do
		local count = #itemsAt(x + dx, y + 1)
		assert(count == 1, string.format("%s: expected one item at (%d,%d), got %d", what, x + dx, y + 1, count))
	end
end

--[[
Registers a no-beat test that plays actions on an open arena. Fields:
  name, actions (list of action names), checks ({[index] = function(state, resolved)},
  run after the action at that index settles);
  radius (default 10): passed to openArena;
  character (string?), levelGen (table?), expectFail (boolean|string?): as in
    api.lua's test table;
  prepare (function?): runs after openArena and before setup, e.g. to spawn
    something or change the player;
  spawn ({typeName, x, y}?): spawns that entity next, as spawn above does;
  setup (function(spawned)?): runs next, given the spawned entity; what it
    returns is passed to every check, or else the spawned entity is.
The test is tagged with the file that called scene, so a file selection keeps
it, not with this file.
]]
local function scene(spec)
	local checks = spec.checks or {}
	local file, mod, source = testsApi.callerFile()
	testsApi.registerTest({
		name = spec.name,
		file = file,
		mod = mod,
		source = source,
		character = spec.character,
		levelGen = spec.levelGen,
		expectFail = spec.expectFail,
		noBeat = true,
		async = true,
		onLoad = function(_, finish)
			openArena(spec.radius or 10)
			if spec.prepare then
				spec.prepare()
			end
			local spawned = spec.spawn and spawn(spec.spawn[1], spec.spawn[2], spec.spawn[3])
			local state = spec.setup and spec.setup(spawned) or spawned or {}
			testsApi.play(spec.actions, function(index, _, resolved)
				if checks[index] then
					checks[index](state, resolved)
				end
			end, finish)
		end,
	})
end

---@class TestFramework.fixtures
local M = {
	assertAllPresent = assertAllPresent,
	assertAt = assertAt,
	assertRowBelow = assertRowBelow,
	carried = carried,
	carries = carries,
	countCarried = countCarried,
	eventsOf = eventsOf,
	forSale = forSale,
	grant = grant,
	health = health,
	itemsAt = itemsAt,
	itemsNear = itemsNear,
	movePlayer = movePlayer,
	musicSpeed = musicSpeed,
	openArena = openArena,
	player = player,
	priceTag = priceTag,
	removeEnemies = removeEnemies,
	repeated = repeated,
	scene = scene,
	seedRange = seedRange,
	slotItem = slotItem,
	spawn = spawn,
	tileName = tileName,
	timeline = timeline,
	wallColumn = wallColumn,
	zoneCensus = zoneCensus,
}

return M
