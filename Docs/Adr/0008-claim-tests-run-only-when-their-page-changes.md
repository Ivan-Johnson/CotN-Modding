# Claim tests run only when their page changes

Live tests fall into two kinds (see `Mods/GLOSSARY.md`). A code test checks
this repo's code. A claim test backs a claim on one authored doc. With no
gameplay mod installed beside it, a claim test can only start failing when
its page, its own file, the test harness, or the game itself changes. The git
hooks and `build-release` therefore run a claim test only for those changes,
and they run a mod's code tests only when that mod, its tests, or the harness
changes. This cuts the live run, which takes about 90 s and reloads the game,
on most commits and pushes.

## Considered options

* **Run the full suite on every change that touches mod code.** This was the
  old rule. Rejected: most commits paid for claim tests they could not affect.
* **Keep claim tests in `HelloWorld`.** Rejected: `HelloWorld`'s gameplay
  code spawns entities in every level, so a code change could change a
  claim test's result.
* **Install `HelloWorld` during claim runs, and run every claim test when
  its code changes.** Rejected in favour of never installing it with claim
  tests, which keeps a claim test's levels the same in every run.
* **Skip survey tests on a harness change, and run them only when their own
  file or page changes.** Rejected: they use harness code no other test
  does (`fixtures.zoneCensus`, many runs back to back), so a harness change
  could break them unseen until their page next changed.

## Consequences

* Claim tests live in their own mod, `Mods/ClaimTests/`, with no gameplay
  code. Each file backs exactly one page and is named after it:
  `Mods/ClaimTests/weapons.lua` backs `AuthoredDocs/Src/weapons.md`. A flake
  check requires each file to have its page. It does not check the reverse.
* No mod with code tests (originally just `HelloWorld`) is installed while
  claim tests run. A run that needs both kinds does two passes, which costs
  one more game reload.
* A change to the harness (`Mods/TestFramework/`, the runner and install
  scripts in `Mods/LiveGame/`, `Mods/flake-module.nix`, `flake.nix`,
  `flake.lock`) runs every test, but each survey test takes its small
  sample: a few runs or trials that exercise the same code, with the
  assertions that need the full sample skipped. A survey test whose own file
  or page also changed keeps its full sample. A path that no list names runs
  every test at full size, slow tests aside (below), so that the scope fails safe. The offline tests
  (`Mods/LiveGame/test-*`) are not harness: `nix flake check` runs them, and
  the live suite never reads them.
* Amended later: a commit, and a manual `build-release`, apply the rule to
  the paths where the tracked files differ from the nearest tree on HEAD's
  first-parent line whose hook checks passed. A push applies it to each
  pushed commit's changes against its first parent. When no path differs,
  as for a message-only amend or an empty commit, no live test runs: the
  tests already passed on those files. When there is no tree that passed to
  compare with, and for a new branch's tip on a push, every test runs. An
  earlier version scoped a manual run to the uncommitted changes, or else
  the last commit, and guessed at amends from the committing process, so a
  message-only amend could rerun every live test.
* A game update changes no path in the repo, so it triggers no claim test.
  After an update, force a full run: `nix run .#itj-impure-tests -- --slow`.
* Amended later: a slow test (`slow = true` in `registerTest`), such as
  `secretShopsSingleZoneOdds` at about 40 s in full, takes its small sample
  in every run, its file's and page's included, unless the run passes
  `--slow`. The test declares that it is slow; the run, not the test,
  decides whether slow tests play in full, as pytest's markers and
  command-line options do. An earlier version had each test pass a policy
  to `api.smallSample` and took the full sample when a selector named the
  test; that hid the policy inside the test's code and read intent from
  the selectors.
