local Object = require "necro.game.object.Object"
local Tile = require "necro.game.tile.Tile"

-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok, t = pcall(require, "TestFramework.steps")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays Cadence (12 health) in no-beat mode, from (0,0); "up" is
-- toward negative y. Slime is green, Slime2 blue, Slime3 orange.

local scene = t.noBeat.scene

-- Records an idle, then a check that entity is at each position of path.
local function idlesAlong(s, entity, path)
	for _, position in ipairs(path) do
		s.player.idle()
		s.expect(entity, { position = position })
	end
end

-- A Slime never moves or attacks, even with the player next to it.
scene("slimeGreenNeverActs", function(s)
	local around = {}
	for _, offset in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }) do
		around[#around + 1] = { s.spawn("Slime", offset[1], offset[2]), offset }
	end
	s.player.idle(8)
	for _, slime in ipairs(around) do
		s.expect(slime[1], { position = slime[2] })
	end
	s.expect(s.player, { health = 12 })
end)

scene("slimeGreenDiesToOneDaggerHit", function(s)
	local slime = s.spawn("Slime", 1, 0)
	s.player.right()
	s.expect(slime, s.gone)
end)

-- A Slime2 moves down, rests, moves up, rests, and starts again.
scene("slimeBlueBounces", function(s)
	local slime = s.spawn("Slime2", 3, 3)
	for _ = 1, 2 do
		idlesAlong(s, slime, { { 3, 4 }, { 3, 4 }, { 3, 3 }, { 3, 3 } })
	end
end)

-- A Slime3 steps right, down, left, up, one step every beat, and starts again.
scene("slimeOrangeCircles", function(s)
	local slime = s.spawn("Slime3", 3, -4)
	for _ = 1, 2 do
		idlesAlong(s, slime, { { 4, -4 }, { 4, -3 }, { 3, -3 }, { 3, -4 } })
	end
end)

scene("slimeOrangeDiesToOneDaggerHit", function(s)
	local slime = s.spawn("Slime3", -1, 0)
	s.player.left()
	s.expect(slime, s.gone)
end)

-- A Slime2 takes two dagger hits, and a hit never knocks it back: boxed in by
-- walls above and below, it stays put.
scene("slimeBlueTakesTwoHitsWithoutKnockback", function(s)
	s.later(Tile).setType(1, -1, "StoneWall")
	s.later(Tile).setType(1, 1, "StoneWall")
	local slime = s.spawn("Slime2", 1, 0)
	s.player.right()
	s.expect(slime, { position = { 1, 0 }, health = 1 })
	s.player.idle()
	s.player.right()
	s.expect(slime, s.gone)
end)

-- Free to move, a Slime2 bounces up as usual on the beat it is hit.
scene("slimeBlueKeepsBouncingWhenHit", function(s)
	local slime = s.spawn("Slime2", 1, -1)
	s.player.idle(2)
	s.expect(slime, { position = { 1, 0 } })
	s.player.right()
	s.expect(slime, { position = { 1, -1 }, health = 1 })
end)

-- A slime that appears with a wall on its loop starts at the first move of
-- its pattern whose whole loop is clear of walls; it checks every tile of the
-- loop, not only the next one. Each case is the slime, where it starts, the
-- wall, and where it is after each of four idles (nil: not checked).
local START_CASES = {
	BlueWallBelow = {
		type = "Slime2",
		start = { -4, 3 },
		wall = { -4, 4 },
		path = { { -4, 2 }, { -4, 2 }, nil, { -4, 3 } },
	},
	OrangeWallRight = {
		type = "Slime3",
		start = { 3, -4 },
		wall = { 4, -4 },
		path = { { 3, -3 }, { 2, -3 }, nil, { 3, -4 } },
	},
	OrangeWallDiagonal = {
		type = "Slime3",
		start = { -5, -4 },
		wall = { -4, -3 },
		path = { { -5, -3 }, { -6, -3 }, nil, { -5, -4 } },
	},
	OrangeWallBelow = {
		type = "Slime3",
		start = { 4, 4 },
		wall = { 4, 5 },
		path = { { 3, 4 }, { 3, 3 }, nil, { 4, 4 } },
	},
}
for caseName, case in pairs(START_CASES) do
	scene("slimeStartAvoids" .. caseName, function(s)
		s.later(Tile).setType(case.wall[1], case.wall[2], "StoneWall")
		local slime = s.spawn(case.type, case.start[1], case.start[2])
		for index = 1, 4 do
			s.player.idle()
			if case.path[index] then
				s.expect(slime, { position = case.path[index] })
			end
		end
	end)
end

-- A slime with no clear loop never moves.
local BOXED_CASES = {
	Blue = { type = "Slime2", start = { -4, 3 }, walls = { { -4, 2 }, { -4, 4 } } },
	Orange = { type = "Slime3", start = { 4, 4 }, walls = { { 5, 4 }, { 4, 5 }, { 3, 4 }, { 4, 3 } } },
}
for caseName, case in pairs(BOXED_CASES) do
	scene("slime" .. caseName .. "BoxedInNeverMoves", function(s)
		for _, wall in ipairs(case.walls) do
			s.later(Tile).setType(wall[1], wall[2], "StoneWall")
		end
		local slime = s.spawn(case.type, case.start[1], case.start[2])
		s.player.idle(4)
		s.expect(slime, { position = case.start })
	end)
end

-- The loop is picked when the slime appears: a wall built on it afterwards
-- stops the slime for good in front of the wall.
scene("slimeBlueLaterWallStopsIt", function(s)
	local slime = s.spawn("Slime2", -4, 3)
	s.later(Tile).setType(-4, 4, "StoneWall")
	s.player.idle(6)
	s.expect(slime, { position = { -4, 3 } })
end)

scene("slimeOrangeLaterWallStopsIt", function(s)
	local slime = s.spawn("Slime3", 4, 4)
	s.later(Tile).setType(5, 5, "StoneWall")
	s.player.idle()
	s.expect(slime, { position = { 5, 4 } })
	s.player.idle(5)
	s.expect(slime, { position = { 5, 4 } })
end)

-- An enemy on a slime's next tile makes it wait, and it carries on with the
-- rest of its loop once the tile is free.
scene("slimeWaitsForAnEnemy", function(s)
	local slime = s.spawn("Slime3", 4, 4)
	local blocker = s.spawn("Slime", 5, 4)
	s.player.idle(2)
	s.expect(slime, { position = { 4, 4 } })
	s.later(Object).delete(blocker)
	idlesAlong(s, slime, { { 5, 4 }, { 5, 5 } })
end)

-- A Slime2 whose next move is onto the player hits for 2 on its beats instead,
-- and moves on once the player leaves.
scene("slimeBlueHitsThePlayerInItsPath", function(s)
	local slime = s.spawn("Slime2", 0, -1)
	s.player.idle(3)
	s.expect(slime, { position = { 0, -1 } })
	s.expect(s.player, { health = 10 })
	s.player.idle()
	s.expect(s.player, { health = 10 })
	s.player.idle()
	s.expect(s.player, { health = 8 })
	s.player.left()
	s.player.idle()
	s.expect(slime, { position = { 0, 0 } })
	s.expect(s.player, { health = 8 })
end)

-- A Slime3 whose next step is onto the player hits for 1, every second beat
-- although it moves every beat.
scene("slimeOrangeHitsThePlayerInItsPath", function(s)
	local slime = s.spawn("Slime3", -1, 0)
	s.player.idle(2)
	s.expect(slime, { position = { -1, 0 } })
	s.expect(s.player, { health = 11 })
	for _, health in ipairs({ 11, 10, 10, 9 }) do
		s.player.idle()
		s.expect(s.player, { health = health })
	end
end)

-- Next to the player but with the player off its loop, a slime never hits.
local OFF_LOOP = { Blue = { type = "Slime2", start = { 1, 0 } }, Orange = { type = "Slime3", start = { -2, -1 } } }
for caseName, case in pairs(OFF_LOOP) do
	scene("slime" .. caseName .. "OffItsLoopIsSafe", function(s)
		s.spawn(case.type, case.start[1], case.start[2])
		s.player.idle(8)
		s.expect(s.player, { health = 12 })
	end)
end

-- The slimes a level starts with follow the same loops. Every other enemy is
-- removed so it cannot get in the way. On the fixed seed, level 1 has these
-- Slimes and Slime2s, and level 3 this Slime3; each is on floor, not in water,
-- which slows a slime, and its loop is clear of traps.
local NATURAL = {
	Green = { floor = 1, type = "Slime", start = { 0, 10 }, path = { { 0, 0 }, { 0, 0 }, { 0, 0 } } },
	BlueAbove = { floor = 1, type = "Slime2", start = { 1, -7 }, path = { { 0, 1 }, { 0, 1 }, { 0, 0 } } },
	BlueRight = { floor = 1, type = "Slime2", start = { 6, 4 }, path = { { 0, 1 }, { 0, 1 }, { 0, 0 } } },
	Orange = { floor = 3, type = "Slime3", start = { 3, 13 }, path = { { 1, 0 }, { 1, 1 }, { 0, 1 } } },
}
for caseName, case in pairs(NATURAL) do
	local x, y = case.start[1], case.start[2]
	scene("slimeNatural" .. caseName, function(s)
		s.level({ type = "natural", floor = case.floor })
		local slime = s.find(case.type, x, y)
		s.later(fixtures).removeEnemies(slime)
		for _, offset in ipairs(case.path) do
			s.player.idle()
			s.expect(slime, { position = { x + offset[1], y + offset[2] } })
		end
	end)
end
