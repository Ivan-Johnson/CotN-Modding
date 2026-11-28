local Entities = require "system.game.Entities"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it. "up" is toward negative y, so the row below the
-- shrine is y = 1.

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
