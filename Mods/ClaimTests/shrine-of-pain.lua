-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays Cadence (12 health) in no-beat mode on an open floor from
-- (0,0), idling while a skeleton at (1,0) hits her. "up" is toward negative
-- y, so (0,-1) is beside her and (1,-1) diagonal.

local player = fixtures.player
local itemsNear = fixtures.itemsNear

local function setHealth(amount)
	player().health.maxHealth = amount
	player().health.health = amount
end

-- Each hit taken orthogonally beside it drops an item beside the player, five
-- times, whatever the damage.
for _, enemy in ipairs({ "Skeleton", "Skeleton2" }) do
	fixtures.scene({
		name = "shrinePainFiveHits" .. enemy,
		radius = 8,
		spawn = { "ShrineOfPain", 0, -1 },
		setup = function()
			setHealth(60)
			fixtures.spawn(enemy, 1, 0)
		end,
		actions = fixtures.repeated("idle", 14),
		checks = {
			[14] = function(shrine)
				assert(shrine.shrine.active, "active after five hits")
				assert(fixtures.health() <= 60 - 6, "took six or more hits")
				local drops = itemsNear(1)
				assert(#drops == 5, "five items beside the player: " .. table.concat(drops, ","))
			end,
		},
	})
end

-- A hit taken diagonally from it does not count.
fixtures.scene({
	name = "shrinePainIgnoresDiagonal",
	radius = 8,
	spawn = { "ShrineOfPain", 1, -1 },
	setup = function()
		fixtures.spawn("Skeleton", 1, 0)
	end,
	actions = fixtures.repeated("idle", 6),
	checks = {
		[6] = function(shrine)
			assert(fixtures.health() < 12, "the skeleton hit")
			assert(shrine.shrineActivateOnHit.remainingActivations == 5 and #itemsNear(2) == 0, "no hit counted")
		end,
	},
})

-- Taking one item leaves the others.
fixtures.scene({
	name = "shrinePainDropsAreAllYours",
	radius = 8,
	spawn = { "ShrineOfPain", 0, -1 },
	setup = function(shrine)
		shrine.shrineActivateOnHit.remainingActivations = 2
		setHealth(40)
		fixtures.spawn("Skeleton", 1, 0)
	end,
	actions = { "idle", "idle", "idle", "idle", "idle", "down", "left", "up" },
	checks = {
		[5] = function()
			assert(#itemsNear(1) == 2, "two hits, two items")
		end,
		[8] = function()
			local left = itemsNear(1)
			assert(#left == 1 and left[1]:find("^WeaponDagger@"), "took both; left: " .. table.concat(left, ","))
		end,
	},
})
