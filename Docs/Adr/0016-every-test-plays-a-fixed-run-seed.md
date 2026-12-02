# Every test plays a fixed run seed

The test framework used to pin each **Level**'s seed in `levelGenerate`. That
fixed a level's tiles but not the **Level sequence**, which the game builds
from the run's own random seed before any level is generated. Which secret
room a level had, and so its layout, changed from run to run, and a test
of N runs that each named no seed got N different runs only because of that
randomness.

The framework now pins the **Run seed** instead: a `levelSequenceUpdate`
handler, ordered before the game's `initSeed`, sets the sequence's seed, and
the sequence and every level in it come from it. Its `levelGenerate`
handler no longer sets a seed. A levelGen has no hook that edits a level's
generation options or the level sequence, and `nix flake check` fails a test
file that adds a `levelGenerate` or `levelSequenceUpdate` handler of its
own, so a test cannot change a level's seed behind its back.

* Each natural levelGen names its seed: `levelGen.seed` is required, an
  integer, with no default and no function form. A test that relies on a
  level's positions names the seed they were read from, so a reader sees it
  beside them.
* `api.newRun` requires a seed too. A test of many runs takes its seeds
  from `fixtures.seedRange`, so replaying one run N times takes writing the
  same seed N times.
* An empty-level run plays a fixed seed of the framework's own, and every
  level it loads is emptied, so a test on the empty level never depends on
  what a seed generates. A test that wants the game's later levels starts
  on that floor with a natural levelGen.
* There is no random path: no session-random seed and no `--seed` option.

This departs from the frameworks ADR 0015 copies. `levelGen.seed` is
hypothesis's `@seed`, but pytest-randomly reseeds each test with a seed
derived from a base seed that is random per session, and hypothesis's
`derandomize` hashes the test function. Here the seed is a constant written
in the test, because natural-level tests hard-code positions read off one
seed's level, and a derived seed would move them whenever a test is renamed.
A random base seed would make the commit hooks, which run the live tests
(ADR 0008), fail on a seed nobody chose. A test's many runs play inside the
one test rather than as one test per seed, as `pytest.mark.parametrize`
would make them, because its claim aggregates over the runs.

## Considered options

* **The `AllZonesSeeded` mode**, which pins the game's own dungeon seed.
  Rejected: it changes the mode under test and has no single-zone form.
* **A default seed for `newRun`.** Rejected: a test of many runs that forgot
  its seed silently replayed one run, which three secret-shop tests did as
  soon as the run seed was pinned.
* **A default seed for a test's own natural run.** Rejected: a test's
  hardcoded positions come from its seed, so the seed belongs beside them,
  where a reader sees it.
* **A per-test seed derived from the test's name**, as pytest-randomly and
  `derandomize` do. Rejected for the positions above.
* **A random seed for tests of many runs.** Rejected: a failure could not
  be replayed, and the hooks would flake.

## Consequences

* A fixed sample never sees a counterexample outside its seeds. Widening a
  test's sample is a one-number change to its `seedRange`.
* Rolls made during play, such as a shrine of chance's drops, still vary
  between runs of one seed, so a test pins them or asserts only what holds
  every time.
* Natural-level tests use 20240101, the seed the level-seed pin used, which
  keeps their positions. Where that constant lives, in each file or once in
  the framework, may be revisited.
