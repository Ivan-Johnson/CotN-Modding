local fixtures = require "TestFramework.fixtures"

-- The shrine is at (1,0), so "right" walks into it.

-- A random uncertain weapon; the old one lands on the player's tile.
fixtures.scene({
	name = "shrineUncertaintyMysteryWeapon",
	radius = 8,
	spawn = { "ShrineOfUncertainty", 1, 0 },
	actions = { "right" },
	checks = {
		[1] = function()
			local weapon = fixtures.slotItem("weapon")
			assert(weapon:find("Uncertain$"), "an uncertain weapon, got " .. weapon)
			assert(fixtures.itemsAt(0, 0)[1] == "WeaponDagger", "the old weapon is dropped on the player's tile")
		end,
	},
})
