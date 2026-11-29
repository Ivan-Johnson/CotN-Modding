# Behavior test for live-game-run: its game-instance lock, its check that the
# game loaded the install, its wait for a log line (timeout, stall, and the
# slice of new lines it prints), the COMMAND it runs under the lock and its
# history. Needs no live game: it fakes the game, the log and the mods
# directory, and holds the lock from outside. Expects `live-game-run` on PATH
# and FAKE_GAME naming test-fake-game.bash.
set -u
# shellcheck source=test-fake-game.bash
source "$FAKE_GAME"

scratch=$(mktemp -d)
lockFile="$scratch/game.lock"
modsDir="$scratch/mods"
mkdir "$modsDir"
touch "$scratch/NecroDancer.log"
holderPid=""
fakeGamePid=""
trap '[ -n "$holderPid" ] && kill "$holderPid" 2>/dev/null; [ -n "$fakeGamePid" ] && kill "$fakeGamePid" 2>/dev/null; rm -rf "$scratch"' EXIT

export ITJ_MODS_ROOT="$scratch/repo/Mods"
export ITJ_GAME_LOCK_FILE="$lockFile"
export COTN_LOCAL_MODS_DIR="$modsDir"
export COTN_LOG="$scratch/NecroDancer.log"
# The dev shell turns stamping on; the cases below opt in themselves.
unset ITJ_BUNDLE_STAMP_ALL

# Two minimal mods, each with the entry script the default reload touches.
for mod in Alpha Beta; do
	mkdir -p "$ITJ_MODS_ROOT/$mod"
	echo "{\"namespace\":\"$mod\",\"name\":\"$mod\",\"synchronyVersion\":\"1.0\"}" >"$ITJ_MODS_ROOT/$mod/mod.json"
	echo "-- $mod" >"$ITJ_MODS_ROOT/$mod/$mod.lua"
done
bundle="$modsDir/DevBundle"
frozen="$scratch/frozen"
startFakeGame "$bundle" "$COTN_LOG" "$frozen"

fail() {
	echo "FAIL: $1" >&2
	if [ -n "${2:-}" ]; then
		echo "$2" >&2
	fi
	exit 1
}

# The history lands beside the lock by default.
history="$scratch/itj-game-history.jsonl"

# expectLastEnd WHAT FILTER: fails unless the history's last end line passes
# the jq FILTER.
expectLastEnd() {
	local end
	end=$(jq -c 'select(.event == "end")' "$history" | tail -n 1)
	if ! jq -e "$2" <<<"$end" >/dev/null; then
		fail "$1; the last end line was:" "$end"
	fi
}

# Takes the lock in the background, then holds it for $1 seconds. Returns once
# the holder really holds it, so the test never races the holder's start.
startHolder() {
	rm -f "$scratch/held"
	echo "pid=4242 command=fake-holder" >"$lockFile"
	(
		flock 8
		touch "$scratch/held"
		exec sleep "$1"
	) 8>>"$lockFile" &
	holderPid=$!
	local tries=0
	while [ ! -e "$scratch/held" ]; do
		sleep 0.05
		tries=$((tries + 1))
		if ((tries > 200)); then
			fail "the holder never took the lock"
		fi
	done
}

# Appends $2... to the log, one line per second after a $1-second delay, in
# the background; sets growerPid.
grow() {
	local delay=$1
	shift
	(
		sleep "$delay"
		for line in "$@"; do
			echo "$line" >>"$COTN_LOG"
			sleep 1
		done
	) &
	growerPid=$!
}

# expectSetupFailure WHAT: runs live-game-run with the environment the caller
# set up and expects exit 3, the "failed before the wait" code, with a message
# naming WHAT, and nothing installed.
expectSetupFailure() {
	local what=$1 status=0 stderr
	stderr=$(live-game-run --until "never" --timeout 1 Alpha 2>&1 >/dev/null) || status=$?
	if ((status != 3)); then
		fail "$what did not exit 3 (status $status); stderr was:" "$stderr"
	fi
	if ! grep -qF "$what" <<<"$stderr"; then
		fail "$what was not named; stderr was:" "$stderr"
	fi
	if [ -n "$(ls -A "$modsDir")" ]; then
		fail "something was installed despite $what"
	fi
}

# A missing variable, log or lock directory fails before the wait.
(
	unset COTN_LOCAL_MODS_DIR
	expectSetupFailure COTN_LOCAL_MODS_DIR
) || exit 1
(
	unset COTN_LOG
	expectSetupFailure COTN_LOG
) || exit 1
(
	export COTN_LOG="$scratch/missing.log"
	expectSetupFailure "$COTN_LOG"
) || exit 1
(
	chmod 000 "$COTN_LOG"
	expectSetupFailure "$COTN_LOG"
) || exit 1
chmod 644 "$COTN_LOG"
(
	export ITJ_GAME_LOCK_FILE="$scratch/no-such-dir/game.lock"
	expectSetupFailure "$ITJ_GAME_LOCK_FILE"
) || exit 1
if [ -e "$history" ]; then
	fail "a call that failed before the lock wrote history:" "$(cat "$history")"
fi

# A caller that outwaits its lock timeout fails, names the holder, and installs
# nothing.
startHolder 30
status=0
stderr=$(ITJ_GAME_LOCK_TIMEOUT_SECONDS=1 live-game-run Alpha 2>&1 >/dev/null) || status=$?
if ((status != 3)); then
	fail "a busy lock did not exit 3 (status $status); stderr was:" "$stderr"
fi
if ! grep -qF "fake-holder" <<<"$stderr"; then
	fail "a busy lock did not name the holder; stderr was:" "$stderr"
fi
if [ -n "$(ls -A "$modsDir")" ]; then
	fail "something was installed before the lock was taken"
fi
if ! jq -se 'length == 1 and .[0].event == "busy" and (.[0].holder | contains("fake-holder"))' "$history" >/dev/null; then
	fail "a busy lock did not write one busy line naming the holder:" "$(cat "$history")"
fi
kill "$holderPid"
wait "$holderPid" 2>/dev/null

# A caller whose timeout outlasts the holder waits, then takes the lock,
# records itself, and installs. Without --until it prints nothing and returns.
startHolder 2
start=$(date +%s)
status=0
stdout=$(ITJ_GAME_LOCK_TIMEOUT_SECONDS=30 live-game-run Alpha Beta 2>/dev/null) || status=$?
elapsed=$(($(date +%s) - start))
if ((status != 0)); then
	fail "a caller that outwaited the holder failed (status $status)"
fi
if ((elapsed < 1)); then
	fail "the caller did not wait for the holder (${elapsed}s)"
fi
if ! grep -qF "command=live-game-run mods=Alpha Beta" "$lockFile"; then
	fail "the caller did not record itself as the holder:" "$(cat "$lockFile")"
fi
if [ -n "$stdout" ]; then
	fail "an install without --until printed on stdout:" "$stdout"
fi
if [ ! -d "$bundle/Alpha" ] || [ ! -d "$bundle/Beta" ]; then
	fail "the mods were not installed: $(ls "$bundle")"
fi
expectLastEnd "the first install's end line was wrong" \
	'.status == 0 and .installed_at != "" and (.bundle.added_paths | sort) == ["Alpha/", "Beta/", "mod.json"] and .bundle.added == 5 and .bundle.removed == 0'
if ! jq -se '[.[] | select(.event == "start")] | last | .mods == ["Alpha", "Beta"] and .command == [] and .lock_waited >= 1 and .log_lines == 0' "$history" >/dev/null; then
	fail "the start line did not record the mods and the lock wait:" "$(cat "$history")"
fi

# The reload goes through the first mod's entry script. Each call prefixes
# the file's first line with a print of a fresh token, keeping its line
# numbers.
trigger='print("[install-mods] loaded '
if [ "$(sed -n 1p "$bundle/Alpha/Alpha.lua")" = "-- Alpha" ] || ! grep -qF -- "$trigger" "$bundle/Alpha/Alpha.lua"; then
	fail "the reload did not prefix Alpha/Alpha.lua:" "$(cat "$bundle/Alpha/Alpha.lua")"
fi
if [ "$(wc -l <"$bundle/Alpha/Alpha.lua")" != 1 ] || [[ "$(cat "$bundle/Alpha/Alpha.lua")" != *"; -- Alpha" ]]; then
	fail "the reload changed Alpha/Alpha.lua's lines:" "$(cat "$bundle/Alpha/Alpha.lua")"
fi
if grep -qF -- "$trigger" "$bundle/Beta/Beta.lua"; then
	fail "the reload touched Beta/Beta.lua too"
fi

# A first mod without an entry script would reload nothing, so it fails the
# install.
mkdir -p "$ITJ_MODS_ROOT/Gamma"
echo '{"namespace":"Gamma","name":"Gamma","synchronyVersion":"1.0"}' >"$ITJ_MODS_ROOT/Gamma/mod.json"
status=0
stderr=$(live-game-run Gamma Alpha 2>&1 >/dev/null) || status=$?
rm -r "$ITJ_MODS_ROOT/Gamma"
if ((status != 3)) || ! grep -qF "Gamma/Gamma.lua is not a file" <<<"$stderr"; then
	fail "a first mod without an entry script did not exit 3 naming it (status $status); stderr was:" "$stderr"
fi

# A mod's HostOnly/ directory stays out of the bundle.
mkdir -p "$ITJ_MODS_ROOT/Alpha/HostOnly"
echo "print('host')" >"$ITJ_MODS_ROOT/Alpha/HostOnly/cli.py"
live-game-run Alpha 2>/dev/null || fail "an install with HostOnly/ failed"
rm -r "$ITJ_MODS_ROOT/Alpha/HostOnly"
if [ -e "$bundle/Alpha/HostOnly" ]; then
	fail "HostOnly/ was installed"
fi
expectLastEnd "the install that dropped Beta did not record its removal" \
	'.bundle.removed == 2 and .bundle.removed_paths == ["Beta/"]'

# COMMAND runs once the game loaded the install, holding the lock through
# ITJ_GAME_LOCK_FD, with the log's size before the install in
# ITJ_GAME_LOG_OFFSET; it owns stdout, and its status is the call's.
# The install must land in a later second than the last: rsync's quick check
# compares size and whole-second mtime, and the reload file has the same size.
sleep 1.1
echo "before the call" >>"$COTN_LOG"
size=$(stat -c %s "$COTN_LOG")
status=0
# shellcheck disable=SC2016 # expanded by the command's shell
stdout=$(live-game-run Alpha -- bash -c '
	flock --nonblock "$ITJ_GAME_LOCK_FD" || exit 90
	if flock --nonblock "$ITJ_GAME_LOCK_FILE" true; then exit 91; fi
	grep -qF "[install-mods] loaded" "$COTN_LOG" || exit 92
	echo "offset=$ITJ_GAME_LOG_OFFSET"
	exit 7' 2>/dev/null) || status=$?
if ((status != 7)) || [ "$stdout" != "offset=$size" ]; then
	fail "COMMAND did not run with the lock and the log offset (status $status); stdout was:" "$stdout"
fi
expectLastEnd "COMMAND's status was not recorded" '.status == 7'
if ! jq -se '[.[] | select(.event == "start")] | last | .command[0:2] == ["bash", "-c"]' "$history" >/dev/null; then
	fail "the start line did not record COMMAND:" "$(tail -n 2 "$history")"
fi

# --until and COMMAND do not go together, and -- needs a COMMAND.
for args in "--until x Alpha -- true" "Alpha --"; do
	status=0
	# shellcheck disable=SC2086 # split on purpose
	live-game-run $args 2>/dev/null || status=$?
	if ((status != 3)); then
		fail "live-game-run $args was no usage error (status $status)"
	fi
done

# runCommandUntilKilled SIGNAL: starts live-game-run with a COMMAND that
# records the SIGTERM it gets, then sends live-game-run SIGNAL once COMMAND
# runs.
runCommandUntilKilled() {
	rm -f "$scratch/started" "$scratch/terminated"
	# A later second than the last install, as above.
	sleep 1.1
	# shellcheck disable=SC2016 # expanded by the command's shell
	live-game-run Alpha -- bash -c '
		trap "touch \"$0/terminated\"; exit 0" TERM
		touch "$0/started"
		# Without the lock, which it would keep after COMMAND exits.
		sleep 30 9>&- &
		wait' "$scratch" >/dev/null 2>&1 &
	local pid=$! tries=0
	while [ ! -e "$scratch/started" ]; do
		sleep 0.05
		tries=$((tries + 1))
		if ((tries > 200)); then
			fail "COMMAND never started"
		fi
	done
	kill "-$1" "$pid"
	tries=0
	while [ ! -e "$scratch/terminated" ]; do
		sleep 0.05
		tries=$((tries + 1))
		if ((tries > 100)); then
			fail "SIG$1 to live-game-run did not reach COMMAND as SIGTERM"
		fi
	done
	wait "$pid" 2>/dev/null
}

# SIGTERM passes on to COMMAND, and so does live-game-run's death.
runCommandUntilKilled TERM
runCommandUntilKilled KILL

# A game that keeps logging but never loads the install fails with exit 4 and
# the instruction to toggle the bundle, rather than reading the stale copy's
# lines, even when they hold the awaited line.
touch "$frozen"
grow 0 a "the end line" b c d e
status=0
stderr=$(ITJ_GAME_RELOAD_SECONDS=3 live-game-run --until "end line" --stall 2 Alpha 2>&1 >/dev/null) || status=$?
wait "$growerPid"
rm "$frozen"
if ((status != 4)); then
	fail "a game that did not load the install did not exit 4 (status $status); stderr was:" "$stderr"
fi
expectLastEnd "a game that did not load the install was not recorded as such" \
	'.status == 4 and .installed_at != "" and .token_logged == "" and .token_lines == 0 and .until_logged == ""'
if ! grep -qF "did not load the installed mods" <<<"$stderr" || ! grep -qF "off and on in the game's mods menu" <<<"$stderr"; then
	fail "a game that did not load the install did not say so; stderr was:" "$stderr"
fi

# A game whose log goes silent fails fast with exit 2 and the restart
# instruction, and frees the lock.
start=$(date +%s)
status=0
stderr=$(live-game-run --until "never" --stall 2 Alpha 2>&1 >/dev/null) || status=$?
elapsed=$(($(date +%s) - start))
if ((status != 2)); then
	fail "a silent log did not exit 2 (status $status); stderr was:" "$stderr"
fi
if ((elapsed > 6)); then
	fail "a silent log took ${elapsed}s to fail"
fi
if ! grep -qF "game not responding" <<<"$stderr" || ! grep -qF "restart the game" <<<"$stderr"; then
	fail "a silent log did not say the game is not responding; stderr was:" "$stderr"
fi
if ! flock --nonblock "$lockFile" true; then
	fail "the lock was still held after the stall"
fi
expectLastEnd "a silent log was not recorded" '.status == 2'

# A log that keeps growing is no stall, but outlasting --timeout exits 1.
grow 0 a b c d e f
status=0
stderr=$(live-game-run --until "never" --timeout 3 --stall 2 Alpha 2>&1 >/dev/null) || status=$?
wait "$growerPid"
if ((status != 1)); then
	fail "a growing log without the line did not exit 1 (status $status); stderr was:" "$stderr"
fi
if ! grep -qF "timed out" <<<"$stderr"; then
	fail "a timeout did not say so; stderr was:" "$stderr"
fi

# A log that keeps growing past the stall limit ends at the line, and stdout
# holds exactly the lines this call added.
echo "old line" >>"$COTN_LOG"
grow 1 one two three "the end line" "after"
status=0
stdout=$(live-game-run --until "end line" --stall 2 Alpha 2>/dev/null) || status=$?
wait "$growerPid"
if ((status != 0)); then
	fail "a growing log did not run to the line (status $status); stdout was:" "$stdout"
fi
if [ "$(grep -vF "[install-mods] loaded" <<<"$stdout")" != "$(printf 'one\ntwo\nthree\nthe end line')" ]; then
	fail "stdout was not exactly the new lines:" "$stdout"
fi
expectLastEnd "a run to the line did not record what the game logged" \
	'.status == 0 and .token_logged != "" and .token_lines == 1 and .log_lines_added >= 5'

# A line followed by far more log than a pipe holds (64 KB) is still found: a
# reader that quits at the first match would kill the writer with SIGPIPE,
# which pipefail turns into a miss, and the wait would run to its timeout.
# 116 KB did not fail that old wait, as grep reads ahead before it can quit;
# about 1 MB did, every time.
bigFile="$scratch/big.txt"
for _ in $(seq 20000); do
	echo "filler line of about fifty bytes, repeated over and over"
done >"$bigFile"
(
	sleep 1
	{
		echo "the big end line"
		cat "$bigFile"
	} >>"$COTN_LOG"
) &
growerPid=$!
status=0
stdout=$(live-game-run --until "big end line" --timeout 5 --stall 0 Alpha 2>/dev/null) || status=$?
wait "$growerPid"
if ((status != 0)); then
	fail "a line followed by about 1 MB of log was not found (status $status)"
fi
if [ "$(grep -vF "[install-mods] loaded" <<<"$stdout" | sed -n 1p)" != "the big end line" ]; then
	fail "the big log's first new line was wrong:" "${stdout:0:200}"
fi

# ITJ_BUNDLE_STAMP_ALL stamps every installed Lua file, at any depth, with
# the token and its path, keeping its lines; and stderr names each file the
# game did not run (the fake game reads only <mod>/*.lua, so Sub/deep.lua
# stays unloaded) and each older token the log gained.
mkdir -p "$ITJ_MODS_ROOT/Alpha/Sub"
echo "-- deep" >"$ITJ_MODS_ROOT/Alpha/Sub/deep.lua"
grow 1 '[Debug] [info] "[install-mods] loaded 111-1 Beta/Beta.lua"' "the stamped end line"
status=0
stderr=$(ITJ_BUNDLE_STAMP_ALL=1 live-game-run --until "stamped end line" --stall 0 Alpha Beta 2>&1 >/dev/null) || status=$?
wait "$growerPid"
if ((status != 0)); then
	fail "a stamped install failed (status $status); stderr was:" "$stderr"
fi
token=$(sed -n '1s/^print("\[install-mods\] loaded \([^ ]*\) Alpha\/Alpha.lua"); -- Alpha$/\1/p' "$bundle/Alpha/Alpha.lua")
if [ -z "$token" ]; then
	fail "Alpha/Alpha.lua was not stamped with its path:" "$(cat "$bundle/Alpha/Alpha.lua")"
fi
for file in Alpha/Sub/deep.lua Beta/Beta.lua; do
	if [ "$(wc -l <"$bundle/$file")" != 1 ] || ! grep -qF "print(\"[install-mods] loaded $token $file\"); --" "$bundle/$file"; then
		fail "$file was not stamped with the call's token and its path:" "$(cat "$bundle/$file")"
	fi
done
if ! grep -qF "2 of 3 installed Lua files printed token $token" <<<"$stderr"; then
	fail "the stamp check did not count the files that ran; stderr was:" "$stderr"
fi
if ! grep -qF "never printed it: Alpha/Sub/deep.lua" <<<"$stderr"; then
	fail "the stamp check did not name the file that never ran; stderr was:" "$stderr"
fi
if ! grep -qxF "  111-1 Beta/Beta.lua" <<<"$stderr"; then
	fail "the stamp check did not name the older token; stderr was:" "$stderr"
fi
rm -r "$ITJ_MODS_ROOT/Alpha/Sub"

# The game's lines for a script that fails to load, in its format: the error
# names the bundle's path, whose line numbers are the source's.
loadErrorLines=(
	"[2026-11-26 19:16:02.101] [LocalGame] [error] Error loading script 'DevBundle.Alpha.bad':"
	"[2026-11-26 19:16:02.101] [LocalGame] [error] DevBundle/Alpha/bad.lua:34: Invalid event handler name 'Alpha-1000'"
	"[2026-11-26 19:16:02.101] [LocalGame] [error] stack traceback:"
	"[2026-11-26 19:16:02.101] [LocalGame] [error]   scripts/necro/event/Event.lua:69: in function 'add'"
)

# Appends $2... to the log at once, after a $1-second delay, in the
# background; sets growerPid.
growAtOnce() {
	local delay=$1
	shift
	(
		sleep "$delay"
		printf '%s\n' "$@" >>"$COTN_LOG"
	) &
	growerPid=$!
}

# A script that fails to load fails the call at once with exit 5, names the
# script and the source line, and frees the lock.
growAtOnce 1 "${loadErrorLines[@]}"
start=$(date +%s)
status=0
stderr=$(live-game-run --until "never" --stall 30 Alpha 2>&1 >/dev/null) || status=$?
elapsed=$(($(date +%s) - start))
wait "$growerPid"
if ((status != 5)); then
	fail "a load error did not exit 5 (status $status); stderr was:" "$stderr"
fi
if ((elapsed > 6)); then
	fail "a load error took ${elapsed}s to fail"
fi
if ! grep -qF "failed to load DevBundle.Alpha.bad: Mods/Alpha/bad.lua:34: Invalid event handler name" <<<"$stderr"; then
	fail "a load error did not name the script and its source line; stderr was:" "$stderr"
fi
if ! grep -qF "Event.lua:69" <<<"$stderr"; then
	fail "a load error did not print its traceback; stderr was:" "$stderr"
fi
if ! flock --nonblock "$lockFile" true; then
	fail "the lock was still held after the load error"
fi

# A load error that stops the reload file printing its token fails the
# reload wait with exit 5 too, rather than after the reload timeout.
touch "$frozen"
growAtOnce 1 "${loadErrorLines[@]}"
start=$(date +%s)
status=0
stderr=$(live-game-run --until "never" --stall 30 Alpha 2>&1 >/dev/null) || status=$?
elapsed=$(($(date +%s) - start))
wait "$growerPid"
rm "$frozen"
if ((status != 5)) || ((elapsed > 6)); then
	fail "a load error before the reload token did not exit 5 at once (status $status, ${elapsed}s); stderr was:" "$stderr"
fi

# A load error before the line still fails a wait that found the line, in
# either order of the game's two error lines.
growAtOnce 1 "${loadErrorLines[1]}" "${loadErrorLines[0]}" "the end line"
status=0
stderr=$(live-game-run --until "end line" --stall 30 Alpha 2>&1 >/dev/null) || status=$?
wait "$growerPid"
if ((status != 5)); then
	fail "a load error before the line did not exit 5 (status $status); stderr was:" "$stderr"
fi
if ! grep -qF "failed to load DevBundle.Alpha.bad: Mods/Alpha/bad.lua:34" <<<"$stderr"; then
	fail "a load error before the line was not named; stderr was:" "$stderr"
fi

# Another mod's load error, an error that is no load error, and a load error
# logged before the call started leave the call alone.
printf '%s\n' "${loadErrorLines[@]}" >>"$COTN_LOG"
growAtOnce 1 \
	"[2026-11-26 19:16:02.101] [LocalGame] [error] Error loading script 'Amplified.x':" \
	"[2026-11-26 22:08:39.980] [GameSession] [error] Failed to generate level 1 for mode 'SingleZone'" \
	"the end line"
status=0
stderr=$(live-game-run --until "end line" --stall 30 Alpha 2>&1 >/dev/null) || status=$?
wait "$growerPid"
if ((status != 0)); then
	fail "an unrelated or old error failed the call (status $status); stderr was:" "$stderr"
fi

# startCall: starts a call that waits forever in the background, and returns
# once its start line is written; sets callPid.
startCall() {
	live-game-run --until "never" --timeout 60 --stall 0 Alpha >/dev/null 2>&1 &
	callPid=$!
	local tries=0
	while ! jq -se --argjson pid "$callPid" 'any(.event == "start" and .pid == $pid)' "$history" >/dev/null 2>&1; do
		sleep 0.05
		tries=$((tries + 1))
		if ((tries > 200)); then
			fail "the background call never wrote its start line"
		fi
	done
}

# A terminated call still writes its end line, with the signal's status.
startCall
kill -TERM "$callPid"
wait "$callPid" 2>/dev/null
expectLastEnd "a terminated call did not record its end" ".pid == $callPid and .status == 143"

# A killed call leaves its start line without an end.
startCall
kill -KILL "$callPid"
wait "$callPid" 2>/dev/null
if ! jq -se --argjson pid "$callPid" '[.[] | select(.pid == $pid) | .event] == ["start"]' "$history" >/dev/null; then
	fail "a killed call did not leave a lone start line:" "$(tail -n 3 "$history")"
fi
flock --timeout 5 "$lockFile" true || fail "the killed call's lock was never freed"

# Every call that took the lock left one start and one end line, sharing its
# token, but the two killed ones (this and runCommandUntilKilled KILL), which
# left a start only; and every line is JSON.
if ! jq -se '[.[] | select(.event != "busy")] | group_by(.token) | map(map(.event) | sort)
	| all(. == ["end", "start"] or . == ["start"]) and (map(select(. == ["start"])) | length) == 2' "$history" >/dev/null; then
	fail "the start and end lines did not pair up:" "$(cat "$history")"
fi

# A history that cannot be written warns and does not fail the call.
status=0
stderr=$(ITJ_GAME_HISTORY_FILE="$scratch/no-such-dir/history.jsonl" live-game-run Alpha 2>&1 >/dev/null) || status=$?
if ((status != 0)) || ! grep -qF "could not append to the history" <<<"$stderr"; then
	fail "an unwritable history failed the call or went unmentioned (status $status); stderr was:" "$stderr"
fi

# A history past 5 MB moves aside and starts afresh.
truncate -s 5000001 "$history"
live-game-run Alpha 2>/dev/null || fail "a call with a full history failed"
if [ "$(stat -c %s "$history.1")" != 5000001 ] || [ "$(wc -l <"$history")" != 2 ]; then
	fail "the full history was not rotated: $(ls -l "$scratch")"
fi

echo "live-game-run test passed"
