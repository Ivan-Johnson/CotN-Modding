# Reload stalls

For maintainers of `Mods/LiveGame/`. The evidence on the game ceasing to
reload `DevBundle`, gathered until someone can diagnose it. The cause is
unknown.

## Symptom

`live-game-run` fails with "the game did not load the installed mods within
30s: TestFramework/api.lua never printed its reload token". The game still
runs and logs, but ignores new installs. Turning `DevBundle` off and on in the
game's mods menu recovers it; only the user can do that.

## Recording a stall

After each stall, the session that started the test run just before it adds a
row below, before the user toggles if it can:

1. Retry the same run once, in a later second, without a toggle, and record
   whether it loaded. One false stall had a known cause: rsync compares
   mtimes only to the second, so a second install within the same second
   keeps the previous reload token. That kind clears on a retry. A fix that
   compares them to the nanosecond, commit `fc648d2` on branch
   `rsync-modify-window`, is not on `mainline`: it is suspected of causing
   half-loaded installs (see below).
2. Find the toggle and what came just before it in `$COTN_LOG` (UTC). A
   toggle logs `Unmounting mod DevBundle`:

   ```bash
   grep -n 'Unmounting mod DevBundle' "$COTN_LOG" | while IFS=: read -r n _; do
     awk -v n="$n" 'NR < n && /install-mods\] loaded|Test suite completed|Running |FAIL/ { last = $0 }
       NR == n { print n ": " substr(last, 1, 150) }' "$COTN_LOG"
   done
   ```

3. Add a row: the toggle's time, what ran just before (which command, which
   mods, from which worktree), whether the retry loaded, and anything else
   unusual (a deleted installed file, a game update, several sessions
   installing at once).

## Stalls

| Toggle (UTC) | Just before | Retry without a toggle | Notes |
|---|---|---|---|
| 2026-11-26, 5 times | unknown | unknown | Counted in a session handoff; times not kept. |
| 2026-11-27 03:03:36 | `itj-impure-tests -- --help` from worktree `no-beat-traps`, installing `ClaimTests` and `TestFramework`; the last suite before it completed at 03:01:48 | not tried | The first install of that session. |
| 2026-11-28 14:24:14 (a toggle by the user) | `itj-impure-tests -- --small-samples` from worktree `retro-run-token`, with `install-mods` comparing mtimes to the nanosecond. The code pass completed with 0 failures at 14:21:37. The claim pass's install (`ClaimTests` and `TestFramework`, token `…-26111`) loaded at 14:21:38, but only the 3 `TestFramework` files printed the token, and `FAIL expectedFiles: no test registered from` every claim file came at 14:21:46 in 0 ticks. Neither later install loaded | no: the whole run, retried at about 14:22, stalled on both passes | A half-loaded install, then a stall. The game logged nothing from 14:21:46 to the toggle. The game had started at 14:02:17. |
| 2026-11-28 14:26:39 (a toggle by the user) | The same run, from the same worktree, with `fc648d2`. The code pass completed with 0 failures at 14:25:27; the claim pass again loaded only the 3 `TestFramework` files, and failed `expectedFiles` in 0 ticks at 14:25:36 | not tried | The same half-loaded install as at 14:21:38. |
| 2026-11-28 14:39:04 (a toggle by the user) | `itj-impure-tests -- --small-samples` on `mainline` (`3a0ffdd`, without `fc648d2`), from worktree `bisect-rsync`, after the user's toggle at 14:28:51. Both passes loaded every file (7 of 7, then 40 of 40), and the claim pass completed at 14:36:43 with 1 failure, `timingSpikeStepOffStillHits`. The next install, `itj-impure-tests -- --repeat 3 --files sub-beat-timing.lua` from the same worktree, never loaded | not tried | A stall with no half-loaded install before it. The game logged nothing from 14:36:43 to the toggle. |
| 2026-11-28 14:44:10 (a toggle by the user) | `itj-impure-tests -- --repeat 3 --files sub-beat-timing.lua` on `mainline`, from worktree `bisect-subbeat`: rounds 1 and 2 loaded 40 of 40 files and passed, at 14:41:25 and 14:43:00. Another session's install (token `…-2091`) then took the lock, loaded all 40 files at 14:43:02, and failed `expectedFiles` in 0 ticks at 14:43:13: its selection named `boss-shrine.lua` and `shrine-of-*.lua`, which its bundle lacked. Round 3's install came next and never loaded | not tried | A stall without `fc648d2`, after another session's run. |

With `fc648d2`, the claim pass right after a full code pass half-loaded in 2
of 2 runs (14:21:38 and 14:25:36 on 2026-11-28); without it, in 0 of 1
(14:29). Stalls followed both with and without it.

The game log started 2026-11-26 22:08 UTC holds nine other toggles not
yet matched to a session: 22:38:27, then on 2026-11-27 00:19:26, 00:27:22,
01:04:17, 01:25:26, 01:47:11, 02:34:23, 03:28:36 and 03:44:44. Each came 1 to
6 minutes after a test suite completed. Some may have been toggles for other
reasons.
