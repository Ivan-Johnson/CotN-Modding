# Mods talk to the host through files and the log

A program on the host, a client, talks to a mod in the running game through
`IpcFramework`, a mod that other mods require. A mod opens named channels in its own
directory. The client appends one line per message to `ipc-<name>-in.txt`
and keeps replacing `ipc-<name>-heartbeat.txt`. The mod answers with
base64 `[Ipc]` lines in `NecroDancer.log`. `Mods/IpcFramework/ipc.lua` has
the format, and `HostOnly/ipc_client.py` is the client.

The sandbox leaves no other channel. Mods cannot write files, and they have
no sockets, `io` or `os`. `FileIO` reads only files of mounted mods, always
from byte 0. A new file in a directory the game already knows is readable at
once and reloads nothing; a new directory needs a reload. Log lines reach
the file about once a second. ADR 0006 records how the deleted AgentBridge
found this.

The in-file is append-only, and only a reinstall empties it. The mod keeps
its read offset in a global variable, which survives reloads, so it reads
each message once, even across a reload. Reading the whole file costs about
0.3 ms up to 64 KB, and the mod reads it every 0.1 s.

A heartbeat lets the mod end a session whose client died without saying so,
e.g. of SIGKILL, so a suite stops on its own within 5 s.

## Considered options

* **One file the client rewrites whole, by rename, for each message.**
  Rejected: a later message could replace one the mod had not read yet, so
  the client would have to resend every message the mod had not
  acknowledged.
* **A FIFO.** Rejected: `FileIO` has no blocking or partial read, so a FIFO
  gains nothing over a file.
* **Lua-quoted log lines, unescaped by the client.** Rejected for base64: the
  game's quoting changes with the text (single quotes when it holds a `"`),
  and JSON holds `"` everywhere.

## Consequences

* The game lock (ADR 0009) still decides who may talk to the game, so a
  channel has one live session at a time.
* An RPC call still open when its mod reloads runs again in the reloaded mod,
  after a `restart` notification, since the reload ended the work it had
  started.
* A reply takes about a second, the log's flush interval.
