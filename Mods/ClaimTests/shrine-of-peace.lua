-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays Cadence (12 health) in no-beat mode on an open floor from (0,0), with
-- the shrine at (1,0) so "right" walks into it.

local player = fixtures.player

-- One more heart container and full health, and no item is taken.
local kit
fixtures.scene({
	name = "shrinePeaceHealsAndAddsHeart",
	radius = 8,
	spawn = { "ShrineOfPeace", 1, 0 },
	setup = function()
		player().health.health = 3
		fixtures.grant({ "ArmorLeather", "RingCourage", "CharmStrength", "SpellFireball", "HeadMinersCap" })
		kit = fixtures.carried()
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			local health = fixtures.health()
			assert(player().health.maxHealth == 14 and health == 14, "health 14/14, got " .. health)
			assert(fixtures.carried() == kit, "items kept: " .. fixtures.carried())
		end,
	},
})
