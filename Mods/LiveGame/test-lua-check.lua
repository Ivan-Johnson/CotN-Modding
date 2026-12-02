-- The offline test of the `lua-check` check (`lua-check.bash`), which reads
-- this file but never runs it: each line marked `-- expect: <code>` must
-- report exactly that problem, and every other line none.

local Damage = require "necro.game.system.Damage"
local ExtraMode = require "necro.game.data.modifier.ExtraMode"
local GameSession = require "necro.client.GameSession"
local api = require "TestFramework.api"

-- A misspelled module field, nested table field or function.
Damage.inflictt({}) -- expect: undefined-field
local _ = Damage.Flag.TRAPP -- expect: undefined-field

-- A misspelled test framework function.
api.registerTestt({}) -- expect: undefined-field

-- An enumeration has its `Enum` functions, the entries the scrape missed
-- and those added at run time.
local trapFire = Damage.Flag.mask(Damage.Flag.TRAP, Damage.Flag.FIRE)
local noBeat = ExtraMode.Type.NO_BEAT
local singleZone = GameSession.Mode.SingleZone
print(trapFire, noBeat, singleZone)

-- A misspelled global, a lowercase global and an unused local.
evnt.turn.add("x", {}, print) -- expect: undefined-global
lowercaseGlobal = 1 -- expect: lowercase-global
local unused = 1 -- expect: unused-local
