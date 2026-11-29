local Entities = require "system.game.Entities"

local fixtures = require "TestFramework.fixtures"

-- The shrine is at (1,0), so "right" walks into it.

-- Three shovels in the row below.
fixtures.scene({
	name = "shrineSpaceThreeShovels",
	radius = 8,
	spawn = { "ShrineOfSpace", 1, 0 },
	actions = { "right" },
	checks = {
		[1] = function()
			fixtures.assertRowBelow(1, 0, "space")
			for x = 0, 2 do
				local name = fixtures.itemsAt(x, 1)[1]
				assert(Entities.getEntityPrototype(name).itemSlot.name == "shovel", name .. " is a shovel")
			end
		end,
	},
})
