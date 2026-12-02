local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Surveys the regular levels of zone 2 of the all-zones run from seed 1,
-- whose zone 2 holds every listed type, and checks that they do.
testsApi.registerTest({
	name = "zoneTwoContents",
	character = "Cadence",
	async = true,
	timeoutTicks = 4500,
	onLoad = function(_, finish)
		fixtures.zoneCensus(2, { 1 }, false, function(census)
			fixtures.assertAllPresent(census.tiles, { "Grass1", "Grass2", "Grass3", "Tar" }, "tile")
			fixtures.assertAllPresent(census.entities, {
				"BounceTrapOmni", "Mushroom", "Mushroom2", "MushroomExploding", "MushroomLight",
				"Fakewall", "Clone", "Mole", "Tarmonster", "Armadillo", "Armadillo2",
				"Armoredskeleton", "Armoredskeleton2", "Armoredskeleton3", "Skeletonmage",
				"Skeletonmage2", "Skeletonmage3", "Golem", "Golem2", "Wight",
			}, "entity")
			finish()
		end)
	end,
})

-- Surveys the 120 regular levels of zone 2 of forty all-zones runs: every
-- one has grass.
testsApi.registerTest({
	name = "zoneTwoGrassOnEveryLevel",
	statistical = true,
	character = "Cadence",
	async = true,
	timeoutTicks = 90000,
	onLoad = function(_, finish)
		fixtures.zoneCensus(2, fixtures.seedRange(1001, 40), false, function(census)
			assert(census.tiles.Grass1 == census.levels, "grass on every level")
			finish()
		end)
	end,
})
