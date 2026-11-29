# The test framework never depends on a mod under test

`TestFramework` is one generic framework. It never `require`s a mod under
test; the dependency runs the other way, with each mod optionally `require`ing
`TestFramework.api` and calling `registerTest()`. This keeps the framework
reusable, and a mod under test needs no `dependencies` entry on the test-only
mod in its `mod.json`, so players need not install it.

## Consequences

* The cross-mod `require()` is guarded by `pcall()`, so a mod's `tests.lua`
  quietly registers nothing when the framework is absent.
* `ClaimTests` is not a mod under test and no player installs it, so it
  declares `TestFramework` in its `mod.json` and requires it without a
  `pcall()`.
