-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it.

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
