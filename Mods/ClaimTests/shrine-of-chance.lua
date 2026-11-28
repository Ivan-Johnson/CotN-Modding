-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays in no-beat mode on an open floor from (0,0), with the
-- shrine at (1,0) so "right" walks into it.

local player = fixtures.player

-- 10 gold, doubling each use, any number of uses; some uses drop an item.
-- About half the uses drop an item, decided by the run's random seed, so 20
-- uses all match only about twice in a million runs.
local USES = 20
local GOLD = 20000000
local checks = {}
local itemsBefore, dropUses
for use = 1, USES do
	local paid = 10 * (2 ^ use - 1)
	checks[use] = function(shrine)
		local gold = player().goldCounter.amount
		local expected = GOLD - paid
		assert(gold == expected, string.format("after use %d expected %d gold, got %d", use, expected, gold))
		local items = #fixtures.itemsNear(8)
		if items > itemsBefore then
			dropUses = dropUses + 1
		end
		itemsBefore = items
		if use == USES then
			assert(dropUses > 0 and dropUses < USES, "some uses, not all, drop an item: " .. dropUses)
			assert(not shrine.shrine.active, "it never runs out")
		end
	end
end
fixtures.scene({
	name = "shrineChancePriceDoubles",
	radius = 8,
	spawn = { "ShrineOfChance", 1, 0 },
	setup = function()
		player().goldCounter.amount = GOLD
		itemsBefore = 0
		dropUses = 0
	end,
	actions = fixtures.repeated("right", USES),
	checks = checks,
})

-- With too little gold nothing happens.
fixtures.scene({
	name = "shrineChanceTooPoor",
	radius = 8,
	spawn = { "ShrineOfChance", 1, 0 },
	setup = function()
		player().goldCounter.amount = 9
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			assert(player().goldCounter.amount == 9 and #fixtures.itemsNear(3) == 0, "nothing happens")
		end,
	},
})
