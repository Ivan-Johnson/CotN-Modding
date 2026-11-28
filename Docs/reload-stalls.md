# Reload stalls

For maintainers of `Mods/LiveGame/`. The evidence on the game ceasing to
reload `DevBundle`, gathered until someone can diagnose it. The cause is
unknown.

## Symptom

`live-game-run` fails with "the game did not load the installed mods within
30s: TestFramework/api.lua never printed its reload token". The game still
runs and logs, but ignores new installs. Turning `DevBundle` off and on in the
game's mods menu recovers it; only the user can do that.

A stall often follows a half-loaded install: one whose stamp check finds
installed files that never printed the token.

## Recording a stall

After each stall, the session that started the test run just before it adds a
row below, before the user toggles if it can:

1. Retry the same run once, in a later second, without a toggle, and record
   whether it loaded. One false stall had a known cause: rsync compares
   mtimes only to the second, so a second install within the same second
   keeps the previous reload token. That kind clears on a retry. A fix that
   compares them to the nanosecond, commit `fc648d2` on branch
   `rsync-modify-window`, is not on `mainline`: it was suspected of causing
   half-loaded installs, but they happen without it too (see below).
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
| 2026-11-28 14:44:10 (a toggle by the user) | `itj-impure-tests -- --repeat 3 --files sub-beat-timing.lua` on `mainline`, from worktree `bisect-subbeat`: rounds 1 and 2 loaded 40 of 40 files and passed, at 14:41:12 and 14:43:00. Between them ran a full `itj-impure-tests` from worktree `shrine-pages` (`c7cbcd5` on `3a0ffdd`), which adds 15 claim files, `boss-shrine.lua` and `shrine-of-*.lua`: its code pass (token `…-1274`) loaded 7 of 7 and completed at 14:41:25, and its claim pass's install (token `…-2091`) held 55 Lua files, of which only the 40 old ones printed the token, at 14:43:02. It failed `expectedFiles` in 0 ticks at 14:43:13, naming the 15 new files. Round 3's install came next and did not load until the remount at 14:44:13 | not tried | A stall without `fc648d2`, after a half-loaded install. |
| 2026-11-28 14:49:32 (a toggle by the user) | A full `itj-impure-tests` from worktree `shrine-pages` (`c7cbcd5`), the next run started after the 14:44:10 toggle. The code pass loaded 7 of 7 and completed at 14:48:29. The claim pass's install (token `…-3866`, 55 Lua files) loaded at 14:48:29, but only the 3 `TestFramework` files printed the token, and `expectedFiles` failed in 0 ticks at 14:48:38. Next, `itj-impure-tests -- --files shrines.lua` from the main checkout (`6c3a15d`) never loaded within 30s; this toggle came during it, and its install (token `…-4675`) loaded on the remount | not tried | A half-loaded install without `fc648d2`, then a stall. |
| 2026-11-28 15:02:27 (a toggle by the user) | Four `itj-impure-tests -- --files` runs after a toggle at 14:51:35 (with no install since the 14:49:34 remount). `shrines.lua` from the main checkout loaded 40 of 40 and passed. Then from worktree `shrine-pages`: with one new file, `boss-shrine.lua`, 41 of 41 loaded and passed; the next install (token `…-8124`) added 7 `shrine-of-*.lua` files, and 41 of 48 printed the token, all but those 7, failing `expectedFiles` in 0 ticks at 14:53:38; the next, adding `blood-shrine.lua` and `shrine-glass.lua`, never loaded within 30s. The game logged nothing from 14:53:38 to the toggle. Another install (token `…-74219`, 40 files) loaded on the remount | not tried | A stall without `fc648d2`, after a half-loaded install. |
| 2026-11-28 15:29:34 (a toggle by the user) | `itj-impure-tests -- --files` from worktree `shrine-names-experiment` (`c7cbcd5` with the 15 new files cut to `boss-shrine.lua`, `shrine-of-war.lua`, `blood-shrine.lua` and `shrine-glass.lua`), the first install after the 15:10:03 toggle. 40 of 44 files printed the token `…-12180`, all but the 4 new ones, and `expectedFiles` failed in 0 ticks at 15:12:32 | no: the same run, retried about 2s later, never loaded within 30s | A stall without `fc648d2`, after a half-loaded install. On the remount at 15:29:37, the retry's install (token `…-13286`) printed the token from all 44 files, the 4 that had failed at 15:12:32 included. |
| 2026-11-28 15:52:48 (a toggle by the user), for a stall at 15:39 | The `commit-msg` hook's `build-release` from worktree `shrine-pages` (`31beaa3`, which adds no file), the first run after the 15:29:34 toggle: the code pass (token `…-16274`) completed with 0 failures at 15:32:01, and the claim pass (token `…-16948`) printed the token from all 40 files and completed with 0 failures at 15:38:36, after 373990 ticks. The next install, the code pass of the hook of a `git commit --amend` in the same worktree, never loaded within 30s | no: `itj-impure-tests -- --files testing.lua` at 15:41, from the same worktree, never loaded | A stall with no half-loaded install before it. The retry's install (`ClaimTests` and `TestFramework`, token `…-43754`) loaded on the remount at 15:52:52. |
| 2026-11-28 16:06:58 (a toggle by the user), for a stall at 15:54 | The `commit-msg` hook's `build-release` of a `git commit --amend` in worktree `shrine-pages` (no new file), the first run after the 15:52:48 toggle. The code pass (token `…-46516`) printed the token from 7 of 7 files and completed at 15:53:26. The claim pass's install (token `…-47196`) printed it from only the 3 `TestFramework` files of 40, and failed `expectedFiles` in 0 ticks at 15:53:36 | no: `itj-impure-tests -- --files shrines.lua` at 15:54, from the same worktree, never loaded | A stall without `fc648d2`, after a half-loaded install. The same `ClaimTests` files had loaded on the remount. The stalled install left `ClaimTests` and `TestFramework` in the bundle. |
| 2026-11-28 16:31:34 (a toggle by the user), for a stall at 16:29 | A full `itj-impure-tests` from worktree `shrine-pages` (the commit adding Blood, Boss and Chance pages, after one adding a `spawn` field to `fixtures.scene`), with no toggle since 16:06:58. The code pass (token `…-105624`) completed with 0 failures at 16:27:50. The claim pass's install (token `…-106578`, 43 Lua files) printed the token from only the 3 `TestFramework` files, and `expectedFiles` failed at 16:28:03 | no: `itj-impure-tests -- --files` with 4 claim files at 16:28, from the same worktree, never loaded | A stall without `fc648d2`, after a half-loaded install. The same 3 new claim files had loaded at 16:24:28. |
| 2026-11-28 16:45:51 (a toggle by the user), for a stall at 16:43 | A full `itj-impure-tests` from worktree `shrine-pages`, the first run after the 16:31:34 toggle. The code pass (token `…-109659`) completed at 16:32:12 with 2 failures, `tempoDefaultsToEight` ("the music plays at 8.08 times its speed") and `tempoOneIsNormalSpeed` ("the slime moved 5 times"). The claim pass (token `…-110704`) printed the token from all 43 files and completed with 0 failures at 16:42:13, after 456710 ticks. The next install, `itj-impure-tests -- --repeat 3 --files TestFramework.lua` from the same worktree, never loaded | no: `itj-impure-tests -- --files TestFramework.lua` at 16:43 never loaded | A stall with no half-loaded install before it, after the slowest claim pass recorded. |
| 2026-11-28 16:53:57 (a toggle by the user), for a stall at 16:50 | After the 16:45:51 toggle, three runs from worktree `shrine-pages` loaded every file: `itj-impure-tests -- --repeat 3 --files TestFramework.lua`, 7 of 7 in each round, passing at 16:46:24; then the `commit-msg` hook of the commit adding 4 shrine pages, a claim pass (token `…-149039`) passing at 16:47:45. The next install, the hook of the next commit there (`ClaimTests` and `TestFramework`, adding 4 more claim files), never loaded within 30s | no: `itj-impure-tests -- --files shrines.lua` at 16:50 never loaded | A stall with no half-loaded install before it. |
| 2026-11-28 16:57, not yet toggled | After the 16:53:57 toggle, the `commit-msg` hook of a commit in worktree `shrine-pages` adding 4 claim files, a claim pass (token `…-154941`), loaded every file and passed at 16:54:34. The next install, the hook of the next commit there (`ClaimTests` and `TestFramework`, adding 4 more claim files), about 2.7 minutes later, never loaded within 30s | no: `itj-impure-tests -- --files shrines.lua` at 16:58 never loaded | A stall with no half-loaded install before it, on the second install after a toggle. |

With `fc648d2`, the claim pass right after a full code pass half-loaded in 2
of 2 runs (14:21:38 and 14:25:36 on 2026-11-28); without it, in 1 of 2
(not at 14:29, but at 14:48:29). Stalls followed both with and without it.

Each of the four stalls from 14:44:10 on 2026-11-28 came right after a
half-loaded install. In three of those installs (14:43:02, 14:53:38 and
15:12:32), the files that failed were exactly those new to the bundle since
the last remount; in the fourth (14:48:29), every claim file failed. The
file's name does not decide it: at 15:12:32 `blood-shrine.lua`,
`boss-shrine.lua` and `shrine-glass.lua` failed as `shrine-of-war.lua` did.
Yet at 14:52:56 `boss-shrine.lua` loaded as the only new file of its install.
A remount loads the files a reload missed: at 15:29:37, all 4 new files of
the 15:12:32 install loaded. The stall at 15:39 broke the pattern: the
install before it loaded every file.

The reading that a reload loads only the files the bundle held at the last
remount does not hold. At 15:53:36 every claim file failed although the
15:52:52 remount had loaded the same `ClaimTests` files (token `…-43754`).
After the 16:06:58 toggle, whose remount held only `ClaimTests` and
`TestFramework`, a full run loaded `HelloWorld` and `MarvTheCowardlySheep`
(token `…-50525`) and all 40 claim files. With no toggle since, the hook of
the commit in worktree `shrine-pages` that adds `boss-shrine.lua`,
`shrine-of-blood.lua` and `shrine-of-chance.lua` loaded all three (token
`…-103588`).

Every claim pass that loaded only the 3 `TestFramework` files came right
after a full code pass; they failed `expectedFiles` at 14:21:46, 14:25:36,
14:48:38, 15:53:36 and 16:28:03. Other claim passes right after one loaded
every file, at 14:29:38, 15:32:02, 16:07:33 and 16:17:18. The time from the
code pass's last suite to the claim install's first token line, 0.5 to 1.4s,
does not tell the two apart.

A hang on 2026-11-26 began the same way. A full `itj-impure-tests` from
worktree `shrine-pages`, uncommitted, added 15 claim files. Its code pass
completed with 0 failures at 17:08:58, and its claim pass failed
`expectedFiles` at 17:09:07, naming every claim file but `action-items.lua`.
`--files shrines.lua` next printed no PASS or FAIL line, only `Test suite
completed: 1 failure(s) (took 212074 ticks)` at 17:11:55, and the run after
it got no log line for 120s. The user restarted the game. That log has since
been replaced; the times are from the runs' own output.

The game log started 2026-11-26 22:08 UTC holds nine other toggles not
yet matched to a session: 22:38:27, then on 2026-11-27 00:19:26, 00:27:22,
01:04:17, 01:25:26, 01:47:11, 02:34:23, 03:28:36 and 03:44:44. Each came 1 to
6 minutes after a test suite completed. Some may have been toggles for other
reasons.
