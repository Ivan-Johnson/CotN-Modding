-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), facing right, with the
-- shrine at (3,0). "up" is toward negative y, so the row below it is y = 1.

-- A fireball sets it off, and one item appears on each of the three tiles
-- below it.
fixtures.scene({
	name = "shrineFireFireball",
	radius = 8,
	spawn = { "Sync_ShrineOfFire", 3, 0 },
	setup = function()
		fixtures.grant({ "SpellFireball" })
	end,
	actions = { "spell1" },
	checks = {
		[1] = function(shrine)
			assert(shrine.shrine.active, "a fireball activates it")
			fixtures.assertRowBelow(3, 0, "fire")
		end,
	},
})
