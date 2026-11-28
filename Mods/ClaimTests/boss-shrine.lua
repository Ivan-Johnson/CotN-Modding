-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Each test plays in no-beat mode on an open floor from (0,0), with the
-- shrine at (1,0) so "right" walks into it. "up" is toward negative y.

-- Three items in the row below.
fixtures.scene({
	name = "shrineBossThreeBelow",
	radius = 8,
	spawn = { "ShrineOfBoss", 1, 0 },
	actions = { "right" },
	checks = {
		[1] = function()
			fixtures.assertRowBelow(1, 0, "boss")
		end,
	},
})
