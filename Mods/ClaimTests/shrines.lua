local Entities = require "system.game.Entities"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok, testsApi = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each scene plays in no-beat mode on an open floor, from (0,0), with a shrine
-- spawned at (1,0) so "right" walks into it. "up" is toward negative y, so the
-- row below the shrine is y = 1.

local player = fixtures.player
local itemsAt = fixtures.itemsAt
local itemsNear = fixtures.itemsNear

-- The shrines that level generation can place, with their hint text.
local HINTS = {
	ShrineOfBlood = "Give blood, get blood weapon",
	ShrineOfBoss = "Gain items, extra miniboss",
	ShrineOfChance = "Win items, if you're lucky",
	ShrineOfDarkness = "Turns out the lights",
	ShrineOfGlass = "All items become glass",
	ShrineOfPain = "Take hits near me",
	ShrineOfPeace = "Lose items, gain health",
	ShrineOfRhythm = "Items become obsidian, irregular rhythm",
	ShrineOfRisk = "Gain items, slowly lose health",
	ShrineOfSacrifice = "Requires sacrifices",
	ShrineOfSpace = "Gain shovel, bigger levels",
	ShrineOfUncertainty = "Get mystery weapon",
	ShrineOfWar = "Gain items, tougher enemies",
	Sync_ShrineOfFeast = "Overeat near me",
	Sync_ShrineOfFire = "Hit me with fire",
}

-- The shrines that a bump does not use.
local NOT_BUMPED = {
	ShrineOfPain = true,
	ShrineOfSacrifice = true,
	Sync_ShrineOfFeast = true,
	Sync_ShrineOfFire = true,
}

-- A single-player level can hold the shrines in HINTS: all of them in an
-- all-zones run, all but the Shrine of Rhythm in a single-zone run. The two
-- multiplayer shrines are in both pools but excluded from single player.
local MULTIPLAYER = { Sync_ShrineOfBinding = true, Sync_ShrineOfDuplication = true }
testsApi.registerTest({
	name = "shrinesInLevelPools",
	onLoad = function()
		local pooled = {}
		for _, typeName in ipairs(Entities.getEntityTypesWithComponents({ "shrine" })) do
			local prototype = Entities.getEntityPrototype(typeName)
			local all = prototype.shrinePoolAllZones and prototype.shrinePoolAllZones.weight or 0
			local single = prototype.shrinePoolSingleZone and prototype.shrinePoolSingleZone.weight or 0
			local multiplayerOnly = prototype.shrinePoolExcludeFromSinglePlayer ~= nil
			assert(multiplayerOnly == (MULTIPLAYER[typeName] == true), typeName .. " single-player exclusion")
			if all > 0 and not multiplayerOnly then
				local hint = prototype.shrineHintLabel.text
				assert(HINTS[typeName] == hint, typeName .. " hint reads " .. tostring(hint))
				assert((single > 0) == (typeName ~= "ShrineOfRhythm"), typeName .. " single-zone weight " .. single)
				pooled[typeName] = true
			else
				assert(single == 0 or multiplayerOnly, typeName .. " is only in the single-zone pool")
			end
		end
		for typeName in pairs(HINTS) do
			assert(pooled[typeName], typeName .. " is on the page but not in the all-zones pool")
		end
	end,
})

-- What a shrine use can change, to show that a second use did nothing.
local function snapshot()
	local entity = player()
	return string.format(
		"%d/%d %d %s %s",
		fixtures.health(),
		entity.health.maxHealth,
		entity.goldCounter.amount,
		fixtures.carried(),
		table.concat(itemsNear(3), ",")
	)
end

-- A walk-in shrine is solid and works on the first bump; a second bump does
-- nothing, except at the Shrine of Chance, which its own page covers.
for typeName in pairs(HINTS) do
	if not NOT_BUMPED[typeName] and typeName ~= "ShrineOfChance" then
		local before
		fixtures.scene({
			name = "shrineWalkInOnce" .. typeName,
			radius = 8,
			spawn = { typeName, 1, 0 },
			actions = { "right", "right" },
			checks = {
				[1] = function(shrine)
					assert(player().position.x == 0, "the shrine is solid")
					assert(shrine.shrine.active, "the bump uses the shrine")
					before = snapshot()
				end,
				[2] = function()
					assert(snapshot() == before, "a second bump does nothing: " .. snapshot())
				end,
			},
		})
	end
end

-- The others ignore a bump.
for typeName in pairs(NOT_BUMPED) do
	fixtures.scene({
		name = "shrineBumpDoesNotUse" .. typeName,
		radius = 8,
		spawn = { typeName, 1, 0 },
		actions = { "right" },
		checks = {
			[1] = function(shrine)
				assert(player().position.x == 0, "the shrine is solid")
				assert(not shrine.shrine.active and #itemsNear(3) == 0, "the bump does nothing")
			end,
		},
	})
end

-- Taking one item of the row below makes the other two vanish; a shovel taken
-- from Space swaps with the carried one.
for _, typeName in ipairs({ "ShrineOfBoss", "ShrineOfRisk", "ShrineOfSpace" }) do
	fixtures.scene({
		name = "shrineRowIsOneChoice" .. typeName,
		radius = 8,
		spawn = { typeName, 1, 0 },
		actions = { "right", "down" },
		checks = {
			[2] = function()
				assert(#itemsAt(1, 1) == 0 and #itemsAt(2, 1) == 0, "the other two vanish")
				if typeName == "ShrineOfSpace" then
					assert(fixtures.slotItem("shovel") ~= "ShovelBasic", "took a shovel from the row")
					assert(itemsAt(0, 1)[1] == "ShovelBasic", "the old shovel is left on that tile")
				end
			end,
		},
	})
end
