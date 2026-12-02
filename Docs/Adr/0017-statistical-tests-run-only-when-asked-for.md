# Statistical tests run only when asked for

A statistical test (see `Mods/GLOSSARY.md`) backs a claim such as odds or
"never happens" that needs a large random sample, which can take minutes to
play. The hooks and `build-release` never run one. A run plays it only when
it names the test or passes `--statistical`, and then always at its full
sample. Every other live test is deterministic: it plays fixed run seeds
(ADR 0016), so it is cheap enough to run whenever its file, its page or the
harness changes (ADR 0008).

The marker and option copy pytest (ADR 0015): a custom marker, and the
`--runslow` option of pytest's "Control skipping of tests according to
command line option" example, which adds the marked tests to a run that
otherwise skips them. One part departs from that example: a run that names
a statistical test plays it without `--statistical`, since naming one test
already says the run wants it, and the example's skip would make the
common way to rerun one test report nothing.

These tests back claims about the game, which rarely changes, not
regressions in this repo's code. A statistical test that passed when its
claim was written keeps backing that claim. If the harness has since made it
stale, the failure shows up when the claim is next edited, and it is fixed
then.

## Considered options

* **A small sample in the hooks, the full sample on demand.** We did this,
  and dropped it. A survey test (as these were called) played a few runs on
  a harness change, skipping the assertions that needed the full sample, and
  a later `slow = true` marker kept the slowest at the small sample even when
  their own file changed. The small sample backed no claim, so it only
  checked that the test still ran. It cost hook time on every harness change
  and needed a branch in each test's code.
* **Assert "never" or "always" over a few fixed seeds.** Rejected: a handful
  of seeds is no evidence for a universal claim, so such claims are
  statistical tests. An existential claim ("every listed type shows up
  somewhere") stays deterministic: the test hard-codes seeds that show it.

## Consequences

* A change to a statistical test's file or page makes `build-release` warn
  that the test did not run, naming the command that runs it.
* A deterministic test's seeds were picked to cover its claim. If a game
  update moves what a seed generates, the test fails, and new seeds are
  picked.
* After a game update, run every test, statistical ones included:
  `nix run .#itj-impure-tests -- --statistical`.
