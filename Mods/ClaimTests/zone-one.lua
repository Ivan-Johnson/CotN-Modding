local testsApi = require "TestFramework.api"
local fixtures = require "TestFramework.fixtures"

-- Seed 7's zone 1 holds every listed type both in an all-zones run, Bat2
-- included, and in a single-zone run.
local SEED = 7

-- Whatever the run, its regular levels hold no bounce trap but the four
-- straight ones.
local DIAGONAL_BOUNCES = {
	"BounceTrapOmni", "BounceTrapUpLeft", "BounceTrapUpRight", "BounceTrapDownLeft", "BounceTrapDownRight",
}

-- Surveys the regular levels of zone 1 of an all-zones run and of a
-- single-zone run from SEED, and checks that each holds every listed type,
-- and the all-zones run Bat2.
testsApi.registerTest({
	name = "zoneOneContents",
	character = "Cadence",
	async = true,
	timeoutTicks = 10500,
	onLoad = function(_, finish)
		local function check(census)
			fixtures.assertAllPresent(census.tiles, {
				"DirtWall", "StoneWall", "CatacombWall", "ShopWall", "DoorHorizontal",
				"DoorVertical", "Water",
			}, "tile")
			fixtures.assertAllPresent(census.entities, {
				"Slime", "Slime2", "Slime3", "Skeleton", "Skeleton2", "Skeleton3", "Zombie",
				"Monkey", "Monkey2", "Bat", "Ghost", "Wraith", "BounceTrapUp",
				"BounceTrapDown", "BounceTrapLeft", "BounceTrapRight", "SpikeTrap",
				"Sync_AutoSpikeTrap", "BombTrap", "TempoUpTrap", "TempoDownTrap", "Sync_DiceTrap",
				"Trapdoor", "Sync_FloorCrack",
			}, "entity")
		end
		fixtures.zoneCensus(1, { SEED }, false, function(allZones)
			check(allZones)
			assert(allZones.entities.Bat2, "Bat2 in an all-zones run")
			fixtures.zoneCensus(1, { SEED }, true, function(singleZone)
				check(singleZone)
				finish()
			end)
		end)
	end,
})

-- Surveys the 120 regular levels of zone 1 of forty all-zones runs, and the
-- 120 of forty single-zone runs: no level holds a diagonal or omni bounce
-- trap, and no single-zone level holds Bat2.
testsApi.registerTest({
	name = "zoneOneNeverHolds",
	statistical = true,
	character = "Cadence",
	async = true,
	timeoutTicks = 120000,
	onLoad = function(_, finish)
		local seeds = fixtures.seedRange(1001, 40)
		local function check(census)
			for _, bounce in ipairs(DIAGONAL_BOUNCES) do
				assert(not census.entities[bounce], "no " .. bounce)
			end
		end
		fixtures.zoneCensus(1, seeds, false, function(allZones)
			check(allZones)
			fixtures.zoneCensus(1, seeds, true, function(singleZone)
				check(singleZone)
				assert(not singleZone.entities.Bat2, "no Bat2 in a single-zone run")
				finish()
			end)
		end)
	end,
})
