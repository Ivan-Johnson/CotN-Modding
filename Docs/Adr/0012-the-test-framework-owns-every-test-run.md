# The test framework owns every test run

Each live test plays in a **Run** of its own, which costs about 70–100 ms per
test. A fresh run does not reset everything, though: the character the menu
selects outlived a run, and 68 tests once played as Dove after a `dove.lua`
suite. Flags that force a secret room, and seed overrides, were set by the
tests themselves and cleared only on success, so a test that timed out left
them set for the next test's level.

The **Test framework** therefore starts every run, and a test only describes
the run it wants. A test that asks for nothing plays the **Empty level**,
which no seed or level generator change can alter; a test that relies on the
game's level generation declares a **Natural level** (`levelGen`), and any
change it makes to the run (a seed override, a forced room) is a framework
hook that resets when the test ends, however it ends. `nix flake check`
fails any test file that starts a run or adds a level generation handler
itself. Any state that still outlives a test is a framework bug.

## Considered options

* **A fresh game process per test.** Rejected: agents cannot restart the
  game from the sandbox, and a restart costs far more than a run.
* **Leave run starts to tests, with a teardown each test must write.**
  Rejected: a forgotten or skipped teardown is exactly the leak above.
* **Natural level by default.** Rejected: about three quarters of the tests
  carve their own floor and clear the enemies, and a natural default makes
  every one of them depend on what the seed happens to generate.
