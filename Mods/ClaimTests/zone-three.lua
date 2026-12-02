local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Surveys the regular levels of zone 3 of the all-zones run from seed 4,
-- the first seed whose zone 3 holds every listed type, and checks that they
-- do.
testsApi.registerTest({
	name = "zoneThreeContents",
	character = "Cadence",
	async = true,
	timeoutTicks = 4500,
	onLoad = function(_, finish)
		fixtures.zoneCensus(3, { 4 }, false, function(census)
			fixtures.assertAllPresent(census.tiles, { "CatacombWall" }, "tile")
			fixtures.assertAllPresent(census.entities, {
				"Piston", "TeleportTrap", "ConfusionTrap", "Fireelemental", "Iceelemental", "Yeti",
				"Hellhound", "Cauldron", "Cauldron2", "Slime4", "Slime5", "Beetle", "Beetle2",
				"Skeletonknight", "Skeletonknight2", "Skeletonknight3", "Goblin", "Goblin2",
				"Shovemonster", "Shovemonster2", "Ghast",
			}, "entity")
			finish()
		end)
	end,
})
