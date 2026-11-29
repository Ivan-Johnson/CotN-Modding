local fixtures = require "TestFramework.fixtures"

-- The player faces right, with the shrine at (3,0).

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
