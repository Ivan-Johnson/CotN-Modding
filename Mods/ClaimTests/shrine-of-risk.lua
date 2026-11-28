-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it. "up" is toward negative y, so the row below the
-- shrine is y = 1.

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
