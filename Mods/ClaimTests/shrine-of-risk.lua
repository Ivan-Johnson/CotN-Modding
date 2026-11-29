local fixtures = require "TestFramework.fixtures"

-- The shrine is at (1,0), so "right" walks into it.

-- Bag of Holding and two Food1 into the inventory, three items below.
fixtures.scene({
	name = "shrineRiskGivesBagFoodAndRow",
	radius = 8,
	spawn = { "ShrineOfRisk", 1, 0 },
	actions = { "right" },
	checks = {
		[1] = function()
			assert(fixtures.carries("BagHolding"), "a Bag of Holding")
			local food = fixtures.countCarried("Food1")
			assert(food == 2, "two Food1, got " .. food)
			fixtures.assertRowBelow(1, 0, "risk")
		end,
	},
})
