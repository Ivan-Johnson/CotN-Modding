# Coding standards

For the reviewer of a change: the judgement calls a diff is checked against.
The implementer does not load this file, so nothing imports it; rules that a
check can enforce become checks instead.

## Whole repo

* Each commit cleans up the docs that relate to its main purpose: update or
  remove any claim it supersedes, in every page that states it. Grep for the
  old wording, for the concept's key terms, and for any _Avoid_ term the
  commit adds to a `GLOSSARY.md`, in `Docs/Adr/` too. Stale docs unrelated to
  the commit are flagged for the user's review, not fixed there.

## DocDownloader

* Strict Bash, quoted paths, `readonly` config, behavior in functions rather
  than another task runner. The reasoning behind each converter step lives in
  comments beside it in `html-to-docs.bash`.
* `test-html-to-docs.bash` generates its fixtures rather than committing them.
  Each new behavior adds a case that fails without it.

## Mods

* Each test framework API that a change adds or alters, in its Lua contract
  or the `test-harness` CLI, copies a test framework's feature (pytest by
  default), and its doc comment names that feature. One that departs from
  its model, or that no framework has, comes with an ADR saying why (ADR
  0015).

## AuthoredDocs

* Each assertion in `check-docs.bash` is paired with a guard against passing
  over nothing, since a check that silently examines no files looks exactly
  like one that passes.
* A player page states conclusions only. A claim's scope (the character, the
  mode) bounds it; the experiment's setup and trial counts belong in the
  commit message and the tests, and a claim that could not be concluded is
  left out. Open questions go to the issue tracker.
* Every claim on a player page has a test in `Mods/ClaimTests/<page>.lua`. A
  claim that an enemy never does something is checked on enemies that come
  with the level, not only spawned ones.
