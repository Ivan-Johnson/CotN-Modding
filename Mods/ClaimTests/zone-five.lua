local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Surveys the regular levels of zone 5 of the all-zones run from seed 1,
-- whose zone 5 holds every listed type, and checks that they do.
testsApi.registerTest({
	name = "zoneFiveContents",
	character = "Cadence",
	async = true,
	timeoutTicks = 4500,
	onLoad = function(_, finish)
		fixtures.zoneCensus(5, { 1 }, false, function(census)
			fixtures.assertAllPresent(census.tiles, { "Wire", "WireDoorHorizontal", "WireDoorVertical" }, "tile")
			fixtures.assertAllPresent(census.entities, {
				"ScatterTrap", "ZombieElectric", "ElectricMage", "ElectricMage2", "ElectricMage3",
				"Devil", "Devil2", "Evileye", "Evileye2", "Gorgon", "Gorgon2", "Orc", "Orc2",
				"Orc3", "Skull", "Skull2", "Skull3", "WaterBall", "Wraith2",
			}, "entity")
			finish()
		end)
	end,
})

-- Surveys the 120 regular levels of zone 5 of forty all-zones runs: every
-- one has wire.
testsApi.registerTest({
	name = "zoneFiveWireOnEveryLevel",
	statistical = true,
	character = "Cadence",
	async = true,
	timeoutTicks = 90000,
	onLoad = function(_, finish)
		fixtures.zoneCensus(5, fixtures.seedRange(1001, 40), false, function(census)
			assert(census.tiles.Wire == census.levels, "wire on every level")
			finish()
		end)
	end,
})
