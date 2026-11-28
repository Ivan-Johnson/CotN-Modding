-- Optional dependency on TestFramework; see HelloWorld/tests.lua.
local ok = pcall(require, "TestFramework.api")
if not ok then
	return
end
local fixtures = require "TestFramework.fixtures"

-- Plays in no-beat mode on an open floor from (0,0), with the shrine at (1,0)
-- so "right" walks into it.

local carries = fixtures.carries

-- Map, Compass and Ring of Shadows; the torch and the old ring are destroyed,
-- not dropped.
fixtures.scene({
	name = "shrineDarknessTakesTorchAndRing",
	radius = 8,
	spawn = { "ShrineOfDarkness", 1, 0 },
	setup = function()
		fixtures.grant({ "RingCourage", "Torch2" })
	end,
	actions = { "right" },
	checks = {
		[1] = function()
			for _, name in ipairs({ "MiscMap", "MiscCompass", "RingShadows" }) do
				assert(carries(name), "gives " .. name)
			end
			local kept = carries("RingCourage") or carries("Torch2")
			assert(not kept, "the ring and torch go: " .. fixtures.carried())
			local dropped = fixtures.itemsNear(3)
			assert(#dropped == 0, "nothing is dropped: " .. table.concat(dropped, ","))
		end,
	},
})
