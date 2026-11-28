local Inventory = require "necro.game.item.Inventory"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it.

local function itemCount()
	return #Inventory.getItems(fixtures.player())
end

-- Two items straight into the inventory, none on the floor.
local before
fixtures.scene({
	name = "shrineWarTwoItems",
	radius = 8,
	spawn = { "ShrineOfWar", 1, 0 },
	setup = function()
		before = itemCount()
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			assert(itemCount() == before + 2, "two more items: " .. fixtures.carried())
			assert(#fixtures.itemsNear(3) == 0, "nothing on the floor")
		end,
	},
})
