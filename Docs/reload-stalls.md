# Reload stalls

For maintainers of `Mods/LiveGame/`. What makes the game stop reloading
`DevBundle`, how to reproduce it, and the stalls recorded so far.

## Symptom

`live-game-run` fails with "the game did not load the installed mods within
30s: TestFramework/TestFramework.lua never printed its reload token". The game still
runs and logs, but ignores new installs. Turning `DevBundle` off and on in the
game's mods menu recovers it; only the user can do that.

A half-loaded install, one whose stamp check finds installed files that never
printed the token, is the same failure caught partway through an install: the
files written before the game stopped noticing changes load, and the rest do
not.

## Cause

The game notices changes to the bundle by watching its directory. Bundle
files written close together can kill that watch: the game loads the files
changed so far, then ignores every later change, in-place edits included,
until a remount. Writing files in place reproduces it, so rsync, renames and
new directories are not needed. So `install-mods` writes and deletes one
file at a time, 50 ms apart, which makes an install of 60 files take about 3 s
longer. `ITJ_BUNDLE_STAMP_ALL` makes installs larger by changing every file,
but stalls predate it, and switching to a different set of mods changes many
files without it.

The watch dies at a varying point in a burst rather than at a fixed count:
the same 55-file burst died after 41, 42 and 5 files on three tries. Writes
50 ms or more apart kept it alive in every probe, with or without a test
suite running; closer writes sometimes killed it. Probes on 2026-11-28, each
writing 52 or 55 installed Lua files in place:

| Writes | Game | Watcher survived |
|---|---|---|
| all at once (about 80 ms) | idle | 1 of 2 |
| all at once | running a suite | 0 of 3 |
| 5 ms apart | idle | 3 of 3 |
| 5 ms apart | running a suite | 2 of 3 |
| 20, 50, 100 or 200 ms apart | idle | 12 of 12 |
| 20 ms apart | running a suite | 0 of 1 |
| 40 ms apart | running a suite | 0 of 1 |
| 50, 75, 100, 150 or 200 ms apart | running a suite | 15 of 15 |

Bursts of 5 and of 20 files written at once, on an idle game, survived.

## Reproducing a stall

Each stall costs a toggle by the user, so ask before running this.

1. Take the game lock (`flock` on `itj-game.lock` in the game's mods
   directory) and wait until the last `Starting test suite` line in
   `$COTN_LOG` has a `Test suite completed` line after it.
2. Read the 52 installed `ClaimTests` Lua files, then write each back in
   place with `print("[install-mods] loaded <token> <path>"); ` prefixed to
   line 1, all within about 100 ms.
3. Wait 20 s, then count the files that printed `<token>`.
4. Prefix the installed `TestFramework/api.lua` the same way with a fresh
   token. The watcher is dead if that token does not print within 20 s.

The watcher died in about half such bursts.

## Recording a stall

After each stall, the session that started the test run just before it adds a
row below, before the user toggles if it can:

1. Retry the same run once, in a later second, without a toggle, and record
   whether it loaded. One false stall had a known cause: rsync compares
   mtimes only to the second, so a second install within the same second
   keeps the previous reload token. That kind clears on a retry. A fix that
   compares them to the nanosecond, commit `fc648d2` on branch
   `rsync-modify-window`, is not on `mainline`.
2. Find the toggle and what came just before it in `$COTN_LOG` (UTC). A
   toggle logs `Unmounting mod DevBundle`. So, sometimes, does the next
   caller's install, and that remount loads it: at 03:57:10.790 and
   03:58:22.434 on 2026-11-27, 0.7 s and 3.4 s after a stalled call let go
   of the lock, faster than a person toggles. Tell the two apart by the
   lock order in `itj-game-history.jsonl`, or ask the user.

   ```bash
   grep -n 'Unmounting mod DevBundle' "$COTN_LOG" | while IFS=: read -r n _; do
     awk -v n="$n" 'NR < n && /install-mods\] loaded|Test suite completed|Running |FAIL/ { last = $0 }
       NR == n { print n ": " substr(last, 1, 150) }' "$COTN_LOG"
   done
   ```

3. Add a row: the toggle's time, what ran just before (which command, which
   mods, from which worktree), whether the retry loaded, and anything else
   unusual (a deleted installed file, a game update, several sessions
   installing at once). `itj-game-history.jsonl` beside `itj-game.lock`
   names each call's session, command, checkout and bundle changes, with
   UTC times: `jq -c 'select(.event == "end" and .status == 4)'` lists the
   stalled calls, and the `start` line with the same `token` the caller.

## Stalls

| Toggle (UTC) | Just before | Retry without a toggle | Notes |
|---|---|---|---|
| 2026-11-26, 5 times | unknown | unknown | Counted in a session handoff; times not kept. |
| 2026-11-27 03:03:36 | `itj-impure-tests -- --help` from worktree `no-beat-traps`, installing `ClaimTests` and `TestFramework`; the last suite before it completed at 03:01:48 | not tried | The first install of that session. |
| 2026-11-27 03:57:10 (remount by the next caller's install, token `…-1182`) | Install `…-452` at 03:55:30 did a full reload (`ECS schema reloaded`), then logged `FAIL expectedFiles: no test registered from` every test file and `Test suite completed: 1 failure(s) (took 0 ticks)` at 03:55:40. The next install, at 03:56:40 (`ClaimTests` and `TestFramework`, the `commit-msg` hook in worktree `game-history`), never loaded | not tried | A half-loaded install, then a stall. |
| 2026-11-27 03:58:22 (remount by the next caller's install, token `…-33206`) | Installs `…-1182` and `…-3837395` loaded at 03:57:14 and 03:57:18, and the suite completed with 0 failures at 03:57:22. The next install, at 03:57:49 (`HelloWorld`, `GaryTheCowardlySheep` and `TestFramework`, the same hook), never loaded | not tried | No half-loaded install before this one. |
| 2026-11-27 03:59:52 | Install `…-3207` at 03:58:29 did a full reload, then the same `no test registered` failure in 0 ticks at 03:58:38. The next install, at 03:58:39 (`ClaimTests` and `TestFramework`, the same hook), never loaded | not tried | A half-loaded install, then a stall. |
| 2026-11-27 04:11:25 (a remount; whether a toggle is unknown) | A full `itj-impure-tests` run from another session: installs at 04:00:21 and 04:00:26, suite completed at 04:07:41. Then `itj-impure-tests -- glassShopZzzProbe` from worktree `glass-shop-flake`, installing `ClaimTests` and `TestFramework`, stalled. The `commit-msg` hook in worktree `game-history` then installed at 04:08:12 (`HelloWorld`, `GaryTheCowardlySheep` and `TestFramework`) and 04:09:42 (`ClaimTests` and `TestFramework`); neither loaded | no: the retry at 04:08:20 stalled too, and so did both later installs | The stall followed straight on the end of a full run's claim pass. The game logged nothing from 04:07:41 to 04:10:30. Unlike the other remounts, this one has no `Settings or mod list changed` line before it. |
| 2026-11-28 14:24:14 (a toggle by the user) | `itj-impure-tests -- --small-samples` from worktree `retro-run-token`, with `install-mods` comparing mtimes to the nanosecond. The code pass completed with 0 failures at 14:21:37. The claim pass's install (`ClaimTests` and `TestFramework`, token `…-26111`) loaded at 14:21:38, but only the 3 `TestFramework` files printed the token, and `FAIL expectedFiles: no test registered from` every claim file came at 14:21:46 in 0 ticks. Neither later install loaded | no: the whole run, retried at about 14:22, stalled on both passes | A half-loaded install, then a stall. The game logged nothing from 14:21:46 to the toggle. The game had started at 14:02:17. |
| 2026-11-28 14:26:39 (a toggle by the user) | The same run, from the same worktree, with `fc648d2`. The code pass completed with 0 failures at 14:25:27; the claim pass again loaded only the 3 `TestFramework` files, and failed `expectedFiles` in 0 ticks at 14:25:36 | not tried | The same half-loaded install as at 14:21:38. |
| 2026-11-28 14:39:04 (a toggle by the user) | `itj-impure-tests -- --small-samples` on `mainline` (`3a0ffdd`, without `fc648d2`), from worktree `bisect-rsync`, after the user's toggle at 14:28:51. Both passes loaded every file (7 of 7, then 40 of 40), and the claim pass completed at 14:36:43 with 1 failure, `timingSpikeStepOffStillHits`. The next install, `itj-impure-tests -- --repeat 3 --files sub-beat-timing.lua` from the same worktree, never loaded | not tried | A stall with no half-loaded install before it. The game logged nothing from 14:36:43 to the toggle. |
| 2026-11-28 14:44:10 (a toggle by the user) | `itj-impure-tests -- --repeat 3 --files sub-beat-timing.lua` on `mainline`, from worktree `bisect-subbeat`: rounds 1 and 2 loaded 40 of 40 files and passed, at 14:41:12 and 14:43:00. Between them ran a full `itj-impure-tests` from worktree `shrine-pages` (`c7cbcd5` on `3a0ffdd`), which adds 15 claim files, `boss-shrine.lua` and `shrine-of-*.lua`: its code pass (token `…-1274`) loaded 7 of 7 and completed at 14:41:25, and its claim pass's install (token `…-2091`) held 55 Lua files, of which only the 40 old ones printed the token, at 14:43:02. It failed `expectedFiles` in 0 ticks at 14:43:13, naming the 15 new files. Round 3's install came next and did not load until the remount at 14:44:13 | not tried | A stall without `fc648d2`, after a half-loaded install. |
| 2026-11-28 14:49:32 (a toggle by the user) | A full `itj-impure-tests` from worktree `shrine-pages` (`c7cbcd5`), the next run started after the 14:44:10 toggle. The code pass loaded 7 of 7 and completed at 14:48:29. The claim pass's install (token `…-3866`, 55 Lua files) loaded at 14:48:29, but only the 3 `TestFramework` files printed the token, and `expectedFiles` failed in 0 ticks at 14:48:38. Next, `itj-impure-tests -- --files shrines.lua` from the main checkout (`6c3a15d`) never loaded within 30s; this toggle came during it, and its install (token `…-4675`) loaded on the remount | not tried | A half-loaded install without `fc648d2`, then a stall. |
| 2026-11-28 15:02:27 (a toggle by the user) | Four `itj-impure-tests -- --files` runs after a toggle at 14:51:35 (with no install since the 14:49:34 remount). `shrines.lua` from the main checkout loaded 40 of 40 and passed. Then from worktree `shrine-pages`: with one new file, `boss-shrine.lua`, 41 of 41 loaded and passed; the next install (token `…-8124`) added 7 `shrine-of-*.lua` files, and 41 of 48 printed the token, all but those 7, failing `expectedFiles` in 0 ticks at 14:53:38; the next, adding `blood-shrine.lua` and `shrine-glass.lua`, never loaded within 30s. The game logged nothing from 14:53:38 to the toggle. Another install (token `…-74219`, 40 files) loaded on the remount | not tried | A stall without `fc648d2`, after a half-loaded install. The `commit-msg` hook's `itj-impure-tests -- --small-samples` from worktree `game-history` also never loaded, on either pass, before the toggle. After it, at 15:07:05, that hook's claim pass printed the token from only the 3 `TestFramework` files of 40, and failed `expectedFiles` in 0 ticks at 15:07:14. |
| 2026-11-28 15:29:34 (a toggle by the user) | `itj-impure-tests -- --files` from worktree `shrine-names-experiment` (`c7cbcd5` with the 15 new files cut to `boss-shrine.lua`, `shrine-of-war.lua`, `blood-shrine.lua` and `shrine-glass.lua`), the first install after the 15:10:03 toggle. 40 of 44 files printed the token `…-12180`, all but the 4 new ones, and `expectedFiles` failed in 0 ticks at 15:12:32 | no: the same run, retried about 2s later, never loaded within 30s | A stall without `fc648d2`, after a half-loaded install. On the remount at 15:29:37, the retry's install (token `…-13286`) printed the token from all 44 files, the 4 that had failed at 15:12:32 included. |
| 2026-11-28 15:52:48 (a toggle by the user), for a stall at 15:39 | The `commit-msg` hook's `build-release` from worktree `shrine-pages` (`31beaa3`, which adds no file), the first run after the 15:29:34 toggle: the code pass (token `…-16274`) completed with 0 failures at 15:32:01, and the claim pass (token `…-16948`) printed the token from all 40 files and completed with 0 failures at 15:38:36, after 373990 ticks. The next install, the code pass of the hook of a `git commit --amend` in the same worktree, never loaded within 30s | no: `itj-impure-tests -- --files testing.lua` at 15:41, from the same worktree, never loaded | A stall with no half-loaded install before it. The retry's install (`ClaimTests` and `TestFramework`, token `…-43754`) loaded on the remount at 15:52:52. |
| 2026-11-28 16:06:58 (a toggle by the user), for a stall at 15:54 | The `commit-msg` hook's `build-release` of a `git commit --amend` in worktree `shrine-pages` (no new file), the first run after the 15:52:48 toggle. The code pass (token `…-46516`) printed the token from 7 of 7 files and completed at 15:53:26. The claim pass's install (token `…-47196`) printed it from only the 3 `TestFramework` files of 40, and failed `expectedFiles` in 0 ticks at 15:53:36 | no: `itj-impure-tests -- --files shrines.lua` at 15:54, from the same worktree, never loaded | A stall without `fc648d2`, after a half-loaded install. The same `ClaimTests` files had loaded on the remount. The stalled install left `ClaimTests` and `TestFramework` in the bundle. |
| 2026-11-28 16:31:34 (a toggle by the user), for a stall at 16:29 | A full `itj-impure-tests` from worktree `shrine-pages` (the commit adding Blood, Boss and Chance pages, after one adding a `spawn` field to `fixtures.scene`), with no toggle since 16:06:58. The code pass (token `…-105624`) completed with 0 failures at 16:27:50. The claim pass's install (token `…-106578`, 43 Lua files) printed the token from only the 3 `TestFramework` files, and `expectedFiles` failed at 16:28:03 | no: `itj-impure-tests -- --files` with 4 claim files at 16:28, from the same worktree, never loaded | A stall without `fc648d2`, after a half-loaded install. The same 3 new claim files had loaded at 16:24:28. |
| 2026-11-28 16:45:51 (a toggle by the user), for a stall at 16:43 | A full `itj-impure-tests` from worktree `shrine-pages`, the first run after the 16:31:34 toggle. The code pass (token `…-109659`) completed at 16:32:12 with 2 failures, `tempoDefaultsToEight` ("the music plays at 8.08 times its speed") and `tempoOneIsNormalSpeed` ("the slime moved 5 times"). The claim pass (token `…-110704`) printed the token from all 43 files and completed with 0 failures at 16:42:13, after 456710 ticks. The next install, `itj-impure-tests -- --repeat 3 --files TestFramework.lua` from the same worktree, never loaded | no: `itj-impure-tests -- --files TestFramework.lua` at 16:43 never loaded | A stall with no half-loaded install before it, after the slowest claim pass recorded. |
| 2026-11-28 16:53:57 (a toggle by the user), for a stall at 16:50 | After the 16:45:51 toggle, three runs from worktree `shrine-pages` loaded every file: `itj-impure-tests -- --repeat 3 --files TestFramework.lua`, 7 of 7 in each round, passing at 16:46:24; then the `commit-msg` hook of the commit adding 4 shrine pages, a claim pass (token `…-149039`) passing at 16:47:45. The next install, the hook of the next commit there (`ClaimTests` and `TestFramework`, adding 4 more claim files), never loaded within 30s | no: `itj-impure-tests -- --files shrines.lua` at 16:50 never loaded | A stall with no half-loaded install before it. |
| 2026-11-28 17:03:27 (a toggle by the user), for a stall at 16:57 | After the 16:53:57 toggle, the `commit-msg` hook of a commit in worktree `shrine-pages` adding 4 claim files, a claim pass (token `…-154941`), loaded every file and passed at 16:54:34. The next install, the hook of the next commit there (`ClaimTests` and `TestFramework`, adding 4 more claim files), about 2.7 minutes later, never loaded within 30s | no: `itj-impure-tests -- --files shrines.lua` at 16:58 never loaded | A stall with no half-loaded install before it, on the second install after a toggle. |
| 2026-11-28 17:16:16 (a toggle by the user), for a stall at 17:10 | After the 17:03:27 toggle, a claim pass from another session (token `…-161197`, 55 Lua files) loaded every file in a single pass and passed at 17:04:26. The next install, `itj-impure-tests -- --files testing.lua` from the main checkout at 17:10, never loaded within 30s | no: an in-place edit of the installed `TestFramework/api.lua` at 17:11 never loaded either | A stall with no half-loaded install before it. The later toggles that day, from 17:19:22 to 18:20:35, recovered from the probes behind "Cause" and from the user's own tests. |
| not yet toggled, for a stall at 19:34 | A full `itj-impure-tests` from the main checkout (`d07f045`), the first run since another session's installs of an uncommitted `IpcProbe` mod from 19:25:19 to 19:25:35, after a toggle at 19:23:43. The code pass (`HelloWorld`, `MarvTheCowardlySheep` and `TestFramework`, token `…-315`) printed the token from 7 of 7 files at 19:34:21, then 14 more times at 19:34:22 (`marv-tests.lua` 4 times), started the suite twice, and completed with 0 failures at 19:34:30. The claim pass's install (token `…-916`, 55 Lua files) printed it from only the 3 `TestFramework` files at 19:34:31, and `expectedFiles` failed in 0 ticks at 19:34:40 | no: the same run, retried at about 19:37, never loaded on either pass | A stall without `fc648d2`, after a half-loaded install. The repeated loads and the second suite start in the code pass are new; whether they bear on the stall is unknown. |
| 2026-11-28 22:28:42 (a toggle by the user), for a stall at 22:18 | `itj-impure-tests -- observesFixedSeed` from worktree `ipc-harness-poc`, uncommitted: a new `IpcFramework` mod, and a `TestFramework` that starts no suite on load, only when `test-harness run` asks. Its install (`TestFramework`, `IpcFramework` and `ClaimTests`, token `…-17764`, 57 Lua files) printed the token from all 57 files, once each, at 22:18:16, and its suite completed with 0 failures at 22:18:16. The next install, `itj-impure-tests -- --files bats.lua` from the same worktree at about 22:18:27, with the game idle, never loaded | no: `itj-impure-tests -- observesFixedSeed` at 22:19, from the same worktree, never loaded within 30s | A stall with no half-loaded install before it, on an install made while no suite ran. The last toggle was at 19:51:21; the session's own installs of an uncommitted `GlobalProbe` mod ran from 21:55:48 to 21:55:57. |
| 2026-11-28 22:39:08 (a toggle by the user), for a stall at 22:30 | After the 22:28:42 toggle, `itj-impure-tests -- observesFixedSeed` from worktree `ipc-harness-poc`, uncommitted as at 22:18, the first install since the remount (token `…-21471`, 57 Lua files), printed the token from all 57 files, once each, at 22:30:16, and its suite completed with 0 failures at 22:30:17. The next install, `itj-impure-tests -- --files bats.lua` from the same worktree at about 22:30:21, with the game idle, never loaded | no: the same run at 22:31, never loaded within 30s | The same sequence as the 22:18 stall: a full install loaded, a one-test `test-harness` session ran, and the next full install, a few seconds later, did not. |
| 2026-11-28 22:50:09 (a toggle by the user), for a stall at 22:43 | After the 22:39:08 toggle, `itj-impure-tests -- --files bats.lua` from worktree `ipc-harness-poc`, uncommitted as at 22:18, the first install since the remount (token `…-25223`, 57 Lua files), printed the token from all 57 files and ran its suite until a SIGTERM stopped it at 22:40:42. The next install, the same run at about 22:43:00, never loaded; the game logged nothing after 22:40:42 | no: `itj-impure-tests -- observesFixedSeed` at 22:44, from the same worktree, never loaded within 30s | The third stall in a row (22:18, 22:30, 22:43) on the next install after a `test-harness` session; the 22:51 stall rules the session out. |
| 2026-11-28 23:17:37 (a toggle by the user), for a stall at 22:51 | After the 22:50:09 toggle, from worktree `ipc-harness-poc` with no `test-harness` session: 15 s of `IpcFramework` heartbeats into the installed `TestFramework`, then an in-place edit of its `TestFramework.lua`, which loaded; then deleting its two channel files, as an install does, and another such edit, which loaded. Then `live-game-run --until` with `TestFramework`, `IpcFramework` and `ClaimTests` (token `…-29266`, 57 Lua files) printed the token from all 57 files at 22:51:07. The next, identical install 1.2 s later never loaded | no: a third, identical install at 22:51:41 never loaded | A stall with no half-loaded install before it, on the second full install after a toggle, with no suite or session between. |
| 2026-11-29 00:19:01 (a toggle by the user), for a stall at 00:17 | The `commit-msg` hook's `build-release` from worktree `coding-standards` (a `flake.nix` change, so `--small-samples`), with no toggle since 2026-11-28 23:57:57. The code pass (token `…-1339`) printed the token from 7 of 7 files at 00:17:23, then 5 more times (`TestFramework.lua` 3 times in all), and completed with 0 failures at 00:17:32. The claim pass's install (token `…-2001`, 55 Lua files) printed it from only the 3 `TestFramework` files, and `expectedFiles` failed in 0 ticks at 00:17:42 | no: `itj-impure-tests -- --small-samples` at about 00:18, from the same worktree, never loaded on either pass | A stall without `fc648d2`, after a half-loaded install, and again after repeated loads in the code pass, as at 19:34. The retry's claim install (token `…-4662`) printed the token from all 55 files on the remount at 00:19:04. |
| 2026-11-29 00:32:26 (a toggle by the user), for a stall at 00:26 | The `commit-msg` hook's `itj-impure-tests -- --small-samples` from worktree `coding-standards` (token `…-7701`, 58 Lua files, written in one burst by `mainline`'s `install-mods`) loaded every file at 00:19:45, after a toggle at 00:19:01, and its suite completed at 00:26:13. The next install, the code pass of the `commit-msg` hook from worktree `ipc-harness-poc`, with `install-mods` writing one file at a time 50 ms apart, about 00:26:15, never loaded | no: the hook's claim pass at 00:26:48 never loaded either, nor did both passes of a `commit-msg` hook from worktree `coding-standards` at about 00:28 and its retry at 00:29:51 | A stall with no half-loaded install before it; the first stall seen with spaced writes, though the burst before it was not spaced. The game had restarted at about 23:57. |
| not yet toggled, for a stall at about 01:59 | `itj-impure-tests -- --small-samples` from worktree `coding-standards` (rebased onto `0f55ef8`, so suites start over `test-harness`), the first install this session saw after another session's full run: its code pass (token `…-41385`) and claim pass (token `…-42032`, 58 lines) loaded every file, and the claim suite completed with 0 failures at 01:57:10, after 373547 ticks. The code pass's install (`TestFramework`, `IpcFramework`, `HelloWorld` and `MarvTheCowardlySheep`) never loaded within 30s; whether another install came between 01:57:10 and it is unknown, since an install that does not load logs nothing | no: the same run at about 02:00:50 never loaded on either pass | A stall with no half-loaded install before it, after a clean claim pass, as at 00:26. The last toggle was at 01:39:36. |

Each half-loaded install above loaded part of its install and nothing after
it, as the cause predicts. The analysis these rows had before the cause was
found, and the 2026-11-26/27 toggles never matched to a session, are in
`git show 379bb18:Docs/reload-stalls.md`.

A hang on 2026-11-26 began the same way. A full `itj-impure-tests` from
worktree `shrine-pages`, uncommitted, added 15 claim files. Its code pass
completed with 0 failures at 17:08:58, and its claim pass failed
`expectedFiles` at 17:09:07, naming every claim file but `action-items.lua`.
`--files shrines.lua` next printed no PASS or FAIL line, only `Test suite
completed: 1 failure(s) (took 212074 ticks)` at 17:11:55, and the run after
it got no log line for 120s. The user restarted the game. That log has since
been replaced; the times are from the runs' own output.

