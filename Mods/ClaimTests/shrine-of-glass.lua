-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it.

-- Weapon, shovel, armor, headgear, boots and torch turn to glass; the ring,
-- charm, spell and holy water stay.
local KEPT = { "RingCourage", "CharmStrength", "SpellFireball", "HolyWater" }
fixtures.scene({
	name = "shrineGlassTurnsGearToGlass",
	radius = 8,
	spawn = { "ShrineOfGlass", 1, 0 },
	setup = function()
		fixtures.grant({ "ArmorLeather", "HeadMinersCap", "FeetBootsExplorers", "TorchInfernal" })
		fixtures.grant(KEPT)
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			for slot, glass in pairs({
				weapon = "WeaponGlassDagger",
				shovel = "ShovelGlass",
				body = "ArmorGlass",
				head = "HeadGlassJaw",
				feet = "FeetGlassSlippers",
				torch = "TorchGlass",
			}) do
				local got = fixtures.slotItem(slot)
				assert(got == glass, slot .. " should be " .. glass .. ", got " .. got)
			end
			for _, name in ipairs(KEPT) do
				assert(fixtures.carries(name), name .. " stays")
			end
		end,
	},
})
