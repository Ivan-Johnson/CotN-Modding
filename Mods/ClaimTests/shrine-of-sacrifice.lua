-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays in no-beat mode on an open floor from (0,0), with a Slime at
-- (1,0) that "right" kills. "up" is toward negative y.

-- Five kills on a tile orthogonally beside it, then one item on each of the
-- three tiles below it.
local checks = {}
for kill = 1, 5 do
	checks[kill] = function(shrine)
		assert(shrine.shrine.active == (kill == 5), "active only after the fifth kill, not kill " .. kill)
		if kill < 5 then
			fixtures.spawn("Slime", 1, 0)
		else
			fixtures.assertRowBelow(2, 0, "sacrifice")
		end
	end
end
fixtures.scene({
	name = "shrineSacrificeFiveKills",
	radius = 8,
	spawn = { "ShrineOfSacrifice", 2, 0 },
	setup = function()
		fixtures.spawn("Slime", 1, 0)
	end,
	actions = fixtures.repeated("right", 5),
	checks = checks,
})

-- A kill on a diagonal or two tiles away does not count.
for _, at in ipairs({ { 2, 1, "Diagonal" }, { 3, 0, "TwoAway" } }) do
	fixtures.scene({
		name = "shrineSacrificeIgnoresKill" .. at[3],
		radius = 8,
		spawn = { "ShrineOfSacrifice", at[1], at[2] },
		setup = function()
			fixtures.spawn("Slime", 1, 0)
		end,
		actions = { "right" },
		checks = {
			[1] = function(shrine)
				assert(#fixtures.itemsAt(1, 0) > 0, "the slime died and dropped gold")
				assert(shrine.shrineActivateOnDeath.remainingActivations == 5, "the kill did not count")
			end,
		},
	})
end
