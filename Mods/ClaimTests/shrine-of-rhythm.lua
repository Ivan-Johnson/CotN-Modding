-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it.

-- Weapon, shovel and armor turn to obsidian; the ring stays.
fixtures.scene({
	name = "shrineRhythmTurnsGearToObsidian",
	radius = 8,
	spawn = { "ShrineOfRhythm", 1, 0 },
	setup = function()
		fixtures.grant({ "ArmorLeather", "RingCourage" })
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			for slot, obsidian in pairs({
				weapon = "WeaponObsidianDagger",
				shovel = "ShovelObsidian",
				body = "ArmorObsidian",
			}) do
				local got = fixtures.slotItem(slot)
				assert(got == obsidian, slot .. " should be " .. obsidian .. ", got " .. got)
			end
			assert(fixtures.carries("RingCourage"), "the ring stays")
		end,
	},
})
