# Host-only files live in a mod's HostOnly directory

A program that runs on the host for one mod, such as the `test-harness` CLI
for `TestFramework`, lives in `Mods/<Mod>/HostOnly/`. `install-mods` leaves
that directory out of the bundle, and the mod zips leave it out too.

Keeping the CLI beside its mod keeps the two halves of one channel
(ADR 0010) in one place. Leaving it out of the install keeps Python's
`__pycache__` and the CLI's own files out of the game and out of players'
zips.

## Considered options

* **Install the CLI with the mod.** Rejected: the game would see
  `__pycache__` and the CLI, and so would every zip.
* **A `Cli/` directory that the install skips.** Rejected: it fits only CLIs;
  `HostOnly/` names what makes the files different.
* **`Mods/<Mod>/{Mod,Cli}`, the mod itself in a subdirectory.** Rejected for
  now: it moves every mod for the sake of the few with a CLI.
