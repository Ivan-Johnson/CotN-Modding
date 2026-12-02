local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Surveys the regular levels of zone 4 of the all-zones runs from seeds 3 and
-- 1, and checks that they hold every listed type. No seed of 1 to 40 shows
-- them all: seed 3's zone 4 holds every type but Mommy, which seed 1's
-- holds.
testsApi.registerTest({
	name = "zoneFourContents",
	character = "Cadence",
	async = true,
	timeoutTicks = 6000,
	onLoad = function(_, finish)
		fixtures.zoneCensus(4, { 3, 1 }, false, function(census)
			fixtures.assertAllPresent(census.tiles, { "Ooze" }, "tile")
			fixtures.assertAllPresent(census.entities, {
				"BounceTrapUpLeft", "BounceTrapUpRight", "BounceTrapDownLeft",
				"BounceTrapDownRight", "ConfusionTrap", "Sarcophagus", "Sarcophagus2",
				"Sarcophagus3", "Gargoyle", "Gargoyle2", "Gargoyle3", "Harpy", "Spider",
				"SleepingGoblin", "GoblinBomber", "FirepigLeft", "FirepigRight", "Lich", "Lich2",
				"Lich3", "Warlock", "Warlock2", "Blademaster", "Blademaster2", "Ghoul", "Monkey3",
				"Monkey4", "Bat4", "Golem3", "Ogre", "Mommy", "Pixie", "Armadillo3",
			}, "entity")
			finish()
		end)
	end,
})
