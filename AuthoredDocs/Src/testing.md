# Testing a mod

For mod authors. How a mod contributes test cases to the repo's `TestFramework`
framework, and how the mod loader reloads mods. The framework's dependency
direction is recorded in `Docs/Adr/0003-test-framework-never-depends-on-mods.md`
at the repo root. The test table's fields, `api.play` and `api.observe` are
documented in `Mods/TestFramework/api.lua`; the steps a no-beat test is
written in, in `Mods/TestFramework/steps.lua`; the shared helpers in
`Mods/TestFramework/fixtures.lua`.

## Exploring the game with a test

Unit tests are the default way to learn how the game works. For a mechanics
question:

1. Register a test in the claim test file of the page the answer belongs on,
   `Mods/ClaimTests/<page>.lua` (see below). Its `onLoad` sets up
   the situation and calls `api.observe(key, value)` for each value you want.
   To learn how a value changes over time, observe a summary (when it first
   and last changed, its extreme), not each change: a value that drifts, such
   as the music's pitch, otherwise floods the output. On the beat,
   `fixtures.timeline` records when each watched value changed.
2. Check with `nix run .#lua-check`. It catches syntax errors, undefined
   globals and misspelled fields of the game's modules and the test framework
   in seconds; the live game only reports them after a full install and
   reload.
3. Run just that test: `nix run .#itj-impure-tests -- <testName>`. It plays
   the same run as in the full suite. It takes one name;
   `-- --help` lists the other forms. To run every test registered by some
   files instead: `nix run .#itj-impure-tests -- --files weapons.lua,bombs.lua`.
   Installing a mod starts no test: each run installs, then asks the
   framework to run the selection with `test-harness run`. To rerun what is
   installed, without an install, run `test-harness run <selector>` in the
   dev shell; `test-harness run --help` lists the selectors. Ctrl-C or
   SIGTERM stops the suite in the game at once.
4. Read the `OBSERVED <test> <key>=<value>` lines and the `PASS`/`FAIL` line
   in what it prints; the last line totals the results. A Lua error in
   `onLoad` shows as `FAIL` with the message.

The command returns in a few seconds. Each run logs its own `Starting Single
Zone run with seed N` line with a random N; that is the game's dungeon seed,
which stays random. The framework fixes the run seed, which the run's level
sequence and every level in it come from (`observe` reports it). Once the question is answered, delete the scratch test or keep
it as a regression test with real assertions.

## Writing tests

* A mod under test contributes code tests from its own `tests.lua` or
  `*-tests.lua` (for example `HelloWorld/tests.lua`). Tests are selected by
  file basename, so no two mods may share one. Claim tests, which back a
  page's claims about the game, go in `Mods/ClaimTests/<page>.lua`, which the
  run installs without the mods under test. A mod under test guards its
  `require()` of `TestFramework.api` in a `pcall()`, since players run it
  without the framework. `ClaimTests` declares `TestFramework` as a
  dependency in its `mod.json` and requires it directly.
* A test must pass every time it plays. The run seed fixes the levels, not
  what the game rolls during play, which changes from run to run: where a
  shopkeeper teleports, where a skeleton runs once its head is knocked off,
  or which uses of a shrine of chance drop an item.
  Pin it in the test, as `coin-multiplier.lua`'s `kill()` walls in a skeleton,
  or assert only what holds every time. One pass does not show this, so before
  committing a new or changed test, pass its file in three rounds in a row:
  `nix run .#itj-impure-tests -- --repeat 3 --files <file>`.
* Each test plays a run the framework starts for it, so nothing a test sets
  up reaches the next (`Docs/Adr/0012-the-test-framework-owns-every-test-run.md`
  at the repo root). Without a `levelGen` field a test plays the empty level:
  border walls all round the player, with nothing else on the level. Carve a
  floor with `fixtures.openArena` (as `fixtures.scene` does) and spawn what
  the test needs. Every later level the run goes to is empty too. A test
  about the levels the game generates, such as where stairs or shops go,
  sets `levelGen = { type = "natural", seed = 20240101 }`, naming its run
  seed, and any zone, floor, secret room or boss it needs there; `api.lua`
  lists the fields. A test that plays several runs starts each with
  `api.newRun`, naming each run's seed. A test that starts a run itself,
  seeds the game itself, or adds a `levelGenerate` or `levelSequenceUpdate`
  handler, fails `nix flake check`.
* Every test plays an all-zones run unless its `levelGen` names a `mode`, so
  the player starts with that mode's health and kit
  ([all-zones-mode.md](./all-zones-mode.md)). A test about a single-zone run
  sets `mode = "SingleZone"`; on the empty level, that is
  `levelGen = { type = "empty", mode = "SingleZone" }`.
* Every test plays [Cadence](./cadence.md), with 6 health, unless it names
  a `character`, and its player starts at (0,0). "Up" is toward negative y,
  so (0,1) is the tile below the player. `fixtures.scene` and
  `steps.noBeat.scene` play in no-beat mode on an open floor; `steps` carves
  that floor only on the empty level. A test file's comments do not restate
  these defaults.
* Registering a name that is already registered replaces the earlier test: a
  reload can run a mod's load-time `registerTest()` calls again, and the
  replacement keeps each test running once. The entrypoint fails if a test
  still reports twice.
* Load-time code may not read the entity schema (Synchrony's `overview.md`,
  "Load-time vs. run-time"): `Entities.getEntityTypesWithComponents` often
  returns nothing there, so tests registered in a loop over it go missing.
  Register per-type tests from a fixed list, and check the list against the
  schema inside a test, where the schema is always built.
* Results print as `PASS`, `FAIL`, `XFAIL` or `XPASS` lines to
  `NecroDancer.log`, each ending in how long the test took, e.g. `PASS name
  (212 ticks)`. The completion line gives the suite's total in ticks, and
  `nix run .#itj-impure-tests` adds the wall-clock seconds. Ticks slow down
  on a loaded machine: see "Clocks" below.
* A helper that registers tests for its caller, as `fixtures.scene` does,
  tags them with `api.callerFile()` so `--files` selects them with the
  caller's file; a test with no tag runs in every file selection.
* To play the game step by step, write a no-beat test as steps with
  `steps.noBeat.scene`, one claim per test, as `Mods/ClaimTests/slimes.lua`
  does; read "No-beat mode" below first. A raw input asserts nothing about
  what it did, so check the outcome with `s.expect` (ADR 0013). Files not yet
  moved to steps use `fixtures.scene`, or `noBeat = true` and `async = true`
  with `api.play`. Check `fixtures.lua` before writing your own wallColumn,
  health, or item helper (itemsAt, carries, grant, slotItem).
* A claim that holds only over a large random sample, such as odds, a
  distribution, or that something never or always happens, goes in a
  statistical test: mark it `statistical = true` in `registerTest` and give
  it its full sample (`Docs/Adr/0017-statistical-tests-run-only-when-asked-for.md`
  at the repo root), chosen before its results are seen: a
  `fixtures.seedRange`, or many trials in one run when the outcome is rolled
  during play. Only a run that names it, or passes `--statistical`, plays it,
  so run it yourself after changing its file or page:
  `nix run .#itj-impure-tests -- --statistical --files <file>`;
  `build-release` warns when it skipped one. Never assert such a claim over a
  few seeds. A claim that something turns up at all stays deterministic:
  hard-code a seed, or a few, that show it, with a comment on what each
  covers.
* To check what a zone's levels hold, survey them with `fixtures.zoneCensus`,
  which plays one run per seed it is given.
* Played to the beat, `api.play` holds each input until the next beat is
  near, since an input sent a fixed number of ticks after the last drifts off
  the beat and, once early enough, counts as a missed beat: the player stays
  put although the turn advances.
* A test played to the beat runs at 8 times the music's speed, and the game
  with it: enemies act, and inputs must land, 8 times as often. Its `tempo`
  field changes the factor or, set to 1, plays at normal speed (see
  `api.lua`). A wait counted in ticks covers 8 times as many beats, so it
  saves no time and can overshoot an effect that lasts a few beats: give
  such a test `tempo = 1`.
* To time inputs within a beat, for a trap's fuse or the stairs' descent,
  play a `fixtures.timeline`: it sends each input at a set offset from a
  beat, built on `api.atBeat`, `api.atMusicTime` and `api.send`, and
  records when each watched value changed, missed beats included. Music
  time moves every tick, so an input lands within a tick of its target,
  about a millisecond on an idle machine (see "Clocks"). The game, though, judges an input against its beatmap, which
  at times falls a beat or two behind the music; the timeline checks the
  beatmap before each input and starts over at a later beat when it is
  behind before the first. It starts once the invincibility and the rhythm
  leniency a level starts with have run out.
  The game's delays, such as a trap's fuse, speed up with the music, so a
  timeline plays at the default tempo; the stairs' descent only partly
  does (see "Clocks"), so a test of how long it lasts needs `tempo = 1`.
  `Mods/ClaimTests/sub-beat-timing.lua` is a worked example.
  Name such tests with letters, digits and `_` only: the runner reads a
  test's name up to the first other character, so names that differ only
  after a `+`, `-` or `.` look like one test reported twice.
* If an assertion needs a handler to run before or after the mod-under-test's
  handler within the same event and order key, set `sequence` on the test's
  handler, not the mod's. Timing that exists only to make an assertion
  observable belongs in the test, not in the production mod.

## Clocks

Music time is the clock to time a test by: ticks slow and stall on a
loaded machine, and music time does not. A test that passes on an idle
machine and fails on a busy one usually counts or bounds something in
ticks.

* **Ticks** run over 1000 a second on an idle machine. A tick runs every
  handler in it to the end, so a tick lasts at least as long as the mod code
  it runs: a mod that spends 20 ms in every tick holds the game under 50
  ticks a second. A loaded machine slows ticks too: with every core busy, to
  about 680 a second on average, with single ticks stalling up to 80 ms.
  Those figures belong to the host, so no test pins them; to test what slow
  ticks do, spin in each tick until the wall clock has moved on, as
  `slowEveryTick` in `Mods/ClaimTests/testing.lua` does.
* **The wall clock** is `Timer.getGlobalTime` (`system.utils.Timer`), in
  seconds; the Synchrony sandbox has no `os` library. It and raw time are
  read live, so they move on within a tick, while music time is set once a
  tick and holds still within it.
* **Music time** (`Music.getMusicTime`) is the song's raw playback time
  (`Music.getRawTime`) times the tempo, and raw time keeps to the wall
  clock, however slow the ticks. The beatmap, the game's delays, and so the
  enemies' turns follow music time. The tempo, as the test's `tempo` and
  tempo traps set it, is `fixtures.musicSpeed()`, exactly 1 at normal speed.
  `Music.getEffectivePitch` adds the game's corrections that keep the music
  in step with the audio clock, which at times hold it up to about 1% off
  for many seconds, so a test compares the tempo, not the pitch, with an
  exact value.
* **The game's delays keep their length** however slow the ticks, and land
  within a few ticks of when they are due: a trap's fuse lasts 0.2 s of
  music, and the stairs' descent 0.2 s of raw time and 0.4 s of music,
  which is 2.0 s of music at tempo 8.
* **A wait counted in ticks** covers more music when ticks are slow, at
  least their length in raw time times the tempo, and more still as a level
  loads, when ticks run slowest: at tempo 8 the first
  1000 ticks of a level span about 16 s of music when idle and 24 s when
  busy, with as many more enemy turns. Count a wait that must end before something
  happens in the game in music time (`api.atMusicTime`) or in beats; keep
  tick counts for timeouts.
* **A change shows at the end of a tick,** so a slow tick widens the
  `since` to `at` span `fixtures.timeline` records. At tempo 8 an 80 ms
  tick spans at least 0.64 s of music; at `tempo = 1`, 0.08 s.
* **An async test that fails after a tick stall plays again.** The
  framework times each tick of a test in raw time, outside level loads, and
  an async test that fails, but not by timing out, after a tick longer than
  its `stallSeconds` (default 0.1 s) plays up to three times in all, each
  rerun logged as a `RERUN` line. An idle machine's ticks take up to about
  45 ms, and about 10 ms in `Mods/ClaimTests/sub-beat-timing.lua`, whose
  tests set 0.01 s: a test that bounds a time to a tick or two sets a limit
  under the stall that breaks it. Many `RERUN` lines in a run mean the
  machine is loaded.
* **The player's death stops the beatmap.** From then on it reads beat 0 at
  time 0, while the music plays on, so a wait for beats never ends. A player
  left idle on zone 2's first level dies about 20 s of music in at tempo 8,
  which is 2.5 s of wall time and fewer ticks on a loaded machine; a test that waits for beats there keeps the
  player alive.
* **The beatmap holds the whole song** from the tick the level's song
  starts, so a test that needs beat times reads them rather than waiting
  for them: `Beatmap.getPrimary():getBeatCount()` beats, the i-th at
  `getBeatAt(i)` seconds of music, called without `self`. Its beats are
  the player's, so Bolt's come twice as often as the song's
  (`Music.getBeatmap()`). `Mods/ClaimTests/tempo.lua` reads it.

## No-beat mode

No-beat mode runs the game on two clocks, and a test that checks the wrong
one sees an effect that "never happens". Every effect that has seemed
missing in no-beat mode so far turned out to land at a different time.

* **Beats pass only on input.** Whatever counts beats or turns waits for the
  player's next action: enemy moves, a bomb's fuse, the length of a
  confusion, and the invincibility a level starts with. Waiting ticks
  advances none of them. After 3000 ticks a lit bomb is still lit and the
  player still invincible, so a spike trap stepped onto as the first action
  costs nothing. The game sets that invincibility a tick after `onLoad`, so
  clearing it there does nothing; idle until
  `invincibility.remainingTurns` is 0, as `Mods/ClaimTests/traps.lua` does.
* **Delays run in real time,** which is the music's time at its normal
  speed. An effect that lands a moment after the action that caused it
  lands with or without another input, as
  `necro.game.system.Delay` describes its timed delays. A trap's effect
  (spikes, confusion, teleport, scatter, a bomb trap's bomb) lands after its
  fuse ([sub-beat-timing.md](./sub-beat-timing.md#trap-fuses)), 100 to 300
  ticks after the step onto it, as does a travel rune's trip, and a trapdoor's level change
  about 3000 ticks after. That is later than `api.play` settles, so a check
  run as `api.play` returns sees nothing yet. The delay lands in a turn of
  its own, so `Turn.getCurrentTurnID()` advances with no input.
* **The next input lands a pending delay first.** An input sent before a
  delay runs out, as `api.play` sends a list, lands the effect before the
  input acts (`Delay.Flags.processOnPlayerAction`): a confusion trap
  reverses the very next move. It is the fuse rule of sub-beat-timing.md,
  which `api.play`'s quick inputs hit every time. A level change still waits
  out its own delay.

On the beat, `api.play` sends at most one input a beat, which outlasts most
delays, so the same scene there shows each effect between two inputs.

Before concluding that something does not happen in no-beat mode, rule out
both clocks: poll for a few thousand ticks after the action with no input,
then send a few idles and check again. If the effect shows up after either,
it is a timing difference, not a mode difference. A difference that survives
both is a real one only once the same scene, played to the beat, shows the
effect; back it with a test that runs both modes. The tests in
`Mods/ClaimTests/testing.lua` are worked examples.

## Reloading

* The mod loader reloads a mod when a file's content changes, not its mtime.
* Reloading a module reloads every other script with a load-time dependency on
  it, for example every mod that `require`s the changed module.
* One install reloads the game in several batches, and a mod new to the
  bundle can load after the framework. So `nix run .#itj-impure-tests` names
  the test files it expects, and the suite starts only once each has
  registered a test, or fails naming the ones that never did.
* A mod's first-ever install beside `TestFramework` can fail its `require`
  of `TestFramework.api` if the framework has not loaded yet; the next
  install heals it, as the dev shell's `ITJ_BUNDLE_STAMP_ALL` reloads every
  file each time.
* Never delete a mod's installed directory while the game runs: the game's
  live-reload stopped noticing changes after that. Replace the contents
  instead (`rsync --delete`, as `install-mods` does), or restart the game.
