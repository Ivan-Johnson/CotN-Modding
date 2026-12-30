# A test that fails after a tick stall plays again

An async test that fails after a **tick stall** (`Mods/GLOSSARY.md`), a tick
longer than its `stallSeconds`, plays again, up to three times in all. Each
rerun logs a `RERUN` line. This copies pytest-rerunfailures'
`@pytest.mark.flaky(reruns=2, condition=...)` (ADR 0015), and departs from
it in one way: its `condition` is a value fixed when the test is
collected, and ours is decided after each failure, by whether the attempt
had a tick stall. A test cannot compute that itself, since only the
framework sees every tick.

On a loaded machine single ticks take tens of milliseconds, and a test
that bounds a time to a tick or two fails: the sub-beat timing tests at
tempo 8, where an 80 ms tick spans 0.64 s of music. The failure says the
measurement was too coarse, not that the game misbehaved, so measuring
again is the honest response. Rerunning only after a tick stall keeps every
other failure a failure at its first attempt, which pytest-rerunfailures'
blanket reruns would hide.

A timeout is not rerun: ticks count it, and a slow tick does not bring it
closer.

## Considered options

* **Play timing tests at normal speed.** At `tempo = 1` a tick stall spans
  an eighth as much music, but the sub-beat tests would take about 8 times
  as long, adding minutes to every full run, and a long enough stall still
  fails them.
* **Rerun every failure, as pytest-rerunfailures does by default.** This
  hides real regressions behind a pass on the second attempt.
