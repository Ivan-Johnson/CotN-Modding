# Behavior test for the unit-test entrypoint's verdicts, the mods each pass
# installs and the tests it selects, and for `test-harness`'s own exits.
# Needs no live game: it fakes the log, the mods directory and TestFramework's
# channel, and runs the entrypoint through the real `live-game-run` and
# `test-harness`, whose own lock and wait test-live-game-run.bash covers.
# Expects `itj-impure-tests` and `test-harness` on PATH and FAKE_GAME naming
# test-fake-game.bash.
set -u
# shellcheck source=test-fake-game.bash
source "$FAKE_GAME"

scratch=$(mktemp -d)
modsDir="$scratch/mods"
mkdir "$modsDir"
touch "$scratch/NecroDancer.log"
fakeGamePid=""
trap '[ -n "$fakeGamePid" ] && kill "$fakeGamePid" 2>/dev/null; rm -rf "$scratch"' EXIT

export ITJ_GAME_LOCK_FILE="$scratch/game.lock"
export COTN_LOCAL_MODS_DIR="$modsDir"
export COTN_LOG="$scratch/NecroDancer.log"
# The dev shell turns stamping on, which changes the fake game's log.
unset ITJ_BUNDLE_STAMP_ALL

# The repo holds minimal mods, so each install succeeds; TestFramework's entry
# script carries the reload token.
goodRepo="$scratch/good-repo"
for mod in HelloWorld TestFramework IpcFramework; do
	mkdir -p "$goodRepo/Mods/$mod"
	echo "{\"namespace\":\"$mod\",\"name\":\"$mod\",\"synchronyVersion\":\"1.0\"}" >"$goodRepo/Mods/$mod/mod.json"
done
touch "$goodRepo/Mods/TestFramework/api.lua" "$goodRepo/Mods/TestFramework/TestFramework.lua"
export ITJ_MODS_ROOT="$goodRepo/Mods"
calls="$scratch/calls"
mkdir "$calls"
# live-game-run counts a stall in whole seconds, so S can fire after S - 1 s;
# a fake pass takes about 1.2 s.
export ITJ_GAME_STALL_SECONDS=3
startFakeGame "$modsDir/DevBundle" "$COTN_LOG" "$scratch/frozen" "$calls"

# replyRun FAILURES: has the fake channel answer the pending `run` call, or the
# next one, with that many failures.
replyRun() {
	echo "{\"failures\":$1,\"ticks\":10}" >"$calls/reply"
}

# lastRun: the JSON of the latest `run` call.
lastRun() {
	cat "$calls/run-$(find "$calls" -name 'run-*.json' | wc -l).json"
}

# Help prints the usage text and exits 0 without installing anything.
for helpArg in --help -h; do
	status=0
	stdout=$(itj-impure-tests "$helpArg" 2>&1) || status=$?
	if ((status != 0)) || ! grep -q "^Usage: itj-impure-tests" <<<"$stdout" || [ -e "$modsDir/DevBundle" ]; then
		echo "FAIL: $helpArg did not print the usage alone (status $status); output was:" >&2
		echo "$stdout" >&2
		exit 1
	fi
done

# expectUsageError REASON ARG...: the run exits 2 with REASON on stderr and
# installs nothing.
expectUsageError() {
	local reason=$1 stderr status=0
	shift
	stderr=$(itj-impure-tests "$@" 2>&1 >/dev/null) || status=$?
	if ((status != 2)) || ! grep -qF -- "$reason" <<<"$stderr" || [ -e "$modsDir/DevBundle" ]; then
		echo "FAIL: '$*' was not a usage error (status $status); stderr was:" >&2
		echo "$stderr" >&2
		exit 1
	fi
}

# An unknown option is not taken for a test name.
expectUsageError "unknown option --bogus" --bogus
# A run takes no more arguments than its form, so a dropped one never looks
# like a pass.
expectUsageError "unexpected arguments: scratchB scratchC" scratchA scratchB scratchC
expectUsageError "unexpected arguments: b.lua" --files a.lua b.lua
expectUsageError "unknown option --small-samples" --small-samples
expectUsageError "--files needs a comma-separated list" --files
expectUsageError "--repeat needs a count from 1 to 9999" --repeat
expectUsageError "--repeat needs a count from 1 to 9999" --repeat 0 --files a.lua
# A count bash would wrap to 0 must not run nothing and pass.
expectUsageError "--repeat needs a count from 1 to 9999" --repeat 18446744073709551616
expectUsageError "unexpected arguments: b.lua" --repeat 2 --files a.lua b.lua
# --statistical comes after --repeat, before the selection.
expectUsageError "unexpected arguments: --statistical" --files a.lua --statistical

# A game whose log goes silent fails the run, and the restart instruction
# reaches the user.
status=0
stderr=$(itj-impure-tests 2>&1 >/dev/null) || status=$?

if ((status != 1)); then
	echo "FAIL: a silent log did not exit 1 (status $status); stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

if ! grep -qF "game not responding" <<<"$stderr"; then
	echo "FAIL: a silent log did not say the game is not responding; stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

# The fixture is not a git repo, so the stale-harness check skips silently.
if grep -qF "lacks these harness commits" <<<"$stderr"; then
	echo "FAIL: a tree outside git warned about harness commits; stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

# A script that fails to load fails the run, and the message naming it
# reaches the user.
(
	sleep 1
	printf '%s\n' \
		"[LocalGame] [error] Error loading script 'DevBundle.HelloWorld.bad':" \
		"[LocalGame] [error] DevBundle/HelloWorld/bad.lua:1: probe" >>"$COTN_LOG"
) &
growerPid=$!
status=0
stderr=$(itj-impure-tests 2>&1 >/dev/null) || status=$?
wait "$growerPid"

if ((status != 1)) || ! grep -qF "failed to load DevBundle.HelloWorld.bad" <<<"$stderr"; then
	echo "FAIL: a load error did not fail the run with its message (status $status); stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

# A pass whose suite completes with 0 failures passes the run, even when the
# log took longer than the stall limit in total, and its last line totals the
# results.
(
	for _ in 1 2 3 4 5 6; do
		sleep 1
		echo "line" >>"$COTN_LOG"
	done
	echo '[TestFramework] PASS fakeTest' >>"$COTN_LOG"
	echo '[TestFramework] XFAIL fakeKnownBug' >>"$COTN_LOG"
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests 2>&1) || status=$?
wait "$growerPid"

if grep -qF "game not responding" <<<"$stdout"; then
	echo "FAIL: a growing log was reported as not responding; output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

if [ "$(tail -n 1 <<<"$stdout")" != "itj-impure-tests: all tests pass: 1 PASS, 1 XFAIL, 0 FAIL, 0 XPASS" ]; then
	echo "FAIL: a growing log did not end with its totals (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# A test reported twice fails the run, even with different verdicts: a test
# can fail, then pass, in a suite that completes with 0 failures.
(
	sleep 1
	echo '[TestFramework] FAIL fakeTest' >>"$COTN_LOG"
	echo '[TestFramework] PASS fakeTest' >>"$COTN_LOG"
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests 2>&1) || status=$?
wait "$growerPid"

if ((status != 1)) || ! grep -qF "itj-impure-tests: tests reported more than once:" <<<"$stdout"; then
	echo "FAIL: a test reported as FAIL then PASS did not fail the run (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# A run that printed no PASS/FAIL line at all fails with a clear message,
# rather than exiting silently.
(
	sleep 1
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests 2>&1) || status=$?
wait "$growerPid"

if ((status == 0)); then
	echo "FAIL: a run with no PASS/FAIL lines succeeded; output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

if ! grep -qF "itj-impure-tests: the pass printed no PASS/FAIL lines" <<<"$stdout"; then
	echo "FAIL: a run with no PASS/FAIL lines gave no message; output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

if [[ "$(tail -n 1 <<<"$stdout")" != "itj-impure-tests: run failed: "* ]]; then
	echo "FAIL: a failed run did not end with its totals; output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# A claim test file runs in a pass that installs ClaimTests without HelloWorld,
# whose gameplay code would change the claim test's level.
mkdir -p "$goodRepo/Mods/ClaimTests"
echo '{"namespace":"ClaimTests","name":"ClaimTests","synchronyVersion":"1.0"}' >"$goodRepo/Mods/ClaimTests/mod.json"
touch "$goodRepo/Mods/ClaimTests/weapons.lua"
(
	sleep 1
	echo '[TestFramework] PASS fakeClaimTest' >>"$COTN_LOG"
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests --files weapons.lua 2>&1) || status=$?
wait "$growerPid"

if ((status != 0)) || [ ! -d "$modsDir/DevBundle/ClaimTests" ] || [ -e "$modsDir/DevBundle/HelloWorld" ]; then
	echo "FAIL: a claim test file did not run with ClaimTests alone (status $status); installed: $(ls "$modsDir/DevBundle"); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

if [[ $(lastRun) != *'"params":{"select":["weapons.lua"],"expect":["weapons.lua"],"statistical":false}'* ]]; then
	echo "FAIL: the claim pass did not select the claim test file:" "$(lastRun)" >&2
	exit 1
fi

# runCount: how many `run` calls the fake channel has had so far.
runCount() {
	find "$calls" -name 'run-*.json' | wc -l
}

# fakePasses RUNS VERDICT...: completes one pass per VERDICT, each once its
# `run` call came, with one result line of that verdict, and saves the call of
# pass I as $scratch/pass-I-call.json. RUNS is runCount before the run. Take
# it in the foreground: an argument's $(runCount) would run in the background
# job, where the run's first call could land before it is counted.
fakePasses() {
	local verdict runs=$1 pass=0
	shift
	for verdict in "$@"; do
		runs=$((runs + 1))
		pass=$((pass + 1))
		for _ in $(seq 100); do
			if (($(runCount) >= runs)); then
				break
			fi
			sleep 0.1
		done
		cp "$calls/run-$runs.json" "$scratch/pass-$pass-call.json"
		# The next install must land in a later second: rsync's quick check
		# compares size and whole-second mtime, and the reload file of the
		# next pass has the same size.
		sleep 1.1
		echo "[TestFramework] $verdict fakePass${pass}Test" >>"$COTN_LOG"
		if [ "$verdict" = FAIL ]; then
			replyRun 1
		else
			replyRun 0
		fi
	done
}

# --repeat runs the selection in that many rounds and totals every round.
runs=$(runCount)
fakePasses "$runs" PASS PASS &
growerPid=$!
status=0
stdout=$(itj-impure-tests --repeat 2 --files weapons.lua 2>&1) || status=$?
wait "$growerPid"
if ((status != 0)) || [ "$(tail -n 1 <<<"$stdout")" != "itj-impure-tests: all tests pass: 2 PASS, 0 XFAIL, 0 FAIL, 0 XPASS over 2 of 2 rounds" ]; then
	echo "FAIL: --repeat 2 did not total two passing rounds (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# --statistical, after --repeat, tells each pass to run statistical tests too.
runs=$(runCount)
fakePasses "$runs" PASS &
growerPid=$!
status=0
stdout=$(itj-impure-tests --repeat 1 --statistical --files weapons.lua 2>&1) || status=$?
wait "$growerPid"
if ((status != 0)) || [[ $(lastRun) != *'"select":["weapons.lua"]'*'"statistical":true}'* ]]; then
	echo "FAIL: --statistical did not reach the pass (status $status):" "$(lastRun)" >&2
	echo "$stdout" >&2
	exit 1
fi

# A failing round ends the repeats, so the round after it never installs.
runs=$(runCount)
fakePasses "$runs" FAIL &
growerPid=$!
status=0
stdout=$(itj-impure-tests --repeat 3 --files weapons.lua 2>&1) || status=$?
wait "$growerPid"
if ((status != 1)) || [ "$(tail -n 1 <<<"$stdout")" != "itj-impure-tests: run failed: 0 PASS, 0 XFAIL, 1 FAIL, 0 XPASS over 1 of 3 rounds" ]; then
	echo "FAIL: --repeat 3 did not stop at its failing first round (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# waitForCalls KIND COUNT: waits up to 10 s until the fake channel has had
# COUNT calls of KIND (run or stop); returns non-zero if it has not.
waitForCalls() {
	local tries
	for tries in $(seq 100); do
		if (($(find "$calls" -name "$1-*.json" | wc -l) >= $2)); then
			return 0
		fi
		sleep 0.1
	done
	((tries < 100))
}

# stopCount: how many `stop` calls the fake channel has had so far.
stopCount() {
	find "$calls" -name 'stop-*.json' | wc -l
}

# A SIGTERM or SIGKILL to the run stops the suite in the game:
# `test-harness` calls `stop`, and waits for its answer, before it exits,
# though the run that read its output has died.
for signal in TERM KILL; do
	runs=$(runCount)
	stops=$(stopCount)
	itj-impure-tests --files weapons.lua >/dev/null 2>"$scratch/signal-stderr" &
	runPid=$!
	waitForCalls run $((runs + 1)) || {
		echo "FAIL: the run for SIG$signal never called run" >&2
		exit 1
	}
	kill "-$signal" "$runPid"
	if ! waitForCalls stop $((stops + 1)); then
		echo "FAIL: SIG$signal to itj-impure-tests did not stop the suite" >&2
		exit 1
	fi
	wait "$runPid" 2>/dev/null
	for tries in $(seq 100); do
		if grep -q 'test-harness: stopped the suite' "$scratch/signal-stderr"; then
			break
		fi
		sleep 0.1
	done
	if ! grep -q 'test-harness: stopped the suite' "$scratch/signal-stderr" || grep -q Traceback "$scratch/signal-stderr"; then
		echo "FAIL: after SIG$signal, test-harness did not see the suite stop; its stderr:" >&2
		cat "$scratch/signal-stderr" >&2
		exit 1
	fi
	# The next install must land in a later second, as in fakePasses.
	sleep 1.1
done

# harness ARG...: runs `test-harness run ARG...` on its own against the fake
# channel, setting status, with its stderr in $scratch/harness-stderr.
harness() {
	status=0
	test-harness run "$@" >/dev/null 2>"$scratch/harness-stderr" || status=$?
}

# expectHarness STATUS MESSAGE WHAT: fails the test, saying WHAT, unless the
# last harness call exited STATUS with MESSAGE on its stderr.
expectHarness() {
	if ((status != $1)) || ! grep -qF -- "$2" "$scratch/harness-stderr"; then
		echo "FAIL: $3 (status $status, expected $1); test-harness's stderr:" >&2
		cat "$scratch/harness-stderr" >&2
		exit 1
	fi
}

# answerRun RUNS FILE TEXT: once the fake channel has had RUNS + 1 `run`
# calls, has it answer the last from FILE (reply or error) holding TEXT. Run
# it in the background, taking RUNS in the foreground, as for fakePasses.
answerRun() {
	waitForCalls run $(($1 + 1)) && echo "$3" >"$calls/$2"
}

# --all with a SELECTOR is bad usage, and calls nothing.
runs=$(runCount)
harness --all weapons.lua
expectHarness 3 "--all takes no SELECTOR" "--all with a selector was not a usage error"
if (($(runCount) != runs)); then
	echo "FAIL: --all with a selector called run" >&2
	exit 1
fi

# A suite that the game stopped fails the run.
runs=$(runCount)
answerRun "$runs" reply '{"stopped":true,"reason":"session closed","failures":0}' &
harness --timeout 20 weapons.lua
wait "$!"
expectHarness 1 "the suite was stopped: session closed" "a stopped suite did not fail the run"

# A run call the channel answers with an error fails the run.
runs=$(runCount)
answerRun "$runs" error '"a suite is already running"' &
harness --timeout 20 weapons.lua
wait "$!"
expectHarness 1 "the run failed: a suite is already running" "an error from run did not fail the run"

# A suite that outlasts --timeout is stopped, and fails the run.
stops=$(stopCount)
harness --timeout 1 weapons.lua
expectHarness 1 "within 1s; stopping the suite" "a suite past --timeout did not fail the run"
if (($(stopCount) != stops + 1)); then
	echo "FAIL: a suite past --timeout was not stopped" >&2
	exit 1
fi

# --stall 0 waits out a silent log longer than ITJ_GAME_STALL_SECONDS.
runs=$(runCount)
(
	waitForCalls run $((runs + 1)) && sleep $((ITJ_GAME_STALL_SECONDS + 2)) && replyRun 0
) &
harness --stall 0 --timeout 30 weapons.lua
wait "$!"
expectHarness 0 "suite completed: 0 failure(s)" "--stall 0 did not wait out a silent log"

# SIGINT and SIGHUP stop the suite, as SIGTERM does above, and so does the
# SIGPIPE of a reader that has gone: the next log line shown stops it. A
# background job starts with SIGINT ignored; test-harness sets its own
# handler before it calls run.
for signal in INT HUP PIPE; do
	runs=$(runCount)
	stops=$(stopCount)
	if [ "$signal" = PIPE ]; then
		(
			test-harness run --timeout 30 weapons.lua 2>"$scratch/harness-stderr" | true
			echo "${PIPESTATUS[0]}" >"$scratch/harness-status"
		) &
	else
		test-harness run --timeout 30 weapons.lua >/dev/null 2>"$scratch/harness-stderr" &
	fi
	harnessJob=$!
	waitForCalls run $((runs + 1)) || {
		echo "FAIL: test-harness for SIG$signal never called run" >&2
		exit 1
	}
	status=0
	if [ "$signal" = PIPE ]; then
		echo '[TestFramework] Running fakePipeTest' >>"$COTN_LOG"
		wait "$harnessJob"
		status=$(cat "$scratch/harness-status")
	else
		kill "-$signal" "$harnessJob"
		wait "$harnessJob" || status=$?
	fi
	expectHarness $((128 + $(kill -l "$signal"))) "test-harness: stopped the suite" "SIG$signal did not stop the suite"
	if (($(stopCount) != stops + 1)); then
		echo "FAIL: SIG$signal called no stop" >&2
		exit 1
	fi
done

# A code test file runs in a pass that installs every mod with code tests, and
# not ClaimTests.
mkdir -p "$goodRepo/Mods/OtherMod"
echo '{"namespace":"OtherMod","name":"OtherMod","synchronyVersion":"1.0"}' >"$goodRepo/Mods/OtherMod/mod.json"
touch "$goodRepo/Mods/HelloWorld/tests.lua" "$goodRepo/Mods/OtherMod/other-tests.lua"
(
	sleep 1
	echo '[TestFramework] PASS fakeCodeTest' >>"$COTN_LOG"
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests --files other-tests.lua 2>&1) || status=$?
wait "$growerPid"

if ((status != 0)) || [ ! -d "$modsDir/DevBundle/OtherMod" ] || [ ! -d "$modsDir/DevBundle/HelloWorld" ] || [ -e "$modsDir/DevBundle/ClaimTests" ]; then
	echo "FAIL: a code test file did not run with every code-test mod (status $status); installed: $(ls "$modsDir/DevBundle"); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

if [[ $(lastRun) != *'"select":["other-tests.lua"],"expect":["tests.lua","other-tests.lua"]'* ]]; then
	echo "FAIL: the code pass did not expect every code test file:" "$(lastRun)" >&2
	exit 1
fi

# A whole run with --statistical runs both passes, each told to run
# statistical tests too.
runs=$(runCount)
fakePasses "$runs" PASS PASS &
growerPid=$!
status=0
stdout=$(itj-impure-tests --statistical 2>&1) || status=$?
wait "$growerPid"

if ((status != 0)) || ! grep -qF "all tests pass: 2 PASS" <<<"$stdout"; then
	echo "FAIL: a statistical run did not pass both passes (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

for pass in 1 2; do
	if ! grep -qF '"statistical":true' "$scratch/pass-$pass-call.json"; then
		echo "FAIL: pass $pass was not told to run statistical tests:" >&2
		cat "$scratch/pass-$pass-call.json" >&2
		exit 1
	fi
done
if ! grep -qF '"select":[]' "$scratch/pass-1-call.json" || ! grep -qF '"select":["weapons.lua"]' "$scratch/pass-2-call.json"; then
	echo "FAIL: a statistical run did not select every test of each pass" >&2
	cat "$scratch/pass-1-call.json" "$scratch/pass-2-call.json" >&2
	exit 1
fi

# A reload that restarts the suite reports its tests again; only the
# results after the restart count.
(
	sleep 1
	echo '[TestFramework] FAIL fakeClaimTest' >>"$COTN_LOG"
	sleep 0.5
	echo "[Debug] [info] \"[Ipc] test-harness $(sed -n '1s/ .*//p' "$modsDir/DevBundle/TestFramework/ipc-test-harness-in.txt" | tail -n 1) $(printf '%s' '{"call":1,"event":"restart"}' | base64 -w 0)\"" >>"$COTN_LOG"
	echo '[TestFramework] PASS fakeClaimTest' >>"$COTN_LOG"
	replyRun 0
) &
growerPid=$!
status=0
stdout=$(itj-impure-tests --files weapons.lua 2>&1) || status=$?
wait "$growerPid"
if ((status != 0)) || [ "$(tail -n 1 <<<"$stdout")" != "itj-impure-tests: all tests pass: 1 PASS, 0 XFAIL, 0 FAIL, 0 XPASS" ]; then
	echo "FAIL: a restarted suite did not count only its last start (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# Two code test files with one basename would make a file selection ambiguous.
touch "$goodRepo/Mods/OtherMod/tests.lua"
status=0
stdout=$(itj-impure-tests --files tests.lua 2>&1) || status=$?
rm "$goodRepo/Mods/OtherMod/tests.lua"
if ((status == 0)) || ! grep -qF "share the basename tests.lua" <<<"$stdout"; then
	echo "FAIL: a duplicate code test basename was not refused (status $status); output was:" >&2
	echo "$stdout" >&2
	exit 1
fi

# A worktree behind mainline is warned of the harness commits it lacks, and of
# no others, and the run still passes.
export HOME="$scratch"
export GIT_AUTHOR_NAME=test
export GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test
export GIT_COMMITTER_EMAIL=test@example.com
git -C "$goodRepo" init -q -b mainline
git -C "$goodRepo" add -A
git -C "$goodRepo" commit -qm base
git -C "$goodRepo" branch topic
echo "-- fix" >>"$goodRepo/Mods/TestFramework/api.lua"
git -C "$goodRepo" commit -qam "harness fix"
touch "$goodRepo/Mods/HelloWorld/hello.lua"
git -C "$goodRepo" add -A
git -C "$goodRepo" commit -qm "mod change"
mkdir -p "$goodRepo/Mods/LiveGame"
touch "$goodRepo/Mods/LiveGame/test-x.bash"
git -C "$goodRepo" add -A
git -C "$goodRepo" commit -qm "offline test"
git -C "$goodRepo" worktree add -q "$scratch/topic-tree" topic

# runClaimPass MODS_ROOT: runs weapons.lua's single pass against MODS_ROOT,
# setting status and stderr.
runClaimPass() {
	(
		sleep 1
		echo '[TestFramework] PASS fakeClaimTest' >>"$COTN_LOG"
		replyRun 0
	) &
	growerPid=$!
	status=0
	stderr=$(ITJ_MODS_ROOT=$1 itj-impure-tests --files weapons.lua 2>&1 >/dev/null) || status=$?
	wait "$growerPid"
}

runClaimPass "$scratch/topic-tree/Mods"
if ((status != 0)) || ! grep -qF "harness fix" <<<"$stderr" || ! grep -qF "rebase onto mainline" <<<"$stderr"; then
	echo "FAIL: a worktree behind mainline was not warned of its harness commit (status $status); stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi
if grep -qF "mod change" <<<"$stderr" || grep -qF "offline test" <<<"$stderr"; then
	echo "FAIL: the warning listed commits that touch no harness path; stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

# The checkout on mainline lacks nothing, so it is not warned.
runClaimPass "$goodRepo/Mods"
if ((status != 0)) || grep -qF "lacks these harness commits" <<<"$stderr"; then
	echo "FAIL: a checkout on mainline was warned or failed (status $status); stderr was:" >&2
	echo "$stderr" >&2
	exit 1
fi

echo "itj-impure-tests test passed"
