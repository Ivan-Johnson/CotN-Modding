# Project: cotn_parallel_games

The Destination of the Taskwarrior project `cotn_parallel_games`.

## Outcome

Two or more live test runs, from different worktrees, run at the same time.
Each runs on its own CotN instance, and neither waits on the other's game
lock (ADR 0009).

## Out of scope

Each of these is a later project of its own, with a task that waits on this
project's outcome task:

* A priority queue for live test runs that wait for an instance.
* Splitting one `build-release`'s live tests across instances, so that a
  single run gets faster.

Making a single test faster, such as letting 100 bats wander for 1 beat
instead of one bat for 100 beats, is out of scope and does not wait on this
project.

## Standing preferences

* Until Ivan decides whether the instances share one Steam account, nothing
  runs two instances on one account at the same time.
  `Docs/steam-multiple-instances.md` lays out what Steam's terms say on
  either choice.
