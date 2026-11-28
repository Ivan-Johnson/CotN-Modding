local Entities = require "system.game.Entities"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays in no-beat mode on an open floor from (0,0), with the
-- shrine at (1,0) so "right" walks into it. "up" is toward negative y, so
-- the tile below the shrine is (1,1).

local player = fixtures.player
local itemsAt = fixtures.itemsAt

-- Health drops to 1 from any amount, the weapon becomes a blood weapon and
-- the old one lands on the player's tile, and a Blood Shovel appears below.
for _, start in ipairs({ { 20, 20 }, { 5, 12 } }) do
	fixtures.scene({
		name = "shrineBloodFrom" .. start[1],
		radius = 8,
		spawn = { "ShrineOfBlood", 1, 0 },
		setup = function()
			player().health.maxHealth = start[2]
			player().health.health = start[1]
		end,
		actions = { "right" },
		checks = {
			[1] = function()
				assert(fixtures.health() == 1, "health drops to 1, got " .. fixtures.health())
				local weapon = fixtures.slotItem("weapon")
				assert(weapon:find("Blood"), "a blood weapon, got " .. weapon)
				assert(itemsAt(0, 0)[1] == "WeaponDagger", "the old weapon is dropped on the player's tile")
				assert(itemsAt(1, 1)[1] == "ShovelBlood", "a Blood Shovel below the shrine")
			end,
		},
	})
end

-- A bomb leaves a Crown of Thorns if the shrine is unused and a Ring of
-- Regeneration if used.
for _, case in ipairs({
	{ "Unused", { "bomb", "left", "left", "idle" }, "HeadCrownOfThorns" },
	{ "Used", { "right", "bomb", "left", "left", "idle" }, "RingRegeneration" },
}) do
	local name, actions, drop = case[1], case[2], case[3]
	fixtures.scene({
		name = "shrineBombedBlood" .. name,
		radius = 8,
		spawn = { "ShrineOfBlood", 1, 0 },
		actions = actions,
		checks = {
			[#actions] = function(shrine)
				assert(not Entities.entityExists(shrine.id), "the bomb destroys the shrine")
				local left = itemsAt(1, 0)[1]
				assert(left == drop, "leaves " .. drop .. ", got " .. tostring(left))
			end,
		},
	})
end
