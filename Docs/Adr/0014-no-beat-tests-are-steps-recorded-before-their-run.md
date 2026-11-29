# No-beat tests are steps recorded before their run

A no-beat test is a builder function that records a list of **Steps**, which
the **Test framework** then runs in order (`Mods/TestFramework/steps.lua`).
The builder runs when the test is next in the suite, before its run starts,
so it never sees the game: what it gets back for an entity is a handle,
which raises an error if read while the builder runs, and a step reads the
entity only when it runs.

Each wait in a test is asynchronous: an input resolves, an effect lands
after a real-time delay. Written as callbacks, a test nests one level per
wait, up to 15 levels deep. Synchrony's sandbox has no `coroutine` library,
so a test cannot block on the game instead. A recorded list is flat however
many waits it holds, and a loop in the builder records a repeated pattern.

Recording before the run also lets the builder choose the run (character,
level generation), since the framework applies those as the run starts. The
price is that the builder cannot branch on the game's state; a test that
must do so reads the game inside an `s.call` step.

## Considered options

* **Coroutines.** Ruled out: the sandbox has no `coroutine`, `debug` or
  `jit` globals.
* **One table literal of steps.** Rejected: setup, inputs and checks mixed in
  one literal read poorly, a repeated pattern must be written out, and a
  table literal cannot record its line, so a failure could not name it.
* **Running the builder at load-time.** Rejected: an error in it would stop
  the file's other tests from registering, and the run options would have
  to live outside it.
