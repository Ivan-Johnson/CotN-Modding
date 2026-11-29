local fixtures = require "TestFramework.fixtures"

-- The shrine is at (1,0), so "right" walks into it.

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
