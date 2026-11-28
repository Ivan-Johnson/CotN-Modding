-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays Cadence (12 health) in no-beat mode on an open floor from
-- (0,0), with the shrine on row y = 0. "up" is toward negative y, so the tile
-- below it is y = 1.

-- Eating at full health right beside it drops an item below it; eating while
-- hurt, or three tiles away, does not.
for _, case in ipairs({ { "Full", 1, 12, true }, { "Hurt", 1, 4, false }, { "Far", 3, 12, false } }) do
	local name, x, startHealth, activates = case[1], case[2], case[3], case[4]
	fixtures.scene({
		name = "shrineFeast" .. name,
		radius = 8,
		spawn = { "Sync_ShrineOfFeast", x, 0 },
		setup = function()
			fixtures.player().health.health = startHealth
			fixtures.grant({ "Food1" })
		end,
		actions = { "item1" },
		checks = {
			[1] = function(shrine)
				assert(not fixtures.carries("Food1"), "the food was eaten")
				assert(shrine.shrine.active == activates, "activated: " .. tostring(shrine.shrine.active))
				assert((#fixtures.itemsAt(x, 1) == 1) == activates, "an item below only when activated")
			end,
		},
	})
end
