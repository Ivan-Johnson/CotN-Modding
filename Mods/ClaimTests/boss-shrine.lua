local fixtures = require "TestFramework.fixtures"

-- Each test spawns the shrine at (1,0), so "right" walks into it.

-- Three items in the row below.
fixtures.scene({
	name = "shrineBossThreeBelow",
	radius = 8,
	spawn = { "ShrineOfBoss", 1, 0 },
	actions = { "right" },
	checks = {
		[1] = function()
			fixtures.assertRowBelow(1, 0, "boss")
		end,
	},
})
